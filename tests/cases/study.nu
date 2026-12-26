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
