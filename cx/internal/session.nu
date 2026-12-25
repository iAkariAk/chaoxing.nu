use errors.nu

# API 命令统一调用 session resolve $session，显式会话只对本次调用生效。
export def resolve [value] {
    let selected = if $value == null { $env.CX_SESSION? } else { $value }
    if $selected == null {
        errors raise "未提供学习通会话，请传入 --session 或先运行 cx load" --hint "例如：open session.json | cx load"
    }
    if not (($selected | describe) | str starts-with 'record') {
        errors raise "学习通会话必须是 record"
    }
    $selected
}
