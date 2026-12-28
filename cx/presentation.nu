use internal/privacy.nu
use internal/blocks.nu
use internal/errors.nu
use internal/assessments.nu
use internal/net.nu
use courseware.nu extract
use chapter_content.nu

def context [r] {
    let base = $r | select -o course_id class_id course_name chapter_id parent_id card_index work_id exam_id question_id notebook_id group_id file_id message_id activity_id | compact --empty
    let extra = {
        source_id: ($r.source_id? | default $r.id?)
        source_url: ($r.source_url? | default $r.url?)
    } | compact --empty
    $base | merge $extra
}

def safe-url [raw, base] {
    if ($raw | is-empty) { return null }
    let s = $raw | into string | str trim
    if $s == '' or $s =~ '[\x00-\x1f]' or $s =~ '(?i)^(?:javascript|data|vbscript|blob):' { return null }
    if ($base | default '') =~ '^https?://' {
        try { net absolute $base $s } catch { null }
    } else { $s }
}

def escape-html [v] {
    $v | into string | str replace -a '&' '&amp;' | str replace -a '<' '&lt;' | str replace -a '>' '&gt;' | str replace -a '"' '&quot;'
}

def md-text [v] {
    $v | into string | str replace -ar '([\\*_\x60\[\]<>])' '\$1' | str replace -ar '(?m)^([#>+-]) ' '\$1 '
}

def points-label [item] {
    if $item.score? != null and $item.max_score? != null {
        $"得分 ($item.score) / ($item.max_score)"
    } else if $item.score? != null { $"得分 ($item.score)" } else if $item.max_score? != null { $"满分 ($item.max_score)" }
}

def questions [row] {
    let items = if ($row.question_items? | is-not-empty) {
        $row.question_items
    } else {
        $row.questions? | default []
    }
    let ctx = context $row
    $items | enumerate | each {|it|
        let q = if ($it.item | describe) =~ '^record' { $it.item } else { {text: $it.item} }
        $ctx | merge {number: ($it.index + 1)} | merge $q
    }
}

def normalize-attachment [ctx, key, source, item] {
    let r = if ($item | describe) =~ '^record' { $item } else { {url: $item} }
    let base = $ctx | merge {field: $key source: $source}
    let merged = $base | merge ($r | reject -o raw)
    let has_url = ($merged.download_url? | is-not-empty) or ($merged.url? | is-not-empty)
    let dl = if 'downloadable' in $merged { $merged.downloadable == true and $has_url } else { $has_url }
    $merged | upsert downloadable $dl
}

def media [row, kind, source, base_url] {
    let ctx = context $row
    let parts = if $kind == 'images' {
        [images answer_images correct_answer_images]
    } else {
        [attachments files answer_files correct_answer_files]
    }
    $parts | each --flatten {|key|
        let values = $row | get -o $key | default []
        let items = if ($values | describe) =~ '^(list|table)' { $values } else { [$values] }
        $items | each {|v|
            if $kind == 'images' {
                let r = if ($v | describe) =~ '^record' { $v } else { {url: $v} }
                let u = safe-url ($r.url? | default $r.src?) $base_url
                if $u != null { $ctx | merge {field: $key} | merge ($r | upsert url $u) }
            } else {
                normalize-attachment $ctx $key $source $v
            }
        }
    }
}

def references [html, kind, ctx, base_url] {
    if ($html | is-empty) { return [] }
    let tag = if $kind == 'images' { 'img' } else { 'a' }
    let keys = if $tag == 'img' { [data-original data-src src] } else { [href] }
    $html | query web -q $tag -m | each {|node|
        let raw = $keys | each {|k| $node | query web -q $tag -a $k | get -o 0 } | compact --empty | get -o 0
        let url = safe-url $raw $base_url
        if $url != null {
            let name = if $tag == 'img' {
                $node | query web -q img -a alt | get -o 0
            } else {
                $node | query web -q a | flatten | str join '' | str trim
            }
            $ctx | merge ({url: $url name: $name} | compact --empty)
        }
    }
}

def extract-question-images [q, ctx, base_url] {
    let has_split = ('stem_images' in $q) or ('material_images' in $q)
    let stem = if $has_split {
        $q.stem_images? | default [] | each {|v|
            let u = safe-url (if ($v | describe) =~ '^record' { $v.url? } else { $v }) $base_url
            if $u != null { $ctx | merge {field: stem_images url: $u} }
        }
    } else {
        $q.images? | default [] | each {|v|
            let u = safe-url (if ($v | describe) =~ '^record' { $v.url? } else { $v }) $base_url
            if $u != null { $ctx | merge {field: images url: $u} }
        }
    }
    let material = if $has_split {
        $q.material_images? | default [] | each {|v|
            let u = safe-url (if ($v | describe) =~ '^record' { $v.url? } else { $v }) $base_url
            if $u != null { $ctx | merge {field: material_images url: $u} }
        }
    } else { [] }
    let opts = $q.option_items? | default [] | enumerate | each --flatten {|o|
        let opt = $o.item
        let urls = if ($opt.parts? | is-not-empty) {
            $opt.parts | where type == image | each {|p| $p.url? }
        } else {
            $opt.images? | default []
        }
        $urls | each {|v|
            let u = safe-url (if ($v | describe) =~ '^record' { $v.url? } else { $v }) $base_url
            if $u != null { $ctx | merge {field: option_images option_index: $o.index url: $u} }
        }
    }
    let mine_pics = $q.answer_images? | default [] | each {|v|
        let u = safe-url (if ($v | describe) =~ '^record' { $v.url? } else { $v }) $base_url
        if $u != null { $ctx | merge {field: answer_images url: $u} }
    }
    let right = $q.correct_answer_images? | default [] | each {|v|
        let u = safe-url (if ($v | describe) =~ '^record' { $v.url? } else { $v }) $base_url
        if $u != null { $ctx | merge {field: correct_answer_images url: $u} }
    }
    $stem | append $material | append $opts | append $mine_pics | append $right
}

def extract-row [r, what] {
    if $what == 'questions' { return (questions $r) }
    let base_url = $r.source_url? | default $r.url?
    if 'cards' in $r {
        return ($r.cards | each --flatten {|card|
            let ctx = context $r | upsert card_index $card.index
            if $what == 'attachments' {
                $card.attachments? | default [] | each {|a| normalize-attachment $ctx attachments card $a }
            } else {
                $card.blocks | enumerate | each --flatten {|b|
                    let bctx = $ctx | insert block_index $b.index
                    let found = references $b.item.html $what $bctx $base_url
                    if $what == 'images' and $b.item.type? == 'image' {
                        let extra = $b.item | select -o object_id href | compact --empty
                        $found | each {|item| $item | merge $extra }
                    } else { $found }
                }
            }
        })
    }
    if 'question_items' in $r {
        return (questions $r | each --flatten {|q|
            let ctx = context $q | upsert question_number $q.number
            if $what == 'links' {
                let markup = [$q.html? $q.text? $q.material? $q.answer? $q.analysis?] | compact --empty | str join (char nl)
                references $markup links $ctx $base_url
            } else if $what == 'images' {
                extract-question-images $q $ctx $base_url
            } else {
                media $q attachments question $base_url | each {|v| $ctx | merge $v }
            }
        })
    }
    if $what == 'attachments' {
        if ('attachments' in $r) and ($r.attachments | describe) =~ '^(list|table)' and ($r.attachments | any {|a| ($a | describe) =~ '^record' and ('property' in $a or 'jobid' in $a or 'objectId' in $a) }) {
            let ctx = context $r
            return (
                extract $r
                | each {|a| normalize-attachment $ctx attachments card $a }
            )
        }
        return (media $r attachments detail $base_url)
    }
    if $what == 'images' and ($r.images? | is-not-empty) { return (media $r images detail $base_url) }
    if $what == 'links' and ($r.links? | is-not-empty) {
        let ctx = context $r
        return ($r.links | each {|v|
            let raw = if ($v | describe) == 'string' { $v } else { $v.url? | default $v.href? }
            let url = safe-url $raw $base_url
            let name = if ($v | describe) =~ '^record' { $v.name? | default $v.text? }
            if $url != null { $ctx | merge ({url: $url name: $name} | compact --empty) }
        })
    }
    let html_refs = references (
        $r.rich_html?
        | default $r.html?
        | default $r.content?
        | default $r.text?
    ) $what (context $r) $base_url
    if $what == 'links' and ($html_refs | is-empty) and ($r.attachments? | is-not-empty) {
        let ctx = context $r
        return ($r.attachments | each {|a|
            let raw = if ($a | describe) =~ '^record' { $a.url? | default $a.download_url? } else { $a }
            let url = safe-url $raw $base_url
            let name = if ($a | describe) =~ '^record' { $a.name? }
            if $url != null { $ctx | merge ({field: attachments url: $url name: $name} | compact --empty) }
        })
    }
    $html_refs
}

def extract-stream [what, redact] {
    $in | append [] | each --flatten {|r|
        let row = if $redact { privacy mask $r null false false } else { $r }
        extract-row $row $what
    }
}

def option-html [o] {
    let parts = $o.parts? | default []
    if ($parts | is-empty) {
        let text = escape-html ($o.text? | default '')
        let imgs = $o.images? | default [] | each {|u|
            let safe = safe-url $u null
            if $safe != null and $safe =~ '^https?://' { '<img src="' + (escape-html $safe) + '" alt="选项图片">' } else { '<span class="cx-media">【选项图片】</span>' }
        } | str join ' '
        ([$text $imgs] | where $it != '' | str join ' ')
    } else {
        $parts | each {|p|
            if $p.type == 'text' {
                escape-html ($p.text? | default '')
            } else if $p.type == 'image' {
                let safe = safe-url ($p.url? | default '') null
                if $safe != null and $safe =~ '^https?://' { '<img src="' + (escape-html $safe) + '" alt="选项图片">' } else { '<span class="cx-media">【选项图片】</span>' }
            }
        } | where $it != '' | str join ' '
    }
}

def option-text [o] {
    let parts = $o.parts? | default []
    if ($parts | is-empty) {
        let text = $o.text? | default ''
        let imgs = $o.images? | default [] | each {|u|
            let safe = safe-url $u null
            if $safe != null { $"【选项图片】($safe)" } else { '【选项图片】' }
        } | str join ' '
        ([$text $imgs] | where $it != '' | str join ' ')
    } else {
        $parts | each {|p|
            if $p.type == 'text' {
                $p.text? | default ''
            } else if $p.type == 'image' {
                let safe = safe-url ($p.url? | default '') null
                if $safe != null { $"【选项图片】($safe)" } else { '【选项图片】' }
            }
        } | where $it != '' | str join ' '
    }
}

def media-html [images, files, label] {
    let pics = $images | default [] | each {|u|
        let safe = safe-url (if ($u | describe) =~ '^record' { $u.url? } else { $u }) null
        if $safe != null and $safe =~ '^https?://' {
            '<p><img src="' + (escape-html $safe) + '" alt="' + (escape-html $"($label)图片") + '"></p>'
        } else { '<p><span class="cx-media">【' + (escape-html $label) + '图片】</span></p>' }
    }
    let fls = $files | default [] | each {|f|
        let name = if ($f | describe) =~ '^record' { $f.name? | default '' } else { $f | into string }
        let url = if ($f | describe) =~ '^record' { safe-url ($f.url? | default $f.download_url?) null }
        if $url != null and $url =~ '^https?://' {
            '<p><a href="' + (escape-html $url) + '">' + (escape-html ($name | default --empty $url)) + '</a></p>'
        } else {
            '<p><span class="cx-media">【' + (escape-html $label) + '附件】' + (escape-html $name) + '</span></p>'
        }
    }
    $pics | append $fls
}

def media-text [images, files, label] {
    let pics = $images | default [] | each {|u|
        let safe = safe-url (if ($u | describe) =~ '^record' { $u.url? } else { $u }) null
        if $safe != null { $"【($label)图片】($safe)" } else { $"【($label)图片】" }
    }
    let fls = $files | default [] | each {|f|
        let name = if ($f | describe) =~ '^record' { $f.name? | default '' } else { $f | into string }
        let url = if ($f | describe) =~ '^record' { safe-url ($f.url? | default $f.download_url?) null }
        if $url != null { $"【($label)附件】($name) ($url)" | str trim } else { $"【($label)附件】($name)" }
    }
    $pics | append $fls
}

def render-questions [r, format] {
    let items = questions $r
    let normalized = $r | upsert question_items $items
    if $format == 'markdown' { return (assessments render-homework $normalized) }
    let title = $r.name? | default $r.title? | default '作业'
    let pts = points-label $r
    if $format == 'html' {
        let sections = $items | each {|q|
            let qhead = [$"第 ($q.number) 题" $q.type? (points-label $q)] | compact --empty | str join ' · '
            let has_items = $q.option_items? | is-not-empty
            let stem_pics = if 'stem_images' in $q { $q.stem_images? } else if not ('material_images' in $q) { $q.images? } else { [] }
            let mat_pics = if 'material_images' in $q { $q.material_images? } else { [] }
            let opts = if $has_items {
                '<ul>' + ($q.option_items | each {|o| '<li>' + (option-html $o) + '</li>' } | str join '') + '</ul>'
            } else if ($q.options? | is-not-empty) {
                '<ul>' + ($q.options | each {|o| '<li>' + (escape-html $o) + '</li>' } | str join '') + '</ul>'
            }
            let parts = [
                ('<h2>' + (escape-html $qhead) + '</h2>')
                (if $q.text? != null { '<p>' + (escape-html $q.text) + '</p>' })
                ...(media-html $stem_pics [] 题目)
                (if $q.material? != null { '<p><strong>阅读材料</strong></p><p>' + (escape-html $q.material) + '</p>' })
                ...(media-html $mat_pics [] 材料)
                $opts
                ...(media-html [] $q.files? 题目)
                (if $q.answer? != null { '<p><strong>我的答案</strong> ' + (escape-html $q.answer) + '</p>' })
                ...(media-html $q.answer_images? $q.answer_files? 作答)
                (if $q.correct_answer? != null { '<p><strong>正确答案</strong> ' + (escape-html $q.correct_answer) + '</p>' })
                ...(media-html $q.correct_answer_images? $q.correct_answer_files? 参考答案)
                (if $q.analysis? != null { '<p><strong>解析</strong> ' + (escape-html $q.analysis) + '</p>' })
            ] | compact --empty | str join (char nl)
            '<section>' + $parts + '</section>'
        }
        let head = [
            ('<h1>' + (escape-html $title) + '</h1>')
            (if $pts != null { '<p>' + (escape-html $pts) + '</p>' })
            (
                if $r.description? != null { '<p>' + (escape-html $r.description) + '</p>' }
            )
        ] | compact --empty
        return (
            '<article>' + ($head | append $sections | str join (char nl)) + '</article>'
        )
    }
    let blocks_out = $items | each {|q|
        let qhead = [$"第 ($q.number) 题" $q.type? (points-label $q)] | compact --empty | str join ' · '
        let has_items = $q.option_items? | is-not-empty
        let stem_pics = if 'stem_images' in $q { $q.stem_images? } else if not ('material_images' in $q) { $q.images? } else { [] }
        let mat_pics = if 'material_images' in $q { $q.material_images? } else { [] }
        let opts = if $has_items {
            $q.option_items | each {|o| option-text $o }
        } else {
            $q.options? | default [] | each { into string }
        }
        [
            $qhead
            $q.text?
            ...(media-text $stem_pics [] 题目)
            (if $q.material? != null { $"阅读材料：($q.material)" })
            ...(media-text $mat_pics [] 材料)
            ...$opts
            ...(media-text [] $q.files? 题目)
            (if $q.answer? != null { $"我的答案：($q.answer)" })
            ...(media-text $q.answer_images? $q.answer_files? 作答)
            (if $q.correct_answer? != null { $"正确答案：($q.correct_answer)" })
            ...(media-text $q.correct_answer_images? $q.correct_answer_files? 参考答案)
            (if $q.analysis? != null { $"解析：($q.analysis)" })
        ] | compact --empty | each { into string } | str join (char nl)
    }
    [$title $pts $r.description? ...$blocks_out] | compact --empty | each { into string } | str join ((char nl) + (char nl))
}

def display [r, format] {
    if 'cards' in $r { return (chapter_content render $r $format) }
    if ('question_items' in $r and ($r.question_items | is-not-empty)) or ('questions' in $r and ($r.questions | is-not-empty)) {
        return (render-questions $r $format)
    }
    let title = $r.name? | default $r.title?
    let pts = points-label $r
    let raw_html = $r.rich_html? | default $r.html?
    let body_text = $r.text? | default $r.content?
    let body_blocks = if ($raw_html | is-not-empty) {
        try { blocks ordered $raw_html [] } catch { blocks plain $raw_html }
    } else if ($body_text | is-not-empty) {
        blocks plain ($body_text | into string)
    } else { [] }
    let imgs = $r.images? | default []
    let atts = $r.attachments? | default [] | append ($r.files? | default [])
    let lnks = $r.links? | default []
    if ($title | is-empty) and ($pts == null) and ($body_blocks | is-empty) and ($imgs | is-empty) and ($atts | is-empty) and ($lnks | is-empty) {
        errors raise 'CX_UNSUPPORTED 未找到可渲染的正文' --hint '请传入含 cards、questions、name、text 或附件字段的记录'
    }
    if $format == 'html' {
        let parts = [
            (
                if ($title | is-not-empty) { '<h1>' + (escape-html $title) + '</h1>' }
            )
            (if $pts != null { '<p>' + (escape-html $pts) + '</p>' })
            ...($body_blocks | each {|b| $b.html })
            ...(media-html $imgs $atts 内容)
            ...($lnks | each {|l|
                let raw = if ($l | describe) == 'string' { $l } else { $l.url? | default $l.href? }
                let safe = safe-url $raw ($r.source_url? | default $r.url?)
                let name = if ($l | describe) =~ '^record' { $l.name? | default $l.text? | default $safe } else { $safe }
                if $safe != null and $safe =~ '^https?://' { '<p><a href="' + (escape-html $safe) + '">' + (escape-html $name) + '</a></p>' }
            })
        ] | compact --empty | str join (char nl)
        return ('<article>' + $parts + '</article>')
    }
    if $format == 'markdown' {
        let parts = [
            (if ($title | is-not-empty) { '# ' + (md-text $title) })
            (if $pts != null { md-text $pts })
            ...($body_blocks | each {|b| $b.markdown })
            ...($imgs | each {|u|
                let safe = safe-url (if ($u | describe) =~ '^record' { $u.url? } else { $u }) ($r.source_url? | default $r.url?)
                if $safe != null and $safe =~ '^https?://[^\x00-\x20<>]+$' { '![图片](<' + $safe + '>)' } else { '【图片】' }
            })
            ...($atts | each {|f|
                let name = if ($f | describe) =~ '^record' { $f.name? | default '' } else { $f | into string }
                let safe = if ($f | describe) =~ '^record' { safe-url ($f.url? | default $f.download_url?) ($r.source_url? | default $r.url?) }
                if $safe != null and $safe =~ '^https?://[^\x00-\x20<>]+$' { '[' + (md-text ($name | default --empty $safe)) + '](<' + $safe + '>)' } else { '【附件】' + (md-text $name) }
            })
            ...($lnks | each {|l|
                let raw = if ($l | describe) == 'string' { $l } else { $l.url? | default $l.href? }
                let safe = safe-url $raw ($r.source_url? | default $r.url?)
                let name = if ($l | describe) =~ '^record' { $l.name? | default $l.text? | default $safe } else { $safe }
                if $safe != null and $safe =~ '^https?://[^\x00-\x20<>]+$' { '[' + (md-text $name) + '](<' + $safe + '>)' }
            })
        ] | compact --empty | str join ((char nl) + (char nl))
        return $parts
    }
    let parts = [
        (
            if ($title | is-not-empty) {
                $title | into string
            }
        )
        $pts
        ...($body_blocks | each {|b| $b.text })
        ...(media-text $imgs $atts 内容)
        ...($lnks | each {|l|
            let raw = if ($l | describe) == 'string' { $l } else { $l.url? | default $l.href? }
            let safe = safe-url $raw ($r.source_url? | default $r.url?)
            let name = if ($l | describe) =~ '^record' { $l.name? | default $l.text? }
            if $safe != null { if ($name | is-not-empty) { $"($name) ($safe)" } else { $safe } }
        })
    ] | compact --empty | each { into string } | str join (char nl)
    $parts
}

def render-stream [format, redact] {
    $in | each {|r|
        let row = if $redact { privacy mask $r null false false } else { $r }
        display $row $format
    }
}

# 按原顺序提取图片并保留来源信息。
@example '从已有详情提取图片' { open --raw review.html | cx parse homework detail | cx extract images }
export def "extract images" [
    --redact # 等长遮盖个人信息
]: [record -> table, table -> table] {
    $in | extract-stream images $redact
}

# 按原顺序提取链接并保留来源信息。
@example '从已有详情提取链接' { open --raw review.html | cx parse homework detail | cx extract links }
export def "extract links" [
    --redact # 等长遮盖个人信息
]: [record -> table, table -> table] {
    $in | extract-stream links $redact
}

# 按原顺序提取附件并保留来源信息。
@example '从已有详情提取附件' { open --raw review.html | cx parse homework detail | cx extract attachments }
export def "extract attachments" [
    --redact # 等长遮盖个人信息
]: [record -> table, table -> table] {
    $in | extract-stream attachments $redact
}

# 按原顺序提取题目并保留来源信息。
@example '从已有详情提取题目' { open --raw review.html | cx parse homework detail | cx extract questions }
export def "extract questions" [
    --redact # 等长遮盖个人信息
]: [record -> table, table -> table] {
    $in | extract-stream questions $redact
}

# 从已批阅题目中筛选错题，仅依据可见得分或显式判错标记，与平台独立错题本区分。
@example '筛选已批阅作业中的错题' { open --raw review.html | cx parse homework detail | cx extract wrong }
export def "extract wrong" [
    --redact # 等长遮盖个人信息
]: [record -> table, table -> table] {
    $in | extract-stream questions $redact | where {|q|
        if $q.score_visible? == false {
            false
        } else if $q.is_correct? == false {
            true
        } else {
            let s = try { $q.score? | if ($in | describe) in [int float] { $in | into float } }
            let m = try { $q.max_score? | if ($in | describe) in [int float] { $in | into float } }
            $s != null and $m != null and $m > 0 and $s < $m
        }
    }
}

# 将章节正文、作业或图文详情转换为Markdown。
@example '渲染单条内容为 Markdown' { open --raw review.html | cx parse homework detail | cx render markdown }
export def "render markdown" [
    --redact # 渲染前等长遮盖个人信息
]: [record -> string, table -> list<string>] {
    $in | render-stream markdown $redact
}

# 将章节正文、作业或图文详情转换为HTML。
@example '渲染单条内容为 HTML' { open --raw review.html | cx parse homework detail | cx render html }
export def "render html" [
    --redact # 渲染前等长遮盖个人信息
]: [record -> string, table -> list<string>] {
    $in | render-stream html $redact
}

# 将章节正文、作业或图文详情转换为纯文本。
@example '渲染单条内容为纯文本' { open --raw review.html | cx parse homework detail | cx render text }
export def "render text" [
    --redact # 渲染前等长遮盖个人信息
]: [record -> string, table -> list<string>] {
    $in | render-stream text $redact
}
