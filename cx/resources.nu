use internal/cache.nu
use internal/pacing.nu
use internal/workers.nu
use internal/privacy.nu
use internal/net.nu
use internal/ranges.nu
use internal/errors.nu
use course_catalog.nu
use courseware.nu

def summary-row [id, info] {
    {object_id: $id size: (try { $info.size | into filesize }) duration: (try { $info.duration | into duration })} | compact
}

# 批量查询对象大小和时长，按输入顺序返回，缺失的字段省略。
# 输入每行须有 object_id。流式查询先交付首条，其余每批最多 64 条。
@example '批量读取摘要' { [{object_id: example}] | cx resource summaries --collect }
export def "resource summaries" [
    --session: record # 本次使用的会话
    --collect # 收集完整结果并从第一批开始合并查询
    --no-cache # 跳过缓存和去重
    --refresh # 重新获取并写入摘要
    --pool # 开启连接复用
    --no-pool # 关闭连接复用
    --timeout: duration # 请求超时时间
    --redact # 脱敏输出
]: table -> table<object_id: string> {
    net configure-pool $pool $no_pool
    if $no_cache { $env.CX_CACHE = false }
    if $refresh { $env.CX_INTERNAL_REFRESH = true }
    $in | if $collect { chunks 64 } else { workers batches 64 }
    | each --flatten {|batch|
        $batch | privacy output $redact $session false true {
            let rows = $in
            let s = net options $session $timeout false
            let ids = $rows | each {|row|
                let id = $row.object_id? | default '' | into string
                if $id !~ '^[a-zA-Z0-9_-]+$' { errors raise '缺少有效的 object_id' }
                $id
            }
            if not (cache enabled) {
                return ($ids | workers map --ready { resource metadata $in --session $s --summary })
            }
            let unique = $ids | uniq
            let saved = cache read-summaries $s $unique
            let fresh = $unique | where {|id| $id not-in $saved } | workers map --ready {
                let id = $in
                $env.CX_INTERNAL_BATCH = true
                {id: $id entry: {info: (resource metadata $id --session $s | select -o size duration)}}
            }
            cache summaries $s $fresh
            let fetched = if ($fresh | is-empty) { {} } else { $fresh | transpose -r -d }
            $ids | each {|id|
                let info = $saved | get -o $id | default { $fetched | get $id | get info }
                summary-row $id $info
            }
        }
    } | if $collect { collect } else { $in }
}

# 查询资源元数据。
@example '查看一个资源的大小' { cx resource metadata "example" | get -o size }
export def "resource metadata" [
    id?: string # 资源对象标识
    --pool # 本次开启 Nu HTTP 连接复用，外层命令重置全局池为手动跳转
    --no-pool # 本次关闭 Nu HTTP 连接复用，优先于 CX_POOL
    --session: record # 本次使用的会话，默认使用已加载的会话
    --summary # 只返回标识、可用的大小和时长，允许复用持久化摘要
    --refresh # 从远端重新读取并更新摘要
    --no-cache # 本次跳过缓存读写
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, string>
    record -> oneof<record, string>
    string -> oneof<record, string>
] {
    net configure-pool $pool $no_pool
    if $no_cache { $env.CX_CACHE = false }
    if $refresh { $env.CX_INTERNAL_REFRESH = true }
    let id_span = if $id != null { (metadata $id).span }
    let unsafe = $session != null
    $in | privacy output --preserve=($raw or $full) $redact $session false true {
        let input = $in
        let s = net options $session $timeout $debug
        let key = $id | default (if ($input | describe) == 'string' { $input } else { $input.object_id? })
        if ($key | is-empty) or $key !~ '^[a-zA-Z0-9_-]+$' {
            if $id != null {
                errors raise '缺少有效的 object_id' --unsafe=$unsafe --labels [
                    (errors label 'object_id 只能包含字母、数字、下划线和连字符' $id_span)
                ]
            } else {
                errors raise '缺少有效的 object_id' --hint '请传入 object_id 参数，或从管道传入含 object_id 的记录'
            }
        }
        let summary_only = $summary and not ($raw or $full)
        if $summary_only {
            let saved = cache lookup (cache key $s metadata $key)
            if ($saved | describe) =~ '^record' {
                return (summary-row $key $saved)
            }
        }
        net attempt [$net.study $net.portal] {|host|
            let result = net fetch $s $"($host)/ananas/status/($key)?k=&_dc=(date now | format date '%s%3f')" $"($net.study)/"
            if $full or $raw { return (net output $result $full) }
            let info = parse-metadata $key $result.html $result.url
            if $env.CX_INTERNAL_BATCH? != true { cache summaries $s [{id: $key entry: {info: $info}}] }
            if $summary_only { $info | select object_id size duration | compact } else { $info }
        }
    }
}

export def has-media [raw: record]: nothing -> bool {
    $raw | transpose key value | any {|p|
        if $p.key in [sources pages pageList images] {
            ($p.value | describe) =~ '^(table|list)' and ($p.value | is-not-empty)
        } else {
            $p.key =~ '^(http|hls|m3u8|mp4|download|pdf$|preview(?:Url)?$)' and ($p.value | describe) == 'string' and ($p.value | is-not-empty)
        }
    }
}

export def parse-metadata [key, data, base] {
    let raw = if ($data | describe) == 'string' {
        $data | from json
    } else {
        $data
    }
    if ($raw.filename? | is-empty) and not (has-media $raw) {
        errors raise $"资源 ($key) 未就绪或不可用"
    }
    let duration = try { ($raw.duration | into int) * 1sec }
    let size = try {
        (
            $raw.filesize?
            | default $raw.size?
            | default $raw.length?
            | into int
        ) | into filesize
    }
    let url = if ($raw.download? | is-not-empty) { net absolute $base $raw.download }
    {
        object_id: ($key | default $raw.objectid? | default $raw.objectId?)
        name: $raw.filename?
        size: $size
        duration: $duration
        downloadable: ($url != null)
        download_url: $url
        pdf: $raw.pdf?
        http: $raw.http?
        status: $raw.status?
        raw: $raw
    }
}

def enrich [s, row] {
    if ($row.object_id? | is-empty) or ($row.data_id? | is-not-empty) { return $row }
    let info = resource metadata $row.object_id --session $s
    attach-info $row ($info | reject -o raw | compact)
}

def attach-info [row, info, extension?: string] {
    let name = if ($row.name? | is-empty) or $row.name == $row.object_id or ($row.extension? | is-empty) {
        $info.name? | default --empty $row.name?
    } else { $row.name }
    let ext = if $extension != null and $name == $info.name? { $extension } else {
        $name | default '' | path parse | get extension | str lowercase
    }
    $row | merge $info | merge {name: $name extension: ($ext | default --empty $row.extension?)}
}

# 单次管道内按标识索引成功结果。失败仅在当批共享，下批可重试。
export def resolve-rows [lookup: closure, profile: bool, --session: record] {
    $in | if (cache enabled) {
        resolve-cached $lookup $profile $session
    } else {
        workers map {
            let row = $in
            if ($row.data_id? | is-not-empty) or ($row.object_id? | is-empty) { return $row }
            let start = if $profile { date now }
            let result = try {
                attach-info $row (do $lookup $row.object_id | reject -o raw | compact)
            } catch {|e|
                net check-fatal $e.msg
                $row | merge {downloadable: null error: $e.msg}
            }
            if $profile { print -e $"[cx] 元数据查询=1 复用=0 耗时=((date now) - $start)" }
            $result
        }
    }
}

def lookup-entry [id, lookup] {
    try {
        let info = do $lookup $id | reject -o raw | compact
        let ext = $info.name? | default '' | path parse | get extension | str lowercase
        {id: $id entry: {info: $info extension: $ext}}
    } catch {|e|
        net check-fatal $e.msg
        {id: $id entry: {failure: $e.msg}}
    }
}

def indexed [lookup, profile, width, identify, --session: record] {
    let capacity = (cache settings).size
    let seed = {index: {} pending: []}
    $in | workers batches $width | append [null] | generate {|batch state|
        if $batch == null {
            if ($state.pending | is-not-empty) { cache flush $state.pending }
            return {}
        }
        let start = if $profile { date now }
        let index = $state.index
        let ids = $batch | each --keep-empty {|row| do $identify $row }
        let keys = $ids | compact
        let missing = $keys | uniq | where {|id| ($index | get -o $id) == null }
        # 全部命中时直接复用索引，单次未命中也无需启动并行任务。
        let fresh = if ($missing | is-empty) { [] } else {
            $missing | workers dispatch {
                if $session != null { $env.CX_INTERNAL_BATCH = true }
                lookup-entry $in $lookup
            } (if ($missing | length) == 1 { 1 } else { $width }) true --ready
        }
        # 网络批次和 SQLite 提交大小独立。积累的仅是摘要，不含临时地址。
        let queued = if $session != null and ($fresh | is-not-empty) {
            $state.pending | append (cache pack $session $fresh)
        } else { $state.pending }
        let pending = if ($queued | length) >= 24 { cache flush $queued; [] } else { $queued }
        let current = if ($fresh | is-empty) { $index } else { $index | merge ($fresh | transpose -r -d) }
        let rows = $batch | zip $ids | each {|pair|
            let row = $pair.0
            let id = $pair.1
            let entry = if $id != null { $current | get -o $id }
            {row: $row entry: $entry}
        }
        if $profile {
            print -e $"[cx] 元数据查询=($missing | length) 复用=(($keys | length) - ($missing | length)) 耗时=((date now) - $start)"
        }
        let next = if ($fresh | is-empty) { $index } else {
            let failed = $fresh | where {|f| 'failure' in $f.entry } | get -o id | default []
            let combined = if ($failed | is-empty) { $current } else { $current | reject ...$failed }
            let keys = $combined | columns
            if ($keys | length) > $capacity { $combined | reject ...($keys | drop $capacity) } else { $combined }
        }
        {out: $rows next: {index: $next pending: $pending}}
    } $seed | each --flatten { $in }
}

def object-key [row] {
    if ($row.data_id? | is-empty) and ($row.object_id? | is-not-empty) { $row.object_id | into string }
}

def resolve-cached [lookup, profile, session] {
    let width = if $env.CX_INTERNAL_WORKER? == true { 1 } else { workers limit }
    $in | indexed --session $session $lookup $profile $width {|row| object-key $row } | each {|pair|
        resolved $pair.row $pair.entry
    }
}

def resolved [row, entry] {
    if $entry == null { $row } else if 'failure' in $entry {
        $row | merge {downloadable: null error: $entry.failure}
    } else { attach-info $row $entry.info $entry.extension? }
}

# 校验记录保存文件摘要、大小和修改时间。标识、会话、路径和上游版本提示只参与计算键。
def receipt [s, row, target] {
    let identity = if ($row.data_id? | is-not-empty) { [material $row.data_id] } else if ($row.object_id? | is-not-empty) {
        [object $row.object_id]
    } else { [url $row.download_url?] }
    let key = [
        $s.cookie $row.course_id? $row.class_id? $row.cpi? $identity $target
        $row.size? $row.updated_at? $row.modify_time? $row.etag?
    ] | to nuon | hash sha256
    (cache settings).dir | path join downloads $"($key).sha256"
}

def fingerprint [path] {
    let stat = ls -l $path | first
    [($stat.size | into int) ($stat.modified | into int)] | str join ':'
}

export def verified [marker, target, fast] {
    try {
        if not ($marker | path exists) or ($target | path type) != 'file' { return false }
        let fields = open --raw $marker | split row ':'
        if $fields.0 !~ '^[0-9a-f]{64}$' { return false }
        if ($fields | length) == 3 {
            let current = fingerprint $target
            if $fields.1 != ($current | split row ':' | first) { return false }
            if $fast and $current == ($fields | skip 1 | str join ':') { return true }
        }
        (open --raw $target | hash sha256) == $fields.0
    } catch { false }
}

def destination-dir [row, output, flat] {
    let dirs = if $flat { [] } else {
        $row.path? | default '' | split row '/' | where $it != '' | each {|part| safe-name $part }
    }
    [$output ...$dirs] | path join | path expand
}

def marker-for [s, row, output] {
    if ($row.name? | is-empty) { return null }
    let dir = destination-dir $row $output false
    let dest = $dir | path join (safe-name $row.name)
    {marker: (receipt $s $row $dest) target: $dest}
}

# 用原始字段先筛一遍。仅在元数据改变校验键时再检查新目标。
def candidates [s, output, fast] {
    $in | each {|row|
        let check = marker-for $s $row $output
        if $check == null or not (verified $check.marker $check.target $fast) {
            {row: $row previous: $check.marker?}
        }
    }
}

def discover [s, c, source, quick, all] {
    if $source == material {
        $c | courseware course materials --recursive --all=$all --session $s | where kind != folder
    } else {
        $c | course_catalog course chapters --quick=$quick --session $s
    }
}

def pending-results [s, output, fast] {
    $in | each {|pair|
        let row = resolved $pair.row.row $pair.entry
        let check = marker-for $s $row $output
        if $check == null or $check.marker == $pair.row.previous or not (verified $check.marker $check.target $fast) { $row }
    }
}

# 仅用于完整收集。按需启动作业，每门课程内复用，完成后立即补位。
# 通过专用标签接收结果，出错时停止派发并收完在途任务。
def queue [initial, width, execute] {
    let owner = job id
    let tag = random int 1000000000..2000000000
    mut waiting = $initial
    mut cursor = 0
    mut active = []
    mut idle = []
    mut seen = {}
    mut confirmed: any = null
    mut parts = []
    mut pending = []
    mut failure: any = null
    loop {
        while $failure == null and ($active | length) < $width and $cursor < ($waiting | length) {
            let item = $waiting | get $cursor
            $cursor += 1
            let task = if $confirmed != null and 'chapter' in $item {
                $item | update hint $confirmed
            } else { $item }
            let sent = if $env.CX_INTERNAL_TIMING? != null { date now }
            let reuse = ($idle | is-not-empty)
            let worker = if not $reuse {
                try {
                    job spawn --auto-kill {
                        $env.CX_INTERNAL_WORKER = true
                        loop {
                            let work = try { job recv --tag $tag --timeout 2min }
                            if $work == null or $work.stop? == true { break }
                            let answer = try {
                                if $work.sent != null { pacing stage dispatch $work.sent }
                                do $execute $work.task
                            } catch {|e| {failure: $e.msg} }
                            {worker: (job id) answer: $answer} | job send $owner --tag $tag
                        }
                    }
                }
            } else { $idle.0 }
            $idle = ($idle | skip 1)
            if $worker == null { $failure = 'CX_CONFIG_ERROR 无法启动资源查询任务'; break }
            let sent_ok = try { {sent: $sent task: $task} | job send $worker --tag $tag; true } catch { false }
            # 极慢请求期间空闲作业可能已经退出。仅在消息未送达时原位重派。
            if not $sent_ok and $reuse { $cursor -= 1; continue }
            if not $sent_ok { $failure = 'CX_HTTP_ERROR 资源查询任务意外退出'; break }
            $active = ($active | append $worker)
        }
        if ($active | is-empty) { break }
        mut message = try { job recv --tag $tag --timeout 1sec }
        if $message == null {
            let alive = job list | get -o id | default []
            let remaining = $active | where {|id| $id in $alive }
            if ($remaining | length) == ($active | length) { continue }
            # 作业可能恰好在超时后发送了消息。
            $message = (try { job recv --tag $tag --timeout 0sec })
            if $message == null {
                $failure = 'CX_HTTP_ERROR 资源查询任务意外退出'
                $active = $remaining
                continue
            }
        }
        let worker = $message.worker
        $active = ($active | where $it != $worker)
        $idle ++= [$worker]
        let part = $message.answer
        if 'failure' in $part { $failure = $part.failure; continue }
        if $failure != null { continue }
        if $confirmed == null and $part.hint? != null {
            let hint = $part.hint
            let current = cache recall $hint.key
            if $current != null { $confirmed = ($hint | update legacy ($current == 1)) }
        }
        # 不保留已经派发的子任务和入口提示。仅插入新工作时整理队列。
        if 'entry' in $part {
            $parts ++= [$part]
            if 'info' in $part.entry { $pending ++= [$part] }
            if ($pending | length) >= 64 {
                $waiting = ([{flush: $pending}] | append ($waiting | skip $cursor))
                $cursor = 0
                $pending = []
            }
        } else if ($part.rows? | is-not-empty) {
            $parts ++= [{rows: $part.rows count: ($part.ids | length)}]
        }
        let more = $part.more? | default []
        let next = if ($part.ids? | is-not-empty) {
            let known = $seen
            let fresh = $part.ids | uniq | where {|id| $id not-in $known }
            for id in $fresh { $seen = ($seen | upsert $id true) }
            $fresh | wrap lookup | append $more
        } else { $more }
        if ($next | is-not-empty) {
            $waiting = ($next | append ($waiting | skip $cursor))
            $cursor = 0
        }
    }
    for worker in $idle { try { {stop: true} | job send $worker --tag $tag } }
    if $failure != null { errors raise $failure }
    {parts: $parts pending: $pending}
}

def order-key [prefix, index] {
    $prefix + '/' + ($index | fill -a right -c '0' -w 12)
}

# 每层资料只读一次，返回子目录任务和文件。路径序号用于还原深度优先顺序。
def folder-items [s, c, task, all] {
    let children = courseware folder-rows $s $c $task $all | enumerate
    let more = $children | where item.kind == folder | each {|entry|
        let item = $entry.item
        if ($item.data_id | is-empty) { errors raise '缺少资料目录 ID' }
        {folder: $item.data_id enc: $item.enc? seen: ($task.seen | append $task.folder)
         path: ([$task.path $item.name] | where $it != '' | str join '/')
         pos: (order-key $task.pos $entry.index)}
    }
    let rows = $children | where item.kind != folder | each {|entry|
        {pos: (order-key $task.pos $entry.index) row: $entry.item}
    }
    {more: $more rows: $rows}
}

def collected [s, c, opts, width] {
    net prepare-requests
    let cached = cache enabled
    let roots = [
        (if $opts.source != chapter { {folder: '0' path: '' seen: [] enc: $c.enc? pos: '0'} })
        (if $opts.source != material { {catalog: true} })
    ] | compact
    let action = {|task|
        if 'flush' in $task {
            cache summaries $s $task.flush
            return {}
        }
        if 'catalog' in $task {
            let chapters = discover $s $c chapter $opts.quick $opts.all
            let route = if $cached and ($chapters | is-not-empty) { courseware route-hint $s $c }
            let more = $chapters | enumerate | each {|entry|
                {chapter: $entry.item hint: $route pos: (order-key '1' $entry.index)}
            }
            return {more: $more}
        }
        if 'lookup' in $task {
            $env.CX_INTERNAL_BATCH = true
            return (lookup-entry $task.lookup {|id| resource metadata $id --session $s })
        }
        let part = if 'folder' in $task { folder-items $s $c $task $opts.all } else {
            let rows = courseware resource-rows $s $task.chapter $task.hint | each {|row| {pos: $task.pos row: $row} }
            {rows: $rows more: []}
        }
        let rows = if $opts.pending == null { $part.rows } else {
            $part.rows | each {|item|
                let kept = [$item.row] | candidates $s $opts.pending $opts.fast
                if ($kept | is-not-empty) { $item | insert previous $kept.0.previous }
            }
        }
        let ids = if $opts.resolve and $cached { $rows | each {|item| object-key $item.row } } else { [] }
        {rows: $rows more: $part.more ids: $ids hint: $task.hint?}
    }
    let result = queue $roots $width $action
    let parts = $result.parts
    let rows = $parts | each --flatten {|p| $p.rows? | default [] } | sort-by pos
    if not $opts.resolve { return ($rows | each { get row }) }
    if not $cached {
        return ($rows | each { get row } | resolve-rows {|id| resource metadata $id --session $s } $opts.profile)
    }
    let entries = $parts | where {|p| 'entry' in $p }
    cache summaries $s $result.pending
    let index = if ($entries | is-empty) { {} } else { $entries | transpose -r -d }
    if $opts.profile {
        let total = $parts | each {|part| $part.count? | default 0 } | prepend 0 | math sum
        print -e $"[cx] 元数据查询=($entries | length) 复用=($total - ($entries | length))"
    }
    $rows | each {|item|
        let id = object-key $item.row
        let entry = if $id != null { $index | get -o $id }
        if $opts.pending == null { resolved $item.row $entry } else { {row: $item entry: $entry} }
    } | if $opts.pending != null { pending-results $s $opts.pending $opts.fast } else { $in }
}

# 汇总课程资源。
@example '快速整理章节资源并复用元数据' { cx courses | first | cx course resources --source chapter --quick --resolve }
@example '只整理课程资料' { cx courses | first | cx course resources --source material }
export def "course resources" [
    --pool # 本次开启 Nu HTTP 连接复用，外层命令重置全局池为手动跳转
    --no-pool # 本次关闭 Nu HTTP 连接复用，优先于 CX_POOL
    --session: record # 本次使用的会话，默认使用已加载的会话
    --source: string@[all material chapter] = 'all' # 资源范围，可选 all、material 或 chapter
    --resolve # 查询资源对象元数据，在当前课程内按标识复用结果
    --refresh # 重新探测入口并更新已请求的元数据摘要
    --no-cache # 本次不读写入口、元数据和下载校验缓存，与 --pending 互斥
    --fast # 配合 --pending，大小和修改时间一致时跳过摘要计算，可能漏掉等长且时间不变的修改
    --pending: path # 只返回该目录中未通过增量校验的资源，按默认分目录布局检查
    --quick # 跳过章节学习记录查询，任务状态仅依据卡片
    --profile # 向标准错误输出元数据统计，完整读取后汇总请求、重试和各阶段累计耗时（并发可重叠）
    --all # 读取后续所有分页
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> table<kind: string, source: string>
    string -> table<kind: string, source: string>
    table -> table<kind: string, source: string>
] {
    net configure-pool $pool $no_pool
    if $no_cache { $env.CX_CACHE = false }
    if not (cache enabled) and $pending != null {
        errors raise 'CX_CONFIG_ERROR --pending 需要启用缓存，请启用 CX_CACHE 并移除 --no-cache'
    }
    if $refresh { $env.CX_INTERNAL_REFRESH = true }
    let source_span = (metadata $source).span
    let unsafe = $session != null
    $in | privacy stream --collect=$collect --per-row $redact $session false true {
        let input = $in
        let s = net options $session $timeout $debug
        if $source not-in [all material chapter] {
            errors raise '不支持的 --source 选项' --unsafe=$unsafe --labels [
                (errors label '可选 all、material 或 chapter' $source_span)
            ]
        }
        if $profile { pacing begin-profile }
        let c = course_catalog ready $s $input
        let width = if $env.CX_INTERNAL_WORKER? == true { 1 } else { workers limit }
        if $collect and $width > 1 {
            let opts = {source: $source quick: $quick all: $all resolve: $resolve pending: $pending fast: $fast profile: $profile}
            collected $s $c $opts $width
        } else {
            [material chapter] | where {|k| $source in [all $k] } | each --flatten {|k|
                discover $s $c $k $quick $all | if $k == 'material' { $in } else {
                    workers map { courseware resource-rows $s $in }
                }
            } | if $pending != null {
                candidates $s $pending $fast | if $resolve {
                    indexed --session $s {|id| resource metadata $id --session $s } $profile $width {|item| object-key $item.row }
                    | pending-results $s $pending $fast
                } else { each { get row } }
            } else if $resolve {
                resolve-rows --session $s {|id| resource metadata $id --session $s } $profile
            } else { $in }
        } | if $profile { pacing finish-profile $env.CX_INTERNAL_TIMING } else { $in }
    }
}

def locations [s, row] {
    if ($row.data_id? | is-not-empty) and $row.kind? != 'folder' {
        let q = {
            dataId: $row.data_id
            classId: $row.class_id
            cpi: ($row.cpi? | default '')
            courseId: $row.course_id
            ut: s
        } | url build-query
        let hosts = [$row.host? 'mooc1.chaoxing.com'] | compact --empty | uniq
        return ($hosts | each {|host|
            [$"https://($host)/coursedata/downloadData?($q)" $"https://($host)/mooc-ans/coursedata/downloadData?($q)"]
        } | flatten)
    }
    if ($row.download_url? | is-not-empty) { return [$row.download_url] }
    let info = resource metadata $row.object_id --session $s
    if not $info.downloadable {
        errors raise '没有原文件下载地址，预览地址请查看 cx resource metadata'
    }
    [$info.download_url]
}

# 获取资源下载地址。
@example '获取首个资料文件的下载地址' { cx courses | first | cx course materials | where kind != folder | first | cx download url }
export def "download url" [
    --pool # 本次开启 Nu HTTP 连接复用，外层命令重置全局池为手动跳转
    --no-pool # 本次关闭 Nu HTTP 连接复用，优先于 CX_POOL
    --session: record # 本次使用的会话，默认使用已加载的会话
    --no-cache # 跳过缓存与对象去重
    --collect # 批量查询时按对象去重并收集结果，单条仍返回字符串
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> string
    table -> list<string>
] {
    net configure-pool $pool $no_pool
    if $no_cache { $env.CX_CACHE = false }
    $in | if $collect and (cache enabled) {
        privacy output $redact $session false true {
            let input = $in
            let s = net auth $session
            if ($input | describe) =~ '^record' { return (locations $s $input | first) }
            $input | indexed --session $s {|id| resource metadata $id --session $s } false (workers limit) {|row|
                if ($row.download_url? | is-empty) { object-key $row }
            } | each {|pair|
                if $pair.entry == null { return (locations $s $pair.row | first) }
                if 'failure' in $pair.entry { errors raise $pair.entry.failure }
                if not $pair.entry.info.downloadable { errors raise '没有原文件下载地址，预览地址请查看 cx resource metadata' }
                $pair.entry.info.download_url
            }
        }
    } else {
        privacy dispatch --collect=$collect $redact $session false true {
            let row = $in
            locations (net auth $session) $row | first
        }
    }
}

export def safe-name [name: string] {
    let v = $name | str replace -ar '[\x00-\x1f<>:"/\\|?*]' '_' | str trim | str replace -r '[. ]+$' ''
    if $v == '' or $v =~ '(?i)^(con|aux|prn|nul|com\d|lpt\d)(\.|$)' { $"_($v)" } else { $v }
}

# curl 负责二进制流；每跳独立请求，跳到 CDN 时不携带站点 Cookie。
def transfer [s, url, temp, retries, progress, resume] {
    mut target = $url
    let marker = $"($temp).etag"
    let saved = if $resume and ($marker | path exists) and ($temp | path exists) {
        try {
            let state = open --raw $marker | from json
            if ($state | describe) =~ '^record' and ($state.tag? | describe) == 'string' and (ranges strong $state.tag) { $state }
        }
    }
    let existing = if $saved != null {
        ls -l $temp | first | get size | into int
    } else {
        0
    }
    let chunk = $"($temp).chunk"
    for i in 0..7 {
        if ($target | url parse | get scheme) != 'https' { errors raise '下载地址需要 HTTPS' }
        let source = $target | hash sha256
        let offset = if $existing > 0 and $saved.size? == $existing and $saved.source? == $source { $existing } else { 0 }
        let range = if $offset > 0 {
            ['--range' $"($offset)-" '-H' $"If-Range: ($saved.tag)"]
        } else {
            []
        }
        let lines = net headers $s $target 'https://pan-yz.chaoxing.com/' | transpose k v | each {|p|
            if $p.v =~ '[\r\n]' { errors raise '请求头包含换行' }
            $"($p.k): ($p.v)"
        } | str join (char nl)
        if $progress { print -e $"[cx] 从 ($offset) 字节开始下载，主机 ($target | url parse | get host)" }
        let hop = $target
        let result = pacing request $hop { $lines | ^curl -q -g -sS --connect-timeout 20 --speed-limit 1 --speed-time 60 --retry $retries --retry-connrefused ...$range -H '@-' -o $chunk -w '%{json}\nrange:%header{content-range}\netag:%header{etag}' --url $hop | complete }
        let report = $result.stdout | lines
        let failure = $"CX_HTTP_ERROR curl ($result.exit_code)"
        let info = try {
            $report | first | from json
        } catch {
            errors raise $failure
        }
        if $info.http_code == 401 { errors raise 'CX_AUTH_EXPIRED' }
        if $info.http_code == 429 { pacing limited ($target | url parse | get host); errors raise 'CX_RATE_LIMITED' }
        if $info.http_code in [301 302 303 307 308] {
            $target = $info.redirect_url
            continue
        }
        if $info.http_code not-in [200 206] or $info.size_download == 0 or ($info.content_type? | default '') =~ '(?i)text/html|application/(json|xhtml)' {
            errors raise $"($failure) 未获得原文件 HTTP ($info.http_code)"
        }
        let partial = $info.http_code == 206
        let interval = $report | get -o 1 | default '' | str replace -r '^range:' ''
        let tag = $report | get -o 2 | default '' | str replace -r '^etag:' ''
        let bytes = ls -l $chunk | first | get size | into int
        if $bytes != $info.size_download { errors raise '下载大小不匹配' }
        if $result.exit_code != 0 {
            if $resume and not $partial and $result.exit_code in [18 28 56] and (ranges strong $tag) {
                rm -f $marker
                mv -f $chunk $temp
                {source: $source, tag: $tag, size: $bytes} | to json -r | save $marker
            }
            errors raise $failure
        }
        if $resume { rm -f $marker }
        if $partial {
            if $offset == 0 or $tag != $saved.tag or not (ranges complete-range $interval $offset $bytes) { errors raise '续传响应与本地文件不匹配' }
            open --raw $chunk | save -r --append $temp
            rm $chunk
        } else {
            mv -f $chunk $temp
        }
        let size = ls -l $temp | first | get size
        if $partial and ($size | into int) != ($offset + $bytes) { errors raise '续传未完成' }
        return $size
    }
    errors raise '文件重定向次数过多'
}

def remember-file [marker, digest, target] {
    let stage = $"($marker).(random uuid).tmp"
    try {
        mkdir ($marker | path dirname)
        [$digest (fingerprint $target)] | str join ':' | save --raw $stage
        mv -f $stage $marker
    } catch {
        try { rm -f $stage }
        print -e '[cx] 文件已保存，无法写入增量校验记录'
    }
}

def needs-lookup [s, row, output, flat, incremental] {
    if ($row.download_url? | is-not-empty) or (object-key $row) == null { return null }
    if $incremental and ($row.name? | is-not-empty) {
        let dest = destination-dir $row $output $flat | path join (safe-name $row.name)
        if ($dest | path exists) and (receipt $s $row $dest | path exists) { return null }
    }
    object-key $row
}

def prepare-file [s, row, output, flat, incremental, entry] {
    let dir = destination-dir $row $output $flat
    let file = if $entry != null {
        if 'failure' in $entry { errors raise $entry.failure }
        attach-info $row $entry.info $entry.extension?
    } else if not (cache enabled) and (needs-lookup $s $row $output $flat $incremental) != null {
        enrich $s $row
    } else { $row }
    if $file.downloadable? == false and not ($incremental and $entry == null) { errors raise '没有可用的原文件下载地址' }
    let name = safe-name (
        $file.name?
        | default --empty $file.object_id?
        | default --empty $file.data_id?
    )
    {row: $row file: $file dir: $dir name: $name}
}

def save-one [s, item, conflict, resume, retries, progress, incremental, cached, fast] {
    let row = $item.row
    let file = $item.file
    let dir = $item.dir
    let name = $item.name
    mut dest = $dir | path join $name

    if ($dest | path exists) {
        if $incremental {
            if (verified (receipt $s $row $dest) $dest $fast) { return {file: $dest status: skipped} }
            if $conflict == 'skip' { errors raise '现有文件缺少有效校验记录或内容有变化，请检查后使用 --force 更新' }
        }
        match $conflict {
            skip => { return {file: $dest, status: skipped} }
            error => { errors raise '目标已存在' }
            rename => {
                let parts = $name | path parse
                mut i = 1
                while ($dest | path exists) {
                    let next = $parts | update stem $"($parts.stem) - ($i)" | path join
                    $dest = ($dir | path join $next)
                    $i = $i + 1
                }
            }
            overwrite => {
                if ($dest | path type) == 'dir' { errors raise '同名目录已存在' }
            }
        }
    }
    mkdir $dir
    let key = if $resume {
        [$dest $row.course_id? $row.data_id? $row.object_id?] | to nuon | hash sha256
    } else { random uuid }
    let temp = $dir | path join $"($key).part"
    let chunk = $"($temp).chunk"
    let target = $dest
    try {
        if $progress { print -e $"[cx] ($target)" }
        let size = net attempt (locations $s $file) {|u| transfer $s $u $temp $retries $progress $resume }
        let digest = if $cached { open --raw $temp | hash sha256 }
        if $conflict == 'overwrite' { mv -f $temp $target } else { mv -n $temp $target }
        if ($temp | path exists) { errors raise '目标已存在' }
        if $cached { remember-file (receipt $s $row $target) $digest $target }
        if $progress { print -e $"[cx] 已保存 ($size)" }
        {file: $target, status: saved, size: $size}
    } catch {|e|
        if ($chunk | path exists) { rm $chunk }
        if not $resume and ($temp | path exists) { rm $temp }
        errors raise $e.msg
    }
}

# 只有路径摘要进入进程内队列。串行登记后由空闲线程领取，同一目标按输入顺序执行。
export def save-batch [jobs: int, action: closure] {
    let run = random uuid
    let db = stor open
    if $jobs > 1 {
        $db | query db 'CREATE TABLE IF NOT EXISTS cx_queue_v1 (run TEXT, path TEXT, seq INTEGER, PRIMARY KEY(run,path,seq))' | ignore
    }
    $in | if $jobs == 1 {
        each {|item| $item | do $action }
    } else {
        try {
            generate {|item seq|
                let path = [$item.dir? ($item.name? | default '')] | compact | path join | str lowercase | hash sha256
                let issued = $db | query db "INSERT INTO cx_queue_v1 SELECT ?,?,? WHERE NOT EXISTS (SELECT 1 FROM cx_queue_v1 WHERE run=? AND path='stop') RETURNING seq" -p [$run $path $seq $run]
                if ($issued | is-empty) { return {} }
                {out: {item: $item path: $path seq: $seq} next: ($seq + 1)}
            } 0 | par-each --threads $jobs --keep-order {|ticket|
                let args = [$run $ticket.path $ticket.seq]
                try {
                    while ($db | query db 'SELECT 1 FROM cx_queue_v1 WHERE run=? AND path=? AND seq<? LIMIT 1' -p $args | is-not-empty) {
                        sleep 5ms
                    }
                    if ($db | query db "SELECT 1 FROM cx_queue_v1 WHERE run=? AND path='stop'" -p [$run] | is-empty) {
                        {result: ($ticket.item | do $action)}
                    }
                } catch {|e|
                    # 普通文件失败已经转成结果，只有致命错误才中止后续领取。
                    $db | query db "INSERT OR IGNORE INTO cx_queue_v1 VALUES (?,'stop',0)" -p [$run] | ignore
                    {failure: $e.msg}
                } finally {
                    $db | query db 'DELETE FROM cx_queue_v1 WHERE run=? AND path=? AND seq=?' -p $args | ignore
                }
            }
        } finally {
            $db | query db 'DELETE FROM cx_queue_v1 WHERE run=?' -p [$run] | ignore
        } | each {|result|
            if 'failure' in $result { errors raise $result.failure }
            $result.result
        }
    }
}

# 下载课程资源。
@example '并发下载课程资料' { cx courses | first | cx course resources --source material | cx download -o ./资料 --jobs 4 }
@example '下载资料并跳过重名文件' { cx courses | first | cx course resources --source material | cx download -o ./资料 --conflict skip }
export def download [
    --pool # 本次开启 Nu HTTP 连接复用，外层命令重置全局池为手动跳转
    --no-pool # 本次关闭 Nu HTTP 连接复用，优先于 CX_POOL
    --session: record # 本次使用的会话，默认使用已加载的会话
    --output(-o): path = '.' # 文件保存目录
    --flat # 将所有文件保存到同一目录
    --force(-f) # 覆盖已有文件
    --conflict: string@[skip overwrite rename error] = 'skip' # 重名处理方式，可选 skip、overwrite、rename 或 error
    --no-cache # 本次不读写元数据和文件摘要，与 --incremental 互斥
    --fast # 配合 --incremental，大小和修改时间一致时免算摘要，可能漏掉等长且时间不变的修改
    --incremental # 按会话、资源和路径校验本地 SHA-256，匹配则跳过；未匹配的已有文件需 --force，不能搭配 rename 或 error
    --resume # 保留部分下载内容以便断点续传
    --retry: int = 2 # 瞬时错误的重试次数
    --jobs: int # 覆盖当前模式的下载并发数（1 到 32），low 强制单线程，重命名或显示进度时串行保存
    --profile # 向标准错误输出下载总条目数和耗时
    --progress # 显示下载进度与保存大小
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> table<status: string>
    table -> table<status: string>
] {
    net configure-pool $pool $no_pool
    let cached = not $no_cache and (cache enabled)
    if $incremental and not $cached {
        errors raise 'CX_CONFIG_ERROR --incremental 需要启用缓存，请启用 CX_CACHE 并移除 --no-cache'
    }
    let conflict_span = (metadata $conflict).span
    let jobs_span = if $jobs != null { (metadata $jobs).span }
    let retry_span = (metadata $retry).span
    let unsafe = $session != null
    if $no_cache { $env.CX_CACHE = false }
    let s = net auth $session
    if $jobs != null and ($jobs < 1 or $jobs > 32) {
        errors raise '请检查 --jobs' --unsafe=$unsafe --labels [(errors label '并发下载数必须为 1 到 32' $jobs_span)]
    }
    let jobs = workers download-width $jobs
    let mode = if $force { 'overwrite' } else { $conflict }
    if $incremental and $mode in [rename error] {
        errors raise '增量下载只支持 skip 或 overwrite' --unsafe=$unsafe --labels [
            (errors label '请选择 skip 或 overwrite' $conflict_span)
        ]
    }
    let bad_mode = $mode not-in [skip overwrite rename error]
    let bad_retry = $retry < 0
    if $bad_mode or $bad_retry {
        let labels = [
            (if $bad_mode { errors label '可选 skip、overwrite、rename 或 error' $conflict_span })
            (if $bad_retry { errors label '重试次数不能小于 0' $retry_span })
        ]
        errors raise '请检查 --conflict 或 --retry' --unsafe=$unsafe --labels $labels
    }
    let start = if $profile { date now }
    let parallel = if $progress or $mode == 'rename' { 1 } else { $jobs }
    $in | append [] | where {|r| $r.kind? != 'folder' }
    | if $cached {
        indexed --session $s {|id| resource metadata $id --session $s } false $jobs {|row|
            needs-lookup $s $row $output $flat $incremental
        }
    } else { each {|row| {row: $row entry: null} } }
    | each {|pair|
        try { prepare-file $s $pair.row $output $flat $incremental $pair.entry } catch {|e|
            net check-fatal $e.msg
            {file: $pair.row.name? status: failed error: $e.msg}
        }
    } | save-batch $parallel {
        let item = $in
        if 'status' in $item { return $item }
        try { save-one $s $item $mode $resume $retry ($progress and not $redact) $incremental $cached $fast } catch {|e|
            net check-fatal $e.msg
            {file: $item.row.name? status: failed error: $e.msg}
        }
    } | privacy output $redact $session false true {
        let results = $in
        if $profile { print -e $"[cx] 下载条目=($results | length) 耗时=((date now) - $start)" }
        $results
    }
}
