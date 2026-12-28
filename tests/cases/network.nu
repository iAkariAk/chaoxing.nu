let network_checks = {
    'metadata reuse respects distinct file names': {||
        let files = [{object_id: a} {object_id: a name: 'local.PDF' extension: 'pdf'} {object_id: a name: 'a'}]
        let rows = $files | resources resolve-rows {|id| {name: 'demo.MP4' raw: {secret: true} size: 10b} } false
        $rows.extension == [mp4 pdf mp4] and $rows.name == ['demo.MP4' 'local.PDF' 'demo.MP4'] and ($rows | all {|r| 'raw' not-in $r})
    }
    'pool bounds worker count and flushes full and partial batches': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        $env.CX_THREAD = 3
        $env.CX_FIXTURE_BATCH = true
        stor open | query db 'CREATE TABLE fixture_pool (worker INTEGER PRIMARY KEY)' | ignore
        pacing begin-profile
        let rows = $c | cx course resources --source chapter --quick --resolve --collect
        let workers = stor open | query db 'SELECT count(*) AS n FROM fixture_pool' | get 0.n
        let times = stor open | query db 'SELECT * FROM cx_timing_v2 WHERE id=?' -p [$env.CX_INTERNAL_TIMING] | first
        let n = cx cache info | get entries | where kind == metadata | get 0.n
        $env.CX_FIXTURE_NO_REQUESTS = true
        let saved = $rows | cx resource summaries --collect
        ($workers in 1..3) and $n == 70 and ($saved | length) == 70 and $saved.0.object_id == obj1 and $saved.69.object_id == obj70 and (
            $times.tasks == 73 and $times.n == 74 and $times.cache_ns > 0 and $times.parse_ns > 0 and $times.dispatch_ns > 0 and $times.wait_ns > 0
        )
    }
    'chapter progress is fresh on a layout hit': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        let stamp = {||
            stor open | query db "SELECT stamp FROM cx_memory_v1 WHERE root=? AND kind='chapters'" -p [($env.CX_CACHE_DIR | path expand | hash sha256)] | get 0.stamp
        }
        let before = $c | cx course chapters --quick --collect
        let saved = do $stamp
        $env.CX_FIXTURE_STUDY = 'done'
        let after = $c | cx course chapters --quick --collect
        $before.0.unfinished == 1 and $after.0.unfinished == 0 and $saved == (do $stamp)
    }
    'summary no-cache fetches duplicates and leaves no index': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        $env.CX_FIXTURE_OBJECT_COUNT = ($dir | path join (random uuid))
        $env.CX_THREAD = 1
        let rows = [obj obj] | wrap object_id | cx resource summaries --collect --no-cache
        $rows.size == [1234b 1234b] and (open -r $env.CX_FIXTURE_OBJECT_COUNT) == 'xx' and (cx cache info | get entries | is-empty)
    }
    'queued directories restore depth first order': {||
        $env.CX_FIXTURE_TREE = true
        $env.CX_THREAD = 3
        let rows = $c | cx course resources --quick --collect
        let stream = $c | cx course resources --quick | collect
        $rows == $stream and ($rows | first 3 | get name) == [First.pdf Second.pdf Third.pdf]
    }
    'queued chapters reuse fallback': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        $env.CX_FIXTURE_STUDY = 'many'
        $env.CX_THREAD = 3
        $env.CX_FIXTURE_OLD_ROUTE = ($dir | path join (random uuid))
        let rows = $c | cx course resources --quick --collect --source chapter
        ($rows | length) == 20 and (open -r $env.CX_FIXTURE_OLD_ROUTE | str length) <= 3
    }
    'failed queue drains in flight requests': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let failed = try { $c | cx course resources --quick --collect | ignore; false } catch { true }
        $failed and (stor open | query db 'SELECT count(*) AS n FROM cx_slots_v1' | get 0.n) == 0
    }
    'summary table handles duplicates stream stop and hits': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        let rows = [obj sheet obj] | wrap object_id
        let first = $rows | cx resource summaries --collect
        $env.CX_FIXTURE_NO_REQUESTS = true
        let next = $rows | cx resource summaries --collect
        let one = 1..2 | each {|i| if $i > 1 { error make {msg: 'unexpected read'} }; {object_id: obj} } | cx resource summaries | first
        let empty = [] | cx resource summaries --collect
        $one == $first.0 and $first == $next and $next.object_id == [obj sheet obj] and ($empty | is-empty)
    }
    'course supplement cache respects session refresh and bypass': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        let requests = {|action|
            pacing begin-profile
            do $action | ignore
            stor open | query db 'DELETE FROM cx_timing_v2 WHERE id=? RETURNING n' -p [$env.CX_INTERNAL_TIMING] | get 0.n
        }
        let cold = do $requests { cx courses --collect }
        let warm = do $requests { cx courses --collect }
        let bypass = do $requests { cx courses --collect --no-cache }
        let refresh = do $requests { cx courses --collect --refresh }
        let other = with-env {CX_FIXTURE_ALLOW_COOKIE: true} { do $requests { cx courses --collect --session {cookie: 'other'} } }
        cx cache clear --type courses | ignore
        let cleared = do $requests { cx courses --collect }
        $cold == ($warm + 1) and $bypass == $cold and $refresh == $cold and $other == $cold and $cleared == $cold
    }
    'overlapping chapter batches preserve order and refresh layout': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        $env.CX_THREAD = 3
        $env.CX_FIXTURE_STUDY = 'many'
        let a = $c | cx course resources --quick --source chapter --resolve --collect
        let b = $c | cx course resources --quick --source chapter --resolve | collect
        let ram = cx cache info | get memory.kind
        $env.CX_FIXTURE_STUDY = 'rich'
        let changed = $c | cx course chapters --quick --collect
        cx cache clear --type chapters | ignore
        ($a | length) == 20 and $a == $b and 'chapters' in $ram and ($changed | length) == 2 and 'chapters' not-in (cx cache info | get memory.kind)
    }
    'summary batch flushes remainder': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        $env.CX_THREAD = 3
        let n = 1..70 | each {|i| {object_id: ($i | into string)} } | resources resolve-rows {|id| {name: $id size: 10b} } false --session {cookie: synthetic} | length
        let count = cx cache info | get entries.0.n
        cx cache clear | ignore
        $n == 70 and $count == 70
    }
    'pool defaults, overrides and nested requests': {||
        let initial = (cx config).pool
        let normal = with-env {CX_EXPECT_POOL: true} { $c | cx course resources --quick --resolve --collect }
        let off = with-env {CX_EXPECT_POOL: false} { $c | cx course resources --quick --resolve --no-pool --collect }
        let disabled = with-env {CX_POOL: 'off' CX_EXPECT_POOL: false} { $c | cx course resources --quick --resolve --collect }
        let enabled = with-env {CX_POOL: false CX_EXPECT_POOL: true} { $c | cx course resources --quick --resolve --pool --collect }
        $initial and $normal == $off and $off == $disabled and $normal == $enabled and $env.CX_INTERNAL_POOL? == null
    }
    'pool errors and course list parity': {||
        let invalid = with-env {CX_POOL: 'private-value'} {
            try { cx config | ignore; false } catch {|e| $e.msg =~ 'CX_CONFIG_ERROR CX_POOL' and $e.msg !~ 'private-value' }
        }
        let conflict = try { cx courses --pool --no-pool | ignore; false } catch {|e| $e.msg =~ 'CX_CONFIG_ERROR' }
        let ordinary = cx courses | collect
        let collected = cx courses --collect
        let quick = cx courses --quick --collect
        $invalid and $conflict and $collected == $ordinary and $quick.course_id == $ordinary.course_id
    }
    'configuration rejects invalid cache and host limits': {||
        [{CX_CACHE_SIZE: 0} {CX_CACHE_TTL: '0sec'} {CX_CACHE_DIR: ''} {CX_HOST_THREADS: 33}] | all {|cfg|
            with-env $cfg {
                try { cx config | ignore; false } catch {|e| $e.msg =~ 'CX_CONFIG_ERROR' }
            }
        }
    }
    'cache lookup evicts oldest and preserves case': {||
        $env.CX_CACHE_SIZE = 2
        $env.CX_THREAD = 1
        let result = [a A a b a] | wrap object_id | resources resolve-rows {|id| {name: (random uuid)} } false
        $result.0.name == $result.2.name and $result.0.name != $result.1.name and $result.0.name != $result.4.name
    }
    'pending resolved resource uses new key when metadata supplies size': {||
        let output = $dir | path join (random uuid)
        let first = $c | cx course resources --quick --pending $output --resolve --source chapter --collect
        let done = $first | upsert download_url 'https://example.invalid/synthetic.bin' | cx download --incremental -o $output
        let pending = $c | cx course resources --quick --pending $output --resolve --source chapter --fast --collect
        ($first | length) == 1 and $done.0.status == 'saved' and ($pending | is-empty)
    }
    'download and url lookup deduplicate without leaking temporary urls': {||
        let counter = $dir | path join (random uuid)
        $env.CX_FIXTURE_OBJECT_COUNT = $counter
        let rows = 1..6 | each {|i| {object_id: obj path: ($i | into string)} }
        let urls = $rows | cx download url --collect
        let saved = $rows | cx download --jobs 3 -o ($dir | path join (random uuid))
        ($urls | length) == 6 and ($saved | length) == 6 and ($saved | all {|r| $r.status == 'failed'}) and (open -r $counter) == 'xx'
    }
    'summary cache persists numeric fields only and refresh bypasses': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        let full = cx resource metadata obj
        $env.CX_FIXTURE_NO_REQUESTS = true
        let summary = cx resource metadata obj --summary
        let miss = try { cx resource metadata obj --summary --refresh | ignore; false } catch { true }
        let other = try { cx resource metadata obj --summary --session {cookie: 'unrelated'} | ignore; false } catch { true }
        let payload = open ($env.CX_CACHE_DIR | path join cx-index-v1.sqlite) | query db 'SELECT payload FROM cx_entries' | get 0.payload | from nuon
        $summary.size == $full.size and $summary.duration == $full.duration and $miss and $other and ($payload | columns | sort) == [duration size] and 'download_url' not-in $summary
    }
    'cache capacity expiry and clearing exclude unrelated files': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        $env.CX_CACHE_SIZE = 1
        cx resource metadata obj | ignore
        cx resource metadata sheet | ignore
        let before = cx cache info
        let folder = $env.CX_CACHE_DIR | path join downloads
        mkdir $folder
        let keep = $folder | path join 'mine.sha256'
        'sample' | save -r $keep
        $env.CX_CACHE_TTL = 1ns
        let removed = cx cache clear --expired
        cx cache clear | ignore
        $before.entries.0.n == 1 and $removed.removed == 1 and ($keep | path exists)
    }
    'per host pressure and slot release': {||
        $env.CX_HOST_THREADS = 4
        pacing limited 'one.invalid'
        let pressure = (pacing width 4 'one.invalid') == 1 and (pacing width 4 'two.invalid') == 4
        try { pacing request 'https://one.invalid' { error make {msg: 'test'} } } catch { null }
        let active = stor open | query db 'SELECT count(*) AS n FROM cx_slots_v1' | get 0.n
        let rows = 1..6 | par-each --threads 3 {
            pacing request 'https://one.invalid' {
                let start = date now
                sleep 3ms
                {start: $start end: (date now)}
            }
        }
        $pressure and $active == 0 and ($rows | length) == 6 and ($rows | all {|row| ($rows | where {|other| $other.start < $row.end and $other.end > $row.start } | length) == 1 })
    }
    'download pipeline starts before input ends and groups by path': {||
        let output = $dir | path join (random uuid)
        let rows = 1..6 | each {|n|
            if $n == 4 and not ($output | path join '1' 'sample.bin' | path exists) { error make {msg: 'upstream drained'} }
            {path: ($n | into string) name: 'sample.bin' download_url: 'https://example.invalid/synthetic.bin'}
        } | cx download -o $output --jobs 1 --incremental
        let again = $rows | each {|r| $r.file | path dirname | path basename } | each {|part|
            {path: $part name: 'sample.bin' download_url: 'https://example.invalid/synthetic.bin'}
        } | cx download -o $output --jobs 3 --incremental --fast
        ($rows | length) == 6 and ($rows | all {|r| $r.status == 'saved'}) and ($again | all {|r| $r.status == 'skipped'})
    }
    'cache config defaults and validation': {||
        let initial = (cx config).cache
        let off = [false 'false' 'OFF' 0] | all {|value| with-env {CX_CACHE: $value} { not (cx config).cache } }
        let bad = with-env {CX_CACHE: 'invalid-private'} {
            try { cx config | ignore; false } catch {|e| $e.msg =~ 'CX_CONFIG_ERROR CX_CACHE' and $e.msg !~ 'invalid-private' }
        }
        $initial and $off and $bad and (cx config).cache
    }
    'disabled metadata cache bypasses repeated ids': {||
        $env.CX_CACHE = false
        let rows = [{object_id: a} {object_id: a} {object_id: a} {data_id: x}]
        let result = $rows | resources resolve-rows {|id| {name: (random uuid)} } false
        let first = 1..4 | each {|i|
            if $i > 1 { error make {msg: 'read ahead'} }
            $rows.0
        } | resources resolve-rows {|id| {name: $id} } false | first
        $first.name == 'a' and ($result | first 3 | get name | uniq | length) == 3 and $result.3 == $rows.3
    }
    'ordinary downloads cache by default and opt out locally': {||
        let output = $dir | path join (random uuid)
        let file = {name: 'default.bin' object_id: sample download_url: 'https://example.invalid/synthetic.bin'}
        let uncached = $file | update name 'uncached.bin'
        let one = $file | cx download -o $output | get 0.status
        let two = $uncached | cx download -o $output --no-cache | get 0.status
        let check = [$file $uncached] | cx download -o $output --incremental | get status
        let blocked = with-env {CX_CACHE: false} {
            try { $file | cx download -o $output --incremental --force | ignore; false } catch {|e| $e.msg =~ 'CX_CONFIG_ERROR' }
        }
        let pending = try { $c | cx course resources --no-cache --pending $output | ignore; false } catch {|e| $e.msg =~ 'CX_CONFIG_ERROR' }
        $one == 'saved' and $two == 'saved' and $check == [skipped failed] and $blocked and $pending and (cx config).cache
    }
    'rate limit reduces concurrency then restores it': {||
        pacing limited
        let first = pacing width 6
        let after = {|elapsed|
            stor open | query db "UPDATE cx_route_v1 SET stamp = ? WHERE k = 'pressure'" -p [((date now) - $elapsed | into int)] | ignore
            pacing width 6
        }
        let reduced = do $after 15sec
        let restored = do $after 31sec
        [$first $reduced $restored] == [1 3 6]
    }
    'resource lookup deduplicates across batches and preserves rows': {||
        $env.CX_THREAD = 3
        let rows = [{object_id: a path: one} {object_id: b} {object_id: a path: two} {object_id: b} {data_id: c}]
        let result = $rows | resources resolve-rows {|id| {name: (random uuid) raw: {}} } false
        ($result | length) == 5 and $result.0.name == $result.2.name and $result.0.name != $result.1.name and $result.1.name == $result.3.name and $result.2.path == 'two' and $result.4 == $rows.4 and 'raw' not-in $result.0
    }
    'resource lookup retries failures and stops on demand': {||
        $env.CX_THREAD = 2
        let marker = $dir | path join (random uuid)
        let lookup = {|id|
            if not ($marker | path exists) {
                'attempt' | save $marker
                error make {msg: 'temporary'}
            }
            {name: 'ok'}
        }
        let row = {object_id: a}
        let result = [$row $row] | resources resolve-rows $lookup false
        let first_only = 1..4 | each {|n|
            if $n > 1 { error make {msg: 'read ahead'} }
            $row
        } | resources resolve-rows $lookup false | first
        $result.0.error == 'temporary' and $result.1.name == 'ok' and $first_only.name == 'ok'
    }
    'resource lookup propagates fatal errors': {||
        try {
            [{object_id: a}] | resources resolve-rows {|id| error make {msg: 'CX_RATE_LIMITED'} } false | ignore
            false
        } catch {|e| $e.msg =~ 'CX_RATE_LIMITED' }
    }
    'incremental resources exclude only verified local files': {||
        let output = $dir | path join (random uuid)
        let rows = $c | cx course resources --quick --source chapter --collect
        let saved = $rows | upsert download_url 'https://example.invalid/synthetic.bin' | upsert downloadable true | cx download -o $output --incremental
        let remaining = $c | cx course resources --quick --source chapter --pending $output --collect
        'broken' | save -rf $saved.0.file
        let changed = $c | cx course resources --quick --source chapter --pending $output
        $saved.0.status == 'saved' and ($remaining | is-empty) and ($changed | length) == 1
    }
    'incremental download checks content and isolates identities': {||
        let file = {name: 'synthetic.bin' object_id: 'sample' download_url: 'https://example.invalid/synthetic.bin'}
        let dest = $dir | path join $file.name
        let run = {|row| $row | cx download --incremental -o $dir | get 0.status }
        let first = do $run $file
        let second = do $run ($file | reject download_url)
        let other = do $run ($file | update object_id 'different')
        'broken' | save -rf $dest
        let damaged = do $run $file
        let fixed = $file | cx download --incremental --force -o $dir | get 0.status
        let repeat = $file | cx download --incremental --force -o $dir | get 0.status
        [$first $second $other $damaged $fixed $repeat] == [saved skipped failed failed saved skipped] and (open -r $dest) == 'sample'
    }
    'parallel download preserves status order': {||
        let rows = [{name: 'offline.nu' data_id: x} {name: 'blocked.bin' download_url: 'https://example.invalid/blocked.bin'}]
        let result = $rows | cx download -o $dir --jobs 2 --profile
        let duplicates = [$rows.0 $rows.0] | cx download -o $dir --jobs 2
        $result.status == [skipped failed] and $result.1.error == 'CX_TEST_DOWNLOAD_BLOCKED' and $duplicates.status == [skipped skipped]
    }
    'quick resolved resources': {||
        let rows = $c | cx course resources --quick --resolve --collect
        let profiled = $c | cx course resources --quick --resolve --profile --pool
        let fresh = $c | cx course resources --quick --resolve --no-cache --collect
        $rows.source == [material chapter] and $fresh == $rows and $rows.1.downloadable == true and $profiled == $rows and $env.CX_INTERNAL_TIMING? == null
    }
    'offline blocks QR login': {||
        try {
            cx session login | ignore
            false
        } catch {|e| $e.msg == 'CX_TEST_LOGIN_BLOCKED' }
    }
    'offline blocks file transfer': {||
        let file = {name: 'blocked.bin' download_url: 'https://example.invalid/blocked.bin'}
        let result = $file | cx download -o $dir --retry 0 | first
        $result.status == 'failed' and $result.error? == 'CX_TEST_DOWNLOAD_BLOCKED' and (not ($dir | path join $file.name | path exists))
    }
    'retry policy transient and non-retryable': {||
        $env.CX_RETRY = 2
        $env.CX_RETRY_DELAY = 0sec
        let counter = $dir | path join 'retry-count.txt'
        $env.CX_RETRY_COUNTER_FILE = $counter
        let reset = {||
            '0' | save -f $counter
        }
        let read_count = {||
            open -r $counter | str trim | into int
        }
        do $reset
        let ok503 = (
            cx api get --retry $"($base)/retry-test?mode=transient-503"
            | from json
            | get ok
        ) == true and (do $read_count) == 2
        do $reset
        let oknull = (
            cx api get --retry $"($base)/retry-test?mode=transient-null"
            | from json
            | get ok
        ) == true and (do $read_count) == 2
        do $reset
        let ok429 = (
            cx api get --retry $"($base)/retry-test?mode=retry-429"
            | from json
            | get ok
        ) == true and (do $read_count) == 2
        do $reset
        let throttled = (pacing width 4 'mooc1.chaoxing.com') == 1
        let stop429long = (
            try {
                cx api get --retry $"($base)/retry-test?mode=retry-429-long"
                | ignore
                false
            } catch {|e|
                $e.msg =~ 'CX_RATE_LIMITED'
            }
        ) and (do $read_count) == 1
        do $reset
        let no401 = (
            try {
                cx api get --retry $"($base)/retry-test?mode=auth-401"
                | ignore
                false
            } catch {|e|
                $e.msg =~ 'CX_AUTH_EXPIRED'
            }
        ) and (do $read_count) == 1
        do $reset
        let no403 = (
            try {
                cx api get --retry $"($base)/retry-test?mode=perm-403"
                | ignore
                false
            } catch {|e|
                $e.msg =~ 'CX_PERMISSION_DENIED'
            }
        ) and (do $read_count) == 1
        do $reset
        let no_default_api_get = (
            try {
                cx api get $"($base)/retry-test?mode=transient-503"
                | ignore
                false
            } catch {|e|
                $e.msg =~ 'HTTP 503'
            }
        ) and (do $read_count) == 1
        do $reset
        let no_post = (
            try {
                cx api post $"($base)/retry-test?mode=transient-503" {}
                | ignore
                false
            } catch {|e|
                $e.msg =~ 'HTTP 503'
            }
        ) and (do $read_count) == 1
        do $reset
        let cap502 = (
            try {
                cx api get --retry $"($base)/retry-test?mode=always-502"
                | ignore
                false
            } catch {|e|
                $e.msg =~ 'HTTP 502'
            }
        ) and (do $read_count) == 3
        $ok503 and $oknull and $ok429 and $throttled and $stop429long and $no401 and $no403 and $no_default_api_get and $no_post and $cap502
    }
}
