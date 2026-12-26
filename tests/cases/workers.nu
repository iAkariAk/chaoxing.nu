let workers_checks = {
    'worker configuration': {||
        let invalid = [
            0
            (-1)
            33
            abc
            1.2
            true
        ] | all {|x|
            try { $env.CX_THREAD = $x; workers limit | ignore; false } catch {|e| $e.msg =~ 'CX_CONFIG_ERROR' }
        }
        $env.CX_THREAD = '2'
        $invalid and (workers limit) == 2
    }
    'serial reads strictly on demand': {||
        $env.CX_THREAD = 1
        let r = 1..6 | each {|n| if $n > 2 { error make {msg: 'read ahead'} }; $n } | workers map { $in } | take 2
        $r == [1 2]
    }
    'ordered worker batches': {||
        $env.CX_THREAD = 3
        let bounded = 1..10 | each {|n| if $n > 4 { error make {msg: 'read ahead'} }; $n } | workers map {
            let n = $in
            sleep ((5 - $n) * 2ms)
            [$n $n]
        } | take 7
        $bounded == [
            1
            1
            2
            2
            3
            3
            4
        ]
    }
    'nested workers stay serial': {||
        $env.CX_THREAD = 2
        let result = [1 2] | workers map --bulk {
            1..4 | each {|n| if $n > 2 { error make {msg: 'nested read ahead'} }; $n } | workers map { $in } | take 2
        }
        $result == [1 2 1 2] and $env.CX_THREAD == 2
    }
    'worker errors propagate': {||
        $env.CX_THREAD = 2
        try {
            1..6 | workers map { let n = $in; if $n == 3 { error make {msg: 'CX_RATE_LIMITED'} }; $n } | ignore
            false
        } catch {|e| $e.msg =~ 'CX_RATE_LIMITED' }
    }
    'worker thread setting per pipeline': {||
        [1 2 4] | all {|width|
            $env.CX_THREAD = $width
            let work = 1..12 | workers map --bulk {
                let start = date now
                sleep 8ms
                {start: $start end: (date now)}
            }
            let peak = $work | each {|i| $work | where {|j| $j.start <= $i.start and $j.end > $i.start } | length } | math max
            $peak <= $width and ($work | length) == 12
        }
    }
    'parallel chapter parity': {||
        let inputs = 1..5 | each {|i| $c | upsert name ($i | into string) }
        let serial = do {
            $env.CX_THREAD = 1
            $inputs | cx course chapters --quick --collect
        }
        $env.CX_THREAD = 3
        let parallel = $inputs | cx course chapters --quick --collect
        let stream = $inputs | cx course chapters --quick
        $serial == $parallel and $parallel == $stream and ($parallel | length) == 5
    }
    'parallel card redaction': {||
        $env.CX_THREAD = 2
        let chapters = 1..4 | each {|i| $ch | merge {teacher: '__FIRST__'} }
        let out = $chapters | cx chapter cards --index 0 --redact
        ($out | length) == 4 and ($out | all {|v| $v.teacher? == '****'})
    }
}
