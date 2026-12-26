# Chrome 页面级拦截全部请求，提供本地合成媒体。
use sandbox.nu *

isolated {|root|
    # 8 kHz 单声道 8 位 PCM，4000 个静音样本。
    let header = 0x[52494646 C40F0000 57415645 666D7420 10000000 0100 0100 401F0000 401F0000 0100 0800 64617461 A00F0000]
    let wav = bytes build $header ...(1..4000 | each { 0x[80] }) | encode base64
    cp ($root | path join browser page.js) .
    cp ($root | path join browser player.nu) .
    identities [page.js player.nu]
    let mock = open -r page.js | str replace -a '__WAV__' $wav
    require-anchor $mock 'page.route('
    let js = 'cx/internal/study_player.js'
    let src = open -r $js
    let anchor = 'if (task.url) {'
    require-anchor $src $anchor
    $src | str replace $anchor ($anchor + (char nl) + $mock) | save -f $js
    check player.nu
}
