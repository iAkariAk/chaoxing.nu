use net.nu
use temporal.nu
use errors.nu
use blocks.nu

def attr [node, selector, key] {
    $node | query web -q $selector -a $key | where $it != '' | get -o 0
}

def label [node, selector] {
    $node | query web -q $selector | flatten | str join ' ' | str replace -ar '\s+' ' ' | str trim | default --empty null
}

# 保留块级换行，行内空白压缩。只解析已经取得的静态 HTML。
def html-text [html] {
    let marked = $html
    | str replace -ar '(?is)<(script|style|noscript)\b[^>]*>.*?</(?:script|style|noscript)>' ''
    | str replace -ar '(?i)<br\b[^>]*>' ' __CXNL__ '
    | str replace -ar '(?i)<(?:(?:p|div|li|tr|h[1-6]|blockquote|section|article|pre|ul|ol|table|dl|dt|dd)\b[^>]*|/(?:p|div|li|tr|h[1-6]|blockquote|section|article|pre|ul|ol|table|dl|dt|dd))>' ' __CXNL__ '
    let raw = ('<div id="cx-root">' + $marked + '</div>') | query web -q '#cx-root' | flatten | str join ''
    $raw
    | str replace -a ' __CXNL__ ' (char nl)
    | str replace -ar '[ \t\r\f\v]+' ' '
    | str replace -ar ' *\n *' (char nl)
    | str replace -ar '\n+' (char nl)
}

def text-label [node, selector] {
    let parts = $node | query web -q $selector -m | each {|h|
        html-text $h | str replace -ar '^\n+|\n+$' '' | str trim
    } | where {|v| $v != '' }
    $parts | str join (char nl)
}

def first-text [node, selectors] {
    for selector in $selectors {
        let value = text-label $node $selector
        if $value != '' { return $value }
    }
    ''
}

def query-fields [link] {
    if ($link | is-empty) { return {} }
    $link | url parse --base $net.study | get params | reduce -f {} {|v a| $a | upsert ($v.key | str lowercase) $v.value }
}

export def submitted [state] {
    let t = $state | default '' | into string
    if $t =~ '待重做|已打回|被打回|打回|退回|重做|未提交|未完成|未作答|未开始|待提交|未交|未考|缺考|未批阅' { false } else if $t =~ '已提交|已完成|已批阅|待批阅|已交|已作答|批阅中|已考' { true }
}

def label-first [node, selectors] {
    for selector in $selectors {
        let value = label $node $selector
        if $value != null { return $value }
    }
    null
}

export def dates [text] {
    $text | default '' | into string | parse -r '(?<stamp>20\d{2}[-/年]\d{1,2}[-/月]\d{1,2}日?(?:[ T]\d{1,2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?)?)' | each {|r|
        temporal instant $r.stamp
    }
}

export def score [v] {
    if ($v | is-empty) { return null }
    let m = $v | into string | str trim | parse -r '^(?:成绩|得分|分数|满分|总分)?\s*[:：]?\s*(?<n>\d+(?:\.\d+)?)\s*分?(?:\s*/\s*\d+(?:\.\d+)?\s*分?)?$' | get -o 0.n
    if $m != null {
        $m | into float
    }
}

def resolve-link [node, base] {
    let url = attr $node 'li[data]' data | default (attr $node '[data-url]' data-url) | default (attr $node 'a[href]' href)
    if ($url | is-empty) or $url =~ '^(javascript:|#)' { return null }
    if $base == null { $url } else { net absolute $base $url }
}

# 只提取当前区域内的图片，不打开附件或预览地址。不过题级去重，保留重复出现的位置。
def image-url [tag, base] {
    let src = (
        attr $tag 'img' data-original
        | default (attr $tag 'img' data-src)
        | default (attr $tag 'img' src)
    )
    if ($src | is-empty) or $src =~ '(?i)^(javascript:|data:|blob:|#)' { return null }
    if $base == null { return $src }
    try { net absolute $base $src } catch { null }
}

def images [node, selector, base] {
    $node | query web -q $selector -m | each {|img| image-url $img $base } | where {|v| $v != null }
}

# 保留选项内部文字与图片的原始交替顺序，重复图片也不去重。
def option-content [html, base] {
    let chunks = $html | split row -r '(?i)<img\b[^>]*>'
    let tags = $html | parse -r '(?i)(?<tag><img\b[^>]*>)'
    mut parts = []
    mut urls = []
    for i in 0..<($chunks | length) {
        let raw = $chunks | get $i
        let text = html-text $raw | str replace -ar '^\n+|\n+$' ''
        if $text != '' { $parts = ($parts | append {type: text text: $text}) }
        if $i < ($tags | length) {
            let url = image-url (($tags | get $i).tag) $base
            if $url != null {
                $urls = ($urls | append $url)
                $parts = ($parts | append {type: image url: $url})
            }
        }
    }
    let text = $parts | where type == text | each {get text} | str join '' | str replace -ar '[ \t]+' ' ' | str trim
    {text: $text, images: $urls, parts: $parts}
}

# 作答可能只有文件。仅解析 iframe 的元数据，不访问 src。
def files [node, selector] {
    $node | query web -q $selector -m | each {|frame|
        let data = attr $frame iframe data | default ''
        let prop = if ($data | str starts-with '{') { try { $data | from json } catch { {} } } else { {} }
        let src = attr $frame iframe src
        let params = try { query-fields $src } catch { {} }
        let id = $params.objectid? | default $prop.objectid? | default $prop.objectId? | default (if $data =~ '^[a-fA-F0-9]{32}$' { $data })
        let name = $prop.name? | default $prop.filename? | default (attr $frame iframe name) | default (attr $frame iframe title)
        let file = {name: $name object_id: $id} | compact --empty
        if ($file | is-not-empty) { $file }
    }
}

def fill-pair [dt, dd, base] {
    let key = html-text $dt | str replace -ar '^\n+|\n+$' '' | str trim
    if $key =~ '我的答案|正确答案' {
        {
            correct: ($key =~ '正确答案')
            value: (html-text $dd | str replace -ar '^\n+|\n+$' '' | str trim)
            images: (images $dd 'img' $base)
            files: (files $dd 'iframe')
        }
    }
}

# 部分已完成/待批阅作业把作答富文本编码在 .stem_answer 的 textarea 中。
def inline-answers [node, base] {
    let frames = $node | query web -q '.stem_answer textarea' -m
    if ($frames | is-empty) { return [] }
    $frames | each {|frame|
        let raw = $frame | parse -r '(?is)<textarea[^>]*>(?<body>.*?)</textarea>' | get -o 0.body | default ''
        let decoded = ('<textarea>' + $raw + '</textarea>') | query web -q 'textarea' | flatten | str join ''
        let blocks = if ($decoded | is-not-empty) {
            blocks ordered $decoded [] | where type not-in [image video audio quiz document embed]
        } else { [] }
        let text = $blocks | each {|b| $b | get -o text } | where {|v| ($v | default '') != '' } | str join (char nl) | str trim
        let markdown = $blocks | each {|b| $b | get -o markdown } | where {|v| ($v | default '') != '' } | str join ((char nl) + (char nl)) | str trim
        let imgs = if ($decoded | is-not-empty) { images $decoded 'img' $base } else { [] }
        let fls = if ($decoded | is-not-empty) { files $decoded 'iframe' } else { [] }
        {value: $text markdown: $markdown images: $imgs files: $fls}
    }
}

def question [node, index, base] {
    let title = label $node '.mark_name .colorShallow' | default ''
    let heading = label $node '.mark_name,.question-title,.questionTitle' | default ''
    let number = $heading | parse -r '^\s*(?<n>\d+)\s*[.、．]' | get -o 0.n | default ($index + 1) | into int
    let kind = $title | parse -r '[(（【]\s*(?<t>[^()（）【】,，、\s]+题)' | get -o 0.t
    let points = $title | parse -r '(?<n>\d+(?:\.\d+)?)\s*分' | get -o 0.n
    let id = attr $node '.questionLi,.question-item' id | default '' | parse -r '^question[_-]?(?<n>\d+)$' | get -o 0.n
    let core_stem = text-label $node '.mark_name .qtContent'
    let heading_text = first-text $node ['.mark_name' '.question-title' '.questionTitle']
    let stem = if $core_stem != '' { $core_stem } else if $heading_text != '' {
        $heading_text
        | str replace -r '^\s*\d+\s*[.、．]\s*' ''
        | str replace $title ''
        | str replace -ar '[ \t]+' ' '
        | str replace -ar '^\n+|\n+$' ''
        | str trim
    } else if $node !~ 'mark_answer|mark_score|mark_letter' {
        text-label $node '.questionLi,.question-item'
    } else { '' }
    let option_selector = '.mark_letter .workTextWrap,.question-options li'
    let option_nodes = $node | query web -q $option_selector -m
    let parsed_options = if ($option_nodes | describe) =~ '^(list|table)' {
        $option_nodes | each {|html| option-content $html $base}
    } else { [] }
    let choices = $parsed_options | each {|o| $o.text}
    # 批阅页选择题用相邻节点表示标签和值。主观题的 dt 还含分数，只读 dd。
    let parts = $node | query web -q '.mark_key > *' | each { str join '' | str trim }
    let paired = $parts | enumerate | each {|p|
        if $p.item =~ '^(我的答案|正确答案)\s*[:：]' {
            let inline = $p.item | str replace -r '^.*?[:：]\s*' ''
            let value = $inline | default --empty ($parts | get -o ($p.index + 1))
            if ($value | is-not-empty) and $value !~ '^(我的答案|正确答案)\s*[:：]' {
                {correct: ($p.item =~ '^正确答案') value: $value}
            }
        }
    }
    let filled = $node | query web -q '.mark_fill' -m | each --flatten {|zone|
        let dts = $zone | query web -q 'dt' -m
        let dds = $zone | query web -q 'dd' -m
        if ($dts | length) > 1 and ($dts | length) == ($dds | length) {
            $dts | enumerate | each {|p| fill-pair $p.item ($dds | get $p.index) $base }
        } else if ($dts | is-not-empty) {
            let key = html-text $dts.0 | str replace -ar '^\n+|\n+$' '' | str trim
            if $key =~ '我的答案|正确答案' {
                {correct: ($key =~ '正确答案')
                 value: ($dds | each {|dd| html-text $dd | str replace -ar '^\n+|\n+$' '' | str trim } | str join (char nl))
                 images: ($dds | each --flatten {|dd| images $dd 'img' $base })
                 files: ($dds | each --flatten {|dd| files $dd 'iframe' })}
            }
        }
    }
    let values = $paired | append $filled
    let mine = $values | where correct == false
    let right = $values | where correct == true
    let inline = if ($mine | is-empty) { inline-answers $node $base } else { [] }
    let inline_text = $inline | each {|a| $a.value? | default '' } | where {|v| $v != '' } | str join (char nl)
    let inline_markdown = $inline | each {|a| $a.markdown? | default '' } | where {|v| $v != '' } | str join ((char nl) + (char nl))
    let inline_images = $inline | each {|a| $a.images? | default [] } | flatten
    let inline_files = $inline | each {|a| $a.files? | default [] } | flatten
    let stem_images = images $node '.mark_name img' $base
    let material_images = images $node '.readDiv img' $base
    let item = {
        number: $number
        question_id: $id
        type: $kind
        text: $stem
        material: (first-text $node ['.readDiv .textresult' '.readDiv'])
        score: (score (label $node '.mark_score .totalScore'))
        max_score: (score $points)
        answer: (
            if ($mine | is-not-empty) {
                $mine | each {get value} | str join (char nl)
            } else {
                $inline_text
            }
        )
        answer_markdown: $inline_markdown
        is_correct: (match (label $node '.mark_score .result,.mark_result,.answer-result') {
            '回答正确' | '答对了' | '正确' => true
            '回答错误' | '答错了' | '错误' => false
            _ => null
        })
        correct_answer: ($right | each {get value} | str join (char nl))
        analysis: (
            first-text $node ['.analysis .workTextWrap' '.analysis .qtContent' '.analysis']
        )
    } | compact --empty
    let media = {
        options: $choices
        option_items: (if ($parsed_options | is-not-empty) { $parsed_options })
        images: ($stem_images | append $material_images)
        stem_images: (if ($stem_images | is-not-empty) { $stem_images })
        material_images: (if ($material_images | is-not-empty) { $material_images })
        files: (files $node '.mark_name iframe,.readDiv iframe')
        answer_files: (
            if ($mine | is-not-empty) {
                $mine | each --flatten {get -o files}
            } else {
                $inline_files
            }
        )
        correct_answer_files: ($right | each --flatten {get -o files})
        answer_images: (
            if ($mine | is-not-empty) {
                $mine | each --flatten {get -o images}
            } else {
                $inline_images
            }
        )
        correct_answer_images: ($right | each --flatten {get -o images})
    }
    $item | merge ($media | compact --empty)
}

# 独立章节测验将答案标签和内容放在相邻节点中，题面和反馈必须分别读取。
def quiz-question [node, index, base] {
    let title = first-text $node ['.Zy_TItle .clearfix' '.Zy_TItle']
    if ($title | is-empty) { errors raise 'CX_PARSE_ERROR 章节测验缺少题干' }
    let header = $title | parse -r '^\s*(?:\d+[.、．]?)?\s*【(?<kind>[^】]+)】\s*(?<stem>[\s\S]*)' | get -o 0
    let choices = $node | query web -q '.Zy_ulTop li' -m | each {|li|
        let key = label $li i | default '' | str trim -c '.' | str trim -c '、' | str trim -c '．'
        let text = label $li a | default ''
        {key: $key text: $text images: (images $li img $base)}
    }
    let pairs = $node | parse -r '(?is)<span\b[^>]*>\s*(?<key>我的答案|正确答案|答案解析)\s*[:：]\s*</span>\s*<div\b[^>]*>(?<value>.*?)</div>'
        | each {|pair| {key: $pair.key value: (html-text $pair.value | str trim)} }
    let field = {|k|
        let value = $pairs | where key == $k | get value | str join (char nl) | str trim
        if $value != '' or $header.kind? != '填空题' or $k == '答案解析' { return $value }
        # 多空题的标签与段落相邻，保留空号，不串入正确答案或解析。
        let section = $node | split row -r ('<span\b[^>]*>\s*' + $k + '\s*[:：]\s*</span>') | get -o 1 | default ''
            | split row -r '<span\b[^>]*>\s*(?:我的答案|正确答案|答案解析)\s*[:：]' | first
        $section | parse -r '(?s)(?<slot>第[一二三四五六七八九十百零0-9]+空)[:：](?:&nbsp;|\s)*<p\b[^>]*>(?<value>.*?)</p>'
            | each {|v|
                let text = html-text $v.value | str trim
                if $text != '' { $"($v.slot)：($text)" }
            } | str join (char nl)
    }
    {
        number: ($index + 1)
        type: $header.kind?
        text: ($header.stem? | default $title | str trim)
        options: ($choices | each {|o| $"($o.key). ($o.text)" })
        option_items: $choices
        images: (images $node '.Zy_TItle img' $base)
        answer: (do $field 我的答案)
        correct_answer: (do $field 正确答案)
        analysis: (do $field 答案解析)
    } | compact --empty
}

# 批阅页正文只包含题干和选项，避免把答案、分数、弹窗和脚本拼入题干。
export def homework-detail [html, base] {
    if $html =~ '^\s*[\[{]' {
        let payload = $html | from json
        let markup = $payload.html? | default $payload.data?.html? | default $payload.data?
        if ($markup | describe) == 'string' and $markup =~ '^\s*<' { return (homework-detail $markup $base) }
        errors raise 'CX_PARSE_ERROR 未识别作业详情 JSON，可用 --raw 查看原始响应'
    }
    let h = $html | str replace -ar '(?is)<(script|style|noscript)\b[^>]*>.*?</(?:script|style|noscript)>' ''
    let title = label $h '.mark_title' | default (label $h '.work-title') | default (label $h h1)
    let head = label $h '.infoHead' | default ''
    let max = $head | parse -r '满分\s*[:：]?\s*(?<n>\d+(?:\.\d+)?)' | get -o 0.n
    let quiz = $h =~ 'Zy_TItle' and $h =~ '我的答案|正确答案'
    let items = if $quiz {
        $h | query web -q '.TiMu' -m | enumerate | each {|p| quiz-question $p.item $p.index $base }
    } else {
        $h | query web -q '.questionLi,.question-item' -m | enumerate | each {|p| question $p.item $p.index $base }
    }
    let marking = ($items | is-not-empty) and ($quiz or $h =~ 'mark_name|fanyaMarking')
    let text = if $marking {
        $items | each {|q| [$q.text? $q.material?] | append ($q.options? | default []) | compact --empty | str join (char nl) } | str join ((char nl) + (char nl))
    } else {
        first-text $h ['.work-detail' 'main' 'article' '.content']
    }
    if ($items | is-empty) and ($text | is-empty) {
        errors raise 'CX_PARSE_ERROR 未找到作业题目或正文，请确认链接和查看权限'
    }
    {
        name: $title
        text: $text
        description: (if not $marking and ($items | is-not-empty) { $text })
        questions: ($items | each {|q| $q.text? | default '' })
        question_items: $items
        review_source: (if $quiz { "quiz" })
        score: (score (label $h '.resultNum'))
        max_score: (score $max)
    }
}

def md-text [v] {
    $v | into string | str replace -ar '([\\*_\x60\[\]<>])' '\$1' | str replace -ar '(?m)^([#>+-]) ' '\$1 '
}

def points-label [item] {
    if $item.score? != null and $item.max_score? != null {
        $"得分 ($item.score) / ($item.max_score)"
    } else if $item.score? != null { $"得分 ($item.score)" } else if $item.max_score? != null { $"满分 ($item.max_score)" }
}

def md-image [url, title] {
    if $url =~ '^https?://[^\x00-\x20<>]+$' { '![' + $title + '图片](<' + $url + '>)' } else { '【' + $title + '图片】' }
}

def md-media [images, files, title] {
    let pics = $images | default [] | each {|url| md-image $url $title }
    $pics | append ($files | default [] | each {|file|
        '【' + $title + '附件】' + (md-text ($file.name? | default ''))
    })
}

def md-option [item] {
    let parts = $item.parts? | default []
    if ($parts | is-empty) {
        let text = md-text ($item.text? | default '')
        let imgs = $item.images? | default [] | each {|url| md-image $url 选项 } | str join ' '
        if $text != '' and $imgs != '' { $text + ' ' + $imgs } else { $text + $imgs } | str trim
    } else {
        mut out = ''
        for part in $parts {
            if $part.type == 'text' {
                let piece = md-text ($part.text? | default '')
                if $piece != '' {
                    if $out != '' and ($out !~ '\s$') and ($piece !~ '^\s') { $out += ' ' }
                    $out += $piece
                }
            } else if $part.type == 'image' {
                let piece = md-image ($part.url? | default '') 选项
                if $out != '' and ($out !~ '\s$') { $out += ' ' }
                $out += $piece
            }
        }
        $out | str trim
    }
}

# 先完成字段脱敏，再生成 Markdown。附件仅显示名称，不加载嵌入页面。
export def render-homework [item: record]: nothing -> string {
    let gap = (char nl) + (char nl)
    let heading = '# ' + (md-text ($item.name? | default '作业'))
    let body = $item.question_items | each {|q|
        let title = [$"## 第 ($q.number) 题" $q.type? (points-label $q)] | compact --empty | str join ' · '
        let has_items = $q.option_items? | is-not-empty
        let options = if $has_items {
            $q.option_items | each {|o| '- ' + (md-option $o) } | str join (char nl)
        } else {
            $q.options? | default [] | each {|v| '- ' + (md-text $v) } | str join (char nl)
        }
        let stem_media = if $has_items {
            let pics = if 'stem_images' in $q { $q.stem_images? } else if not ('material_images' in $q) { $q.images? } else { [] }
            md-media $pics [] 题目
        } else { [] }
        let material_media = if $has_items {
            let pics = if 'material_images' in $q { $q.material_images? } else { [] }
            md-media $pics [] 材料
        } else { [] }
        let tail_media = if $has_items { md-media [] $q.files? 题目 } else { md-media $q.images? $q.files? 题目 }
        [
            $title
            (if $q.text? != null { md-text $q.text })
            ...$stem_media
            (if $q.material? != null { '**阅读材料**' + $gap + (md-text $q.material) })
            ...$material_media
            $options
            ...$tail_media
            (if ($q.answer_markdown? | is-not-empty) { '**我的答案**' + $gap + $q.answer_markdown } else if $q.answer? != null { '**我的答案** ' + (md-text $q.answer) })
            ...(md-media $q.answer_images? $q.answer_files? 作答)
            (if $q.correct_answer? != null { '**正确答案** ' + (md-text $q.correct_answer) })
            ...(md-media $q.correct_answer_images? $q.correct_answer_files? 参考答案)
            (if $q.analysis? != null { '**解析** ' + (md-text $q.analysis) })
        ] | compact --empty | str join $gap
    }
    let intro = if ($body | is-empty) { md-text ($item.text? | default '') } else if $item.description? != null {
        md-text $item.description
    }
    [
        $heading
        (points-label $item)
        $intro
        ...$body
    ] | compact --empty | str join $gap
}

export def response-time [r] {
    try {
        $r.headers.response | where name =~ '(?i)^date$' | first | get value | into datetime | date to-timezone local
    } catch { date now }
}

# 未知精确秒数的倒计时保留估计标志。剩余时间可以超过 24 小时。
export def timing [text, at] {
    let t = $text | default ''
    let stamps = dates $t
    let is_start = ($stamps | length) > 1 or $t =~ '开始|发布'
    let start = if $is_start {
        $stamps | get -o 0
    }
    let end = if ($stamps | length) > 1 {
        $stamps.1
    } else if not $is_start {
        $stamps | get -o 0
    }
    let remaining = if $t =~ '剩余|距.*截止|还剩' and $t !~ '距.*开始|后开始' {
        let units = $t | parse -r '(?<n>\d+)\s*(?<unit>天|日|小时|时|分钟|分|秒钟|秒)'
        if ($units | is-not-empty) {
            $units | reduce -f 0sec {|part sum|
                let factor = match $part.unit {
                    '天' | '日' => 1day
                    '小时' | '时' => 1hr
                    '分钟' | '分' => 1min
                    _ => 1sec
                }
                $sum + ($factor * ($part.n | into int))
            }
        }
    }
    let estimated = $end == null and $remaining != null
    {
        start_time: $start
        deadline_text: $text
        remaining: $remaining
        deadline: (if $estimated { $at + $remaining } else { $end })
        deadline_estimated: $estimated
    }
}

# 全部作业页的目标地址在 li[data] 中，倒计时不等于绝对截止时间。
export def homework [html, base, at] {
    $html | query web -q '.bottomList li[data],.task-list li[data],li[data*="workId="],li[data*="activeId="]' -m | each {|node|
        let url = resolve-link $node $base
        let q = query-fields $url
        let title = label-first $node ['.right-content > p:first-of-type' 'h3' '.title'] | default ''
        let state = label-first $node ['.stuStatus' '.work-status' '.status']
        let time = label-first $node ['.time' '.deadline' '.endTime']
        let timing = timing $time $at
        let grade = label-first $node ['.score' '.mark' '.grade']
        {name: $title course_name: (label-first $node ['.courseName']) course_id: $q.courseid? class_id: ($q.classid? | default $q.clazzid?)
         kind: (if $q.activeid? != null { 'activity' } else { 'homework' }) activity_id: $q.activeid?
         work_id: ($q.workid? | default (attr $node '[workid]' workid)) answer_id: $q.answerid? url: $url
         status: $state submitted: (submitted $state)
         score: (score ($grade | default $state)) max_score: (score (label-first $node ['.maxScore']))
         raw: {status: $state time: $time score: $grade}} | merge $timing
    }
}

def cell [headers, values, re, fallback] {
    let i = if ($headers | is-empty) { $fallback } else {
        $headers | enumerate | where {|p| $p.item =~ $re } | get -o 0.index
    }
    if $i != null {
        $values | get -o $i | default --empty null
    }
}

# 考试列表根据列头映射字段，状态和作答状态分别保留。
export def course-exams [html, course] {
    $html | query web -q '.bottomList li' -m | each {|node|
        let click = attr $node 'div[onclick]' onclick | default ''
        let args = $click | parse -r '^(?:goTest|viewExamAnswer)\((?<args>[^)]*)\)' | get -o 0.args | default '' | split row ',' | each {|v| $v | str replace -ar '[\x27"\s]+$|^[\x27"\s]+' '' }
        let test = $click | str starts-with 'goTest('
        let view = $click | str starts-with 'viewExamAnswer('
        let state = label $node '.status'
        let end = if $test { dates $args.3? | get -o 0 }
        {name: (label $node '.right-content p:not(.status)') status: $state submitted: (submitted $state)
         exam_id: (if $test { $args.1? } else if $view { $args.0? })
         answer_id: (if $view { $args.1? }) paper_id: (if $test { $args.4? })
         course_id: ($course.course_id? | default (if $test { $args.0? })) class_id: $course.class_id?
         deadline: $end deadline_text: (label $node '.time') start_time: null score: null url: null}
    }
}

export def exams [html, base] {
    let tables = $html | query web -q 'table' -m
    $tables | each --flatten {|table|
        let headers = $table | query web -q 'th' | each {str join '' | str replace -ar '\s+' ''}
        $table | query web -q 'tr.dataTr' -m | each {|fragment|
            let row = $"<table>($fragment)</table>"
            let cells = $row | query web -q 'td' | each {str join ' ' | str replace -ar '\s+' ' ' | str trim}
            let title = cell $headers $cells '考试名称|试卷名称' 1
            let span = cell $headers $cells '考试时间|起止时间' 2
            let times = dates $span
            let state = cell $headers $cells '^考试状态$' 5
            let answer = cell $headers $cells '作答状态|交卷状态' 6
            let grade = cell $headers $cells '^(分数|成绩|考试成绩)$' 7
            let minutes = cell $headers $cells '考试时长' 3
            let url = resolve-link $row $base
            let q = query-fields $url
            {name: $title url: $url course_id: ($q.courseid? | default (attr $row '[data-courseid]' data-courseid))
             exam_id: ($q.examid? | default $q.paperid? | default $q.id? | default (attr $row '[data-examid]' data-examid))
             course_name: (cell $headers $cells '^课程名称$' null)
             status: $state answer_status: $answer submitted: (submitted ($answer | default $state))
             start_time: ($times | get -o 0) deadline: ($times | get -o 1) deadline_text: $span
             duration: (try { ($minutes | into int) * 1min }) score: (score $grade)
             max_score: (score (cell $headers $cells '^满分$' null)) raw: {columns: $cells headers: $headers}}
        }
    }
}

export def work-pages [s, link, opts, course, ref] {
    if $opts.page < 1 {
        errors raise '页码不能小于 1' --labels [
            (errors label '请输入不小于 1 的整数' $opts.page_span?)
        ]
    }
    net pages $opts null {|page token|
        let url = net query $link {pageNum: $page}
        let r = net fetch $s $url $ref
        let count = $r.html | parse -r 'pageNum\s*:\s*(?<pages>\d+)' | get -o 0.pages | default 1 | into int
        let rows = if $opts.raw or $opts.full { net output $r $opts.full } else {
            let items = homework $r.html $r.url (response-time $r)
            if ($items | is-empty) and $r.html !~ '暂无|没有作业|no-content|noData|empty|没有更多' { errors raise 'CX_PARSE_ERROR 未识别作业列表' }
            $items | where {|x|
                ($course.course_id? == null or (net id-key $x.course_id?) == (net id-key ($course.course_id | into string))) and ($course.class_id? == null or (net id-key $x.class_id?) == (net id-key ($course.class_id | into string)))
            } | each {|x| $x | update course_name ($x.course_name | default $course.name?) }
        }
        {rows: $rows next: (if $page < $count { $page + 1 })}
    }
}
