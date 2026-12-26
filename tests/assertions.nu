# 仅展示安全的布尔差异，避免把响应或身份字段写到终端。
def expect-flag [field: string, actual: any, expected: bool] {
    if $actual != $expected {
        let shown = if ($actual | describe) == 'bool' { $actual | into string } else { '缺失' }
        error make {msg: $"断言失败 ($field) 预期 ($expected) 实际 ($shown)"}
    }
    true
}

# 只提取 expect-flag 的安全字段，不把任意异常文本写进结果。
def flag-failure [message: string] {
    $message
    | parse -r '^断言失败 (?<field>[a-z_0-9]+) 预期 (?<expected>true|false) 实际 (?<actual>true|false|缺失)$'
    | get -o 0
}
