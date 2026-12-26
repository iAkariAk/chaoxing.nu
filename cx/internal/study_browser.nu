use errors.nu
use study_bank.nu
const popup = path self | path dirname | path join study_popup.js
const script = path self | path dirname | path join study_player.js

export def headed [] {
    let v = $env.CX_HEADED? | default false | into string | str trim | str lowercase
    match $v {
        '1' | 'true' | 'yes' | 'on' => true
        '0' | 'false' | 'no' | 'off' | '' => false
        _ => { errors raise 'CX_CONFIG_ERROR CX_HEADED 请设为 true 或 false' }
    }
}

def cli [name: string, ...args: string] {
    let r = ^playwright-cli $"-s=($name)" --raw ...$args | complete
    if $r.exit_code != 0 { error make {msg: '浏览器操作失败'} }
    $r.stdout | str trim
}

export def solve-popup [state, task, solve] {
    let ctx = {
        course_key: (study_bank course-key $task)
        chapter: $task.chapter_name?
        media: $task.name?
        page: $state.page
        pages: $state.pages
        full_text: ($state.pages | str join "\n\n")
        questions: ($state.all_questions? | default $state.questions)
        popup_questions: $state.questions
    }
    $state.questions | enumerate | each {|p|
        let index = if $state.indices? == null { $p.index } else { $state.indices | get $p.index }
        let item = {question: $p.item ctx: ($ctx | merge {index: $index popup_index: $p.index})}
        $env.CX_STUDY_DEFER = true
        $env.CX_STUDY_FEEDBACK = null
        let raw = $item | do --env $solve $item $item.ctx
        let answers = if ($raw | describe) == 'string' { [$raw] } else { $raw }
        let valid = if ($answers | describe) =~ '^list<string>' {
            (($answers | is-not-empty) and ($p.item.type == 'multiple_choice' or ($answers | length) == 1)
            and ($answers | all {|a| $a in $p.item.options.key }) and ($answers | uniq | length) == ($answers | length))
        } else { false }
        {valid: $valid answers: $answers feedback: $env.CX_STUDY_FEEDBACK}
    } | collect
}

# 同一次尝试只在终态写入，每个题块按原索引关联反馈。
export def finish-popup [attempts, state] {
    for pair in ($attempts | enumerate) {
        if $pair.item.feedback == null { continue }
        let result = if $state.clicked? == true {
            $state.results | get $pair.index | insert answer $pair.item.answers
        } else {
            {
                status: ($state.status? | default 'not_submitted')
            }
        }
        do $pair.item.feedback $result | ignore
    }
}

def play [name, s, task, visible, solve, cwd] {
    let cookies = $s.cookie | split row ';' | each {|part|
        let pair = $part | str trim | split row -n 2 '='
        if ($pair | length) == 2 {
            {name: $pair.0 value: $pair.1 domain: mooc1.chaoxing.com path: '/' secure: true httpOnly: true sameSite: Lax expires: -1}
        }
    }
    let flags = if $visible { [--headed] } else { [] }
    cli $name open '--browser=chrome' ...$flags | ignore
    {
        cookies: $cookies
        origins: []
    } | to json -r | save auth.json
    cli $name state-load auth.json | ignore
    rm auth.json
    let template = open --raw $script | str replace '__POPUP__' (open --raw $popup)
    mut response: any = null
    mut attempts = []
    mut seen = []
    mut navigate = true
    mut start = true
    mut last = -1
    mut stalled = 0
    loop {
        let args = {
            response: $response
            start: $start
            kind: $task.kind
            job: $task.job_id
            url: (if $navigate { $task.entry_url })
        }
        let pending = if $response != null { $attempts }
        let state = try {
            $template | str replace '__TASK__' ($args | to json -r) | save -f step.js
            let raw = cli $name run-code '--filename=step.js' | from json
            if ($raw | describe) == 'string' and ($raw | str starts-with '%7B') {
                $raw | url decode | from json
            } else { $raw }
        } catch {
            if $pending != null {
                try { finish-popup $pending {status: unconfirmed} } catch { return 'callback_error' }
            }
            return 'failed'
        }
        $start = false
        $navigate = false
        if $response != null {
            let result = if ($state | describe) =~ '^record' { $state } else { {} }
            try { finish-popup $attempts $result } catch { return 'callback_error' }
            if $result.clicked? != true { return 'interaction' }
            $response = null
            $start = true
            continue
        }
        if ($state | describe) =~ '^record' and $state.questions? != null {
            if $solve == null {
                if not $visible { return 'interaction' }
                if (input '请手动作答并继续播放，回车复查，输入 q 暂停 ') != '' { return 'interaction' }
                continue
            }
            if $state.key in $seen { return 'interaction' }
            $attempts = try {
                do {
                    cd $cwd
                    solve-popup $state $task $solve
                }
            } catch {
                return 'callback_error'
            }
            if ($attempts | any {|a| not $a.valid }) {
                try { finish-popup $attempts {} } catch { return 'callback_error' }
                return 'interaction'
            }
            $seen = ($seen | append $state.key)
            $response = {
                key: $state.key
                answers: ($attempts | get answers)
            }
            continue
        }
        if $state == 'reading' {
            if not $visible { return 'interaction' }
            let answer = input '阅读后按回车复查，输入 q 暂停队列 '
            return (if $answer == '' { 'ended' } else { 'interaction' })
        }
        if $state == 'interaction' and $visible {
            let answer = input '请在浏览器中继续播放，回车复查，输入 q 暂停队列 '
            if $answer == '' { continue }
        }
        if ($state | describe) == 'string' { return $state }
        if $last == $state { $stalled += 1 } else { $stalled = 0 }
        if $stalled >= 12 { return 'stalled' }
        $last = $state
        sleep 5sec
    }
}

export def execute [
    s
    task
    visible
    solve?: closure
] {
    if (which playwright-cli | is-empty) { errors raise '未找到 playwright-cli，请安装 @playwright/cli' }
    let name = 'cx' + (random uuid | str replace -a '-' '')
    let cwd = pwd
    let dir = mktemp -d
    let result = do {
        cd $dir
        let outcome = try { play $name $s $task $visible $solve $cwd } catch { 'failed' }
        try {
            cli $name close | ignore
        } catch {
            null
        } | ignore
        $outcome
    }
    rm -rf $dir
    $result
}
