use internal/privacy.nu
use internal/temporal.nu
use internal/errors.nu

def escape [value: string] {
    $value
    | str replace -a '\' '\\'
    | str replace -a ',' '\,'
    | str replace -a ';' '\;'
    | str replace -ar '\r\n?|\n' '\n'
    | str replace -ar '[\x00-\x08\x0b-\x1f\x7f]' ''
}

# 每行至多 75 个 UTF-8 字节，续行的前导空格也占一个字节。
def fold [line: string] {
    if ($line | str length -b) <= 75 { return $line }
    mut part = ''
    mut parts = []
    for c in ($line | split chars) {
        if (($part + $c) | str length -b) > 75 {
            $parts = ($parts | append $part)
            $part = ' '
        }
        $part = $part + $c
    }
    $parts | append $part | str join (char crlf)
}

def event-day [
    row
    monday
    now
    monday_span?: record<start: int, end: int>
] {
    let date = $row.date? | default '' | into string | str trim | str replace -a '/' '-'
    let day = try {
        $row.day | into int
    }
    let full = $date =~ '^\d{4}-\d{1,2}-\d{1,2}$'
    if $full and $monday == null {
        let d = try {
            $date | into datetime --format '%Y-%m-%d'
        }
        if $d == null or ($day != null and ($d | format date '%u' | into int) != $day) {
            errors raise 'CX_PARSE_ERROR 课程日期无效或与星期冲突'
        }
        return ($d | format date '%Y%m%d')
    }
    if $day not-in 1..7 { errors raise 'CX_PARSE_ERROR 缺少有效星期或完整日期' }
    let start = if $monday != null { $monday } else {
        let week = try {
            $row.week | into int
        }
        let current = try {
            $row.current_week | into int
        }
        if $week == null or $current == null or ($week - $current | math abs) > 53 {
            errors raise 'CX_UNAVAILABLE 缺少有效教学周，请用 --week-start 指定周一' --hint '例如：--week-start 2026-03-02'
        }
        let delta = (($week - $current) * 7) + 1 - ($now | format date '%u' | into int)
        $now + ($delta * 1day)
    }
    let d = $start + (($day - 1) * 1day)
    if $date != '' {
        let expected = if $full { $date } else { ($d | format date '%Y-') + $date }
        let parsed = try {
            $expected | into datetime --format '%Y-%m-%d' | format date '%Y%m%d'
        }
        if $parsed != ($d | format date '%Y%m%d') {
            errors raise 'CX_PARSE_ERROR 日期与教学周冲突，请检查课表及 --week-start' --labels [
                (
                    if $monday != null { errors label '与课表日期或星期冲突' $monday_span }
                )
            ]
        }
    }
    $d | format date '%Y%m%d'
}

def clock [value] {
    let parts = $value | default '' | parse -r '^(\d{1,2}):([0-5]\d)(?::([0-5]\d))?$' | get -o 0
    if $parts == null or ($parts.capture0 | into int) > 23 {
        errors raise 'CX_PARSE_ERROR 无法确定课程起止时间'
    }
    ($parts.capture0 | fill -a r -w 2 -c '0') + $parts.capture1 + ($parts.capture2? | default --empty '00')
}

def is-timed-item [row] {
    ('source' in $row) or ('work_id' in $row) or ('exam_id' in $row) or ('activity_id' in $row) or ('deadline' in $row) or ('deadline_estimated' in $row) or (($row.start_time? | describe) == 'datetime') or (($row.end_time? | describe) == 'datetime') or (($row.deadline? | describe) == 'datetime')
}

def item-kind [row] {
    if ($row.source? | is-not-empty) {
        match ($row.source | into string) {
            homework => 'homework'
            exams | exam => 'exam'
            activities | activity => 'activity'
            _ => ($row.source | into string)
        }
    } else if $row.exam_id? != null {
        'exam'
    } else if $row.activity_id? != null or $row.kind? == 'activity' {
        'activity'
    } else if $row.work_id? != null or $row.kind? == 'homework' {
        'homework'
    } else {
        'task'
    }
}

def utc-stamp [dt: datetime] {
    $dt | date to-timezone utc | format date '%Y%m%dT%H%M%SZ'
}

def timed-event [row, stamp, redact] {
    if ($row.error? | is-not-empty) { errors raise 'CX_UNAVAILABLE 不能导出错误记录' }
    if ($row.name? | is-empty) { errors raise 'CX_PARSE_ERROR 缺少事件名称' }
    let kind = item-kind $row
    let start_dt = temporal instant $row.start_time?
    let end_dt = temporal instant ($row.end_time? | default $row.deadline?)
    if $start_dt == null and $end_dt == null {
        errors raise 'CX_PARSE_ERROR 缺少有效时间，无法导出日历事件'
    }
    if $start_dt != null and $end_dt != null and $end_dt < $start_dt {
        errors raise 'CX_PARSE_ERROR 结束时间早于开始时间'
    }
    # 作业只导出截止时刻，不按开放窗口生成跨天日程。
    let span = if $kind == 'homework' {
        let point = $end_dt | default $start_dt
        {start: $point, end: $point}
    } else if $start_dt != null and $end_dt != null {
        {start: $start_dt, end: $end_dt}
    } else {
        let point = $end_dt | default $start_dt
        {start: $point, end: $point}
    }
    let dtstart = utc-stamp $span.start
    let dtend = utc-stamp $span.end
    let biz_id = $row.work_id? | default $row.exam_id? | default $row.activity_id? | default $row.id?
    let identity = if $biz_id != null {
        [
            $kind
            $row.course_id?
            $row.class_id?
            ($biz_id | into string)
        ]
    } else {
        [
            $kind
            $row.course_id?
            $row.class_id?
            $row.name
            $row.course_name?
            $row.url?
        ]
    }
    let uid = ['item' $identity $dtstart $dtend] | to nuon | hash sha256
    let r = if $redact { privacy mask $row null false false } else { $row }
    let desc_parts = [
        (if ($r.course_name? | is-not-empty) { $"课程：($r.course_name)" })
        (if ($r.status? | is-not-empty) { $"状态：($r.status)" })
        (if $r.deadline_estimated? == true { '截止时间由倒计时估算' })
    ] | compact --empty
    let desc = if ($desc_parts | is-not-empty) {
        $desc_parts | str join (char nl)
    }
    let lines = [
        'BEGIN:VEVENT'
        $"UID:($uid)@cx"
        $"DTSTAMP:($stamp)"
        $"DTSTART:($dtstart)"
        $"DTEND:($dtend)"
        $"SUMMARY:(escape ($r.name | into string))"
        (
            if ($r.room? | is-not-empty) { $"LOCATION:(escape ($r.room | into string))" }
        )
        (if ($desc | is-not-empty) { $"DESCRIPTION:(escape $desc)" })
        (if $r.deadline_estimated? == true { 'X-CX-ESTIMATED:TRUE' })
        'END:VEVENT'
    ] | compact
    {uid: $uid, lines: $lines}
}

def schedule-event [
    row
    week_start
    now
    stamp
    redact
    week_start_span?: record<start: int, end: int>
] {
    if ($row.error? | is-not-empty) { errors raise 'CX_UNAVAILABLE 不能导出错误记录' }
    if ($row.name? | is-empty) { errors raise 'CX_PARSE_ERROR 缺少课程名称' }
    let day = event-day $row $week_start $now $week_start_span
    let start = clock $row.start_time?
    let end = clock $row.end_time?
    if ($end | into int) <= ($start | into int) { errors raise 'CX_PARSE_ERROR 课程结束时间必须晚于开始时间' }
    let identity = $row.lesson_id? | default --empty [$row.course_id? $row.class_id? $row.name $row.room? $row.teacher?]
    let uid = [$identity $day $start] | to nuon | hash sha256
    let r = if $redact { privacy mask $row null false false } else { $row }
    let lines = [
        'BEGIN:VEVENT'
        $"UID:($uid)@cx"
        $"DTSTAMP:($stamp)"
        $"DTSTART:($day)T($start)"
        $"DTEND:($day)T($end)"
        $"SUMMARY:(escape ($r.name | into string))"
        (
            if ($r.room? | is-not-empty) { $"LOCATION:(escape ($r.room | into string))" }
        )
        (
            if ($r.teacher? | is-not-empty) { $"DESCRIPTION:(escape ($r.teacher | into string))" }
        )
        'END:VEVENT'
    ]
    {
        uid: $uid
        lines: ($lines | compact)
    }
}

# 将课表、待办、作业、考试或活动转换为 iCalendar 文本。
#
# 课表按本地浮动时间输出，其余带时间戳的条目按 UTC 输出；作业只导出截止时刻。
@example '将本周课表保存到日历文件' { cx schedule | cx calendar export --redact | save --raw lessons.ics }
@example '将有截止时间的待办导出为日历' { cx todo | where deadline? != null | cx calendar export }
export def "calendar export" [
    --week-start: datetime # 输入课表所属周的周一，覆盖自动教学周推算
    --skip-completed # 跳过已明确完成或已提交的记录
    --redact # 等长遮盖个人信息
]: [
    record -> string
    table -> string
] {
    let input = $in
    let week_start_span = if $week_start != null { (metadata $week_start).span }
    if $week_start != null and ($week_start | format date '%u') != '1' {
        errors raise 'CX_UNSUPPORTED --week-start 必须是周一' --labels [
            (errors label '请传入周一日期' $week_start_span)
        ]
    }
    let rows = if ($input | describe) =~ '^record' { [$input] } else { $input }
    let now = date now
    let stamp = $now | date to-timezone utc | format date '%Y%m%dT%H%M%SZ'
    let filtered = if $skip_completed {
        $rows | where {|row| $row.completed? != true and $row.submitted? != true }
    } else { $rows }
    let events = $filtered | each {|row|
        if (is-timed-item $row) {
            timed-event $row $stamp $redact
        } else {
            schedule-event $row $week_start $now $stamp $redact $week_start_span
        }
    } | uniq-by uid | each --flatten {get lines}
    [
        'BEGIN:VCALENDAR'
        'VERSION:2.0'
        'PRODID:-//cx//Course Schedule//ZH'
        ...$events
        'END:VCALENDAR'
        ''
    ]
    | each {|line| fold $line }
    | str join (char crlf)
}
