# 统一构造错误。调用方在入口捕获安全的 (metadata $arg).span；
# 无可靠位置或存在敏感上下文（如显式 --session）时回退为 --unspanned。
# 通过 `null | error make` 阻断 catch 块自动把原始内部异常串联到 inner。

export def label [text: string, span?: record<start: int, end: int>] {
    if $span != null {
        {text: $text, span: $span}
    }
}

export def raise [
    msg: string
    --labels: list<any> = []
    --hint: string
    --unsafe # 调用处可能包含敏感输入，放弃源码摘录
] {
    let valid = if $unsafe {
        []
    } else {
        $labels | compact | where {|l| ($l | describe) =~ '^record' and $l.span? != null }
    }
    mut body = {msg: $msg}
    if ($hint | is-not-empty) {
        $body = ($body | insert help $hint)
    }
    if ($valid | is-not-empty) {
        null | error make ($body | insert labels $valid)
    } else {
        null | error make --unspanned $body
    }
}

export def check-page [page: int, span?: record<start: int, end: int>, --unsafe] {
    if $page < 1 or $page > 500 {
        raise '页码必须在 1 到 500 之间' --unsafe=$unsafe --labels [
            (label '请输入 1 到 500 之间的整数' $span)
        ]
    }
}
