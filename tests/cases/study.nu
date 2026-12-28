let study_checks = {
    'study popup validation': {||
        let q = {
            type: single_choice
            text: One
            options: [
                {key: A}
                {key: B}
            ]
        }
        let state = {
            page: shared
            pages: [shared]
            questions: [
                $q
                ($q | update type multiple_choice)
            ]
        }
        let valid = study_browser solve-popup $state $c {|x|
            if $x.ctx.index == 0 and $x.ctx.questions.1.text == 'One' { 'A' } else { [A B] }
        }
        let invalid = study_browser solve-popup $state $c {|x| if $x.ctx.index == 0 { null } else { [C C] } }
        (($valid | all {|r| $r.valid }) and ($invalid | all {|r| not $r.valid }))
    }
    'study review evidence': {||
        let html = '<div class="questionLi"><div class="mark_name">题目</div><dl class="mark_fill"><dt>我的答案：</dt><dd>甲</dd></dl><span class="mark_result">回答错误</span></div>'
        let row = $html | cx parse homework detail | cx study export | first
        let q = {
            text: Q
            type: 多选题
            answer: 'A,C'
            correct_answer: 'AC'
        }
        let waiting = {
            question_items: [$q]
            status: 待批阅
        } | cx study export | first
        ($row.is_correct == false and $row.correct_answer? == null and $row.answer == [甲]
            and $waiting.status == 'pending_review' and $waiting.answer == [A C] and $waiting.is_correct? == null)
    }
    'study homework pipeline': {||
        $env.CX_FIXTURE_HOMEWORK = 'bank'
        let w = cx homework --quick | first
        let single = $w | cx study export --collect
        let stream = cx homework --quick | cx study export | describe --no-collect
        let rows = cx homework --quick | cx study export --collect
        let detail = $w | cx homework detail
        $env.CX_FIXTURE_NO_REQUESTS = true
        let offline = [$detail $detail] | cx study export --collect
        let empty = [
            ($w | update submitted false)
            ($w | update answer_id null)
            ($w | update kind activity)
        ] | cx study export --collect
        let out = $dir | path join partial-homework.jsonl
        let one = [$detail $w] | cx study export --output $out | first
        ($stream == 'stream' and $single == $rows and ($rows | length) == 2 and ($offline | length) == 4
            and $offline.1.ctx.index == 1 and $offline.1.ctx.questions.0.text == $one.question.text
            and ($empty | is-empty) and (open -r $out | lines | length) == 1)
    }
    'study export independent review': {||
        $env.CX_FIXTURE_QUIZ = true
        let task = $c | cx course tasks | where kind == quiz | first
        let q = $ch | cx chapter quizzes | first
        let rows = $task | cx study export --collect
        let one = $rows.0
        let all = [$q $task $ch $c] | cx study export --collect
        ($task.type == '章节测验' and $task.kind == 'quiz' and ($rows | length) == 1
            and $rows == $all and $rows == ($ch | cx study export chapter --collect)
            and $rows == ($c | cx study export course --collect) and $rows == ($q | cx study export quiz --collect)
            and $one.source == 'quiz' and $one.question.text == '合成题干' and $one.question.options.1.key == 'B'
            and $one.status == 'graded' and $one.answer == [B] and $one.correct_answer == [A]
            and $one.analysis == '示例解析' and $one.is_correct? == null and $one.answer_source == 'platform'
            and ($rows | to json -r) !~ 'quiz_args|ktoken|originJobId|sample')
    }
    'study export multi blank review': {||
        let html = '<div class="TiMu"><div class="Zy_TItle"><div class="clearfix">【填空题】合成题干</div></div>
            <span>我的答案：</span><p></p>第一空：&nbsp;<p>甲</p>第二空：&nbsp;<p>乙</p>
            <span>正确答案：</span>第一空：&nbsp;<p>丙</p><span>答案解析：</span><div>解析</div></div>'
        let row = $html | cx parse homework detail | cx study export | first
        ($row.source == 'quiz' and $row.answer == [("第一空：甲" + (char nl) + "第二空：乙")]
            and $row.correct_answer == ['第一空：丙'] and $row.analysis == '解析')
    }
    'study export reused quiz in two chapters': {||
        let first = $ch | merge {work_id: shared job_id: same quiz_args: {}}
        let second = $first | update chapter_id '13'
        let kept = [$first $second $first] | study_bank unique-reviews | get chapter_id
        ($kept == ['12' '13'])
    }
    'study export independent guards': {||
        $env.CX_FIXTURE_QUIZ = true
        let task = $c | cx course tasks | where kind == quiz | first
        let checks = [attempt other-class denied] | each {|mode|
            $env.CX_FIXTURE_QUIZ_REDIRECT = $mode
            try {
                $task | cx study export task --collect | ignore
                false
            } catch {|e|
                if $mode == 'denied' { $e.msg =~ 'CX_PERMISSION_DENIED' } else { $e.msg =~ 'CX_UNSUPPORTED' }
            }
        }
        $env.CX_FIXTURE_QUIZ = false
        (($checks | all {|v| $v }) and ($task | cx study export | is-empty))
    }
    'study export scope guards': {||
        let quiz = $ch | merge {kind: quiz is_job: true job_id: B}
        let ambiguous = $quiz | insert attachments [
            {type: work jobid: B property: {workid: '40'}}
            {type: work jobid: B property: {workid: '41'}}
        ]
        $env.CX_FIXTURE_NO_REQUESTS = true
        let rows = [
            $ambiguous
            ($quiz | reject job_id)
            ($quiz | update kind video)
            ($quiz | update job_id Z | insert attachments [])
            ($ch | insert locked true)
            ($ch | update chapter_id null | insert locked true)
            ($c | insert exam_id E)
        ] | cx study export --collect
        (($rows | is-empty) and ($rows | describe) =~ '^(list|table)')
    }
    'study export lazy pagination': {||
        $env.CX_FIXTURE_HOMEWORK = 'paged-bank'
        $env.CX_FIXTURE_FIRST_ONLY = true
        let quiz = $ch | merge {kind: quiz work_id: '40'}
        let first = $quiz | cx study export quiz | take 1 | collect
        let failed = try {
            $quiz | cx study export --collect | ignore
            false
        } catch { true }
        (($first | length) == 1 and $failed)
    }
    'study export offline redaction': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let out = $dir | path join masked-bank.jsonl
        let detail = {question_items: [{text: '__ACCOUNT__' answer: A}]}
        let rows = $detail | cx study export homework --redact --output $out --collect
        (($rows | length) == 1 and $rows.0.question.text != '__ACCOUNT__'
            and (open -r $out | from json) == $rows.0)
    }
    'study JSONL paths': {||
        let invalid = $dir | path join other.txt
        let a = try {
            cx study stream-export {|item| null} --output $invalid | ignore
            false
        } catch {
            true
        }
        let b = try {
            $c | cx study export --output $invalid --collect | ignore
            false
        } catch {
            true
        }
        $a and $b and not ($invalid | path exists)
    }
    'study headed': {||
        let yes = with-env {CX_HEADED: '1'} { cx config | get headed }
        let no = with-env {CX_HEADED: false} { cx config | get headed }
        let bad = try {
            with-env {CX_HEADED: 'invalid'} { cx config | ignore }
            false
        } catch {
            true
        }
        $yes and not $no and $bad
    }
    'study confirmation': {||
        $env.CX_FIXTURE_STUDY = 'rich'
        $env.CX_FIXTURE_STUDY_DONE_FILE = ($dir | path join done.txt)
        let events = $c | cx study run --collect
        let replay = $c | cx study resume --collect
        ($events | where state == confirmed | length) == 1 and ($replay | where state == existing | length) == 2
    }
    'study damaged checkpoint': {||
        $c | cx study run --collect | ignore
        let file = $dir | path join cx study ((['__ACCOUNT__' '1' '2'] | to json -r | hash sha256) + '.json')
        'invalid' | save -f $file
        let failed = try {
            $c | cx study resume --collect | ignore
            false
        } catch {|e|
            $e.msg =~ '损坏'
        }
        $failed and (open -r $file) == 'invalid'
    }
    'study queue': {||
        $env.CX_FIXTURE_STUDY = 'empty'
        let empty = $c | cx study run --collect
        let summary = $c | cx study status
        $env.CX_FIXTURE_STUDY = 'rich'
        let one = $c | cx study run | first
        let partial = $c | cx study status
        $env.CX_FIXTURE_PAUSE = true
        let pause = $c | cx study resume --collect
        $env.CX_FIXTURE_PAUSE = false
        let all = $c | cx study resume --collect
        let final = $c | cx study status
        $c | cx study resume | first | ignore
        let again = $c | cx study resume --collect
        let isolated = try {
            $c | cx study status --session {cookie: '_uid=__SECOND__'} | ignore
            false
        } catch {
            true
        }
        $env.CX_FIXTURE_STUDY = null
        ($summary.discovered == 0 and $empty.0.state == 'finished' and $partial.discovered == 1
            and ($pause | last).state == 'paused' and $final.finished and $final.discovered == 12 and $final.counts.pending == 3
            and $final.counts.failed == 1 and ($again | where state == running | length) == 1 and $isolated)
    }
}
