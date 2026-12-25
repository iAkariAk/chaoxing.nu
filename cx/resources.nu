use internal/workers.nu
use internal/privacy.nu
use internal/net.nu
use internal/ranges.nu
use internal/errors.nu
use course_catalog.nu
use courseware.nu

# 查询资源元数据。
@example '查看一个资源的大小' 'cx resource metadata "example" | get -o size'
export def "resource metadata" [
    id?: string # 资源对象标识
    --session: record # 本次使用的会话，默认使用已加载的会话
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, list<string>, record, string>
    record -> oneof<table, list<string>, record, string>
    string -> oneof<table, list<string>, record, string>
] {
    let id_span = if $id != null { (metadata $id).span }
    let unsafe = $session != null
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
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
        net attempt [$net.study $net.portal] {|host|
            let result = net fetch $s $"($host)/ananas/status/($key)?k=&_dc=(date now | format date '%s%3f')" $"($net.study)/"
            if $full or $raw { net output $result $full } else { parse-metadata $key $result.html $result.url }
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
    let name = if ($row.name? | is-empty) or $row.name == $row.object_id or ($row.extension? | is-empty) {
        $info.name? | default --empty $row.name?
    } else { $row.name }
    let ext = $name | default '' | path parse | get extension | str lowercase
    $row | merge ($info | reject raw | compact) | merge {name: $name extension: ($ext | default --empty $row.extension?)}
}

# 汇总课程资源。
@example '只整理课程资料' 'cx courses | first | cx course resources --source material'
export def "course resources" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --source: string@[all material chapter] = 'all' # 资源范围，可选 all、material 或 chapter
    --resolve # 查询资源对象元数据
    --all # 读取后续所有分页
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> table<kind: string, source: string>
    string -> table<kind: string, source: string>
    table -> table<kind: string, source: string>
] {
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
        let c = course_catalog ready $s $input
        [material chapter] | where {|k| $source in [all $k] } | each --flatten {|k|
            if $k == material {
                $c | courseware course materials --recursive --all=$all --session $s | where kind != folder
            } else {
                $c | course_catalog course chapters --session $s | workers map {
                    $in | courseware chapter attachments --session $s | where {|row| $row.object_id != null }
                }
            }
        } | workers map --serial=(not $resolve) {
            let row = $in
            if $resolve {
                try { enrich $s $row } catch {|e|
                    net check-fatal $e.msg
                    $row | merge {downloadable: null error: $e.msg}
                }
            } else { $row }
        }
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
@example '获取首个资料文件的下载地址' 'cx courses | first | cx course materials | where kind != folder | first | cx download url'
export def "download url" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> oneof<list<string>, string>
    table -> list<string>
] {
    $in | privacy stream --collect=$collect --per-row $redact $session false true {
        let row = $in
        locations (net auth $session) $row | first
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
        let result = $lines | ^curl -q -g -sS --connect-timeout 20 --speed-limit 1 --speed-time 60 --retry $retries --retry-connrefused ...$range -H '@-' -o $chunk -w '%{json}\nrange:%header{content-range}\netag:%header{etag}' --url $target | complete
        let report = $result.stdout | lines
        let failure = $"CX_HTTP_ERROR curl ($result.exit_code)"
        let info = try {
            $report | first | from json
        } catch {
            errors raise $failure
        }
        if $info.http_code == 401 { errors raise 'CX_AUTH_EXPIRED' }
        if $info.http_code == 429 { errors raise 'CX_RATE_LIMITED' }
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

def save-one [s, row, output, flat, conflict, resume, retries, progress] {
    let dirs = if $flat { [] } else {
        $row.path? | default '' | split row '/' | where $it != '' | each {|part| safe-name $part }
    }
    let dir = [$output ...$dirs] | path join | path expand
    let file = if ($row.data_id? | is-empty) and ($row.download_url? | is-empty) { enrich $s $row } else { $row }
    if $file.downloadable? == false { errors raise '没有可用的原文件下载地址' }
    let name = safe-name (
        $file.name?
        | default --empty $file.object_id?
        | default --empty $file.data_id?
    )
    mut dest = $dir | path join $name
    if ($dest | path exists) {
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
        if $conflict == 'overwrite' { mv -f $temp $target } else { mv -n $temp $target }
        if ($temp | path exists) { errors raise '目标已存在' }
        if $progress { print -e $"[cx] 已保存 ($size)" }
        {file: $target, status: saved, size: $size}
    } catch {|e|
        if ($chunk | path exists) { rm $chunk }
        if not $resume and ($temp | path exists) { rm $temp }
        errors raise $e.msg
    }
}

# 下载课程资源。
@example '下载资料并跳过重名文件' 'cx courses | first | cx course resources --source material | cx download -o ./资料 --conflict skip'
export def download [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --output(-o): path = '.' # 文件保存目录
    --flat # 将所有文件保存到同一目录
    --force(-f) # 覆盖已有文件
    --conflict: string@[skip overwrite rename error] = 'skip' # 重名处理方式，可选 skip、overwrite、rename 或 error
    --resume # 保留部分下载内容以便断点续传
    --retry: int = 2 # 瞬时错误的重试次数
    --progress # 显示下载进度与保存大小
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> table<status: string>
    table -> table<status: string>
] {
    let conflict_span = (metadata $conflict).span
    let retry_span = (metadata $retry).span
    let unsafe = $session != null
    $in | privacy output $redact $session false true {
        let rows = $in
        let s = net auth $session
        let mode = if $force { 'overwrite' } else { $conflict }
        let bad_mode = $mode not-in [skip overwrite rename error]
        let bad_retry = $retry < 0
        if $bad_mode or $bad_retry {
            let labels = [
                (if $bad_mode { errors label '可选 skip、overwrite、rename 或 error' $conflict_span })
                (if $bad_retry { errors label '重试次数不能小于 0' $retry_span })
            ]
            errors raise '请检查 --conflict 或 --retry' --unsafe=$unsafe --labels $labels
        }
        [$rows] | each --flatten { $in } | where {|r| $r.kind? != 'folder' } | each {|r|
            try { save-one $s $r $output $flat $mode $resume $retry ($progress and not $redact) } catch {|e|
                net check-fatal $e.msg
                {file: $r.name? status: failed error: $e.msg}
            }
        }
    }
}
