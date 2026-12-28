use pacing.nu
use cache.nu
use session.nu
use errors.nu

export const portal = 'https://mooc2-ans.chaoxing.com'
export const study = 'https://mooc1.chaoxing.com'
use html.nu

export const default_timeout = 30sec
export const default_retries = 2
export const max_retries = 5
export const default_retry_delay = 200ms
export const retry_max_delay = 5sec
export const retry_after_cap = 15sec

export def retry-policy [no_retry: bool = false] {
    let raw_retries = $env.CX_RETRY? | default $default_retries
    let retries = try {
        $raw_retries | into int
    } catch {
        errors raise 'CX_CONFIG_ERROR CX_RETRY 必须是 0 到 5 之间的整数'
    }
    if $retries < 0 or $retries > $max_retries {
        errors raise 'CX_CONFIG_ERROR CX_RETRY 必须是 0 到 5 之间的整数'
    }
    let raw_delay = $env.CX_RETRY_DELAY? | default $default_retry_delay
    let delay = try {
        if ($raw_delay | describe) == 'duration' {
            $raw_delay
        } else {
            $raw_delay | into duration
        }
    } catch { errors raise 'CX_CONFIG_ERROR CX_RETRY_DELAY 必须是 0sec 到 5sec 之间的时长' }
    if $delay < 0sec or $delay > $retry_max_delay {
        errors raise 'CX_CONFIG_ERROR CX_RETRY_DELAY 必须是 0sec 到 5sec 之间的时长'
    }
    {
        retries: (if $no_retry { 0 } else { $retries })
        delay: $delay
        max_delay: $retry_max_delay
        retry_after_cap: $retry_after_cap
    }
}

export def parse-page [mode: string, html: string, --layout: string] {
    try {
        let start = if $env.CX_INTERNAL_TIMING? != null { date now }
        let rows = $html | html decode $mode --layout $layout
        if $start != null { pacing stage parse $start }
        $rows
    } catch {|e|
        errors raise $"CX_PARSE_ERROR ($mode) ($e.msg)"
    }
}

export def options [
    value
    timeout
    debug
    --timeout-span: record<start: int, end: int>
] {
    let s = auth $value
    let resolved = $timeout | default $s.timeout? | default $default_timeout
    if $resolved <= 0sec {
        errors raise '超时时间必须大于 0sec' --labels [
            (errors label '请设置大于 0sec 的超时时间' $timeout_span)
        ]
    }
    $s | merge {timeout: $resolved debug: ($debug or ($s.debug? | default false))}
}

# 用与个人资料命令相同的只读接口补全会话中缺失的姓名和学校。
export def profile [s] {
    let base = 'https://noteyd.chaoxing.com/pc'
    let url = query $"($base)/note_note/myNotesLatest" {notebookCid: root, pageSize: 1, top: 0}
    fetch $s $url $"($base)/note_notebook/myNotebooksLatest" --xhr
}

export def identity [s] {
    let u = profile $s | get body | from json | get msg.user
    {
        uid: (
            try {
                $u.uid | into string
            }
        )
        puid: (
            try {
                $u.puid | into string
            }
        )
        name: ($u.name? | default --empty $u.realName? | default --empty $u.nick?)
        school: (
            $u.schoolname?
            | default --empty $u.schoolName?
            | default --empty $u.unitName?
        )
        avatar: $u.pic?
    }
}

export def query [url, params] {
    if ($params | is-empty) { return $url }
    let u = $url | url parse
    let args = $u.params | where {|x| $x.key not-in ($params | columns) } | append ($params | transpose key value)
    $u | reject query | update params $args | url join
}

# 仅生成新会话，保留调用者原有的记录。
export def renewed [s, updates] {
    mut jar = {}
    for item in ($s.cookie | split row ';' | append $updates) {
        let kv = $item | str trim | parse -r '^(?<key>[^=;]+)=(?<value>[^;]*)' | get -o 0
        if $kv == null { continue }
        let name = $kv.key
        if $kv.value == '' or $item =~ '(?i);\s*max-age=0\b' {
            $jar = ($jar | reject -o $name)
        } else { $jar = ($jar | upsert $name $kv.value) }
    }
    let cookie = $jar | transpose k v | each {|p| $"($p.k)=($p.v)" } | str join '; '
    $s | reject -o cookies | upsert cookie $cookie
}

export def auth [value] {
    let s = session resolve $value
    let cookie = if ($s.cookies? | describe) =~ '^record' {
        $s.cookies | transpose k v | each {|p| $"($p.k)=($p.v)" } | str join '; '
    } else { $s.cookie? }
    if ($cookie | is-empty) { errors raise 'CX_AUTH_REQUIRED 会话需要 cookie 字符串或 cookies 记录' }
    $s | upsert cookie $cookie
}

export def absolute [base: string, link: string] {
    $link | str replace -a '&amp;' '&' | url parse --base $base | url join
}

# 仅用于比较业务标识；显示值保持源响应原样。
export def id-key [value] {
    if $value == null { return null }
    let s = $value | into string | str trim
    if $s =~ '^\d+$' {
        let trimmed = $s | str replace -r '^0+' ''
        if $trimmed == '' { '0' } else { $trimmed }
    } else { $s }
}

export def trusted [s: record, url: string] {
    let u = try {
        $url | url parse
    } catch {
        return false
    }
    (
        $u.scheme == 'https' and ($u.host =~ '(^|\.)(chaoxing|cldisk)\.com$' or $u.host in ($s.hosts? | default []))
    )
}

export def headers [s: record, url: string, ref: string] {
    let h = {
        User-Agent: (
            $s.user_agent?
            | default 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/130.0.0.0 Safari/537.36'
        )
    }
    if (trusted $s $url) {
        $h | merge {Cookie: $s.cookie Referer: $ref}
    } else {
        $h
    }
}

export def pool-enabled []: nothing -> bool {
    let raw = $env.CX_POOL? | default true
    if ($raw | describe) in [bool string int] {
        match ($raw | into string | str trim | str lowercase) {
            '1' | 'true' | 'yes' | 'on' => { return true }
            '0' | 'false' | 'no' | 'off' => { return false }
        }
    }
    errors raise 'CX_CONFIG_ERROR CX_POOL 请设为 true 或 false'
}

# Nu 的共享客户端只在初始化时读取重定向策略。外层命令建立手动跳转的池，
# 内层调用沿用同一决定；不能假定之前其他命令留下的全局池仍然安全。
export def --env configure-pool [enable: bool, disable: bool] {
    if $enable and $disable { errors raise 'CX_CONFIG_ERROR --pool 和 --no-pool 不能同时使用' }
    if not $enable and not $disable and ($env.CX_INTERNAL_POOL? | describe) == 'bool' { return }
    let active = $enable or (not $disable and (pool-enabled))
    if $active and $env.CX_INTERNAL_POOL? != true { http pool -e -R manual }
    $env.CX_INTERNAL_POOL = $active
}

export def transport [
    target: string
    method: string
    form
    json: bool
    h: record
    timeout: duration
] {

    # CX_TRANSPORT_START
    let pooled = $env.CX_INTERNAL_POOL? == true
    if $method == 'POST' {
        let type = if $json { 'application/json' } else { 'application/x-www-form-urlencoded' }
        try {
            http post --pool=$pooled -f -r -e -R manual -m $timeout -H $h -t $type $target $form
        } catch {
            {
                status: null
                body: ''
                headers: {
                    response: []
                }
            }
        }
    } else {
        try {
            http get --pool=$pooled -f -r -e -R manual -m $timeout -H $h $target
        } catch {
            {
                status: null
                body: ''
                headers: {
                    response: []
                }
            }
        }
    }
    # CX_TRANSPORT_END
}

def retry-after-wait [headers] {
    if ($headers | describe) !~ '^(list|table)' { return null }
    let raw = $headers | where name =~ '(?i)^retry-after$' | get -o 0.value | default '' | into string | str trim
    if ($raw | is-empty) { return null }
    if $raw =~ '^\d+$' {
        return (($raw | into int) * 1sec)
    }
    try {
        let dt = $raw | into datetime
        let diff = $dt - (date now)
        if $diff < 0sec { 0sec } else { $diff }
    } catch { null }
}

# 同一批任务共用已校验的配置。POST 和禁止重试的请求仍由调用点限制次数。
export def --env prepare-requests [] {
    $env.CX_INTERNAL_REQUESTS = {retry: (retry-policy) limit: (pacing host-limit)}
}

export def send-once [
    s: record
    target: string
    method: string
    form
    json: bool
    h: record
    timeout: duration
    --retry
    --phase: string = 'request'
] {
    let policy = $env.CX_INTERNAL_REQUESTS?.retry? | default { retry-policy (not $retry) }
    let max_n = if $retry and $method == 'GET' { $policy.retries } else { 0 }
    for attempt in 0..$max_n {
        if $s.debug? == true and $env.CX_REDACT_OUTPUT? != true {
            let host = try {
                $target | url parse | get host
            } catch {
                'unknown'
            }
            print -e $"[cx] ($phase) attempt=($attempt + 1)/($max_n + 1) ($method) ($host)"
        }
        let timing = $env.CX_INTERNAL_TIMING?
        let started = if $s.debug? == true or $timing != null { date now }
        let r = pacing request $target {
            if $timing == null { return (transport $target $method $form $json $h $timeout) }
            let granted = date now
            let response = transport $target $method $form $json $h $timeout
            pacing measure $timing $attempt ((date now) - $granted) ($granted - $started)
            $response
        }
        if $s.debug? == true {
            let label = if $r.status? == null { 'error' } else { $"HTTP ($r.status)" }
            print -e $"[cx] ($phase) attempt=($attempt + 1) ($label) ((date now) - $started)"
        }
        let status = $r.status?
        if $status == 429 { pacing limited ($target | url parse | get host) }
        let retryable = ($status == null) or ($status in [429 502 503 504])
        if $retryable and $attempt < $max_n {
            let wait = if $status == 429 {
                let ra = retry-after-wait $r.headers?.response?
                if $ra != null {
                    if $ra > $policy.retry_after_cap { return $r }
                    $ra
                } else {
                    let backoff = $policy.delay * (2 ** $attempt)
                    if $backoff > $policy.max_delay { $policy.max_delay } else { $backoff }
                }
            } else {
                let backoff = $policy.delay * (2 ** $attempt)
                if $backoff > $policy.max_delay { $policy.max_delay } else { $backoff }
            }
            if $s.debug? == true {
                print -e $"[cx] ($phase) retry wait=($wait)"
            }
            if $wait > 0sec { sleep $wait }
            continue
        }
        if $status == null {
            errors raise $"CX_HTTP_ERROR ($method) 连接失败"
        }
        return $r
    }
    errors raise $"CX_HTTP_ERROR ($method) 连接失败"
}

export def fetch [
    s: record
    url: string
    ref: string
    --form: record
    --xhr
    --json
    --headers: record
    --inspect
    --redirect-allowed: closure # 限制自动跳转，拒绝时不访问目标地址
    --no-retry
    --url-span: record<start: int, end: int>
] {
    mut target = $url
    mut post = $form != null
    mut current = $s
    mut updates = []
    mut history = []
    for i in 0..6 {
        if not (trusted $s $target) {
            let span = if $i == 0 { $url_span }
            errors raise 'CX_UNSUPPORTED 需要 HTTPS 学习通地址，学校域名请加入 session.hosts' --labels [
                (
                    errors label '请使用 https:// 开头的学习通域名，或将该域名加入 session.hosts' $span
                )
            ] --hint '例如：在会话中设置 hosts: ["school.edu.cn"]'
        }
        if not $inspect and $target =~ '(?i)://passport\d*\.chaoxing\.com/.*login' { errors raise 'CX_AUTH_EXPIRED 需要重新登录' }
        let base = headers $current $target $ref
        let extra = if $i == 0 {
            $headers | default {}
        } else {
            {}
        }
        let h = (
            if $xhr or $post {
                $base | insert X-Requested-With XMLHttpRequest
            } else {
                $base
            }
        ) | merge $extra
        let timeout = $s.timeout? | default $default_timeout
        let method = if $post { 'POST' } else { 'GET' }
        let allow_retry = (not $post) and (not $inspect) and (not $no_retry)
        let phase = if $i == 0 { 'request' } else { $"redirect-($i)" }
        let r = send-once $s $target $method $form $json $h $timeout --retry=$allow_retry --phase $phase
        let cookies = $r.headers.response | where name =~ '(?i)^set-cookie$' | get -o value | default []
        if ($cookies | is-not-empty) {
            $updates = ($updates | append $cookies)
            $current = (renewed $current $cookies)
        }
        if $r.status in [301 302 303 307 308] {
            let link = $r.headers.response | where name =~ '(?i)^location$' | first | get value
            let next = absolute $target $link
            if $redirect_allowed != null and not (do $redirect_allowed $next $i) {
                errors raise 'CX_UNSUPPORTED 跳转目标不在允许的只读范围内'
            }
            $history = ($history | append {url: $target status: $r.status})
            $target = $next
            if $r.status not-in [307 308] { $post = false }
            continue
        }
        let body = $r.body | default ''
        if not $inspect {
            if $r.status < 200 or $r.status > 299 {
                let code = match $r.status {
                    401 => 'CX_AUTH_EXPIRED'
                    403 => 'CX_PERMISSION_DENIED'
                    404 => 'CX_NOT_FOUND'
                    429 => 'CX_RATE_LIMITED'
                    _ => 'CX_HTTP_ERROR'
                }
                errors raise $"($code) HTTP ($r.status)"
            }
            if ($body | describe) == 'string' and $body =~ '(?is)<title[^>]*>\s*(用户登录|登录|超星学习通登录)|<input[^>]+id="(phone|password)"[^>]*type="password"' {
                errors raise 'CX_AUTH_EXPIRED 返回了登录页'
            }
        }
        return {
            url: $target
            html: $body
            body: $body
            headers: $r.headers
            status: $r.status
            history: $history
            set_cookies: $updates
        }
    }
    errors raise 'CX_HTTP_ERROR 重定向次数过多'
}

export def output [page, full] {
    if $full {
        $page | reject html
    } else {
        $page.body
    }
}

# 每次消费一页，回调返回 {rows, next?}。页码接口可直达起始页，游标接口从首个游标向后找。
export def pages [
    opts
    initial
    request: closure
    --cursor
] {
    let start = if $cursor { 1 } else { $opts.page }
    errors check-page $opts.page $opts.page_span?
    let step = {|state|
        let i = $state.page
        if $i > 500 { errors raise 'CX_PARSE_ERROR 超过 500 页' }
        let item = do $request $i $state.token
        let output = if $i >= $opts.page { {out: $item.rows} } else { {} }
        if ($i >= $opts.page and not $opts.all) or $item.next? == null {
            $output
        } else {
            if $item.next in $state.seen { errors raise 'CX_PARSE_ERROR 重复的分页游标' }
            $output | insert next {page: ($i + 1) token: $item.next seen: ($state.seen | append [$item.next])}
        }
    }
    let seed = {
        page: $start
        token: $initial
        seen: [$initial]
    }
    if $opts.all {
        generate $step $seed | each --flatten { $in }
    } else {
        # 保留单页原文和完整响应的标量形状。
        mut state = $seed
        loop {
            let result = do $step $state
            if 'next' not-in $result { return ($result.out? | default []) }
            $state = $result.next
        }
    }
}

# 候选入口只在首个有效响应前回退，开始输出后不重放已消费的页面。
export def paginate [
    s
    urls
    ref
    page
    all
    xhr
    handler
    --route: record
    --page-span: record<start: int, end: int>
] {
    let links = if ($urls | describe) == 'string' { [$urls] } else { $urls }
    let candidates = if $route == null { $links } else { cache preferred $s $route.kind $route.id $links }
    pages {page: $page, all: $all, page_span: $page_span} null --cursor {|i link|
        let result = attempt (if $link == null { $candidates } else { [$link] }) {|url|
            let res = fetch $s $url $ref --xhr=$xhr
            let rows = if $i >= $page { do $handler $res } else { [] }
            if $route != null and $link == null and ($url != $candidates.0 or ($env.CX_INTERNAL_REFRESH? == true and $url == $links.0)) {
                cache remember $s $route.kind $route.id $links $url
            }
            {res: $res, rows: $rows}
        }
        let res = $result.res
        let next = if $i >= $page and not $all { null } else if $res.html =~ '^\s*[\[{]' {
            let obj = $res.html | from json
            let url = try {
                $obj.next_url? | default $obj.nextUrl? | default $obj.next? | default $obj.data?.nextUrl?
            }
            if ($url | describe) == 'string' and $url =~ '^(https://|/|\?)' { $url }
        } else { parse-page next $res.html }
        if ($next | is-empty) {
            if $i < $page { errors raise 'CX_NOT_FOUND 没有下一页链接' }
            {rows: $result.rows}
        } else {
            if $next =~ '^(javascript:|#)' { errors raise 'CX_UNSUPPORTED 动态翻页需要实际列表 URL' }
            let target = absolute $res.url $next
            if $target in $links { errors raise 'CX_PARSE_ERROR 分页循环' }
            {rows: $result.rows, next: $target}
        }
    }
}

# 可选查询允许缺少数据，但认证失效和限流必须中止整条请求链。
export def check-fatal [message: string] {
    if $message =~ 'CX_AUTH_EXPIRED|CX_RATE_LIMITED|CX_CONFIG_ERROR' { errors raise $message }
}

# 每种模板必须解析成功才能停止回退。
export def attempt [urls: list<any>, handler: closure] {
    mut errors = []
    for link in ($urls | uniq) {
        let result = try {
            {
                data: (do $handler $link)
            }
        } catch {|e|
            {problem: $e.msg}
        }
        if 'data' in $result { return $result.data }
        check-fatal $result.problem
        $errors = ($errors | append $result.problem)
    }
    errors raise ($errors | uniq | str join ' / ')
}
