let network_checks = {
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
        $ok503 and $oknull and $ok429 and $stop429long and $no401 and $no403 and $no_default_api_get and $no_post and $cap502
    }
}
