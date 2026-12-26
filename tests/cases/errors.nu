let errors_checks = {
    'retry by code only': {||
        let info = {msg: CX_RATE_LIMITED} | cx error info
        expect-flag retryable $info.retryable? true
    }
    'retry by status only': {||
        [408 429 500 502 503 504] | all {|status|
            let info = {msg: $"HTTP ($status)"} | cx error info
            expect-flag retryable $info.retryable? true
        }
    }
    'reject permanent errors': {||
        ['HTTP 403' 'HTTP 404' 'HTTP 501' 'unknown'] | all {|msg|
            let info = {msg: $msg} | cx error info
            expect-flag retryable $info.retryable? false
        }
    }
    'target pipelines end to end': {||
        let p1 = cx courses | first | cx course chapters --quick | cx chapter content | cx extract images | take 5 | collect
        let p2 = cx courses | first | cx course chapters --quick | cx chapter content | cx render markdown | first
        let p3 = cx courses | first | cx course search 'Intro' --full-text | take 3 | collect
        let p4 = cx courses | first | cx course export --format markdown | first
        let p5 = [
            {
                kind: 'homework'
                course_id: '001'
                class_id: '002'
                work_id: 'w1'
                name: 'Demo'
                deadline: ('2026-01-10T12:00:00Z' | into datetime)
            }
        ] | where deadline? != null | cx calendar export
        let p6 = cx config
        (
            ($p1 | describe) =~ '^(list|table)' and ($p2 | describe) == 'string' and ($p3 | length) >= 1 and ($p4.path | str ends-with '.md') and ($p5 | str contains 'BEGIN:VEVENT') and $p6.session_loaded == true
        )
    }
    'rich error boundaries and categories': {||
        let fail_msg = {|code|
            try {
                do $code | ignore
                ''
            } catch {|e| $e.msg }
        }
        let d_neg = (do $fail_msg {|| cx drive tree --max-depth (-1) --collect }) =~ '最大递归深度需在 0 到 50 之间'
        let d_51 = (do $fail_msg {|| cx drive tree --max-depth 51 --collect }) =~ '最大递归深度需在 0 到 50 之间'
        let d_0 = (cx drive tree --folder loop --max-depth 0 --collect | length) >= 1
        let d_50 = (cx drive tree --folder loop --max-depth 50 --collect | length) == 2
        let d_def = (cx drive tree --folder loop --collect | length) == 2
        let n_neg = (do $fail_msg {|| cx drive search 'a' --max-depth (-1) --collect }) =~ '最大递归深度需在 0 到 50 之间'
        let n_51 = (do $fail_msg {|| cx drive search 'a' --max-depth 51 --collect }) =~ '最大递归深度需在 0 到 50 之间'
        let n_0 = (
            cx drive search 'cycledoc' --folder loop --max-depth 0 --collect
            | describe
        ) =~ '^(list|table)'
        let n_50 = (
            cx drive search 'cycledoc' --folder loop --max-depth 50 --collect
            | length
        ) == 1
        let n_def = (cx drive search 'cycledoc' --folder loop --collect | length) == 1
        let c_search = (do $fail_msg {|| cx search '  ' --collect }) =~ 'CX_UNSUPPORTED'
        let c_only = (do $fail_msg {|| cx search 'a' --only bad --collect }) =~ 'CX_UNSUPPORTED'
        let c_week = (
            do $fail_msg {||
                [] | cx calendar export --week-start 2026-03-03
            }
        ) =~ 'CX_UNSUPPORTED'
        let c_cards = (
            do $fail_msg {||
                $ch | cx chapter cards --index 0 --indexes [1] --collect
            }
        ) =~ '不能同时指定 --index 和 --indexes'
        let c_idx = (
            do $fail_msg {||
                $ch | cx chapter cards --indexes [0 (-1) 2] --collect
            }
        ) =~ '卡片索引不能为负数'
        let c_hw = (
            do $fail_msg {||
                {url: $"($base)/work-detail"}
                | cx homework detail --format markdown --raw --collect
            }
        ) =~ 'Markdown 格式不能与 --raw 或 --full 一起使用'
        let c_notes = (do $fail_msg {|| cx notes --recursive --full --page 2 --collect }) =~ '递归笔记需要从第一页读取解析结果'
        let c_dl = (
            do $fail_msg {||
                {object_id: 'obj'} | cx download --conflict bad --retry (-1)
            }
        ) =~ '请检查 --conflict 或 --retry'
        let c_perm = (
            do $fail_msg {|| cx exam detail --url $"($base)/detail-permission" --collect }
        ) =~ 'CX_PERMISSION_DENIED'
        let c_parse = (
            do $fail_msg {|| cx drive detail --url $"($base)/detail-shell" --collect }
        ) =~ 'CX_PARSE_ERROR'
        (
            $d_neg and $d_51 and $d_0 and $d_50 and $d_def and
            $n_neg and $n_51 and $n_0 and $n_50 and $n_def and
            $c_search and $c_only and $c_week and $c_cards and $c_idx and
            $c_hw and $c_notes and $c_dl and $c_perm and $c_parse
        )
    }
    'rich error subprocess rendering': {||
        let run_err = {|script|
            do {
                cd $dir
                with-env {NO_COLOR: '1'} {
                    ^$nu.current-exe -c $script | complete
                }
            }
        }
        let flat = {|s|
            $s | str replace -a "\r\n" "" | str replace -a "\n" ""
        }
        let load = "use cx; {cookie: '_uid=__ACCOUNT__'} | cx load; "
        let r_single = do $run_err $"($load)cx drive tree --max-depth 51"
        let s_single = do $flat $r_single.stderr
        let ok_single = (
            $r_single.exit_code != 0 and
            ($s_single | str contains '最大递归深度需在 0 到 50 之间') and
            ($s_single | str contains '--max-depth 51') and
            ($s_single | str contains '请输入 0 到 50 之间的整数')
        )
        let r_res = do $run_err $"($load)cx resource metadata 'bad!id'"
        let s_res = do $flat $r_res.stderr
        let ok_res = (
            $r_res.exit_code != 0 and
            ($s_res | str contains 'bad!id') and
            ($s_res | str contains 'object_id 只能包含字母、数字、下划线和连字符') and
            (not ($s_res | str contains 'resources.nu'))
        )
        let r_multi = do $run_err $"($load)cx notes --recursive --full --page 2"
        let s_multi = do $flat $r_multi.stderr
        let ok_multi = (
            $r_multi.exit_code != 0 and
            ($s_multi | str contains '--recursive') and
            ($s_multi | str contains '--full') and
            ($s_multi | str contains '--page 2') and
            ($s_multi | str contains '递归模式必须从第 1 页开始') and
            ($s_multi | str contains '不能与 --recursive 同时使用')
        )
        let r_dl = do $run_err $"($load){object_id: 'x'} | cx download --conflict bad --retry -1"
        let s_dl = do $flat $r_dl.stderr
        let ok_dl = (
            $r_dl.exit_code != 0 and
            ($s_dl | str contains '--conflict bad') and
            ($s_dl | str contains '--retry -1') and
            ($s_dl | str contains '可选 skip、overwrite、rename 或 error') and
            ($s_dl | str contains '重试次数不能小于 0')
        )
        let r_elem = do $run_err $"($load){course_id: 1, class_id: 2, chapter_id: 3} | cx chapter cards --indexes [0, -1, 2]"
        let s_elem = do $flat $r_elem.stderr
        let ok_elem = (
            $r_elem.exit_code != 0 and
            ($s_elem | str contains '[0, -1, 2]') and
            ($s_elem | str contains '索引不能小于 0')
        )
        let r_page = do $run_err $"($load)cx homework --page 0"
        let s_page = do $flat $r_page.stderr
        let ok_page = (
            $r_page.exit_code != 0 and
            ($s_page | str contains '--page 0') and
            ($s_page | str contains '请输入 1 到 500 之间的整数')
        )
        let r_unspanned = do $run_err "use cx; cx drive tree"
        let s_unspanned = do $flat $r_unspanned.stderr
        let ok_unspanned = (
            $r_unspanned.exit_code != 0 and
            ($s_unspanned | str contains '未提供学习通会话') and
            ($s_unspanned | str contains 'help:') and
            (not ($s_unspanned | str contains 'errors.nu')) and
            (not ($s_unspanned | str contains 'session.nu'))
        )
        let bad_url = $base | str replace 'https://' 'http://'
        let r_url = do $run_err $"($load)cx api get '($bad_url)/test'"
        let s_url = do $flat $r_url.stderr
        let ok_url = (
            $r_url.exit_code != 0 and
            ($s_url | str contains 'CX_UNSUPPORTED') and
            ($s_url | str contains $bad_url) and
            ($s_url | str contains 'session.hosts')
        )
        let r_timeout = do $run_err $"($load)cx api get '($base)/test' --timeout 0sec"
        let s_timeout = do $flat $r_timeout.stderr
        let ok_timeout = (
            $r_timeout.exit_code != 0 and
            ($s_timeout | str contains '超时时间必须大于 0sec') and
            ($s_timeout | str contains '--timeout 0sec') and
            ($s_timeout | str contains '请设置大于 0sec 的超时时间')
        )
        $ok_single and $ok_res and $ok_multi and $ok_dl and $ok_elem and $ok_page and $ok_unspanned and $ok_url and $ok_timeout
    }
    'rich error privacy and no secret leak': {||
        let secret = 'CX_SYNTH_SECRET_TOKEN_98765'
        let check_clean = {|res, expected|
            let err = $res.stderr | str replace -a "\r\n" "" | str replace -a "\n" ""
            (
                $res.exit_code != 0 and
                ($err | str contains $expected) and
                (not ($res.stderr | str contains $secret)) and
                (not ($res.stdout | str contains $secret))
            )
        }
        let r1 = do {
            cd $dir
            with-env {NO_COLOR: '1'} {
                ^$nu.current-exe -c $"use cx; cx drive tree --max-depth 51 --session {cookie: '($secret)'}" | complete
            }
        }
        let r2 = do {
            cd $dir
            with-env {NO_COLOR: '1'} {
                ^$nu.current-exe -c $"use cx; cx notes --recursive --full --page 2 --session {cookie: '($secret)'}" | complete
            }
        }
        let r3 = do {
            cd $dir
            with-env {NO_COLOR: '1', CX_RETRY: $secret} {
                ^$nu.current-exe -c "use cx; cx config" | complete
            }
        }
        let r4 = do {
            cd $dir
            with-env {NO_COLOR: '1'} {
                ^$nu.current-exe -c $"use cx/internal/errors.nu; try { error make {msg: '($secret)'} } catch { errors raise 'CX_PARSE_ERROR 安全摘要' }" | complete
            }
        }
        (
            (do $check_clean $r1 '最大递归深度需在 0 到 50 之间') and
            (do $check_clean $r2 '递归笔记需要从第一页读取解析结果') and
            (do $check_clean $r3 'CX_RETRY') and
            (do $check_clean $r4 'CX_PARSE_ERROR 安全摘要')
        )
    }
    'rich error stream laziness and error page': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let s1 = cx drive tree | describe --no-collect
        let s2 = cx notebook tree | describe --no-collect
        let s3 = cx notes | describe --no-collect
        let s4 = $c | cx course resources | describe --no-collect
        let s5 = $ch | cx chapter cards | describe --no-collect
        let s6 = cx homework | describe --no-collect
        let s7 = cx search 'Demo' | describe --no-collect
        $env.CX_FIXTURE_NO_REQUESTS = null
        let url = $"($base)/notices-test?mode=same"
        $env.CX_FIXTURE_FIRST_ONLY = true
        let first_ok = (cx notices --url $url --all | first | get name) == 'Same'
        let second_err = try {
            cx notices --url $url --all | collect | ignore
            false
        } catch {|e|
            $e.msg =~ 'Unexpected second request'
        }
        $env.CX_FIXTURE_FIRST_ONLY = null
        let collect_ok = (cx drive tree --folder loop --collect | length) == 2
        let perm_err = try {
            cx discussion replies --url $"($base)/detail-permission" | collect | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_PERMISSION_DENIED'
        }
        (
            $s1 == 'stream' and $s2 == 'stream' and $s3 == 'stream' and $s4 == 'stream' and
            $s5 == 'stream' and $s6 == 'stream' and $s7 == 'stream' and
            $first_ok and $second_err and $collect_ok and $perm_err
        )
    }
}
