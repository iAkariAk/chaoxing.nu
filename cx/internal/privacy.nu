use workers.nu
use net.nu

# 收集识别出的姓名和学校，再替换它们在其他字段、正文和原始响应里的重复出现。
const personal = '(?i)^(?:teacher(?:s|name|factor)?|author(?:name)?|sender(?:name)?|creat(?:er|or)name|real_?name|user_?name|student_?name|nickname|nick|school(?:_?name)?|unit_?name|college_?name|学校|学校名称|姓名|教师|老师)$'
const userkey = '(?i)^(?:_?p?uid|user_?id|(?:creator|creater|author|sender|teacher|student|user|owner|receiver)_?p?uid)$'

def names [v, person: bool = false, sensitive: bool = false] {
    let t = $v | describe
    if $sensitive and $t == 'int' {
        return [
            ($v | into string)
        ]
    }
    if $t =~ '^record' {
        # 课程主页也携带学校和当前用户 ID。只有身份记录中的 name 才是姓名。
        let business = [
            course_id
            courseId
            class_id
            chapter_id
            work_id
            teachers
            object_id
        ] | any {|key| $key in $v }
        let user = $person or 'cookie' in $v or 'cookies' in $v or (
            not $business and ('uid' in $v or 'puid' in $v or 'userId' in $v or 'school' in $v)
        )
        return ($v | columns | each --flatten {|k|
            let field = ($k =~ $personal) or ($k =~ $userkey) or ($user and $k == 'name')
            names ($v | get $k) ($k =~ '(?i)^(user|profile|student|teacher|author|sender|teachers)$') $field
        })
    }
    if $t =~ '^(list|table)' { return ($v | each --flatten {|item| names $item $person $sensitive }) }
    if $t != 'string' or ($v | is-empty) { return [] }
    if $sensitive { return [$v] }
    if $v =~ '^\s*[\[{]' {
        let parsed = try {
            $v | from json
        }
        if $parsed != null { return (names $parsed $person) }
    }
    let ids = $v | parse -r '(?i)(?:^|[^a-zA-Z0-9_])(?:_?p?uid|user_?id|\w*Puid)\s*["\x27]?\s*[:=]\s*["\x27]?([a-zA-Z0-9_-]+)' | get -o capture0 | default []
    if $v =~ '(?i)<(?:div|span|html|body|input|p|a|script)\b' {
        let labels = $v | query web -q '.teacher,.teacher-name,.course-teacher,.course-info p.color3,.user-name,.real-name,.author,.sender,.school-name,.school,.unitName' | flatten
        let titles = $v | query web -q '.teacher,.teacher-name,.course-teacher,.course-info p.color3,.school-name,.user-name' -a title
        let attrs = $v | query web -q 'input#name,input#realName,input#schoolName,input#studentName,input#teacherName' -a value
        let scripts = $v | parse -r '(?i)\b(?:teacherName|realName|schoolName|userName|createrName|authorName)["\x27]?\s*[:=]\s*["\x27]([^"\x27]+)' | get -o capture0 | default []
        let users = $v | query web -q 'input[id="uid" i],input[id="puid" i],input[id="userId" i],input[name="uid" i],input[name="puid" i]' -a value
        return (
            $labels
            | append $titles
            | append $attrs
            | append $scripts
            | append $users
            | append $ids
        )
    }
    $ids
}

def replace-values [v, pairs] {
    let t = $v | describe
    if $t == 'string' {
        # 原文内数字型标识改为字符串，保留其他 JSON 字段类型。
        if $v =~ '^\s*[\[{]' {
            let parsed = try {
                $v | from json
            }
            if ($parsed | describe) =~ '^(record|table|list)' {
                return (replace-values $parsed $pairs | to json -r)
            }
        }
        return ($pairs | reduce -f $v {|p acc|
            if $p.value =~ '^\d+$' {
                let re = '(?<!\d)' + $p.value + '(?!\d)'
                if ($p.n < 5) and ($acc != $p.value) {
                    $acc | str replace -ar ('(?i)(\b(?:_?p?uid|user_?id|\w+Puid)["\x27]?\s*[:=]\s*["\x27]?)' + $re) ('$1' + $p.mask)
                } else { $acc | str replace -ar $re $p.mask }
            } else { $acc | str replace -a $p.value $p.mask }
        })
    }
    if $t =~ '^record' {
        return ($v | columns | reduce -f {} {|k acc|
            let x = $v | get $k
            let value = if $k =~ $userkey and ($x | describe) in [int string] {
                '' | fill -w ($x | into string | str length -c) -c '*'
            } else { replace-values $x $pairs }
            $acc | insert $k $value
        })
    }
    if $t =~ '^(list|table)' { return ($v | each --keep-empty {|item| replace-values $item $pairs }) }
    $v
}

def mask-session [session] {
    let s = $session | default $env.CX_SESSION? | default {}
    if ($s.cookies? | describe) =~ '^record' and ($s.cookies | is-not-empty) { net auth $s } else { $s }
}

def mask-profile [s, person, online] {
    if $online and not $person and ($s.cookie? | is-not-empty) and (($s.name? | is-empty) or ($s.school? | is-empty)) {
        net identity ($s | upsert debug false)
    } else { {} }
}

export def mask [
    data
    session
    person
    online
    --identity: record
] {
    let s = if $identity == null { mask-session $session } else { $session }
    let profile = if $identity == null { mask-profile $s $person $online } else { $identity }
    let cached = [$s.name? $s.school? $s.uid? $s.puid?] | append (names $s.cookie?)
    let fields = names $data $person | append [$profile.name? $profile.school? $profile.uid? $profile.puid?]
    let pairs = $fields
    | append $cached
    | compact --empty
    | each {into string}
    | uniq
    | each --flatten {|v| [$v] | append ($v | split row -r '[,，、;；]' | each {str trim}) }
    | where {|v| ($v | str trim | is-not-empty)}
    | uniq
    | each {|v|
            let n = $v | str length -c
            {value: $v n: $n mask: ('' | fill -w $n -c '*')}
        }
    | sort-by n -r
    if ($pairs | is-empty) { return $data }
    replace-values $data $pairs
}

# 仅整理公开结果。原始载荷、空列表、零值和布尔状态保持原样。
def present [value] {
    let t = $value | describe
    if $t =~ '^(list|table)' { return ($value | each --keep-empty {|v| present $v }) }
    if $t !~ '^record' { return $value }
    let omitted = $value | columns | where {|k|
        let v = $value | get $k
        $k != 'raw' and ($v == null or (($v | describe) == 'string' and $v == ''))
    }
    mut row = if ($omitted | is-empty) {
        $value
    } else {
        $value | reject ...$omitted
    }
    for k in [children items jobs images option_items] {
        if $k in $row { $row = ($row | update $k (present ($row | get $k))) }
    }
    $row
}

export def output [
    enabled
    session
    person
    online
    action: closure
    --preserve
] {
    let input = $in
    if $env.CX_INTERNAL_OUTPUT? == true { return ($input | do $action) }
    $env.CX_INTERNAL_OUTPUT = true
    if $enabled { $env.CX_REDACT_OUTPUT = true }
    let value = $input | do $action
    let result = if $preserve { $value } else { present $value }
    if $enabled { mask $result $session $person $online } else { $result }
}

# 单条输入直接返回业务结果，批量表或流输入逐条延迟处理。
# --collect 仅收集批量流，不改变单条输入的返回类型。
export def dispatch [
    enabled
    session
    person
    online
    action: closure
    --preserve
    --collect
    --flatten
] {
    if $env.CX_INTERNAL_OUTPUT? == true {
        if $flatten {
            $in | each --flatten {|item| $item | do $action }
        } else {
            $in | each {|item| $item | do $action }
        }
    } else if $collect {
        let input = $in
        if ($input | describe) =~ '^(list|table)' {
            $input | output --preserve=$preserve $enabled $session $person $online {
                $in | workers map --ready --serial=(($input | length) == 1) $action
            }
        } else {
            $input | output --preserve=$preserve $enabled $session $person $online $action
        }
    } else if $flatten {
        $in | each --flatten {|item|
            $item | output --preserve=$preserve $enabled $session $person $online $action
        }
    } else {
        $in | each {|item|
            $item | output --preserve=$preserve $enabled $session $person $online $action
        }
    }
}

# 分页、遍历与多请求流在第一次消费时才执行。内部命令保留原始结构，最外层统一整理和脱敏。
export def stream [
    enabled
    session
    person
    online
    action: closure
    --preserve
    --collect
    --per-row
] {
    if $env.CX_INTERNAL_OUTPUT? == true {
        $in | do $action
    } else if $collect and $per_row {
        let input = $in
        if ($input | describe) =~ '^(list|table)' {
            $input | output --preserve=$preserve $enabled $session $person $online {
                $in | workers map --ready --serial=(($input | length) == 1) $action
            }
        } else {
            $input | output --preserve=$preserve $enabled $session $person $online $action
        }
    } else if $collect {
        $in | output --preserve=$preserve $enabled $session $person $online $action
    } else {
        if $per_row {
            $in | append [] | workers map { invoke $in $action $enabled }
        } else {
            let input = $in
            [0] | each --flatten { invoke $input $action $enabled }
        } | finish $enabled $session $person $online $preserve
    }
}

def invoke [input, action, enabled] {
    $env.CX_INTERNAL_OUTPUT = true
    if $enabled { $env.CX_REDACT_OUTPUT = true }
    $input | do $action
}

# 按行整理，脱敏所需的本人资料在第一条结果出现后读取一次。
def finish [enabled, session, person, online, preserve] {
    if not $enabled {
        $in | each {|item| if $preserve { $item } else { present $item } }
    } else {
        let s = mask-session $session
        $in | generate {|item cache|
            let identity = if $cache != false { $cache } else { mask-profile $s $person $online }
            let row = if $preserve { $item } else { present $item }
            {out: (mask $row $s $person false --identity $identity) next: $identity}
        } false
    }
}
