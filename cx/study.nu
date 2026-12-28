use internal/net.nu
use internal/privacy.nu
use internal/errors.nu
use internal/workers.nu
use internal/portal.nu
use internal/study.nu
use internal/study_plan.nu
use internal/temporal.nu
use course_catalog.nu
use courseware.nu
use pages.nu

def as-list [value] {
    if $value == null { [] } else if ($value | describe) =~ '^(list|table)' { $value } else { [$value] }
}

def flatten-replies [items, ctx, parent_id, depth] {
    as-list $items | each --flatten {|r|
        if ($r | describe) !~ '^record' { return [] }
        let rid = try { ($r.id? | default $r.replyId? | default $r.reply_id?) | if $in != null { $in | into string } }
        let row = {
            reply_id: $rid
            parent_reply_id: ($parent_id | default (try { $r.parentId? | default $r.parent_reply_id? | if $in != null { $in | into string } }))
            depth: $depth
            topic_id: $ctx.topic_id?
            course_id: $ctx.course_id?
            class_id: $ctx.class_id?
            author: ($r.author? | default $r.createrName? | default $r.creatorName? | default $r.userName? | default $r.name?)
            text: ($r.text? | default $r.content? | default $r.replyContent?)
            published: (temporal instant ($r.published? | default $r.createTime? | default $r.create_time? | default $r.sendTime? | default $r.insertTime?))
            attachments: (as-list ($r.attachments? | default $r.attachmentList?))
            raw: $r
        } | compact
        let nested = as-list ($r.replies? | default $r.replyList? | default $r.children? | default $r.subReplies? | default $r.childReplies?)
        [$row] | append (flatten-replies $nested $ctx ($rid | default $parent_id) ($depth + 1))
    }
}

def attendance-label [user_status] {
    if $user_status == null { return 'unknown' }
    let s = $user_status | into string | str trim
    match $s {
        '1' | '已签' | '已签到' | '正常' | 'signed' => 'signed'
        '2' | '迟到' | 'late' => 'late'
        '3' | '请假' | '事假' | '病假' | 'leave' => 'leave'
        '4' | '缺勤' | '旷课' | 'absent' => 'absent'
        '0' | '未签' | '未签到' | '未参与' | 'unsigned' => 'unsigned'
        _ => 'unknown'
    }
}

def attendance-rows [rows, course] {
    as-list $rows | where {|r| ($r.type? | default '' | into string) == '2' } | each {|r|
        {
            id: $r.id?
            course_id: ($r.course_id? | default $course.course_id?)
            class_id: ($r.class_id? | default $course.class_id?)
            course_name: ($r.course_name? | default $course.name?)
            name: $r.name?
            type: $r.type?
            activity_status: $r.status?
            user_status: $r.user_status?
            attendance_status: (attendance-label $r.user_status?)
            start_time: $r.start_time?
            deadline: $r.deadline?
            raw: ($r.raw? | default $r)
        }
    }
}

def dedupe-attendance [] {
    $in | generate {|row seen|
        let cid = net id-key ($row.course_id? | default '')
        let kid = net id-key ($row.class_id? | default '')
        let aid = net id-key ($row.id? | default '')
        let key = if ($aid | is-not-empty) { $"($cid):($kid):($aid)" } else { null }
        if $key != null and $key in $seen {
            {next: $seen}
        } else {
            {out: $row next: (if $key != null { $seen | append $key } else { $seen })}
        }
    } []
}

# 从章节卡片提取测验任务点，不打开答题页。
@example '查看首门课程的章节测验' { cx courses | first | cx course chapters --quick | cx chapter quizzes }
export def "chapter quizzes" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --index: int # 仅读取指定索引的卡片，从 0 开始
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> table
    table -> table
] {
    $in | privacy stream --collect=$collect $redact $session false true {
        let items = $in
        $items | workers map {
            let item = $in
            if ($item | describe) !~ '^record' { [] } else if ($item.kind? != null) {
                if $item.kind == 'quiz' { [$item] } else { [] }
            } else if ('attachments' in $item) {
                courseware extract $item | where kind == 'quiz'
            } else {
                $item | courseware chapter cards --session $session --index $index --debug=$debug --timeout $timeout | each --flatten {|card|
                    courseware extract $card | where kind == 'quiz'
                }
            }
        } | each --flatten { $in }
    }
}

# 读取讨论详情中的回复及嵌套子回复。
@example '查看讨论的回复列表' { cx courses | first | cx discussions | first | cx discussion replies }
export def "discussion replies" [
    --url: string # 讨论详情地址
    --session: record # 本次使用的会话，默认使用已加载的会话
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> table
    record -> table
    table -> table
] {
    let source = if $url != null {
        [
            {url: $url}
        ]
    } else {
        $in
    }
    $source | privacy stream --collect=$collect $redact $session false true {
        let items = if ($in | describe) =~ '^record' { [$in] } else { $in | default [] }
        $items | each --flatten {|item|
            if ($item | describe) !~ '^record' {
                errors raise 'CX_UNSUPPORTED 讨论回复需要讨论记录或 --url' --hint '请从管道传入讨论记录，或使用 --url 指定讨论详情地址'
            }
            let detail_row = if ('replies' in $item) or ('replyList' in $item) {
                $item
            } else if ($item.url? | is-not-empty) {
                $item | pages discussion detail --session $session --debug=$debug --timeout $timeout
            } else {
                errors raise 'CX_UNSUPPORTED 讨论记录缺少 replies 或 url' --hint '请传入含 replies 或 url 的讨论记录，或使用 --url 指定地址'
            }
            let rows = if ($detail_row | describe) =~ '^(list|table)' { $detail_row } else { [$detail_row] }
            $rows | each --flatten {|d|
                let ctx = {
                    topic_id: ($d.id? | default $d.topic_id? | default $item.id? | default $item.topic_id?)
                    course_id: ($d.course_id? | default $item.course_id?)
                    class_id: ($d.class_id? | default $item.class_id?)
                }
                let raw_replies = $d.replies? | default $d.replyList? | default []
                flatten-replies $raw_replies $ctx null 0
            }
        }
    }
}

# 读取课程中的个人签到记录。
@example '查看首门课程的签到记录' { cx courses | first | cx attendance }
export def attendance [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> table
    record -> table
    table -> table
] {
    $in | privacy stream --collect=$collect $redact $session false true {
        let input = $in
        let s = net options $session $timeout $debug
        let items = if $input == null {
            course_catalog courses --session $s
        } else if ($input | describe) =~ '^record' {
            [$input]
        } else {
            $input
        }
        $items | workers map {
            let row = $in
            if ($row | describe) !~ '^record' {
                []
            } else if ('user_status' in $row) or ('type' in $row and 'course_id' in $row and 'url' not-in $row) {
                attendance-rows [$row] $row
            } else {
                let acts = portal activities $s $row {raw: false full: false}
                attendance-rows $acts $row
            }
        } | each --flatten { $in } | dedupe-attendance
    }
}

# 按课程汇总本人签到统计。
@example '按课程汇总签到统计' { cx courses | first | cx attendance summary }
export def "attendance summary" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> table
    record -> table
    table -> table
] {
    $in | privacy output $redact $session false true {
        let input = $in
        let rows = if ($input | describe) =~ '^(list|table)' and ($input | is-not-empty) and ('attendance_status' in ($input | first)) {
            $input | dedupe-attendance
        } else if ($input | describe) =~ '^record' and ('attendance_status' in $input) {
            [$input]
        } else {
            $input | attendance --session $session --debug=$debug --timeout $timeout | collect
        }
        if ($rows | is-empty) { return [] }
        $rows | group-by {|r| $"($r.course_id? | default ''):($r.class_id? | default '')" } | values | each {|grp|
            let first_row = $grp | first
            {
                course_id: $first_row.course_id?
                class_id: $first_row.class_id?
                course_name: $first_row.course_name?
                total: ($grp | length)
                signed: ($grp | where attendance_status == 'signed' | length)
                late: ($grp | where attendance_status == 'late' | length)
                leave: ($grp | where attendance_status == 'leave' | length)
                absent: ($grp | where attendance_status == 'absent' | length)
                unsigned: ($grp | where attendance_status == 'unsigned' | length)
                unknown: ($grp | where attendance_status == 'unknown' | length)
            }
        }
    }
}

# 读取课程成绩构成与公开权重。单门课程直接返回记录（--raw/--full 返回两份原始响应序列）；多门课程时，未提供成绩入口等单门失败以带 error 字段的记录返回。
@example '查看首门课程的成绩构成' { cx courses | first | cx course assessment }
export def "course assessment" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, list<any>>
    record -> oneof<record, table, list<string>>
    table -> oneof<table, list<any>>
] {
    let input = $in
    if $input != null and ($input | describe) =~ '^record' {
        return ($input | privacy output --preserve=($raw or $full) $redact $session false true {
            let c = $in
            let s = net options $session $timeout $debug
            let res = study grades $s $c {summary: true page: 1 all: false raw: $raw full: $full}
            if $raw or $full { $res } else { $res | upsert course_name $c.name? }
        })
    }
    $input | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let items = $in
        let s = net options $session $timeout $debug
        let list = if $items == null {
            course_catalog courses --session $s
        } else {
            $items
        }
        $list | workers map {
            let c = $in
            # 多门课程时单门失败不中断整条流，仅保留预定义错误类别。
            try {
                let res = study grades $s $c {summary: true page: 1 all: false raw: $raw full: $full}
                if $raw or $full { $res } else { $res | upsert course_name $c.name? }
            } catch {|e|
                net check-fatal $e.msg
                let kind = $e.msg | parse -r '^(CX_[A-Z_]+)' | get -o 0.capture0 | default 'CX_UNAVAILABLE'
                {course_id: $c.course_id? class_id: $c.class_id? course_name: $c.name? error: $kind}
            }
        }
    }
}

def unread-count [v] {
    if $v == null {
        0
    } else if ($v | describe) == 'bool' {
        if $v { 1 } else { 0 }
    } else {
        let n = try {
            $v | into int
        } catch {
            0
        }
        if $n > 0 { $n } else { 0 }
    }
}

# 汇总全部公开会话列表中的未读消息数，不打开会话详情。
@example '统计当前未读消息汇总' { cx messages unread }
export def "messages unread" [
    --url: string # 自定义消息列表地址
    --session: record # 本次使用的会话，默认使用已加载的会话
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> record<conversations: int, unread_conversations: int, unread_total: int, by_type: table>
    record -> record<conversations: int, unread_conversations: int, unread_total: int, by_type: table>
    table -> record<conversations: int, unread_conversations: int, unread_total: int, by_type: table>
] {
    $in | privacy output --preserve $redact $session false true {
        let input = $in
        let rows = if $input != null {
            if ($input | describe) =~ '^record' { [$input] } else { $input }
        } else {
            pages messages --url $url --all --session $session --debug=$debug --timeout $timeout | collect
        }
        let normalized = $rows | each {|r|
            {
                type: ($r.type? | default 'unknown' | into string)
                unread: (unread-count $r.unread?)
            }
        }
        let by_type = if ($normalized | is-empty) {
            []
        } else {
            $normalized | group-by type | items {|kind grp|
                {
                    type: $kind
                    conversations: ($grp | length)
                    unread_conversations: ($grp | where unread > 0 | length)
                    unread_total: ($grp | get unread | math sum)
                }
            } | sort-by type
        }
        let total = if ($normalized | is-empty) { 0 } else { $normalized | get unread | math sum }
        {
            conversations: ($normalized | length)
            unread_conversations: ($normalized | where unread > 0 | length)
            unread_total: $total
            by_type: $by_type
        }
    }
}

# 只读生成课程的自动学习任务计划，列出各任务的处理方式与跳过原因。
#
# 仅读取课程目录、任务统计与章节卡片，不启动浏览器，不打开可能触发学习进度的页面。
# 跳过已完成任务点与全部章节测验；统计冲突、状态缺失、重复关联与统计独有项标为 review 交由用户复查。
# 逐章收集本章卡片以检查重复任务，默认流式输出，支持下游 first/take 提前停止；加 --collect 会等待全部章节扫描完成后返回完整表。
@example '只读预览首门课程的学习任务计划' { cx courses | first | cx study plan --collect }
export def "study plan" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集全部章节的任务计划为完整表（会延迟显示直到扫描完成）
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: record -> table<task_key: string, kind: string, is_job: bool, action: string, reason: string> {
    $in | privacy stream --collect=$collect $redact $session false true {
        let course = $in
        let s = net options $session $timeout $debug
        study_plan build $s $course | each { reject entry_url }
    }
}
use internal/study_runner.nu
use internal/study_bank.nu

# 使用 playwright-cli 顺序学习，默认无头。会产生学习记录，--collect 会延迟显示。
#
# 跳过独立章节测验。播放器弹题未传闭包时，无头模式暂停，有头模式等待手动作答。
# 闭包接收 {question, ctx}，第二个参数可直接接收 ctx。question.options 的每项含 key 和 text。
# ctx.questions 和 ctx.index 对应整页可见题目，ctx.popup_questions 和 ctx.popup_index 对应弹窗，索引从 0 开始。
# ctx.page 是播放器文本，ctx.pages 按框架列出可见文本，ctx.full_text 为合并全文，可能含个人信息。
# 仅当弹窗内各题答案均有效且题面未变时才点击提交。空值、重复选项、越界或单选多答会暂停。
# 浏览器通过临时文件导入会话，强制终止可能留下文件。请勿同时运行同一课程。
@example '显示浏览器并逐条打印进度' { with-env {CX_HEADED: true} { cx courses | first | cx study run | each { print $in } } }
export def "study run" [
    solve?: closure # {|item ctx| ... }，ctx.questions 为整页可见题目，返回大写选项字母或字母列表即授权提交，null 暂停
    --session: record # 本次使用的会话
    --timeout: duration # 接口请求超时
    --collect # 收集全部事件
]: record -> table<index: int, kind: string, state: string, reason: string> {
    let c = $in
    let s = net options $session $timeout false
    if $collect {
        study_runner execute $s $c false $solve | collect
    } else {
        study_runner execute $s $c false $solve
    }
}

# 重新核对课程并续跑，使用 playwright-cli，会产生学习记录。默认无头。
# 重新传入所需闭包，参数约定见 help cx study run。待确认项只复查，媒体续播位置取决于平台。
@example '继续上次学习' { cx courses | first | cx study resume }
export def "study resume" [
    solve?: closure # {|item ctx| ... }，ctx.questions 为整页可见题目，返回大写选项字母或字母列表即授权提交，null 暂停
    --session: record # 本次使用的会话
    --timeout: duration # 接口请求超时
    --collect # 收集全部事件，会延迟显示
]: record -> table<index: int, kind: string, state: string, reason: string> {
    let c = $in
    let s = net options $session $timeout false
    if $collect {
        study_runner execute $s $c true $solve | collect
    } else {
        study_runner execute $s $c true $solve
    }
}

# 按当前账号、课程和班级读取本地学习进度，不请求网络。
# finished 只表示扫描结束。confirmed 表示本次平台确认完成，pending 表示仍待确认。
@example '查看学习摘要' { cx courses | first | cx study status }
export def "study status" [
    --session: record # 用于区分账号的会话
]: record -> record {
    study_runner status (net auth $session) $in
}

# 包装弹题闭包，每次作答合并提交反馈后写一条记录。仅支持 JSONL 逐行追加。
# 将返回的闭包传给 cx study run 或 resume。题面和页面上下文可能含个人信息，请勿并发写入同一文件。
# 未确认点击时用 proposed_answer 保留候选。not_submitted 表示未提交，unconfirmed 表示未确认。
# 等待反馈后才写入，强制终止可能丢失当前记录。共用字段见 help cx study export。
@example '包装闭包并保存过程题库' { cx study stream-export {|item| null } --output 过程题库.jsonl }
export def "study stream-export" [
    solve?: closure # 接收 {question, ctx}，可选第二个参数为同一 ctx；闭包也可从管道传入
    --output: path # 过程题库文件，仅支持 .jsonl
]: [nothing -> closure, closure -> closure] {
    let source = $in
    let handler = if $solve == null { $source } else { $solve }
    if $handler == null or $output == null { errors raise '请提供答题闭包和 --output 过程题库路径' }
    study_bank wrap $handler $output
}

def export-rows [select_rows: closure, session, timeout, output, collect, redact] {
    if $output != null {
        study_bank check-path $output
        if ($output | path exists) { errors raise '导出目标已存在，请更换路径' }
        mkdir ($output | path dirname)
        '' | save $output
    }
    $in | each --flatten {|item|
        $item | privacy stream --preserve false $session false false {
            do $select_rows $session $timeout $item
        }
    } | study_bank unique-reviews | each --flatten {|work|
        $work | privacy stream $redact $session false ('question_items' not-in $work) {
            study_bank review $session $timeout $work
        }
    } | each {|row|
        if $output != null { study_bank write $output $row }
        $row
    } | if $collect { $in | collect } else { $in }
}

# 按输入逐题导出已交作业或章节测验答卷，按课程、章节、任务点、测验或作业自动分发。
# 课程先导出作业，再按学习记录查找独立测验。章节按本章卡片关联，任务点仅支持测验。
# 独立测验按课程和班级重新核对任务记录，只查看已完成且卡片无冲突的已批阅答卷。
# 每次只收集当前章节的测验卡片。缺少可靠关联时跳过，权限和非批阅跳转报错，在线答卷按首次出现去重。
# 作业详情直接离线处理。每行含 source（homework 或 quiz）、question、ctx 和 status。
# answer 和 correct_answer 分别为实际作答和平台公布的答案列表，至少存在其中一项。整页题目保留在 ctx.questions。
# 只有明确反馈时才记录 is_correct 或 analysis。status 为 submitted、pending_review、graded 或 unknown。
# --output 需要新文件路径，下游提前停止时只写出已经消费的题目。
@example '预览首门课程的前五道题' { cx courses | first | cx study export --redact | take 5 }
@example '按章节导出首门课程的测验答卷' { cx courses | first | cx course chapters --quick | cx study export --output 章节题库.jsonl | length }
@example '导出已完成的测验任务点' { cx courses | first | cx course tasks | where kind == quiz and completed? == true | cx study export }
@example '导出首个章节测验的答卷' { cx courses | first | cx course chapters --quick | cx chapter quizzes | first | cx study export }
@example '仅保留平台已公布正确答案的题目' { cx homework --all | cx study export | where { ($in.correct_answer? | is-not-empty) } }
@example '导出已交作业' { cx homework --all | cx study export --output 已答作业.jsonl | length }
@example '从作业详情离线导出' { open --raw review.html | cx parse homework detail | cx study export --collect }
export def "study export" [
    --output: path # 同时写入 JSONL 文件
    --session: record # 本次使用的会话
    --timeout: duration # 接口请求超时
    --collect # 收集全部题目
    --redact # 对导出内容进行脱敏
]: [record -> table, table -> table] {
    $in | export-rows {|s t item| study_bank dispatch $s $t $item } $session $timeout $output $collect $redact
}

# 导出已交作业，或离线提取作业详情中的题目。
# 输出字段和文件规则见 help cx study export。
@example '导出已交作业，或离线提取作业详情中的题目' { cx homework --all | cx study export homework --collect }
export def "study export homework" [
    --output: path # 同时写入 JSONL 文件
    --session: record # 本次使用的会话
    --timeout: duration # 接口请求超时
    --collect # 收集全部题目
    --redact # 对导出内容进行脱敏
]: [record -> table, table -> table] {
    $in | export-rows {|s t item| study_bank reviews homework $s $t $item } $session $timeout $output $collect $redact
}

# 按课程和班级导出已交作业和已完成的独立章节测验。
# 输出字段和文件规则见 help cx study export。
@example '按课程和班级导出已交作业和已完成的独立章节测验' { cx courses | first | cx study export course --collect }
export def "study export course" [
    --output: path # 同时写入 JSONL 文件
    --session: record # 本次使用的会话
    --timeout: duration # 接口请求超时
    --collect # 收集全部题目
    --redact # 对导出内容进行脱敏
]: [record -> table, table -> table] {
    $in | export-rows {|s t item| study_bank reviews course $s $t $item } $session $timeout $output $collect $redact
}

# 导出本章已交测验，包括未列入作业列表的已批阅测验。
# 输出字段和文件规则见 help cx study export。
@example '导出本章已交测验，包括未列入作业列表的已批阅测验' { cx courses | first | cx course chapters --quick | cx study export chapter --collect }
export def "study export chapter" [
    --output: path # 同时写入 JSONL 文件
    --session: record # 本次使用的会话
    --timeout: duration # 接口请求超时
    --collect # 收集全部题目
    --redact # 对导出内容进行脱敏
]: [record -> table, table -> table] {
    $in | export-rows {|s t item| study_bank reviews chapter $s $t $item } $session $timeout $output $collect $redact
}

# 按测验任务点导出已交答卷，跳过非测验任务。
# 输出字段和文件规则见 help cx study export。
@example '按测验任务点导出已交答卷，跳过非测验任务' { cx courses | first | cx course tasks | cx study export task --collect }
export def "study export task" [
    --output: path # 同时写入 JSONL 文件
    --session: record # 本次使用的会话
    --timeout: duration # 接口请求超时
    --collect # 收集全部题目
    --redact # 对导出内容进行脱敏
]: [record -> table, table -> table] {
    $in | export-rows {|s t item| study_bank reviews task $s $t $item } $session $timeout $output $collect $redact
}

# 按章节测验查找已批阅答卷或关联已交作业。
# 输出字段和文件规则见 help cx study export。
@example '按章节测验查找已批阅答卷或关联已交作业' { cx courses | first | cx course chapters --quick | cx chapter quizzes | cx study export quiz --collect }
export def "study export quiz" [
    --output: path # 同时写入 JSONL 文件
    --session: record # 本次使用的会话
    --timeout: duration # 接口请求超时
    --collect # 收集全部题目
    --redact # 对导出内容进行脱敏
]: [record -> table, table -> table] {
    $in | export-rows {|s t item| study_bank reviews quiz $s $t $item } $session $timeout $output $collect $redact
}
