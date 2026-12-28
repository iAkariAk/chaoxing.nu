use internal/privacy.nu
use internal/net.nu
use internal/errors.nu
const passport = 'https://passport2.chaoxing.com'

def value-of [html, key] {
    $html | query web -q $"input#($key)" -a value | get -o 0
}

# 扫码登录学习通。
@example '用二维码登录并加载会话' { cx session login --format UTF8i | cx load }
export def "session login" [
    --timeout: duration = 150sec # 等待扫码和确认的最长时间
    --format: string@[ANSI ANSI256 ASCII ASCIIi UTF8 UTF8i ANSIUTF8 ANSIUTF8i ANSI256UTF8] = 'UTF8i' # 终端二维码的显示格式
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> record<cookie: string> {
    let format_span = (metadata $format).span
    let timeout_span = (metadata $timeout).span
    $in | privacy output --preserve $redact null true false {
        if $format not-in [ANSI ANSI256 ASCII ASCIIi UTF8 UTF8i ANSIUTF8 ANSIUTF8i ANSI256UTF8] {
            errors raise '请选择 qrencode 支持的终端文本格式' --labels [
                (errors label '可选 ANSI、ANSI256、ASCII、ASCIIi、UTF8、UTF8i、ANSIUTF8、ANSIUTF8i、ANSI256UTF8' $format_span)
            ]
        }
        if $timeout < 3sec {
            errors raise '超时时间不能少于 3sec' --labels [
                (errors label '请设置不少于 3sec 的超时时间' $timeout_span)
            ]
        }
        if (which qrencode | is-empty) { errors raise 'CX_UNSUPPORTED 请先安装 qrencode（Windows 可用 scoop install qrencode）' }
        if (which zbarimg | is-empty) { errors raise 'CX_UNSUPPORTED 请先安装 ZBar，确认 zbarimg 在 PATH 中' }
        let login = $"($passport)/login"
        let init = net fetch {cookie: ''} $login $"($passport)/" --inspect
        let uuid = value-of $init.body uuid
        let enc = value-of $init.body enc
        if ($uuid | is-empty) or ($enc | is-empty) { errors raise 'CX_PARSE_ERROR 登录页缺少扫码参数' }
        let args = {uuid: $uuid enc: $enc doubleFactorLogin: (value-of $init.body doubleFactorLogin | default '0')
                    forbidotherlogin: (value-of $init.body forbidotherlogin | default '0')}
        mut s = net renewed {cookie: ''} $init.set_cookies
        # 与登录页一致，加载站点的二维码以建立本次扫码与会话的关联。
        let src = $init.body | query web -q 'img#quickCode' -a src | get -o 0
        if ($src | is-empty) { errors raise 'CX_PARSE_ERROR 登录页缺少二维码图片地址' }
        let picture = net fetch $s (net absolute $login $src) $login --inspect
        if $picture.status != 200 { errors raise 'CX_HTTP_ERROR 无法初始化扫码会话' }
        $s = (net renewed $s $picture.set_cookies)
        # 登录接口可能把 PNG 标为 image/jpeg，按文件头给 Windows ZBar 指定管道格式。
        let stream = if ($picture.body | bytes starts-with 0x[89504E47]) { 'png:-' } else { 'jpeg:-' }
        let decoded = $picture.body | ^zbarimg -q --raw $stream | complete
        let code = $decoded.stdout | str trim
        if $decoded.exit_code != 0 or ($code | is-empty) {
            errors raise 'CX_PARSE_ERROR ZBar 未能识别登录二维码' --hint '请确认 zbarimg 可正常运行后重试'
        }
        let qr = $code | ^qrencode -t $format -m2 | complete
        if $qr.exit_code != 0 {
            errors raise 'CX_UNSUPPORTED qrencode 生成终端二维码失败' --hint '请检查 --format 参数与 qrencode 安装状态'
        }
        print -e $qr.stdout
        print -e '请用学习通 App 扫码并在手机确认。Ctrl+C 可取消。'
        mut scanned = false
        let end = (date now) + $timeout
        for i in 1..50 {
            let wait = $end - (date now)
            if $wait <= 0sec { break }
            sleep ([$wait 3sec] | math min)
            let remaining = $end - (date now)
            if $remaining <= 0sec { break }
            let req = $s | upsert timeout ([$remaining 15sec] | math min)
            let r = net fetch $req $"($passport)/getauthstatus/v2" $login --form $args --headers {Origin: $passport} --inspect
            if $r.status != 200 { errors raise $"CX_HTTP_ERROR 扫码状态 HTTP ($r.status)" }
            let data = try { $r.body | from json } catch { errors raise 'CX_PARSE_ERROR 扫码状态不是 JSON' }
            $s = (net renewed $s $r.set_cookies)
            if $data.status? in [true 'true' 1] {
                if $data.containTwoFactorLogin? in [true 'true' 1] {
                    errors raise 'CX_AUTH_REQUIRED 账号需要额外验证，请在网页登录后导入会话'
                }
                let uid = $s.cookie | parse -r '(?:^|;\s*)_uid=(?<id>[^;]+)' | get -o 0.id | default $data.uid?
                if ($s.cookie | is-empty) or ($uid == null and ($r.set_cookies | is-empty)) {
                    errors raise 'CX_AUTH_REQUIRED 登录成功响应缺少登录 Cookie'
                }
                return ($s | merge {uid: $uid name: $data.nickname?} | compact --empty)
            }
            let state = $data.type? | default 0 | into string
            match $state {
                '4' => {
                    if not $scanned { print -e '已扫码，等待手机确认。' }
                    $scanned = true
                }
                '6' => { errors raise 'CX_AUTH_CANCELLED 手机已取消登录' }
                '2' => { errors raise 'CX_AUTH_EXPIRED 二维码已失效，请重新运行 cx session login' }
                '7' => { errors raise 'CX_AUTH_REQUIRED 登录状态异常，请重新扫码' }
            }
        }
        errors raise 'CX_AUTH_EXPIRED 扫码等待超时，请重新运行 cx session login'
    }
}
