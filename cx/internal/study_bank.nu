use errors.nu
use net.nu
use ../pages.nu

# 仅保留课程和班级的联合索引，不把会话、链接或原始卡片交给答题闭包。
export def course-key [c] {
    if ($c.course_id? | is-empty) or ($c.class_id? | is-empty) { errors raise '需要课程和班级标识' }
    [
        (net id-key $c.course_id)
        (net id-key $c.class_id)
    ] | to json -r | hash sha256
}

export def check-path [file: path] {
    if ($file | path parse | get extension | str lowercase) != 'jsonl' {
        errors raise '题库文件请使用 .jsonl 扩展名'
    }
}

export def write [file, row] {
    mkdir ($file | path dirname)
    (($row | to json -r) + (char nl)) | save --append $file
}

def question [q] {
    let kind = match $q.type? {
        '单选题' | '单项选择题' => 'single_choice'
        '多选题' | '多项选择题' => 'multiple_choice'
        '判断题' => 'true_false'
        _ => ($q.type? | default 'unknown')
    }
    let options = $q.options? | default [] | enumerate | each {|o|
        if ($o.item | describe) =~ '^record' { return ($o.item | select key text) }
        let label = $o.item | parse -r '^\s*(?<key>[A-Z])[.．、:：]\s*(?<text>[\s\S]*)$' | get -o 0
        if $label != null { $label } else {
            {key: ('ABCDEFGHIJKLMNOPQRSTUVWXYZ' | split chars | get -o $o.index) text: $o.item}
        }
    }
    $q | select -o number text material images | compact | merge {type: $kind options: $options}
}

# 只拆分明确的选择题字母。保留自由文本和填空题中的换行。
def answers [kind, value] {
    if ($value | is-empty) { return null }
    if ($value | describe) =~ '^list' { return $value }
    let text = $value | into string
    if $kind in [single_choice multiple_choice] and $text =~ '^[A-Z](?:[\s,，、;；]*[A-Z])*$' {
        $text | str replace -ar '[^A-Z]' '' | split chars
    } else { [$text] }
}

def entry [source, q, ctx, result] {
    let answer = answers $q.type $result.answer?
    let right = answers $q.type $result.correct_answer?
    let status = if $result.is_correct? != null { 'graded' } else { $result.status }
    {
        source: $source
        question: $q
        ctx: $ctx
        status: $status
        proposed_answer: (answers $q.type $result.proposed_answer?)
        answer: $answer
        answer_source: (
            if $answer != null {
                if $source == 'homework' { 'platform' } else { 'callback' }
            }
        )
        correct_answer: $right
        correct_answer_source: (if $right != null { 'platform' })
        is_correct: $result.is_correct?
        analysis: $result.analysis?
    } | compact
}

export def wrap [solve: closure, file: path] {
    let dest = $file | path expand
    check-path $dest
    {|item|
        let answer = $item | do $solve $item $item.ctx
        let finish = {|result|
            let data = if $result.answer? == null {
                $result | upsert proposed_answer $answer
            } else {
                $result
            }
            write $dest (entry player $item.question $item.ctx $data)
        }
        if $env.CX_STUDY_DEFER? == true {
            $env.CX_STUDY_FEEDBACK = $finish
        } else {
            do $finish {status: not_submitted}
        }
        $answer
    }
}

# 仅收集单份答卷的题目，保留未答题作为材料上下文。
def answered [detail, work] {
    let questions = $detail.question_items | each {|q| question $q }
    let ctx = {
        course_key: (
            if ($work.course_id? | is-not-empty) and ($work.class_id? | is-not-empty) { course-key $work }
        )
        title: ($work.name? | default $detail.name?)
        full_text: $detail.text?
        questions: $questions
    } | compact
    $detail.question_items | enumerate | each {|pair|
        let q = $pair.item
        if ($q.answer? | is-not-empty) or ($q.correct_answer? | is-not-empty) {
            let status = if $work.status? in ['待批阅' '批阅中'] { 'pending_review' } else if $work.status? == '已批阅' {
                'graded'
            } else if $work.submitted? == true { 'submitted' } else { 'unknown' }
            entry homework ($questions | get $pair.index) ($ctx | insert index $pair.index) ($q | upsert status $status)
        }
    }
}

def review-one [session, timeout, work] {
    if $work.kind? != 'homework' or $work.submitted? != true or ($work.answer_id? | is-empty) or ($work.url? | is-empty) {
        return []
    }
    let detail = $work | pages homework detail --session $session --timeout $timeout
    answered $detail $work
}

export def reviews [session, timeout, item] {
    if 'question_items' in $item { return (answered $item $item) }
    if $item.kind? in [homework activity] or 'work_id' in $item {
        return (review-one $session $timeout $item)
    }
    let key = course-key $item
    pages homework --all --quick --session $session --timeout $timeout
    | where {|w| $w.course_id? != null and $w.class_id? != null and (course-key $w) == $key }
    | each --flatten {|w| review-one $session $timeout $w }
}
