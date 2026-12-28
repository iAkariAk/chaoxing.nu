use internal/cache.nu
use internal/errors.nu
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

# 查看或切换当前 Nu 环境的并发模式。
# 按爬取、下载、单主机上限排列，low 为 1/1/1，normal 为 3/1/32，
# fast 为 6/2/32，ultra 为 32/32/32。手动设置与预设不匹配时显示 custom。
@example '查看当前模式' { cx mode }
@example '切换到快速模式' { cx mode fast }
@example '恢复默认模式' { cx mode normal }
export def --env mode [
    name?: string@[low normal fast ultra default] # 省略时仅查看，default 等同于 normal
]: nothing -> record<mode: string, threads: int, download_jobs: int, host_threads: int> {
    if $name != null {
        let selected = if $name == 'default' { 'normal' } else { $name }
        let preset = $workers.modes | where mode == $selected | get -o 0
        if $preset == null {
            errors raise 'CX_CONFIG_ERROR 不支持的并发模式' --labels [
                (errors label '请选择 low、normal、fast 或 ultra' (metadata $name).span)
            ]
        }
        $env.CX_THREAD = $preset.threads
        $env.CX_DOWNLOAD_JOBS = $preset.download_jobs
        $env.CX_HOST_THREADS = $preset.host_threads
    }
    workers concurrency
}

# 查看当前运行配置（缓存、线程数、超时与重试参数），不访问网络。
@example '查看当前有效配置' { cx config }
export def config []: nothing -> record<version: string, mode: string, threads: int, download_jobs: int, host_threads: int, pool: bool, cache: bool, cache_ttl: duration, cache_size: int, cache_dir: string, headed: bool, default_timeout: duration, session_loaded: bool, query_web_available: bool, retries: int, retry_delay: duration, retry_max_delay: duration, retry_after_cap: duration> {
    let current = workers concurrency
    let cfg = cache settings
    let policy = net retry-policy
    let session_loaded = ($env.CX_SESSION? | describe) =~ '^record' and (
        ($env.CX_SESSION?.cookie? | is-not-empty) or (($env.CX_SESSION?.cookies? | describe) =~ '^record')
    )
    let query_web = scope commands | where name == 'query web' | is-not-empty
    {
        version: (version)
        mode: $current.mode
        threads: $current.threads
        download_jobs: $current.download_jobs
        host_threads: $current.host_threads
        pool: (net pool-enabled)
        cache: (cache enabled)
        cache_ttl: $cfg.ttl
        cache_size: $cfg.size
        cache_dir: $cfg.dir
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

# 查看磁盘索引容量、进程内和磁盘各类条目数、过期数及下载校验记录数，不访问网络。
@example '查看缓存用量' { cx cache info }
export def "cache info" []: nothing -> record { cache stats }

# 清理本地缓存，默认清除当前目录对应的进程内缓存、磁盘索引和下载摘要。不会删除下载文件或学习状态。
@example '清除过期索引' { cx cache clear --expired }
export def "cache clear" [
    --type: string@[all metadata courses chapters materials cards downloads] = 'all' # 仅清理指定类别
    --expired # 仅清理过期索引，长期保留的下载摘要不受影响
]: nothing -> record<removed: int> {
    if $type not-in [all metadata courses chapters materials cards downloads] {
        errors raise '缓存类别无效' --labels [(errors label '请选择支持的缓存类别' (metadata $type).span)]
    }
    cache purge $type $expired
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
