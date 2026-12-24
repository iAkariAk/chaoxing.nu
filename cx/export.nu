use internal/privacy.nu
use course_catalog.nu
use chapter_content.nu
use resources.nu safe-name
use presentation.nu ["extract images" "extract links" "extract attachments"]

def safe-segment [raw: string, fallback: string] {
    let stripped = $raw | str replace -ar '^[a-zA-Z]:' '' | str replace -a '..' '_'
    let clean = safe-name $stripped
    if ($clean | is-empty) or $clean in ['.' '..' '_'] { $fallback } else { $clean }
}

def format-ext [format: string] {
    match $format {
        markdown => 'md'
        html => 'html'
        text => 'txt'
        structured => 'json'
        _ => { error make {msg: '不支持的导出格式'} }
    }
}

def chapter-path [chapter, index, all_chapters, ext] {
    let by_id = $all_chapters | where {|c| ($c.chapter_id? | is-not-empty) } | reduce -f {} {|c acc|
        $acc | upsert ($c.chapter_id | into string) $c
    }
    mut parents = []
    mut cur = $chapter.parent_id?
    mut seen = [
        ($chapter.chapter_id? | default '' | into string)
    ]
    while ($cur | is-not-empty) {
        let key = $cur | into string
        if $key in $seen { break }
        $seen = ($seen | append $key)
        let node = $by_id | get -o $key
        if $node == null { break }
        let seg = safe-segment (
            $node.name?
            | default --empty $node.number?
            | default $key
            | into string
        ) $key
        $parents = ($parents | prepend $seg)
        $cur = $node.parent_id?
    }
    let width = [
        2
        ((
            $all_chapters
            | length
            | into string
            | str length -c
        ))
    ] | math max
    let prefix = $index + 1 | into string | fill -a r -w $width -c '0'
    let title = safe-segment (
        $chapter.name?
        | default --empty $chapter.number?
        | default ($chapter.chapter_id? | default 'section')
        | into string
    ) 'section'
    let leaf = $"($prefix)-($title).($ext)"
    ($parents | append $leaf) | str join '/'
}

# 限制导出路径在目标目录内。
def resolve-dest [root: path, rel: string] {
    if $rel =~ '^[a-zA-Z]:|^[/\\]' or ($rel | split row '/' | any {|p| $p in ['' '.' '..'] }) {
        error make {msg: 'CX_UNSUPPORTED 导出路径不安全'}
    }
    let base = $root | path expand
    let parts = $rel | split row '/'
    let target = [$base ...$parts] | path join | path expand
    let prefix = if ($base | str ends-with (char path_sep)) { $base } else { $base + (char path_sep) }
    if $target != $base and not ($target | str starts-with $prefix) {
        error make {msg: 'CX_UNSUPPORTED 导出路径超出目标目录'}
    }
    $target
}

def export-chapter [
    course
    ch
    index
    chapters
    format
    output
    force
    session
    timeout
    debug
    redact
] {
    let ext = format-ext $format
    let rel = chapter-path $ch $index $chapters $ext
    let locked = $ch.locked? == true
    let section = if $locked {
        $ch | select -o course_id class_id course_name chapter_id parent_id number name locked | compact --empty | insert cards []
    } else {
        $ch | chapter_content chapter content --session $session --timeout $timeout --debug=$debug --redact=$redact --collect
    }
    let rendered = if $format == 'structured' { $section } else { chapter_content render $section $format }
    let resources = $section | extract attachments
    let images = $section | extract images
    let links = $section | extract links
    let record = (
        $ch | select -o course_id class_id chapter_id parent_id number name locked | compact --empty
        | upsert course_name ($ch.course_name? | default $course.name?)
        | merge {
            path: $rel
            format: $format
            content: $rendered
            cards_count: ($section.cards | length)
            resources: $resources
            images: $images
            links: $links
        }
        | compact --empty
    )
    if $output == null { return $record }
    let dest = resolve-dest $output $rel
    if ($dest | path exists) and not $force {
        error make {msg: 'CX_UNSUPPORTED 目标文件已存在，请加 --force 覆盖'}
    }
    mkdir ($dest | path dirname)
    let payload = if $format == 'structured' {
        $rendered | to json
    } else {
        $rendered | into string
    }
    $payload | save -r --force=$force $dest
    $record | insert written true
}

# 按章节顺序导出课程正文与资源引用。
#
# 默认按章返回相对路径、正文与资源引用；指定 --output 时写入本地目录，默认不覆盖已有文件。
@example '以 Markdown 导出首门课程的首节' 'cx courses | first | cx course export --format markdown | first'
@example '脱敏导出整门课程的纯文本' 'cx courses | first | cx course export --format text --redact'
export def "course export" [
    --format: string@[markdown html text structured] = 'markdown' # 内容格式
    --output(-o): path # 可选输出目录，仅显式指定时写盘
    --force(-f) # 写入时允许覆盖已有文件
    --session: record # 本次使用的会话，默认使用已加载的会话
    --timeout: duration # 单次请求超时时间
    --debug # 显示请求诊断信息
    --collect # 收集完整结果
    --redact # 渲染前等长遮盖个人信息
]: [
    record -> table<path: string, format: string, cards_count: int>
    table -> table<path: string, format: string, cards_count: int>
] {
    $in | check-export-format $format | privacy stream --per-row --collect=$collect $redact $session false true {
        let course = $in
        let chapters = $course | course_catalog course chapters --quick --session $session --timeout $timeout --debug=$debug
        $chapters | enumerate | each {|pair|
            export-chapter $course $pair.item $pair.index $chapters $format $output $force $session $timeout $debug $redact
        }
    }
}

def check-export-format [format] {
    let _ = format-ext $format
    $in
}
