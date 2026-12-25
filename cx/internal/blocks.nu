use net.nu
use errors.nu

# rich_html 已由 query web 规范化。只转换正文容器，不解析整张页面中的脚本。
# 给文本节点加临时边界，避免 from xml 吞掉相邻行内元素之间的空格。
def tree [rich] {
    let html = $rich
    | str replace -ar '(?is)<!--.*?-->|<(?:style|noscript|template)\b[^>]*>.*?</(?:style|noscript|template)>' ''
    | str replace -ar '(?is)<script\b[^>]*type="math/tex[^"]*"[^>]*>(.*?)</script>' '<cx-formula>$1</cx-formula>'
    | str replace -ar '(?is)<script\b[^>]*>.*?</script>' ''
    | str replace -ar '(?is)(<iframe\b[^>]*>).*?</iframe>' '$1</iframe>'
    | str replace -ar '(?i)<(area|base|br|col|embed|hr|img|input|link|meta|param|source|track|wbr)(\s[^>]*?)?/?>' '<$1$2/>'
    | str replace -a '&nbsp;' '&#160;'
    | str replace -ar '[\x00-\x08\x0b\x0c\x0e-\x1f]' ''
    try {
        ('<section>' + $html + '</section>') | str replace -ar '>([^<]+)<' '>~$1~<' | from xml
    } catch {
        errors raise 'CX_PARSE_ERROR 无法解析卡片正文结构'
    }
}

def escape [v] {
    $v | str replace -a '&' '&amp;' | str replace -a '<' '&lt;' | str replace -a '>' '&gt;' | str replace -a '"' '&quot;'
}

def md-text [s] {
    $s | str replace -ar '([\\*_\x60\[\]<>])' '\$1'
}

def link [v] {
    if ($v | is-empty) or $v =~ '[\x00-\x1f]' { return null }
    let u = try { net absolute $"($net.study)/mooc-ans/knowledge/cards" $v }
    if ($u | default '') =~ '^https?://' { $u }
}

def piece [type, text, html, markdown] {
    {
        type: $type
        text: $text
        html: $html
        markdown: $markdown
    }
}

def join-parts [nodes, key, sep] {
    $nodes | each {|n| $n | get -o $key } | str join $sep
}

# 段落子节点中，连续行内内容仍直接拼接；块级内容和媒体之间用换行分隔。
def join-blocks [nodes, key] {
    mut out = ''
    mut previous_inline = false
    for n in $nodes {
        let part = ($n | get -o $key) | default ''
        let inline = $n.type == 'inline'
        if $out != '' and not ($inline and $previous_inline) { $out += (char nl) }
        $out += $part
        $previous_inline = $inline
    }
    $out
}

# 只接受 HTML 整数属性；其他属性不复制到输出。
def int-attr [attributes, key] {
    let raw = $attributes | get -o $key
    if ($raw | describe) != 'string' { return null }
    let value = $raw | str trim
    if $value !~ '^-\d+$|^\d+$' { return null }
    try {
        $value | into int
    } catch {
        null
    }
}

def media [node, items] {
    let a = $node.attributes
    let p = try {
        $a.data | from json
    } catch {
        {}
    }
    let mid = $p.mid? | default $a.mid?
    let id = $p.objectid? | default $p.objectId? | default $a.objectid?
    let work = $p.workid? | default $p.workId?
    let u = link (
        $a.data-original?
        | default --empty $a.data-src?
        | default --empty $a.src?
        | default --empty $p.url?
    )
    let match = $items | where {|r|
        (($mid | is-not-empty) and $mid in [$r.raw.mid? $r.raw.property?.mid?]) or (($id | is-not-empty) and $id == $r.object_id?) or (($work | is-not-empty) and $work == $r.work_id?) or ($node.tag == 'img' and ($r.object_id? | is-not-empty) and (($u | default '') | str contains $r.object_id))
    } | get -o 0
    let module = $p.module? | default $p.type? | default $a.class? | default ''
    let kind = if $node.tag == 'img' { 'image' } else if $match.kind? != null { $match.kind } else if $node.tag in [video audio] {
        $node.tag
    } else if $module =~ '(?i)video' { 'video' } else if $module =~ '(?i)doc|ppt|pdf' { 'document' } else if $module =~ '(?i)work|quiz' { 'quiz' } else { 'embed' }
    let name = $a.alt? | default --empty $match.name? | default --empty $p.name? | default --empty $p.title? | default --empty $a.title?
    let label = match $kind {
        video => '视频'
        audio => '音频'
        image => '图片'
        quiz => '测验'
        document => '文档'
        _ => '嵌入内容'
    }
    let desc = if ($name | is-empty) { $label } else { $label + ' ' + $name }
    let text = '【' + $desc + '】'
    # iframe 的 src 通常是播放器或答题页面。这里只展示占位说明，不加载它。
    let url = if $node.tag != 'iframe' { $u }
    let html = if $kind == 'image' and $url != null {
        '<img src="' + (escape $url) + '" alt="' + (escape ($name | default '')) + '">'
    } else { '<span class="cx-media">' + (escape $text) + '</span>' }
    let md = if $kind == 'image' and $url != null {
        '![' + (md-text ($name | default $label)) + '](<' + $url + '>)'
    } else { md-text $text }
    piece $kind $text $html $md | merge ({name: $name url: $url object_id: ($id | default $match.object_id?)
        work_id: ($work | default $match.work_id?) job_id: $match.job_id?} | compact --empty)
}

# 将连续的行内内容组成段落。以媒体或其他块元素为边界，避免把嵌入物前后的文字拼在一起。
def pack [nodes, tag] {
    let heading = $tag =~ '^h[1-6]$'
    let wrapper = if $heading { $tag } else { 'p' }
    mut spans = []
    mut blocks = []
    for n in ($nodes | append {type: end}) {
        if $n.type == 'inline' {
            $spans = ($spans | append $n)
            continue
        }
        if ($spans | is-not-empty) {
            let text = join-parts $spans text '' | str trim
            if ($text | is-not-empty) {
                let html = '<' + $wrapper + '>' + (join-parts $spans html '') + '</' + $wrapper + '>'
                let md = join-parts $spans markdown '' | str trim
                let block = if $heading {
                    let level = $tag | str substring 1.. | into int
                    (piece
                        heading
                        $text
                        $html
                        (('' | fill -w $level -c '#') + ' ' + $md)
                    ) | insert level $level
                } else { piece paragraph $text $html $md }
                $blocks = ($blocks | append $block)
            }
            $spans = []
        }
        if $n.type != 'end' { $blocks = ($blocks | append $n) }
    }
    $blocks
}

def grid [nodes] {
    let rows = $nodes | where type == tr
    let cells = $rows | each {get cells}
    let parts = $nodes | where type in [caption tr]
    let html = '<table>' + (join-parts $parts html '') + '</table>'
    let text = join-parts $parts text (char nl)
    let md = if ($parts | length) != ($rows | length) { $html } else if ($rows | is-empty) { '' } else {
        let widths = $cells | each {length} | uniq
        if ($widths | length) != 1 or $widths.0 == 0 or ($rows | any {|r| $r.spans}) {
            $html
        } else {
            let sep = '|' + (1..$widths.0 | each { ' --- |' } | str join)
            let lines = $rows | get markdown
            [$lines.0 $sep] | append ($lines | skip 1) | str join (char nl)
        }
    }
    piece table $text $html $md | insert rows $cells
}

def walk [node, items] {
    let tag = $node.tag
    if $tag == null {
        let s = $node.content | str replace -ar '^~|~$' ''
        return [
            (piece inline $s (escape $s) (md-text $s))
        ]
    }
    let a = $node.attributes
    if $tag in [
        script
        style
        form
        input
        button
        base
        link
        meta
    ] or 'hidden' in $a { return [] }
    let latex = $a.data-latex? | default --empty $a.data-tex?
    if $latex != null and $latex != '' {
        return [
            (
                (piece
                    formula
                    $latex
                    ('<span>' + (escape $latex) + '</span>')
                    ('$' + $latex + '$')
                )
            )
        ]
    }
    if $tag in [
        iframe
        img
        video
        audio
        embed
        object
    ] {
        return [
            (media $node $items)
        ]
    }
    if $tag == 'br' {
        return [
            (piece inline (char nl) '<br>' ("  " + (char nl)))
        ]
    }
    if $tag == 'hr' {
        return [
            (piece separator '---' '<hr>' '---')
        ]
    }
    let nodes = $node.content | each --flatten {|child| walk $child $items }
    if $tag in [
        div
        section
        article
        main
        p
        h1
        h2
        h3
        h4
        h5
        h6
        figure
        figcaption
        header
        footer
    ] { return (pack $nodes $tag) }
    if $tag == 'table' {
        return [
            (grid $nodes)
        ]
    }
    if $tag not-in [
        a
        b
        strong
        i
        em
        u
        s
        del
        sub
        sup
        pre
        code
        blockquote
        ul
        ol
        li
        caption
        tr
        td
        th
        math
        cx-formula
    ] { return $nodes }
    let text = join-parts $nodes text ''
    let md = join-parts $nodes markdown ''
    let body = join-parts $nodes html ''
    let html = '<' + $tag + '>' + $body + '</' + $tag + '>'
    if $tag == 'caption' {
        return [
            (piece caption $text $html $md)
        ]
    }
    if $tag == 'a' {
        let u = link $a.href?
        if $u == null { return $nodes }
        let anchor = '<a href="' + (escape $u) + '">' + $body + '</a>'
        let markup = '[' + $md + '](<' + $u + '>)'
        if ($nodes | length) == 1 and $nodes.0.type == 'image' {
            return [
                ($nodes.0 | merge {html: $anchor markdown: $markup href: $u})
            ]
        }
        return [
            ((piece
                inline
                ($text | default --empty $u)
                $anchor
                $markup
            ))
        ]
    }
    if $tag in [math cx-formula] {
        return [
            (
                (piece
                    formula
                    $text
                    ('<span>' + (escape $text) + '</span>')
                    ('$' + $text + '$')
                )
            )
        ]
    }
    if $tag == 'pre' {
        let fence = if ($text | str contains '~~~') { '~~~~' } else { '~~~' }
        return [
            ((piece
                code
                $text
                $html
                ([$fence $text $fence] | str join (char nl))
            ))
        ]
    }
    if $tag == 'blockquote' {
        return [
            (
                piece quote (join-parts $nodes text (char nl)) $html (
                    join-parts $nodes markdown (char nl)
                    | lines
                    | each {|s| '> ' + $s}
                    | str join (char nl)
                )
            )
        ]
    }
    if $tag == 'li' {
        let li_text = join-blocks $nodes text
        let li_md = join-blocks $nodes markdown
        let li_value = int-attr $a 'value'
        let value_attr = if $li_value != null { ' value="' + ($li_value | into string) + '"' } else { '' }
        return [
            (
                (piece
                    li
                    $li_text
                    ('<li' + $value_attr + '>' + $body + '</li>')
                    $li_md
                )
                | merge (if $li_value != null { {value: $li_value} } else { {} })
            )
        ]
    }
    if $tag in [ul ol] {
        let ordered = $tag == 'ol'
        let list = $nodes | where type == li
        let raw_start = if $ordered { int-attr $a 'start' } else { null }
        let start = if $ordered {
            $raw_start | default 1
        } else {
            null
        }
        let reversed = $ordered and ('reversed' in $a)
        let raw_type = if $ordered {
            $a | get -o type
        } else {
            null
        }
        let list_type = if $raw_type in ['1' 'a' 'A' 'i' 'I'] { $raw_type } else { null }
        let has_value = $list | any {|r| $r.value? != null }
        let markdown_ok = (not $ordered) or (
            not $reversed and not $has_value and ($start >= 0) and ($start <= 999999999) and ($list_type == null or $list_type == '1')
        )
        let lines = if $ordered and not $markdown_ok { [] } else {
            $list | enumerate | each {|r|
                let mark = if $ordered { (($start + $r.index) | into string) + '. ' } else { '- ' }
                let continuation = '' | fill -w ($mark | str length -c) -c ' '
                $mark + ($r.item.markdown | str replace -a (char nl) ((char nl) + $continuation))
            }
        }
        let list_attrs = [
            (
                if $raw_start != null { ' start="' + ($raw_start | into string) + '"' }
            )
            (if $reversed { ' reversed' })
            (if $list_type != null { ' type="' + $list_type + '"' })
        ] | compact --empty | str join
        let list_html = '<' + $tag + $list_attrs + '>' + $body + '</' + $tag + '>'
        let list_md = if $ordered and not $markdown_ok {
            $list_html
        } else {
            $lines | str join (char nl)
        }
        let start_field = if $ordered { {start: $start} } else { {} }
        return [
            (
                (piece
                    list
                    (join-blocks $list text)
                    $list_html
                    $list_md
                )
                | merge {ordered: $ordered items: ($list | get text)}
                | merge $start_field
            )
        ]
    }
    if $tag in [td th] {
        let span = [colspan rowspan] | each {|k|
            let v = $a | get -o $k
            if ($v | default '') =~ '^[1-9]\d*$' { ' ' + $k + '="' + $v + '"' }
        } | str join
        return [
            (
                (piece
                    cell
                    $text
                    ('<' + $tag + $span + '>' + $body + '</' + $tag + '>')
                    $md
                )
                | insert spans ($span != '')
            )
        ]
    }
    if $tag == 'tr' {
        let cells = $nodes | where type == cell
        let line = $cells | each {|c| $c.markdown | str replace -a '|' '\|' | str replace -a (char nl) '<br>' } | str join ' | '
        return [
            (
                (piece
                    tr
                    (join-parts $cells text (char tab))
                    $html
                    ('| ' + $line + ' |')
                )
                | merge {cells: ($cells | get text) spans: ($cells | any {get spans})}
            )
        ]
    }
    let mark = match $tag {
        strong | b => '**'
        em | i => '*'
        s | del => '~~'
        code => (char -i 96)
        _ => ''
    }
    if ($nodes | any {|n| $n.type != 'inline'}) { return $nodes }
    [
        (piece inline $text $html (if $mark == '' { $html } else if $tag == 'code' {
        if ($text | str contains $mark) { $html } else { $mark + $text + $mark }
    } else { $mark + $md + $mark }))
    ]
}

export def ordered [rich, items] {
    walk (tree $rich) $items
}

export def plain [text] {
    [
        ((piece
            paragraph
            $text
            ('<p>' + (escape $text) + '</p>')
            (md-text $text)
        ))
    ]
}
