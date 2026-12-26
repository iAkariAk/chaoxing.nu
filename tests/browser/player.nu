# 仅在 tests/player.nu 注入合成页面的临时副本中运行。
use cx/internal/study_browser.nu
use cx/internal/study_bank.nu
let s = {cookie: "_uid=__ACCOUNT__"}
for kind in [audio video document reading] {
    let t = {job_id: demo kind: $kind entry_url: "https://mooc1.chaoxing.com/mock"}
    let bank = "bank.jsonl" | path expand
    let solve = study_bank wrap {|item ctx|
        if ($ctx == $item.ctx and $ctx.index == 2 and $ctx.popup_index == 0
            and ($ctx.questions | length) == 3 and ($ctx.popup_questions | length) == 1
            and $ctx.questions.0.material == "共用段落" and $ctx.questions.0.options.0.text == "参考选项"
            and $ctx.questions.1.text == "前一道题" and $ctx.questions.2 == $item.question
            and ($ctx.full_text | str contains "材料") and ($ctx.full_text | str contains "选择")) {
            if $item.question.type == "multiple_choice" { [A B] } else { "A" }
        }
    } $bank
    let result = study_browser execute $s ($t | merge {course_id: 1 class_id: 2}) false $solve
    if $kind == "video" {
        print $result
        let rows = open -r $bank | lines | each { from json }
        if ($rows | length) != 2 or $rows.0.correct_answer? != [A B] or $rows.1.correct_answer? != [B] or $rows.1.answer != [A] or $rows.1.is_correct != false or $rows.0.is_correct != true or $rows.1.analysis != "示例" or $rows.1.ctx.questions.0.material != "共用段落" { exit 1 }
    }
    print [$kind $result]
    let expected = if $kind in [audio video] { "ended" } else { "interaction" }
    if $result != $expected { exit 1 }
}
