use internal/net.nu
use internal/study_browser.nu
use internal/workers.nu
use internal/util.nu

# 查看 cx 模块版本。
@example '查看模块版本' { cx version }
export def version []: nothing -> string {
    '0.1.0'
}

# 检查本地依赖。
@example '找出缺失的依赖' { cx doctor | where available == false }
export def doctor []: nothing -> table<command: string, feature: string, available: bool> {
    [
        [command, feature];
        ['query web', 页面解析]
        [zbarimg, 二维码识别]
        [qrencode, 二维码显示]
        [curl, 资源下载]
        [playwright-cli, 章节学习]
    ]
    | util check-command
}

# 查看当前运行配置（线程数、超时与重试参数），不访问网络。
@example '查看当前有效配置' { cx config }
export def config []: nothing -> record<version: string, threads: int, headed: bool, default_timeout: duration, session_loaded: bool, query_web_available: bool, retries: int, retry_delay: duration, retry_max_delay: duration, retry_after_cap: duration> {
    let policy = net retry-policy
    let session_loaded = ($env.CX_SESSION? | describe) =~ '^record' and (
        ($env.CX_SESSION?.cookie? | is-not-empty) or (($env.CX_SESSION?.cookies? | describe) =~ '^record')
    )
    let query_web = scope commands | where name == 'query web' | is-not-empty
    {
        version: (version)
        threads: (workers limit)
        headed: (study_browser headed)
        default_timeout: $net.default_timeout
        session_loaded: $session_loaded
        query_web_available: $query_web
        retries: $policy.retries
        retry_delay: $policy.delay
        retry_max_delay: $policy.max_delay
        retry_after_cap: $policy.retry_after_cap
    }
}

# 提取错误类别、HTTP 状态和重试建议，不输出原始错误。
@example '检查错误分类' { {msg: "CX_RATE_LIMITED HTTP 429"} | cx error info }
export def "error info" []: record -> record<code: string, retryable: bool> {
    let e = $in
    let msg = $e.msg? | default ''
    let code = $msg | parse -r '\b(CX_[A-Z_]+)\b' | get -o 0.capture0 | default CX_UNKNOWN
    let status = try {
        $msg | parse -r '\bHTTP ([1-5]\d\d)\b' | get 0.capture0 | into int
    }
    {
        code: $code
        http_status: $status
        retryable: ($code == 'CX_RATE_LIMITED' or $status in [
            408
            429
            500
            502
            503
            504
        ])
    } | compact
}
