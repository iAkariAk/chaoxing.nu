use internal/privacy.nu
use resources.nu

def info [row: oneof<record, string>, s] {

    # 元数据可能只有播放或预览地址。普通附件的 raw 则是卡片属性。
    if ($row | describe) =~ '^record' and ($row.raw? | describe) =~ '^record' {
        if 'download_url' in $row or ('downloadable' in $row and 'source' not-in $row) or (resources has-media $row.raw) {
            return $row
        }
    }
    $row | resources resource metadata --session $s
}

def sources [raw] {
    let urls = $raw | transpose key value | where {|p|
        $p.key =~ '^(http|https|hls|m3u8|mp4|download)' and ($p.value | describe) == 'string' and $p.value =~ '^https?://'
    } | each {|p| {quality: $p.key url: $p.value} }
    let variants = $raw.sources? | default [] | each {|v|
        if ($v | describe) == 'string' { {quality: null url: $v} } else {
            {quality: ($v.quality? | default $v.label?) url: ($v.url? | default $v.src?)}
        }
    }
    $urls | append $variants | where url != null | uniq-by url
}

def links [values] {
    if $values == null { return [] }
    [$values] | each --flatten { $in } | enumerate | each {|p|
        let item = $p.item
        let url = if ($item | describe) == 'string' { $item } else { $item.url? | default $item.src? | default $item.http? }
        if ($url | is-not-empty) { {number: ($p.index + 1) url: $url language: (try { $item.language })} }
    }
}

# 查看视频信息。
#
# 在资源元数据上添加 resolution、sources 和 subtitles，提供封面时还返回 cover。
@example '查看视频元数据' { cx courses | first | cx course tasks --from-cards | where kind == video | first | cx video }
export def video [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --collect # 收集批量结果为完整表，不改变单条输入返回类型
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> record<resolution: record<width: any, height: any>, sources: table, subtitles: table>
    string -> record<resolution: record<width: any, height: any>, sources: table, subtitles: table>
    table -> table
] {
    $in | privacy dispatch --collect=$collect $redact $session false true {
        let o = info $in $session
        let r = $o.raw
        $o | merge {
            resolution: {width: $r.width? height: $r.height?}
            sources: (sources $r)
            subtitles: (links ($r.subtitles? | default $r.subtitle? | default $r.srt?))
            cover: ($r.cover? | default $r.screenshot? | default $r.thumbnail? | default $r.poster?)
        }
    }
}

# 查看音频信息。
@example '查看音频元数据' { cx courses | first | cx course tasks --from-cards | where kind == audio | first | cx audio }
export def audio [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --collect # 收集批量结果为完整表，不改变单条输入返回类型
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> record<sources: table>
    string -> record<sources: table>
    table -> table
] {
    $in | privacy dispatch --collect=$collect $redact $session false true {
        let o = info $in $session
        $o | upsert sources (sources $o.raw)
    }
}

# 列出视频播放源。
@example '列出可用的清晰度' { cx courses | first | cx course tasks --from-cards | where kind == video | first | cx video sources }
export def "video sources" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> table<url: string>
    string -> table<url: string>
    table -> table<url: string>
] {
    $in | privacy stream --collect=$collect --per-row $redact $session false true {
        $in | video --session $session | get sources
    }
}

# 列出视频字幕。
@example '查看可用的字幕' { cx courses | first | cx course tasks --from-cards | where kind == video | first | cx video subtitles }
export def "video subtitles" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> table<number: int, url: string>
    string -> table<number: int, url: string>
    table -> table<number: int, url: string>
] {
    $in | privacy stream --collect=$collect --per-row $redact $session false true {
        $in | video --session $session | get subtitles
    }
}

# 获取视频封面地址。
@example '查看封面地址' { cx courses | first | cx course tasks --from-cards | where kind == video | first | cx video cover }
export def "video cover" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --collect # 收集批量结果为完整列表，不改变单条输入返回类型
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> oneof<string, nothing>
    string -> oneof<string, nothing>
    table -> list<string>
] {
    $in | privacy dispatch --collect=$collect $redact $session false true {
        $in | video --session $session | get cover
    }
}

# 查看文档信息。
#
# 返回 pages 和资源元数据。可选字段包括 page_count、original_url、pdf_url、preview_url。
@example '查看文档元数据' { cx courses | first | cx course tasks --from-cards | where kind == document | first | cx document }
export def document [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --collect # 收集批量结果为完整表，不改变单条输入返回类型
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> record<pages: table>
    string -> record<pages: table>
    table -> table
] {
    $in | privacy dispatch --collect=$collect $redact $session false true {
        let o = info $in $session
        let r = $o.raw
        let list = $r.pages? | default $r.pageList? | default $r.images?
        let pages = if ($list | describe) =~ '^(table|list)' { links $list } else { [] }
        let count = $r.pagecount? | default $r.pageCount? | default $r.totalPage? | default (
            if ($pages | is-not-empty) { $pages | length } else { try { $list | into int } }
        )
        $o | merge {page_count: $count pages: $pages original_url: $o.download_url?
            pdf_url: $r.pdf? preview_url: ($r.preview? | default $r.previewUrl? | default $r.pdf? | default $r.http?)}
    }
}

# 列出文档页面。
@example '查看可用的页面地址' { cx courses | first | cx course tasks --from-cards | where kind == document | first | cx document pages }
export def "document pages" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> table<number: int, url: string>
    string -> table<number: int, url: string>
    table -> table<number: int, url: string>
] {
    $in | privacy stream --collect=$collect --per-row $redact $session false true {
        $in | document --session $session | get pages
    }
}

# 获取文档预览地址。
@example '查看在线预览地址' { cx courses | first | cx course tasks --from-cards | where kind == document | first | cx document preview }
export def "document preview" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --collect # 收集批量结果为完整列表，不改变单条输入返回类型
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> oneof<string, nothing>
    string -> oneof<string, nothing>
    table -> list<string>
] {
    $in | privacy dispatch --collect=$collect $redact $session false true {
        $in | document --session $session | get preview_url
    }
}
