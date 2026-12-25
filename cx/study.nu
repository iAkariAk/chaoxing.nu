use internal/net.nu
use internal/privacy.nu
use internal/errors.nu
use internal/workers.nu
use internal/portal.nu
use internal/study.nu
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
@example '查看首门课程的章节测验' 'cx courses | first | cx course chapters --quick | cx chapter quizzes'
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
@example '查看讨论的回复列表' 'cx courses | first | cx discussions | first | cx discussion replies'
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
@example '查看首门课程的签到记录' 'cx courses | first | cx attendance'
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
@example '按课程汇总签到统计' 'cx courses | first | cx attendance summary'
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
@example '查看首门课程的成绩构成' 'cx courses | first | cx course assessment'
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
@example '统计当前未读消息汇总' 'cx messages unread'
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
