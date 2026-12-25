use errors.nu

# 允许从父进程继承十进制字符串，也接受 Nu 整数。
export def limit []: nothing -> int {
    let n = $env.CX_THREAD? | default 3
    let value = try {
        $n | into int
    }
    if ($n | describe) not-in [int string] or ($n | into string) !~ '^[1-9][0-9]*$' or $value == null or $value > 32 {
        errors raise 'CX_CONFIG_ERROR CX_THREAD 必须是 1 到 32 之间的整数'
    }
    $value
}

# 第一条单独交付，后续按上限分批。末尾标记只用于冲刷不足一批的输入。
def batches [width: int] {
    $in | append [null] | generate {|x pending|
        if $x == null {
            if $pending != false and ($pending | is-not-empty) { {out: $pending} } else { {} }
        } else if $pending == false {
            {out: [$x] next: []}
        } else {
            let batch = $pending | append [$x]
            if ($batch | length) == $width { {out: $batch next: []} } else { {next: $batch} }
        }
    } false
}

# 仅对独立输入并发。完整收取一批后再交付，防止多个管道阶段的线程池重叠。
def dispatch [action, width, bulk] {
    if $width == 1 {
        $in | each --flatten {|row| $row | do $action }
    } else {
        if $bulk { $in | chunks $width } else { $in | batches $width }
        | each --flatten {|batch|
            if ($batch | length) == 1 {
                $batch.0 | do $action
            } else {
                let results = $batch | par-each --keep-order --threads $width {|row|
                    $env.CX_INTERNAL_WORKER = true
                    try { {rows: ($row | do $action)} } catch {|e| {failure: $e.msg} }
                }
                $results | each --flatten {|result|
                    if 'failure' in $result { errors raise $result.failure }
                    $result.rows
                }
            }
        }
    }
}

export def map [action: closure, --bulk, --serial] {
    $in | (dispatch
        $action
        (if $serial or $env.CX_INTERNAL_WORKER? == true { 1 } else { limit })
        $bulk
    )
}
