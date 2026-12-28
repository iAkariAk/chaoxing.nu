use errors.nu

use pacing.nu

export const modes = [
    [mode threads download_jobs host_threads];
    [low     1  1  1]
    [normal  3  1 32]
    [fast    6  2 32]
    [ultra  32 32 32]
]

# 允许从父进程继承十进制字符串，也接受 Nu 整数。
def count-setting [name: string, n] {
    let value = try { $n | into int }
    if ($n | describe) not-in [int string] or ($n | into string) !~ '^[1-9][0-9]*$' or $value == null or $value > 32 {
        errors raise $"CX_CONFIG_ERROR ($name) 必须是 1 到 32 之间的整数"
    }
    $value
}

export def limit []: nothing -> int {
    count-setting CX_THREAD ($env.CX_THREAD? | default $modes.1.threads)
}

export def concurrency [] {
    let threads = limit
    let jobs = count-setting CX_DOWNLOAD_JOBS ($env.CX_DOWNLOAD_JOBS? | default $modes.1.download_jobs)
    let hosts = pacing host-limit
    let name = $modes | where threads == $threads and download_jobs == $jobs and host_threads == $hosts | get -o 0.mode | default custom
    {mode: $name threads: $threads download_jobs: $jobs host_threads: $hosts}
}

export def download-width [requested?: int] {
    let current = concurrency
    if $current.mode == 'low' { 1 } else { $requested | default $current.download_jobs }
}

# 首批用占位符补齐，使 chunks 只读取一个真实输入。其余批次交给 Nu 原生分块。
export def batches [width: int] {
    let pad = if $width > 1 { 1..($width - 1) | each { false } } else { [] }
    $in | prepend $pad | chunks $width | enumerate | each {|batch|
        if $batch.index > 0 { $batch.item } else if ($batch.item | length) == $width {
            [($batch.item | last)]
        }
    }
}

def parallel [action, width] {
    let results = $in | par-each --keep-order --threads $width {|row|
        $env.CX_INTERNAL_WORKER = true
        try { {rows: ($row | do $action)} } catch {|e| {failure: $e.msg} }
    }
    $results | each --flatten {|result|
        if 'failure' in $result { errors raise $result.failure }
        $result.rows
    }
}

# 仅对独立输入并发。完整收取一批后再交付，防止多个管道阶段的线程池重叠。
export def dispatch [action, width, bulk, --ready] {
    if $width == 1 {
        $in | each --flatten {|row| $row | do $action }
    } else if $ready {
        $in | parallel $action $width
    } else {
        # 已收集的批量输入允许线程继续领取后续任务。流式输入仍只预读一批。
        if $bulk { $in | chunks ($width * 3) } else { $in | batches $width }
        | each --flatten {|batch|
            if ($batch | length) == 1 {
                $batch.0 | do $action
            } else {
                $batch | parallel $action $width
            }
        }
    }
}

export def map [action: closure, --bulk, --serial, --ready] {
    $in | (dispatch --ready=$ready
        $action
        (if $serial or $env.CX_INTERNAL_WORKER? == true { 1 } else { limit })
        $bulk
    )
}
