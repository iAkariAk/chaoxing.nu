# 接口混用 Unix 秒、毫秒和日期字符串。Nu 的整数日期单位为纳秒。
export def instant [value]: nothing -> oneof<datetime, nothing> {
    if $value == null { return null }
    if ($value | describe) == 'datetime' { return $value }
    try {
        let text = $value | into string | str trim
        if $text =~ '^\d{10}$|^\d{13}$' {
            let scale = if ($text | str length) == 10 { 1000000000 } else { 1000000 }
            (($text | into int) * $scale) | into datetime | date to-timezone local
        } else if $text != '' and $text !~ '^[+-]?\d+$' {
            $text | str replace -ar '[/年月]' '-' | str replace '日' '' | into datetime
        }
    }
}
