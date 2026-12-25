use internal/privacy.nu
use internal/temporal.nu
use pages.nu
use courseware.nu
use internal/net.nu
use internal/portal.nu
use internal/errors.nu

# 按来源列出作业、考试和课堂活动待办。
#
# 先作业，再考试，最后活动。保留完成状态不明的记录及课程查询错误。
# 不按标题去重，各来源可能重复列出同一活动。
@example '查看有截止时间的待办' 'cx todo | where deadline? != null | sort-by deadline'
export def todo [
    --only: string@[all homework exams activities] = 'all' # 限定来源
    --include-completed # 同时列出明确已提交或完成的项目
    --session: record # 默认使用已加载的会话
    --timeout: duration # 单次请求超时
    --collect # 返回完整表
    --redact # 等长遮盖个人信息
]: nothing -> table<kind: string, source: string> {
    let only_span = (metadata $only).span
    if $only not-in [all homework exams activities] {
        errors raise 'CX_UNSUPPORTED 未知待办来源' --unsafe=($session != null) --labels [
            (
                errors label '可选 all、homework、exams 或 activities' $only_span
            )
        ]
    }
    privacy stream --collect=$collect $redact $session false true {
        let sources = if $only == 'all' { [homework exams activities] } else { [$only] }
        $sources | each --flatten {|src|
            match $src {
                homework => { null | pages homework --session $session --timeout $timeout --all }
                exams => { null | pages exams --session $session --timeout $timeout --all }
                activities => { null | pages activities --session $session --timeout $timeout --all }
            } | each {|r|
                let kind = match $src { homework => ($r.kind? | default homework), exams => 'exam', _ => 'activity' }
                let done = if $src == 'activities' {
                    match $r.user_status? { '已完成' | '已提交' => true, '未完成' | '未提交' => false, _ => null }
                } else { $r.submitted? }
                if $include_completed or $done != true {
                    $r | merge {kind: $kind source: $src completed: $done}
                }
            }
        }
    }
}

# 列出学习记录中已完成的任务点。
#
# 按平台报告顺序返回，不推算观看时长或访问时间。
@example '读取一门课已完成的任务' 'cx courses | first | cx course history'
export def "course history" [
    --session: record # 默认使用已加载的会话
    --timeout: duration # 单次请求超时
    --collect # 返回完整表
    --redact # 等长遮盖个人信息
]: [
    record -> table<completed: bool>
    table -> table<completed: bool>
] {
    $in | privacy stream --per-row --collect=$collect $redact $session false true {
        $in | courseware course tasks --session $session --timeout $timeout
        | where completed? == true | each {|row|
            let stamp = temporal instant $row.completed_at?
            if $stamp == null { $row } else { $row | upsert completed_at $stamp }
        }
    }
}

def minutes [t] {
    let p = $t | default '' | parse -r '^(\d{1,2}):(\d{2})(?::\d{2})?$' | get -o 0
    if $p == null { return null }
    let h = $p.capture0 | into int
    let m = $p.capture1 | into int
    if $h < 24 and $m < 60 { $h * 60 + $m }
}

def select-lessons [rows, mode, now, shift] {
    let day = $now | format date '%u' | into int
    let clock = minutes ($now | format date '%H:%M')
    let target = if $mode == 'tomorrow' { $day + 1 } else { $day }
    $rows | each {|r|
        let weekday = try { $r.day | into int }
        if $weekday in 1..7 {
            let d = $weekday + $shift
            let start = minutes $r.start_time?
            let end = minutes $r.end_time?
            let keep = match $mode {
                current => { $d == $day and $start != null and $end != null and $start <= $clock and $clock < $end }
                next => { $start != null and ($d > $day or ($d == $day and $start > $clock)) }
                _ => { $d == $target }
            }
            if $keep { {day: $d start: ($start | default 1440) row: $r} }
        }
    } | sort-by day start | get -o row | default []
}

# 周日查明天、或本周无下一节时，才请求下一教学周。
def timetable [mode, now, session, timeout] {
    let s = net options $session $timeout false
    let calendar = if $s.endpoints?.schedule? == null {
        portal schedule $s {raw: false full: false with_week: true}
    } else {
        let rows = pages schedule --session $s
        {
            rows: $rows
            current_week: ($rows | get -o 0.current_week)
        }
    }
    let week = $calendar.rows
    let found = select-lessons $week $mode $now 0
    if $mode in [today current] { return $found }
    if $mode == 'tomorrow' and ($now | format date '%u') != '7' { return $found }
    if $mode == 'next' and ($found | is-not-empty) { return ($found | take 1) }
    let number = try {
        $calendar.current_week | into int
    }
    if $number == null { errors raise 'CX_UNAVAILABLE 缺少当前教学周，无法跨周查询' }
    if $s.endpoints?.schedule? != null { errors raise 'CX_UNSUPPORTED 自定义课表入口不支持切换教学周' }
    let following = pages schedule --session $s --week ($number + 1)
    let result = select-lessons $following $mode $now 7
    if $mode == 'next' {
        $result | take 1
    } else {
        $result
    }
}

# 查看今天的课程。
@example '按本地时间筛选课表' 'cx schedule today --redact'
export def "schedule today" [
    --at: datetime # 参考时刻，须在当前教学周内
    --session: record # 默认使用已加载的会话
    --timeout: duration # 单次请求超时
    --collect # 收集课程列表
    --redact # 等长遮盖个人信息
]: nothing -> table {
    privacy stream --collect=$collect $redact $session false true {
        timetable today ($at | default (date now)) $session $timeout
    }
}

# 查看明天的课程。
@example '按本地时间筛选课表' 'cx schedule tomorrow --redact'
export def "schedule tomorrow" [
    --at: datetime # 参考时刻，须在当前教学周内
    --session: record # 默认使用已加载的会话
    --timeout: duration # 单次请求超时
    --collect # 收集课程列表
    --redact # 等长遮盖个人信息
]: nothing -> table {
    privacy stream --collect=$collect $redact $session false true {
        timetable tomorrow ($at | default (date now)) $session $timeout
    }
}

# 查看当前正在上的课程。
@example '按本地时间筛选课表' 'cx schedule current --redact'
export def "schedule current" [
    --at: datetime # 参考时刻，须在当前教学周内
    --session: record # 默认使用已加载的会话
    --timeout: duration # 单次请求超时
    --collect # 收集课程列表
    --redact # 等长遮盖个人信息
]: nothing -> table {
    privacy stream --collect=$collect $redact $session false true {
        timetable current ($at | default (date now)) $session $timeout
    }
}

# 查看本周或下周的下一节课。
@example '按本地时间筛选课表' 'cx schedule next --redact'
export def "schedule next" [
    --at: datetime # 参考时刻，须在当前教学周内
    --session: record # 默认使用已加载的会话
    --timeout: duration # 单次请求超时
    --collect # 收集课程列表
    --redact # 等长遮盖个人信息
]: nothing -> table {
    privacy stream --collect=$collect $redact $session false true {
        timetable next ($at | default (date now)) $session $timeout
    }
}
