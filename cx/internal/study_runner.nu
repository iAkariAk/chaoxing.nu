use study_plan.nu
use study_browser.nu
use net.nu
use errors.nu

def checkpoint [s, c] {
    let id = $s.cookie
    | parse -r '(?:^|;\s*)_uid=(?<id>[^;]+)'
    | get -o 0.id
    | default $s.uid?
    | default $s.puid?
    if ($id | is-empty) { errors raise '无法确定学习账号，请重新加载会话' }
    if ($c.course_id? | is-empty) or ($c.class_id? | is-empty) { errors raise '请传入包含课程和班级标识的课程记录' }
    let key = [
        $id
        (net id-key $c.course_id)
        (net id-key $c.class_id)
    ] | to json -r | hash sha256
    $nu.cache-dir | path join cx study $"($key).json"
}

def read-state [file] {
    if not ($file | path exists) { errors raise '没有学习记录，请先运行 cx study run' }
    try {
        let data = open --raw $file | from json
        if $data.version != 1 or ($data.tasks | describe) !~ '^record' { error make {msg: '格式错误'} }
        $data | select version updated_at tasks finished pending
    } catch { errors raise '学习记录损坏，请先备份，再用 cx study run 重建' }
}

def persist [file, data] {
    mkdir ($file | path dirname)
    let tmp = $file + '.' + (random uuid)
    $data | to json -r | save $tmp
    mv -f $tmp $file
}

export def status [s, c] {
    let state = read-state (checkpoint $s $c)
    let counts = $state.tasks | values | group-by | items {|k v| {key: $k value: ($v | length)} } | transpose -rd
    {
        updated_at: $state.updated_at
        finished: $state.finished
        discovered: ($state.tasks | columns | length)
        counts: ($counts | default {})
    }
}

def dispatch [s, c, t, visible, solve] {
    let outcome = study_browser execute $s $t $visible $solve
    match $outcome {
        'callback_error' => { errors raise '答题闭包或过程题库写入失败，请检查答案和文件权限' }
        'login' | 'interaction' => {
            return {
                state: paused
                reason: '请检查登录、弹题答案或使用有头模式交互后继续'
            }
        }
        'ended' => { }
        'missing' | 'ambiguous' => { return {state: review, reason: '未能唯一定位可见任务'} }
        _ => { return {state: failed, reason: '浏览器加载失败或播放停滞'} }
    }
    for delay in [
        0sec
        2sec
        5sec
    ] {
        sleep $delay
        let check = study_plan verify-task $s $c $t
        if $check.completed == true and not $check.status_conflict {
            return {state: confirmed, reason: '服务端已确认'}
        }
    }
    {state: pending, reason: '等待服务端确认'}
}

export def execute [s, c, resume, solve] {
    let file = checkpoint $s $c
    let previous = if $resume { (read-state $file).pending } else { [] }
    let visible = study_browser headed
    # 重新扫描，以平台状态为准。未确认项在续跑时不重复播放。
    study_plan build $s $c
    | each --flatten {|t|
        if $t.action in [play open] { [($t | insert start true) ($t | insert start false)] } else { [$t] }
    }
    | append [
        {finish: true}
    ]
    | generate {|t acc|
        let now = date now | format date '%+'
        if $t.finish? == true {
            persist $file {version: 1 updated_at: $now tasks: $acc.tasks finished: true pending: ($acc.tasks | transpose key state | where state == pending | get -o key | default [])}
            return {out: {index: $acc.index kind: summary state: finished reason: '扫描结束'}}
        }
        let key = if $t.ambiguous or $t.job_id == null {
            [$t.task_key $acc.index] | to json -r | hash sha256
        } else { $t.task_key | hash sha256 }
        let waiting = $key in $previous
        if $waiting and $t.start? == false { return {next: $acc} }
        let index = if $t.start? == false { $acc.index } else { $acc.index + 1 }
        let event = if $t.action == 'skip' {
            {state: (if $t.completed == true { 'existing' } else { 'skipped' }) reason: $t.reason}
        } else if $t.action in [manual review] {
            {state: $t.action reason: $t.reason}
        } else if $waiting {
            {state: pending reason: '上次已处理，等待平台确认'}
        } else if $t.start {
            {state: running reason: $t.reason}
        } else {
            dispatch $s $c $t $visible $solve
        }
        let tasks = $acc.tasks | upsert $key $event.state
        let pending = if $event.state == 'pending' { $acc.pending | append $key | uniq } else { $acc.pending | where {|k| $k != $key } }
        persist $file {version: 1 updated_at: (date now | format date '%+') tasks: $tasks finished: false pending: $pending}
        let out = {index: $index kind: $t.kind state: $event.state reason: $event.reason}
        if $event.state == 'paused' { {out: $out} } else { {out: $out next: {index: $index tasks: $tasks pending: $pending}} }
    } {index: 0 tasks: {} pending: $previous}
}
