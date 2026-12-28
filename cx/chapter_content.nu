use internal/workers.nu
use courseware.nu ["chapter cards" extract]
use internal/blocks.nu
use internal/privacy.nu
use internal/errors.nu

# 按章节和卡片顺序读取正文。
#
# 章节逐条读取，相邻且课程、班级和章节相同的卡片合并为一节。
# 批量输入始终保留外层序列，即使合并后仅有一节也不拆包。
# 仅读取正文和附件描述，不打开嵌入页面。HTML 以静态元素表示媒体。
@example '读取第一节的内容块' { cx courses | first | cx course chapters --quick | first | cx chapter content --collect | get cards | each --flatten {get blocks} }
@example '将一节课转换为 Markdown' { cx courses | first | cx course chapters --quick | first | cx chapter content --format markdown --redact --collect }
@example '将已解析的卡片转换为纯文本' { open --raw cards.html | cx parse cards | cx chapter content --format text }
export def "chapter content" [
    --format: string@[structured text html markdown json] = 'structured' # 输出格式，json 返回序列化字符串
    --session: record # 本次使用的会话，默认使用已加载的会话
    --timeout: duration # 读取卡片的请求超时时间
    --debug # 显示请求诊断信息
    --collect # 收集完整结果，单条记录返回单节结果，批量保留表或字符串列表
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> oneof<table, list<string>, record<cards: table<index: int, blocks: table<type: string, text: string, html: string, markdown: string>>>, string>
    table -> oneof<table, list<string>>
] {
    let format_span = (metadata $format).span
    $in | check-format $format $format_span --unsafe=($session != null) | if $collect {
        let input = $in
        if ($input | describe) =~ '^record' {
            (read-section
                $input
                $format
                $redact
                $session
                $timeout
                $debug
            )
        } else {
            $input | sections | workers map --bulk { read-section $in.pages $format $redact $session $timeout $debug }
        }
    } else {
        $in | sections | workers map { read-section $in.pages $format $redact $session $timeout $debug }
    }
}

def check-format [format, span?: record<start: int, end: int>, --unsafe] {
    if $format not-in [structured text html markdown json] {
        errors raise '不支持的正文格式' --unsafe=$unsafe --labels [
            (
                errors label '可选 structured、text、html、markdown 或 json' $span
            )
        ]
    }
    $in
}

# 只为已加载的卡片保留当前章节，章节记录无需读取下一行。
def sections [] {
    $in | append [null] | generate {|row state|
        if $row == null {
            if ($state.pages | is-not-empty) { {out: $state} } else { {} }
        } else if 'attachments' in $row or 'rich_html' in $row {
            if $state.mode == 'chapter' {
                errors raise '不能混合章节和卡片记录' --hint '请分开传入章节记录或已解析的卡片记录'
            }
            let cid = $row.course_id?
            let clz = $row.class_id?
            let chid = $row.chapter_id?
            let key = if $cid == null and $clz == null {
                [null null $chid $row.course_name?]
            } else {
                [$cid $clz $chid]
            }
            if $state.key? == $key {
                {next: ($state | update pages ($state.pages | append [$row]))}
            } else {
                let group = {mode: card key: $key pages: [$row]}
                if ($state.pages | is-empty) { {next: $group} } else { {out: $state next: $group} }
            }
        } else {
            if $state.mode == 'card' {
                errors raise '不能混合章节和卡片记录' --hint '请分开传入章节记录或已解析的卡片记录'
            }
            {out: {pages: [$row]} next: {mode: chapter pages: []}}
        }
    } {mode: none pages: []}
}

def read-section [source, format, redact, session, timeout, debug] {
    if $format not-in [structured text html markdown json] { errors raise '不支持的正文格式' }
    let rows = if ($source | describe) =~ '^record' { [$source] } else { $source }
    if ($rows | is-empty) {
        return (render {
            cards: []
        } $format)
    }
    let first = $rows.0
    let loaded = 'attachments' in $first or 'rich_html' in $first
    if not $loaded and ($first.chapter_id? | is-empty) {
        errors raise '请提供章节或卡片记录' --hint '请传入含 chapter_id 的章节记录，或含 attachments/rich_html 的卡片记录'
    }
    let data = $rows | privacy output --preserve $redact $session false (not $loaded) {
        let pages = if $loaded {
            if ($rows | all {|r| $r.card_index? != null}) { $rows | sort-by card_index } else { $rows }
        } else {
            $first | chapter cards --session $session --timeout $timeout --debug=$debug
        }
        let result = $pages | enumerate | each {|pair|
            let card = $pair.item
            let items = if 'attachments' in $card { extract $card } else { [] }
            let parts = if ($card.rich_html? | is-not-empty) {
                blocks ordered $card.rich_html $items
            } else if ($card.text? | is-not-empty) {
                blocks plain $card.text
            } else { [] }
            let base = {index: ($card.card_index? | default $pair.index | into int) blocks: $parts
                        attachments: ($items | each { reject -o raw | compact --empty })}
            if ($card.card_id? | is-not-empty) { $base | insert card_id $card.card_id } else { $base }
        }
        $first | select -o course_id class_id course_name chapter_id parent_id number name locked | compact --empty | insert cards $result
    }
    render $data $format
}

export def render [data, format] {
    if $format == 'structured' { return $data }
    if $format == 'json' { return ($data | to json) }
    let gap = if $format == html { char nl } else { (char nl) + (char nl) }
    let body = $data.cards | each {|card|
        let text = $card.blocks | each {|block| $block | get $format } | str join $gap
        if $format == html {
            '<section data-card-index="' + ($card.index | into string) + '">' + $text + '</section>'
        } else { $text }
    } | where $it != '' | str join $gap
    if $format == html { '<article>' + $body + '</article>' } else { $body }
}
