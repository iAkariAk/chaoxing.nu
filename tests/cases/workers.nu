let workers_checks = {
    'native chunks keep first tail and empty streams': {||
        let stop = 1..2 | each {|i| if $i > 1 { error make {msg: 'early read'} }; $i } | workers batches 64 | first
        let none = [] | workers batches 3 | collect
        let single = [false] | workers batches 1 | collect
        let many = 1..6 | workers batches 3 | collect
        $stop == [1] and $none == [] and $single == [[false]] and $many == [[1] [2 3 4] [5 6]]
    }
    'mode changes only concurrency and rejects invalid presets': {||
        $env.CX_CACHE = false
        cx mode low | ignore
        let serial = (workers download-width 8) == 1 and (workers limit) == 1 and (pacing host-limit) == 1
        let invalid = try { cx mode unknown | ignore; false } catch {|e| $e.msg =~ 'CX_CONFIG_ERROR' }
        let unchanged = (cx mode).mode == 'low' and not (cx config).cache
        cx mode ultra | ignore
        let override = (workers download-width 4) == 4
        $env.CX_THREAD = 7
        let custom = (cx mode).mode == 'custom' and $env.CX_THREAD == 7
        let reset = cx mode default
        $serial and $invalid and $unchanged and $override and $custom and $reset.mode == 'normal'
    }
    'download job configuration validates inherited values': {||
        let parsed = with-env {CX_DOWNLOAD_JOBS: '4'} { (cx mode).download_jobs == 4 }
        let rejected = with-env {CX_DOWNLOAD_JOBS: '33'} {
            try { cx config | ignore; false } catch {|e| $e.msg =~ 'CX_CONFIG_ERROR CX_DOWNLOAD_JOBS' }
        }
        $parsed and $rejected
    }
    'fatal download stops issuing work and cleans queue': {||
        let fail = try {
            1..100 | each {|n|
                if $n > 10 { error make {msg: 'read ahead'} }
                {name: file}
            } | resources save-batch 2 { error make {msg: 'CX_RATE_LIMITED'} } | ignore
            false
        } catch {|e| $e.msg =~ 'CX_RATE_LIMITED' }
        $fail and (stor open | query db 'SELECT count(*) AS n FROM cx_queue_v1' | get 0.n) == 0
    }
    'same name in separate directories can overlap': {||
        let jobs = [{dir: one name: a} {dir: two name: a}]
        let result = $jobs | resources save-batch 2 {
            let start = date now
            sleep 60ms
            {start: $start end: (date now)}
        }
        $result.0.start < $result.1.end and $result.1.start < $result.0.end
    }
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
    'profile counts concurrent requests and retries': {||
        pacing begin-profile
        let id = $env.CX_INTERNAL_TIMING
        let results = 1..24 | workers map --bulk {
            let i = $in
            pacing measure $id ($i mod 2) 1ms
            $i
        }
        let total = stor open | query db 'SELECT n, retries FROM cx_timing_v2 WHERE id=?' -p [$id] | first
        let rows = $results | pacing finish-profile $id
        $total.n == 24 and $total.retries == 12 and $rows == $results
    }
    'bulk window stays bounded and ordered': {||
        $env.CX_THREAD = 2
        let result = 1..10 | each {|n|
            if $n > 6 { error make {msg: 'read ahead'} }
            $n
        } | workers map --bulk {
            let n = $in
            if $n == 1 { sleep 10ms }
            $n
        } | take 6
        $result == [1 2 3 4 5 6]
    }
    'download groups serialize case variants and restore order': {||
        let items = [{name: a} {name: b} {name: A} {name: c} {name: a}]
        let result = $items | resources save-batch 3 {
            let start = date now
            let item = $in
            sleep 5ms
            {name: $item.name start: $start end: (date now)}
        }
        $result.name == $items.name and $result.0.end <= $result.2.start and $result.2.end <= $result.4.start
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
