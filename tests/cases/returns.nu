let returns_checks = {
    'return contract single vs batch dispatch': {||
        let v_rec = 'obj' | cx video
        let v_rec_c = 'obj' | cx video --collect
        let v_one_s = [
            {object_id: 'obj'}
        ] | cx video | describe --no-collect
        let v_one_c = [
            {object_id: 'obj'}
        ] | cx video --collect
        let v_lazy = (
            1..3
            | each {|i| if $i > 1 { error make {msg: 'read ahead'} }; {object_id: 'obj'} }
            | cx video
            | first
        )
        let u_rec = {object_id: 'obj'} | cx download url
        let u_rec_c = {object_id: 'obj'} | cx download url --collect
        let u_one_c = [
            {object_id: 'obj'}
        ] | cx download url --collect
        let p_rec = $c | cx course progress
        let p_one_c = [$c] | cx course progress --collect
        let r_rec = {name: 'Demo', text: 'uid=__NESTED__'} | cx render markdown --redact
        let r_one = [
            {name: 'Demo', text: 'Body'}
        ] | cx render markdown
        let hw_md = (
            {url: $"($base)/work-detail"}
            | cx homework detail --format markdown --redact --session {cookie: '_uid=__ACCOUNT__' name: '__PERSON__' school: '__SCHOOL__'}
        )
        let hw_one_c = [
            {url: $"($base)/work-detail"}
        ] | cx homework detail --format markdown --collect
        (
            ($v_rec | describe --no-collect) =~ '^record' and
            ($v_rec_c | describe --no-collect) =~ '^record' and
            $v_one_s == 'stream' and
            ($v_one_c | describe --no-collect) =~ '^(table|list)' and ($v_one_c | length) == 1 and
            $v_lazy.duration == 92sec and
            ($u_rec | describe --no-collect) == 'string' and
            ($u_rec_c | describe --no-collect) == 'string' and
            ($u_one_c | describe --no-collect) =~ '^list' and ($u_one_c | length) == 1 and
            ($p_rec | describe --no-collect) =~ '^record' and
            ($p_one_c | describe --no-collect) =~ '^(table|list)' and ($p_one_c | length) == 1 and
            ($r_rec | describe --no-collect) == 'string' and ($r_rec | str contains 'uid=\*\*\*\*\*') and (not ($r_rec | str contains '__NESTED__')) and
            ($r_one | describe --no-collect) =~ '^list' and ($r_one | length) == 1 and
            ($hw_md | describe --no-collect) == 'string' and (not ($hw_md | str contains '__PERSON__')) and
            ($hw_one_c | describe --no-collect) =~ '^list' and ($hw_one_c | length) == 1
        )
    }
    'return contract chapter content four cases': {||
        let single_c = $ch | cx chapter content --collect
        let one_row_c = [$ch] | cx chapter content --collect
        let two_cards = $ch | cx chapter cards --collect
        let merged_c = $two_cards | cx chapter content --collect
        let batch_s = [$ch] | cx chapter content | describe --no-collect
        (
            ($single_c | describe --no-collect) =~ '^record' and
            ($one_row_c | describe --no-collect) =~ '^(table|list)' and ($one_row_c | length) == 1 and
            ($merged_c | describe --no-collect) =~ '^(table|list)' and ($merged_c | length) == 1 and $merged_c.0.cards.index == [0 1] and
            $batch_s == 'stream'
        )
    }
    'return contract mode dependent and raw responses': {||
        $env.CX_FIXTURE_GRADES = 'ok'
        let g_sum = $c | cx grades --summary
        let g_raw = $c | cx grades --summary --raw
        let g_full = $c | cx grades --summary --full
        let a_rec = $c | cx course assessment
        let a_raw = $c | cx course assessment --raw
        let a_full = $c | cx course assessment --full
        let a_batch = [$c] | cx course assessment | describe --no-collect
        let ch_raw = $c | cx course chapters --raw
        let ch_full = $c | cx course chapters --full
        let ch_batch = [$c] | cx course chapters --quick | describe --no-collect
        let arr_resp = {
            url: $"($base)/arr"
            status: 200
            body: '[{"title":"A"},{"title":"B"}]'
        } | cx parse detail notice
        (
            ($g_sum | describe --no-collect) =~ '^record' and
            ($g_raw | describe --no-collect) =~ '^list' and ($g_raw | length) == 2 and
            ($g_full | describe --no-collect) =~ '^(table|list)' and ($g_full | length) == 2 and
            ($a_rec | describe --no-collect) =~ '^record' and
            ($a_raw | describe --no-collect) =~ '^list' and ($a_raw | length) == 2 and
            ($a_full | describe --no-collect) =~ '^(table|list)' and ($a_full | length) == 2 and
            $a_batch == 'stream' and
            ($ch_raw | describe --no-collect) == 'string' and
            ($ch_full | describe --no-collect) =~ '^record' and
            $ch_batch == 'stream' and
            ($arr_resp | describe --no-collect) =~ '^(table|list)' and ($arr_resp | length) == 2
        )
    }
    'return contract direct tables and schedule next': {||
        let att_one = $c | cx attendance summary
        let att_empty = [] | cx attendance summary
        let folders = cx course folders
        let today = cx schedule today --at 2026-01-05T08:00:00Z
        let next_ok = cx schedule next --at 2026-01-05T08:10:00Z
        let s_noweek = $env.CX_SESSION | upsert endpoints {schedule: $"($base)/list"}
        let no_week_err = try {
            cx schedule next --at 2026-01-11T12:00:00Z --session $s_noweek | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_UNAVAILABLE'
        }
        (
            ($att_one | describe --no-collect) =~ '^(table|list)' and ($att_one | length) == 1 and
            ($att_empty | describe --no-collect) =~ '^(table|list)' and ($att_empty | is-empty) and
            ($folders | describe --no-collect) =~ '^(table|list)' and
            ($today | describe --no-collect) =~ '^(table|list)' and
            ($next_ok | describe --no-collect) =~ '^record' and $next_ok.name == 'Later' and
            $no_week_err
        )
    }
    'return contract pagination single vs all': {||
        let c1 = cx courses | describe --no-collect
        let c2 = cx courses --all | describe --no-collect
        let c3 = cx courses --collect | describe --no-collect
        let h1 = cx homework | describe --no-collect
        let h2 = cx homework --all | describe --no-collect
        let h3 = cx homework --collect | describe --no-collect
        $c1 == 'stream' and $c2 == 'stream' and $c3 =~ '^(table|list)' and $h1 == 'stream' and $h2 == 'stream' and $h3 =~ '^(table|list)'
    }
}
