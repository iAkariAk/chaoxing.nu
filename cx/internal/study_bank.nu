use errors.nu
use net.nu
use ../pages.nu
use ../courseware.nu
use quiz_review.nu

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
    let choices = if $q.option_items?.0?.key? != null { $q.option_items } else { $q.options? | default [] }
    let options = $choices | enumerate | each {|o|
        if ($o.item | describe) =~ '^record' { return ($o.item | select -o key text images | compact --empty) }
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
                if $source in [homework quiz] { 'platform' } else { 'callback' }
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
            entry ($work.review_source? | default 'homework') ($questions | get $pair.index) ($ctx | insert index $pair.index) ($q | upsert status $status)
        }
    }
}

# 各入口只选择答卷。读取详情、脱敏和写文件统一由上层处理。
export def "reviews homework" [s, t, item] {
    if 'question_items' in $item { return [$item] }
    if $item.kind? == 'homework' and $item.submitted? == true and ($item.answer_id? | is-not-empty) and ($item.url? | is-not-empty) {
        [($item | reject -o quiz_args review_source)]
    } else { [] }
}

def matching [s, t, item, ids] {
    let key = course-key $item
    pages homework --all --quick --session $s --timeout $t
    | where {|w| ($w.course_id? | is-not-empty) and ($w.class_id? | is-not-empty) and (course-key $w) == $key }
    | where {|w| $ids == null or (net id-key $w.work_id?) in $ids }
    | each --flatten {|w| reviews homework $s $t $w }
    | each {|w| if $ids == null { $w } else { $w | insert review_source quiz } }
}

export def "reviews course" [s, t, item] {
    [listed independent] | each --flatten {|source|
        if $source == 'listed' { matching $s $t $item null } else {
            quiz_review candidates $s $t ($item | select -o course_id class_id cpi)
        }
    }
}

def chapter-works [s, t, item, job] {
    if $item.locked? == true or (net id-key $item.chapter_id?) in [null '' '0'] { return [] }
    # 仅收集当前章节的测验标识，避免每个测验都扫描一次作业列表。
    # 统计记录给出任务点和附件的关联，复用卡片解析器核对 aid 或 _jobid。
    let chapter = if $job != null and $item.is_job? == true and $item.source? != 'chapter' {
        $item | upsert jobs [$item]
    } else { $item }
    let ids = $chapter | courseware chapter attachments --session $s --timeout $t
        | where {|a| $a.kind == 'quiz' and ($job == null or $a.job_id? == $job) }
        | each {|a| net id-key $a.work_id? } | where {|id| $id not-in ['' '0'] } | uniq
    if ($ids | is-empty) or ($job != null and ($ids | length) != 1) { return [] }
    matching $s $t $item $ids
}

export def "reviews chapter" [s, t, item] {
    if $item.locked? == true or (net id-key $item.chapter_id?) in [null '' '0'] { return [] }
    [listed independent] | each --flatten {|source|
        if $source == 'listed' { chapter-works $s $t $item null } else { quiz_review candidates $s $t $item }
    }
}

export def "reviews quiz" [s, t, item] {
    if $item.kind? != 'quiz' { return [] }
    let id = net id-key $item.work_id?
    if ($item.job_id? | is-not-empty) and (net id-key $item.chapter_id?) not-in [null '' '0'] and 'attachments' not-in $item {
        let standalone = quiz_review candidates $s $t $item | collect
        if ($standalone | is-not-empty) { return $standalone }
    }
    if $id not-in [null '' '0'] { return (matching $s $t $item [$id]) }
    if ($item.job_id? | is-empty) { return [] }
    chapter-works $s $t $item $item.job_id
}

export def "reviews task" [s, t, item] {
    if $item.is_job? == false { return [] }
    reviews quiz $s $t $item
}

export def dispatch [s, t, item] {
    if 'question_items' in $item or $item.kind? in [homework activity] {
        reviews homework $s $t $item
    } else if $item.is_job? == true {
        reviews task $s $t $item
    } else if $item.kind? == 'quiz' {
        reviews quiz $s $t $item
    } else if $item.kind? not-in [null course chapter] or 'work_id' in $item or 'exam_id' in $item or 'job_id' in $item or 'is_job' in $item {
        []
    } else if ($item.chapter_id? | is-not-empty) or 'locked' in $item or $item.kind? == 'chapter' {
        reviews chapter $s $t $item
    } else {
        reviews course $s $t $item
    }
}

export def review [session, timeout, work] {
    if 'question_items' in $work { return (answered $work $work) }
    if 'quiz_args' in $work {
        let detail = quiz_review detail $session $timeout $work
        return (answered $detail ($work | upsert status 已批阅))
    }
    let detail = $work | pages homework detail --session $session --timeout $timeout
    answered $detail $work
}

export def unique-reviews [] {
    $in | generate {|work seen|
        # 多个入口可能指向同一答卷。离线详情按输入逐份保留。
        if 'question_items' in $work { return {out: $work next: $seen} }
        let id = [$work.course_id? $work.class_id? $work.work_id?] | each --keep-empty {|v| net id-key $v } | to json -r
        # 相同 work_id 和 job_id 可能在不同章节对应不同的已批阅答卷。
        let standalone = 'quiz_args' in $work
        let key = if $standalone {
            [$id quiz (net id-key $work.chapter_id) $work.job_id] | to json -r
        } else {
            [$id homework (net id-key $work.answer_id?)] | to json -r
        }
        let previous = $seen | get -o $id
        if $key in $seen or ($previous != null and $previous != $standalone) { return {next: $seen} }
        {out: $work next: ($seen | insert $key true | upsert $id $standalone)}
    } {}
}
