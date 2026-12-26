# 只在一次性副本中更改判断。编译失败或无关用例失败不能算检出。
use sandbox.nu *

def probe [] {
    let result = ^$nu.current-exe tests/run.nu --suite errors | complete
    let rows = try { $result.stdout | from json } catch { null }
    if ($rows | is-empty) { error make {msg: '未获得有效的用例结果'} }
    {exit: $result.exit_code rows: $rows}
}

isolated {|root|
    mkdir tests
    for file in [run.nu sandbox.nu assertions.nu offline.nu contracts fixtures cases] {
        cp -r ($root | path join $file) tests
    }
    let baseline = probe
    if $baseline.exit != 0 or ($baseline.rows | any {|r| $r.result != 'pass' }) {
        error make {msg: '变异前基线未通过'}
    }
    let original = open -r cx/tools.nu
    let mutations = [
        {target: "$code == 'CX_RATE_LIMITED'" change: 'false' test: 'retry by code only' expected: true}
        {target: '            429' change: '            430' test: 'retry by status only' expected: true}
        {target: '            408' change: '            408 403' test: 'reject permanent errors' expected: false}
    ]
    for m in $mutations {
        require-anchor $original $m.target
        $original | str replace $m.target $m.change | save -f cx/tools.nu
        let r = probe
        let failures = $r.rows | where result != pass
        let expected = {
            command: $m.test
            result: 'error'
            assertion: {
                field: retryable
                expected: ($m.expected | into string)
                actual: (not $m.expected | into string)
            }
        }
        if $r.exit != 1 or $r.rows.command != $baseline.rows.command or $failures != [$expected] {
            error make {msg: $"未验证到预期失败：($m.test)"}
        }
        print $"已检出：($m.test)"
    }
}
