use internal/net.nu
use internal/privacy.nu
use internal/portal.nu
use internal/feeds.nu
use internal/errors.nu

# 递归列出云盘目录树。
@example '列出云盘目录树' 'cx drive tree --max-depth 3'
export def "drive tree" [
    --folder: string # 起始文件夹标识，默认根目录
    --max-depth: int = 10 # 最大递归深度（0 表示仅列当前目录）
    --session: record # 本次使用的会话，默认使用已加载的会话
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> table {
    let depth_span = (metadata $max_depth).span
    if $max_depth < 0 or $max_depth > 50 {
        errors raise '最大递归深度需在 0 到 50 之间' --unsafe=($session != null) --labels [
            (errors label '请输入 0 到 50 之间的整数' $depth_span)
        ]
    }
    $in | privacy stream --collect=$collect $redact $session false true {
        let s = net options $session $timeout $debug
        let root_id = $folder | default ''
        generate {|state|
            if ($state.pending | is-empty) { return {} }
            let node = $state.pending.0
            let rest = $state.pending | skip 1
            let visit_key = if ($node.id | is-empty) { '__root__' } else { $node.id }
            if $visit_key in $state.seen { return {next: {pending: $rest seen: $state.seen}} }
            let folder_arg = if ($node.id | is-empty) { null } else { $node.id }
            let items = portal drive $s $folder_arg {page: 1 all: true raw: false full: false favorites: false} | collect
            let rows = $items | each {|it|
                let nm = $it.name? | default ''
                let rel = if ($node.path | is-empty) { $nm } else { $"($node.path)/($nm)" }
                $it | merge {parent_id: $folder_arg depth: $node.depth path: $rel}
            }
            let children = if $node.depth < $max_depth {
                $rows | where {|r| $r.kind == 'folder' and ($r.file_id? | is-not-empty) } | each {|r|
                    {id: ($r.file_id | into string) depth: ($node.depth + 1) path: $r.path}
                }
            } else { [] }
            {out: $rows next: {pending: ($rest | append $children) seen: ($state.seen | append $visit_key)}}
        } {pending: [{id: $root_id depth: 0 path: ''}] seen: []} | each --flatten { $in }
    }
}

# 按名称递归搜索云盘文件与目录。
@example '搜索云盘中的 PDF 文件' 'cx drive search ".pdf" --kind file'
export def "drive search" [
    query: string # 搜索关键词（不区分大小写字面量）
    --folder: string # 起始文件夹标识，默认根目录
    --max-depth: int = 10 # 最大递归深度
    --kind: string@[all file folder] = 'all' # 结果类型筛选
    --session: record # 本次使用的会话，默认使用已加载的会话
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> table {
    let query_span = (metadata $query).span
    let kind_span = (metadata $kind).span
    let depth_span = (metadata $max_depth).span
    let unsafe = $session != null
    if ($query | is-empty) {
        errors raise '搜索关键词不能为空' --unsafe=$unsafe --labels [
            (errors label '请输入非空搜索关键词' $query_span)
        ]
    }
    if $kind not-in [all file folder] {
        errors raise '类型筛选仅支持 all、file、folder' --unsafe=$unsafe --labels [
            (errors label '可选 all、file 或 folder' $kind_span)
        ]
    }
    if $max_depth < 0 or $max_depth > 50 {
        errors raise '最大递归深度需在 0 到 50 之间' --unsafe=$unsafe --labels [
            (errors label '请输入 0 到 50 之间的整数' $depth_span)
        ]
    }
    let needle = $query | str lowercase
    $in | privacy stream --collect=$collect $redact $session false true {
        drive tree --folder $folder --max-depth $max_depth --session $session --debug=$debug --timeout $timeout
        | where {|row|
            let kind_ok = $kind == 'all' or $row.kind? == $kind
            let name_ok = $row.name? | default '' | str lowercase | str contains $needle
            $kind_ok and $name_ok
        }
    }
}

# 递归列出笔记本、合集与笔记。
@example '递归列出全部笔记本与笔记' 'cx notebook tree'
export def "notebook tree" [
    --notebook: string = 'root' # 起始笔记本标识，默认根目录
    --only-notes # 仅返回笔记条目，不包含目录本身
    --session: record # 本次使用的会话，默认使用已加载的会话
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> table {
    $in | privacy stream --collect=$collect $redact $session false true {
        let s = net options $session $timeout $debug
        feeds tree $s $notebook {page: 1 all: true raw: false full: false only_notes: $only_notes}
    }
}

# 读取云盘已用空间、总容量与使用比例。
@example '查看云盘空间容量' 'cx drive quota --collect'
export def "drive quota" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> oneof<table, record, string> {
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        portal drive-quota (net options $session $timeout $debug) {raw: $raw full: $full}
    }
}
