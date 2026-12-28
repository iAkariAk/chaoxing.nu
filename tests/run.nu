# 仅在临时副本中运行离线回归和命令契约检查。
use sandbox.nu *

# 保留登录参数校验和下载的文件冲突处理，只在临时副本中阻断实际操作。
def block-external-requests [] {
    let login = open -r cx/login.nu
    let qr = '        if (which qrencode | is-empty)'
    require-anchor $login $qr
    let stop = "        error make --unspanned {msg: 'CX_TEST_LOGIN_BLOCKED'}"
    $login | str replace $qr ($stop + (char nl) + $qr) | save -f cx/login.nu

    let resources = open -r cx/resources.nu
    let call = '$lines | ^curl '
    require-anchor $resources $call
    let stub = "def --wrapped offline-download [...args] { error make --unspanned {msg: 'CX_TEST_DOWNLOAD_BLOCKED'} }"
    let patched = $resources | str replace $call '$lines | offline-download '
    let transfer = 'def transfer [s, url, temp, retries, progress, resume] {'
    require-anchor $patched $transfer
    let fake = "    if $url == 'https://example.invalid/synthetic.bin' { 'sample' | save -r $temp; return 6b }"
    let isolated = $patched | str replace $transfer ($transfer + (char nl) + $fake)
    [$stub $isolated] | str join (char nl) | save -f cx/resources.nu

    # 统一传输层替换后检查所有 Nu 模块，包括登录。新增直连点须先隔离。
    let direct = '(?im)\bhttp\s+(get|post|head|put|patch|delete|options)\b|(\^|(^|[|;=({])\s*)(curl|wget)(\.exe)?\b'
    for file in (glob 'cx/**/*.nu') {
        if (open -r $file) =~ $direct {
            error make {msg: $"发现未隔离的网络调用：($file | path basename)"}
        }
    }
}

def main [
    --suite: string = '' # 选择 cases 下的文件名，不含扩展名
    --filter: string = '' # 按名称片段筛选
    --shuffle # 随机执行顺序
    --contracts # 仅检查公开命令契约
] {
    if $contracts and ($suite != '' or $filter != '' or $shuffle) {
        error make {msg: '--contracts 仅运行契约检查，不能与用例选项合用'}
    }
    isolated {|root|
        for item in [offline.nu assertions.nu cases fixtures contracts/check.nu contracts/commands.nuon contracts/runtime.nu] {
            cp -r ($root | path join $item) .
        }

        identities ([offline.nu runtime.nu] | append (glob 'cases/*.nu') | append (glob 'fixtures/*.nu') | append (glob 'fixtures/samples/*.html'))
        let net = 'cx/internal/net.nu'
        let src = open -r $net
        let start = '    # CX_TRANSPORT_START'
        let end = '    # CX_TRANSPORT_END'
        require-anchor $src $start
        require-anchor $src $end
        let parts = $src | split row $start
        let tail = $parts.1 | split row $end | get 1
        let stub = '    fixture $target $method $form $json $h'
        [(open -r fixtures/transport.nu) (char nl) $parts.0 $stub $tail] | str join | save -f $net
        block-external-requests

        let runner = 'cx/internal/study_runner.nu'
        let source = open -r $runner
        require-anchor $source '$nu.cache-dir'
        let header = 'const test_root = path self | path dirname | path dirname | path dirname'
        let patched = $source | str replace -a '$nu.cache-dir' '$test_root' | str replace -a 'sleep $delay' 'sleep 0sec'
        [$header $patched] | str join (char nl) | save -f $runner

        let browser = 'cx/internal/study_browser.nu'
        let original = open -r $browser
        require-anchor $original 'export def execute'
        let prefix = $original | split row 'export def execute' | first
        ($prefix + (open -r fixtures/player.nu)) | save -f $browser

        check check.nu
        check contracts.nu
        if not $contracts {
            if $suite == '' and $filter == '' { check ($root | path join session.nu) }
            $env.CX_TEST_SUITE = $suite
            $env.CX_TEST_FILTER = $filter
            $env.CX_TEST_SHUFFLE = ($shuffle | into string)
            check offline.nu
        }
    }
}
