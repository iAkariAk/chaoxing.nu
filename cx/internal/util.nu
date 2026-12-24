# 检测命令可用性
export def check-command []: table<command: string, feature: string> -> table<command: string, feature: string, available: bool> {
    each {|row|
        let found = if $row.command == 'query web' {
            (scope commands | where name == $row.command | is-not-empty)
        } else { which -a $row.command | any {|c| $c.type == 'external'} }
        $row | insert available $found
    }
}
