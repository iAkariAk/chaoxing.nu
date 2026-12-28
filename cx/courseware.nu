use internal/privacy.nu
use internal/net.nu
use internal/jobs.nu
use internal/errors.nu
use course_catalog.nu

def kind [t] {
    match ($t | str lowercase) {
        'afolder' => 'folder'
        'video' | 'mp4' | 'mkv' | 'flv' => 'video'
        'audio' | 'mp3' | 'wav' => 'audio'
        'jpg' | 'jpeg' | 'png' | 'gif' | 'webp' | 'image' | 'insertimage' | 'insertimg' | 'insertpicture' => 'image'
        'insertvideo' => 'video'
        'insertaudio' => 'audio'
        'insertdoc' => 'document'
        'zip' | '7z' | 'rar' | 'tar' | 'gz' => 'archive'
        'url' | 'link' | 'hyperlink' => 'link'
        'live' | 'livestream' => 'live'
        'book' | 'ebook' => 'book'
        'text' | 'richtext' => 'text'
        'discussion' | 'bbs' => 'discussion'
        'homework' => 'homework'
        'workid' | 'work' | 'quiz' => 'quiz'
        'document' | 'doc' | 'docx' | 'ppt' | 'pptx' | 'xls' | 'xlsx' | 'pdf' => 'document'
        _ => 'other'
    }
}

def extension [name, t] {
    let ext = $name | path parse | get extension
    if $ext != '' {
        $ext | str lowercase
    } else if $t in [
        pdf
        ppt
        pptx
        doc
        docx
        mp4
        mp3
        xls
        xlsx
    ] {
        $t
    } else {
        ''
    }
}

def walk [s, c, folder, enc, path, seen, recursive, opts] {
    if $folder in $seen { errors raise '资料目录循环引用' }
    let args = course_catalog params $c
    let query = (
        if $folder == '0' {
            $args
        } else {
            $args | merge {dataId: $folder enc: $enc}
        }
    ) | url build-query
    let urls = course_catalog origins $c | each {|host|
        let suffix = $"coursedata/stu-datalist?($query)"
        [$"($host)/mooc2-ans/($suffix)" $"($host)/mooc2-ans/mooc2-ans/($suffix)"]
    } | flatten
    let refer = course_catalog home $c
    if $opts.raw or $opts.full {
        return (
            net paginate $s $urls $refer $opts.page $opts.all true {|res| net output $res $opts.full } --page-span $opts.page_span?
        )
    }
    net paginate $s $urls $refer $opts.page $opts.all true {|res| net parse-page materials $res.html } --page-span $opts.page_span?
    | each --flatten {|item|
        let ext = extension $item.name $item.type
        let category = if (kind $item.type) == 'other' { kind $ext } else { kind $item.type }
        let row = $item | merge {
            course_id: $c.course_id class_id: $c.class_id cpi: $c.cpi? host: $c.host? course_name: $c.name?
            source: material path: $path kind: $category size: (try { $item.size_text | into filesize })
            extension: $ext downloadable: (if $item.type == 'afolder' { false } else if $item.data_id != null { true })
        }
        if $recursive and $item.type == 'afolder' {
            if ($item.data_id | is-empty) { errors raise '缺少资料目录 ID' }
            let next = [$path $item.name] | where $it != '' | str join '/'
            [true false] | each --flatten {|self|
                if $self { $row } else { walk $s $c $item.data_id $item.enc $next ($seen | append $folder) true ($opts | update page 1) }
            }
        } else { [$row] }
    }
}

# 列出课程资料。
@example '递归列出课程资料' { cx courses | first | cx course materials --recursive --all }
export def "course materials" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --recursive # 递归遍历子目录
    --folder: string # 目录标识
    --enc: string # 资料目录的校验参数
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> oneof<table, string, record, list<string>>
    string -> oneof<table, string, record, list<string>>
    table -> oneof<table, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --per-row --preserve=($raw or $full) $redact $session false true {
        let input = $in
        let s = net options $session $timeout $debug
        let c = course_catalog ready $s $input
        let dir = $c.kind? == 'folder'
        let id = $folder | default (if $dir { $c.data_id } else { '0' })
        let path = if $dir { [$c.path $c.name] | where $it != '' | str join '/' } else { '' }
        walk $s $c $id ($enc | default $c.enc? | default '') $path [] $recursive {page: $page all: $all raw: $raw full: $full page_span: $page_span}
    }
}

def card-data [html] {
    let json = $html | parse -r '(?s)\bmArg\s*=\s*(?<arg>\{.*?\})\s*;' | get -o 0.arg
    if $json != null { return ($json | from json) }
    let frames = net parse-page frames $html
    if ($frames | is-not-empty) { return {attachments: $frames} }
    let objects = $html | parse -r "(?i)objectid(?:&quot;|['\"])?\\s*[:=]\\s*(?:&quot;|['\"])?(?<objectid>[a-f0-9]{32})" | uniq-by objectid
    if ($objects | is-not-empty) { return {attachments: $objects} }
    if $html =~ 'ans-cc|ans-richtext|ans-attach-ct' {
        return {
            attachments: []
        }
    }
    errors raise '未识别章节卡片'
}

def resource-url [v, base] {
    if ($v | is-empty) or $v =~ '^(?i:javascript|data|blob|mailto):|^#' { return null }
    let u = try { net absolute $base $v }
    if ($u | default '') =~ '^https?://' { $u }
}

export def card-args [html, base?: string] {
    let data = card-data $html
    let scope = if ($html | query web -q '.ans-cc' -m | is-not-empty) { '.ans-cc:not(.ans-cc .ans-cc)' } else { '.ans-richtext:not(.ans-richtext .ans-richtext)' }
    let root = $base | default $"($net.study)/mooc-ans/knowledge/cards"
    let rich = $html | query web -q $scope -m | str join (char nl)
    let plain = $rich
    | str replace -ar '(?is)<(script|style)\b[^>]*>.*?</(?:script|style)>' ''
    | str replace -ar '(?i)<br\s*/?>|</(?:p|div|li|tr|h[1-6]|blockquote)>' (char nl)
    | str replace -ar '(?i)</(?:td|th)>' (char tab)
    let text = $plain | query web -q $scope | flatten | str join | lines | each {str trim} | where $it != '' | str join (char nl)
    let links = $rich | query web -q 'a[href]' -a href | each {|v| resource-url $v $root } | uniq
    let images = $rich | query web -q 'img' -m | each {|img|
        let src = $img | query web -q 'img' -a data-original | get -o 0 | default --empty ($img | query web -q 'img' -a data-src | get -o 0) | default --empty ($img | query web -q 'img' -a src | get -o 0)
        {url: (resource-url $src $root) alt: ($img | query web -q 'img' -a alt | get -o 0)
         mid: ($img | query web -q 'img' -a mid | get -o 0 | default --empty null)}
    }
    let items = $data.attachments? | default []
    let rows = if ($items | is-empty) and ($text | is-not-empty) {
        [
            {type: text, name: $text, text: $text}
        ]
    } else { $items }
    $data | merge {attachments: $rows text: $text links: $links images: $images rich_html: $rich}
}

def chapter-cards [s, ch, index, selected, raw, full] {
    if $ch.locked? == true { return [] }
    let id = $ch.chapter_id
    let base = {
        courseId: $ch.course_id
        clazzid: $ch.class_id
        chapterId: $id
        cpi: ($ch.cpi? | default '')
        mooc2: '1'
    }
    let refer = $"($net.study)/mycourse/studentstudy?($base | merge {enc: ($ch.study_enc? | default '')} | url build-query)"
    let auto = $index == null and $selected == null
    let indexes = if $selected != null {
        $selected | uniq
    } else if $index != null {
        [$index]
    } else {
        0..128
    }
    $indexes | generate {|i seen|
        let args = course_catalog params $ch | merge {knowledgeid: $id num: $i v: '20160407-1'}
        let tail = $"knowledge/cards?($args | url build-query)"
        let page = try {
            net fetch $s $"($net.study)/mooc-ans/($tail)" $refer
        } catch {|e|
            if $e.msg !~ 'CX_NOT_FOUND' { errors raise $e.msg }
            net fetch $s $"($net.study)/($tail)" $refer
        }
        # 越界模板仍为 HTTP 200。只有未替换的模板变量和空容器同时出现才表示结束。
        if $page.html =~ '(?m)^\s*mArg\s*=\s*\$mArg\s*;' and $page.html !~ '\bmArg\s*=\s*\{' and $page.html =~ '<div\s+class="ans-cc">\s*</div>' {
            if $auto { return {} }
            if not $raw and not $full { errors raise 'CX_NOT_FOUND 卡片索引超出范围' }
        }
        if $auto and $i == 128 { errors raise 'CX_PARSE_ERROR 未识别卡片列表结束标记' }
        if ($raw or $full) and not $auto {
            return {out: (net output $page $full) next: $seen}
        }
        let data = card-args $page.html $page.url
        let d = $data.defaults?
        for pair in [[$d.knowledgeid? $id] [$d.courseid? $ch.course_id] [$d.clazzId? $ch.class_id]] {
            if $pair.0 != null and (jobs key $pair.0) != (jobs key $pair.1) { errors raise 'CX_PARSE_ERROR 卡片章节上下文不一致' }
        }
        let card_id = jobs key $d.cardid?
        if $auto and $card_id == null { errors raise 'CX_PARSE_ERROR 未知卡片模板，无法确认卡片数量' }
        if $card_id != null {
            if $card_id in $seen { errors raise 'CX_PARSE_ERROR 同一章节返回了重复卡片' }
        }
        let row = if $raw or $full { net output $page $full } else {
            $ch | merge {card_index: $i card_id: $card_id card_count: null
                attachments: $data.attachments text: $data.text links: $data.links images: $data.images rich_html: $data.rich_html raw: $data}
        }
        {out: $row next: (if $card_id == null { $seen } else { $seen | append $card_id })}
    } []
}

# 读取章节卡片。
#
# 每张卡片包含 card_index、attachments、links、images 和 raw，保留可用的章节字段、card_id、card_count、text 和 rich_html。
@example '读取第一节的全部卡片' { cx courses | first | cx course chapters | first | cx chapter cards }
export def "chapter cards" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --index: int # 卡片索引，从 0 开始
    --indexes: list<int> # 按给定顺序读取多个卡片索引并去重
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> oneof<table<card_index: int, attachments: table, links: list<string>, images: table, raw: record>, list<string>, table<url: string, status: int, body: string, headers: record, history: table, set_cookies: list>>
    table -> oneof<table<card_index: int, attachments: table, links: list<string>, images: table, raw: record>, list<string>, table<url: string, status: int, body: string, headers: record, history: table, set_cookies: list>>
] {
    let index_span = if $index != null { (metadata $index).span }
    let indexes_span = if $indexes != null { (metadata $indexes).span }
    let unsafe = $session != null
    $in | privacy stream --collect=$collect --per-row --preserve=($raw or $full) $redact $session false true {
        let rows = $in
        let s = net options $session $timeout $debug
        check-card-indexes $index $indexes $index_span $indexes_span --unsafe=$unsafe
        [$rows] | each --flatten { $in } | each --flatten {|ch|
            if $collect and $index == null and $indexes == null and not ($raw or $full) {
                let pages = chapter-cards $s $ch $index $indexes $raw $full
                $pages | update card_count ($pages | length)
            } else { chapter-cards $s $ch $index $indexes $raw $full }
        }
    }
}

def check-card-indexes [
    index
    indexes
    index_span?: record<start: int, end: int>
    indexes_span?: record<start: int, end: int>
    --unsafe
] {
    if $index != null and $indexes != null {
        errors raise '不能同时指定 --index 和 --indexes' --unsafe=$unsafe --labels [
            (errors label '已指定单个索引' $index_span)
            (errors label '不能与 --index 同时使用' $indexes_span)
        ]
    }
    if $index != null and $index < 0 {
        errors raise '卡片索引不能为负数' --unsafe=$unsafe --labels [
            (errors label '索引不能小于 0' $index_span)
        ]
    }
    if $indexes != null and ($indexes | any {|v| $v < 0 }) {
        let bad = $indexes | where $it < 0 | first
        let bad_span = (metadata $bad).span
        errors raise '卡片索引不能为负数' --unsafe=$unsafe --labels [
            (
                errors label '索引不能小于 0' ($bad_span | default $indexes_span)
            )
        ]
    }
}

export def extract [card] {
    $card.attachments | each {|a|
        let p = $a.property? | default {}
        let id = $p.objectid? | default $p.objectId? | default $a.objectid? | default $a.objectId?
        let t = $a.type? | default $p.type? | default $p.module? | default $a.module? | default 'other'
        let img = if (kind $t) == 'image' {
            let mid = $p.mid? | default $a.mid?
            $card.images? | default [] | where {|v|
                (($mid | is-not-empty) and $v.mid? == $mid) or (($id | is-not-empty) and (($v.url? | default '') | str contains $id))
            } | get -o 0
        }
        let label = $p.name? | default --empty $a.name? | default --empty $p.title? | default --empty $a.filename? | default --empty $a.title? | default --empty $img.alt?
        let ext = if (kind $t) in [text quiz discussion link] { '' } else { extension ($label | default '') $t }
        let k = if (kind $t) == 'other' { kind $ext } else { kind $t }
        {course_id: $card.course_id? class_id: $card.class_id? cpi: $card.cpi? course_name: $card.course_name?
         chapter_id: $card.chapter_id? chapter: $card.number? card_index: $card.card_index?
         source: chapter path: ($card.name? | default $card.chapter_id?) parent_id: $card.parent_id? card_id: ($card.card_id? | default $card.defaults?.cardid?)
         name: $label type: $t kind: $k extension: $ext object_id: $id
         size: (try { $p.size? | default $a.size? | into int | into filesize })
         text: $a.text? pages: (try { $p.pagenum? | into int }) work_id: ($p.workid? | default $p.workId? | default $a.workid? | default $a.workId?)
         href: ($p.url? | default --empty $a.url? | default --empty $img.url?)
         downloadable: (($p.url? | default --empty $a.url? | default --empty $img.url?) | is-not-empty)
         raw: $a} | merge (jobs resolve $card $a)
    }
}

# 列出卡片附件。
#
# 可选字段包括 name、object_id、work_id、job_id、completed、completed_source、completed_at 和章节上下文。
@example '列出第一节中标为任务点的附件' { cx courses | first | cx course chapters --quick | first | cx chapter attachments | where is_job == true }
@example '提取第一张卡片的附件' { cx courses | first | cx course chapters | first | cx chapter attachments --index 0 }
export def "chapter attachments" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --index: int # 卡片索引，从 0 开始
    --indexes: list<int> # 按给定顺序读取多个卡片索引并去重
    --timeout: duration # 请求超时时间
    --debug # 显示请求诊断信息
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> table<kind: string, source: string, is_job: bool, raw: record, status_conflict: bool, job_matched: bool>
    table -> table<kind: string, source: string, is_job: bool, raw: record, status_conflict: bool, job_matched: bool>
] {
    let index_span = if $index != null { (metadata $index).span }
    let indexes_span = if $indexes != null { (metadata $indexes).span }
    let unsafe = $session != null
    $in | privacy stream --collect=$collect --per-row $redact $session false true {
        let rows = $in
        [$rows] | each --flatten { $in } | each --flatten {|row|
            if 'attachments' in $row { extract $row } else {
                check-card-indexes $index $indexes $index_span $indexes_span --unsafe=$unsafe
                $row | chapter cards --session $session --index $index --indexes $indexes --debug=$debug --timeout $timeout | each --flatten {|c| extract $c }
            }
        }
    }
}

# 列出课程任务点。kind 是统一的英文类别，type 保留平台原值，统计中通常为中文。
# --from-cards 使用附件类型，type 可能是 workid、video 等。筛选测验请使用 kind == quiz。
@example '对照测验的统一类别与平台类型' { cx courses | first | cx course tasks | where kind == quiz | select kind type }
@example '按类型统计首门课程的任务点数量' { cx courses | first | cx course tasks | group-by kind --to-table | update items { length } }
@example '从卡片中列出视频任务点' { cx courses | first | cx course tasks --from-cards | where kind == video }
@example '筛选未完成的任务点' { cx courses | first | cx course tasks | where completed? == false }
export def "course tasks" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --from-cards # 逐张读取卡片并返回任务附件
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> table<kind: string, is_job: bool>
    string -> table<kind: string, is_job: bool>
    table -> table<kind: string, is_job: bool>
] {
    $in | privacy stream --collect=$collect --per-row $redact $session false true {
        let course = $in
        let s = net options $session $timeout $debug
        let rows = $course | course_catalog course chapters --session $s --require-tasks=(not $from_cards)
        if $from_cards { return ($rows | chapter attachments --session $s | where is_job == true) }
        $rows | each --flatten {|ch|
            $ch.jobs | each {|j|
                let k = match $j.type { 视频 => 'video', 章节测验 => 'quiz', 文档 => 'document', 音频 => 'audio', 讨论 => 'discussion', _ => 'other' }
                $j | merge {course_id: $ch.course_id class_id: $ch.class_id course_name: $ch.course_name cpi: $ch.cpi?
                    parent_id: $ch.parent_id parent_source: $ch.parent_source kind: $k is_job: true
                    completed_source: (if $j.completed != null { 'report' })}
            }
        }
    }
}
