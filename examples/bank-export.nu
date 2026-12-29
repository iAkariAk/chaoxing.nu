use cx

def render [] {
    where answer_source == platform
    | select question answer
    | upsert question { select text options type }
    | each { |{$question, $answer}| $question | merge { answer: $answer} }
    | each { |item|
        let type = match $item.type {
            true_false       => "判断题"
            multiple_choice  => "多选题"
            single_choice    => "单选题"
        }
        let header = {
            h2: $"[($type)] ($item.text)"
        }

        let options = {|| $item.options | each { |{$key, $text}| $"($key). ($text)" } | str join "\n>"}

        match $item.type {
            true_false       => [
                $header
                $"答案: ($item.answer | first)"
                ""
            ]
            multiple_choice | single_choice  => [
                $header
                {blockquote: $"选项:\n>(do $options)"}
                ""
                $"正确答案: ($item.answer | str join ', ')"
                ""
            ]
        }
    } | flatten | to md --per-element --pretty --list none
}

def export-cached [bank_file: path] {
    let bank              = if ($bank_file | path exists) {
        print "题库已存在, 本次跳过再次爬取, 将直接导出"
        open --raw $bank_file | lines | each {from json}
    } else {
        print $"题库尚未存在, 将爬取到 `($bank_file)`, 请耐心等待"
        $in | cx study export --output $bank_file
    }
}

def export-courses [] {
    let course    = cx courses | input list -d name '选择要到导出题库的课程'
    let name      = $course.name
    let bank_file = $"($name).jsonl"
    let bank      = $course | export-cached $bank_file
    $bank | render | save --raw -f $"($name).md"
    print "Done"
}

def export-homeworks [] {
    let total_homeworks   = cx homework --all --collect | group-by course_name --to-table
    let course_homeworks  = $total_homeworks | input list -d course_name '选择要到导出题库的作业课程'
    let name              = $course_homeworks.course_name
    let bank_file         = $"作业_($name).jsonl"
    let bank              = $course_homeworks.items | export-cached $bank_file
    $bank | render | save --raw -f $"作业_($name).md"
    print "Done"
}

const CHOICES = [作业 课程]

let mode = $CHOICES | input list "从何处导出题库?"

match $mode {
    作业 => export-homeworks
    课程 => export-courses
}
