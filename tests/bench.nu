# 在临时副本中替换网络传输并测量固定规模的合成负载。
use sandbox.nu *

def main [] {
    isolated {|root|
        let src = open -r cx/internal/net.nu
        let start = '    # CX_TRANSPORT_START'
        let end = '    # CX_TRANSPORT_END'
        require-anchor $src $start
        require-anchor $src $end
        let body = open -r ($root | path join fixtures bench-transport.nu)
        [($src | split row $start | first) $body ($src | split row $end | last)] | str join (char nl) | save -f cx/internal/net.nu
        cp ($root | path join fixtures benchmark.nu) .
        check benchmark.nu
    }
}
