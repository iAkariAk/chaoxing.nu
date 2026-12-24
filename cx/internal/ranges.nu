# 仅允许强 ETag 进入 If-Range 请求头。
export def strong [tag: string]: nothing -> bool {
    $tag =~ '^"[\x21\x23-\x7e]*"$'
}

# 校验从断点到文件末尾的完整区间。
export def complete-range [header: string, offset: int, size: int]: nothing -> bool {
    let part = $header | parse -r '(?i)^bytes (?<start>\d+)-(?<end>\d+)/(?<total>\d+)$' | get -o 0
    if $part == null or $offset <= 0 or $size <= 0 { return false }
    let total = $part.total | into int
    ($part.start | into int) == $offset and ($part.end | into int) == ($total - 1) and $size == ($total - $offset)
}
