use errors.nu
use pacing.nu

# 与其他 CX_* 开关一样，兼容 Nu 布尔值和父进程传入的字符串。
export def enabled []: nothing -> bool {
    let value = $env.CX_CACHE? | default true
    if ($value | describe) not-in [bool string int] {
        errors raise 'CX_CONFIG_ERROR CX_CACHE 请设为 true 或 false'
    }
    match ($value | into string | str trim | str lowercase) {
        '1' | 'true' | 'yes' | 'on' => true
        '0' | 'false' | 'no' | 'off' => false
        _ => { errors raise 'CX_CONFIG_ERROR CX_CACHE 请设为 true 或 false' }
    }
}

export def settings [] {
    let ttl = try { $env.CX_CACHE_TTL? | default 30min | into duration }
    let raw = $env.CX_CACHE_SIZE? | default 1000
    let capacity = try { $raw | into int }
    let root = $env.CX_CACHE_DIR? | default ($nu.cache-dir | path join cx)
    if $ttl == null or $ttl <= 0sec { errors raise 'CX_CONFIG_ERROR CX_CACHE_TTL 必须是正时长' }
    if ($raw | describe) not-in [int string] or ($raw | into string) !~ '^[1-9][0-9]*$' or $capacity == null or $capacity > 100000 {
        errors raise 'CX_CONFIG_ERROR CX_CACHE_SIZE 必须是 1 到 100000 的整数'
    }
    if ($root | describe) != string or ($root | str trim | is-empty) {
        errors raise 'CX_CONFIG_ERROR CX_CACHE_DIR 必须是非空目录路径'
    }
    {dir: ($root | path expand) ttl: $ttl size: $capacity}
}

# 只在首次写入时创建私有表。先生成临时库，再以不覆盖方式发布。
def database [cfg, --create] {
    let path = $cfg.dir | path join cx-index-v1.sqlite
    if not ($path | path exists) {
        if not $create { return null }
        mkdir $cfg.dir
        let temp = $cfg.dir | path join $"(random uuid).sqlite"
        try {
            {version: 1} | into sqlite $temp -t cx_schema
            let db = open $temp
            $db | query db 'CREATE TABLE cx_entries (k TEXT PRIMARY KEY, kind TEXT, stamp INTEGER, payload TEXT)' | ignore
            $db | query db 'CREATE INDEX cx_expiry ON cx_entries(stamp)' | ignore
            mv -n $temp $path
        } finally { if ($temp | path exists) { rm -f $temp } }
    }
    open $path
}

export def key [s, kind, identity] {
    [$kind $s.cookie $identity] | to nuon | hash sha256
}

# 结构和补充字段仅进 Nu 的进程内 SQLite，不写入磁盘索引。按目录、会话和用途分区。
def memory-db [] {
    let db = stor open
    $db | query db 'CREATE TABLE IF NOT EXISTS cx_memory_v1 (root TEXT,k TEXT,kind TEXT,stamp INTEGER,payload TEXT,PRIMARY KEY(root,k))' | ignore
    $db
}

def memory-cutoff [cfg] {
    (date now) - ([$cfg.ttl 5min] | math min) | into int
}

export def recall [id, config?: record] {
    if not (enabled) or $env.CX_INTERNAL_REFRESH? == true { return null }
    let cfg = $config | default { settings }
    try {
        let params = [($cfg.dir | hash sha256) $id (memory-cutoff $cfg)]
        stor open | query db 'SELECT payload FROM cx_memory_v1 WHERE root=? AND k=? AND stamp>?' -p $params | get 0.payload | from nuon
    }
}

export def retain [id, kind, value] {
    if not (enabled) { return }
    let cfg = settings
    try {
        let db = stor open
        let root = $cfg.dir | hash sha256
        let params = [$root $id $kind (date now | into int) ($value | to nuon)]
        let insert = 'INSERT OR REPLACE INTO cx_memory_v1 VALUES (?,?,?,?,?)'
        try { $db | query db $insert -p $params | ignore } catch {
            memory-db | query db $insert -p $params | ignore
        }
        $db | query db 'DELETE FROM cx_memory_v1 WHERE root=? AND (stamp<=? OR rowid IN (SELECT rowid FROM cx_memory_v1 WHERE root=? ORDER BY stamp DESC LIMIT -1 OFFSET ?))' -p [$root (memory-cutoff $cfg) $root ([$cfg.size 64] | math min)] | ignore
    } catch { null }
}

export def lookup [key] {
    if not (enabled) or $env.CX_INTERNAL_REFRESH? == true { return null }
    let cfg = settings
    try {
        let db = database $cfg
        if ($db | describe) == 'nothing' { return null }
        let cutoff = (date now) - $cfg.ttl | into int
        $db | query db 'SELECT payload FROM cx_entries WHERE k=? AND stamp>?' -p [$key $cutoff] | get 0.payload | from nuon
    }
}

# 每批一次查询。仅按会话摘要键读数值，不复用临时地址。
export def read-summaries [s, ids] {
    if not (enabled) or $env.CX_INTERNAL_REFRESH? == true or ($ids | is-empty) { return {} }
    let cfg = settings
    try {
        let db = database $cfg
        if ($db | describe) == 'nothing' { return {} }
        let keys = $ids | each {|id| key $s metadata $id }
        let args = [($keys | to json -r) (((date now) - $cfg.ttl) | into int)]
        let hits = $db | query db "SELECT j.key AS i,e.payload FROM json_each(?) j JOIN cx_entries e ON e.k=j.value WHERE e.kind='metadata' AND e.stamp>?" -p $args
        if ($hits | is-empty) { return {} }
        $hits | each {|hit| {id: ($ids | get $hit.i) info: ($hit.payload | from nuon)} } | transpose -r -d
    } catch { {} }
}

# 一批摘要只提交一次。临时链接、原始响应和名称均不进入数据库。
def persist [rows, kind] {
    if ($rows | is-empty) { return }
    let cfg = settings
    try {
        let db = database $cfg --create
        let now = date now
        let params = [$kind ($now | into int) ($rows | to json -r)]
        $db | query db "INSERT OR REPLACE INTO cx_entries SELECT json_extract(value,'$.k'), ?, ?, json_extract(value,'$.v') FROM json_each(?)" -p $params | ignore
        let limits = [(($now - $cfg.ttl) | into int) $cfg.size]
        $db | query db 'DELETE FROM cx_entries WHERE stamp<=? OR rowid IN (SELECT rowid FROM cx_entries ORDER BY stamp DESC,rowid DESC LIMIT -1 OFFSET ?)' -p $limits | ignore
    } catch { null }
}

export def store [key, kind, value] {
    if (enabled) {
        if $kind in [cards materials] { retain $key $kind $value }
        persist [{k: $key v: ($value | into int | into string)}] $kind
    }
}

export def pack [s, entries] {
    $entries | each {|item|
        if 'info' not-in $item.entry { return null }
        let info = $item.entry.info
        let payload = {size: (try { $info.size | into int }) duration: (try { $info.duration | into int })} | compact
        {k: (key $s metadata $item.id) v: ($payload | to nuon)}
    }
}

export def flush [rows] {
    if (enabled) and ($rows | is-not-empty) {
        let start = if $env.CX_INTERNAL_TIMING? != null { date now }
        persist $rows metadata
        if $start != null { pacing stage cache $start }
    }
}

export def summaries [s, entries] {
    if (enabled) { flush (pack $s $entries) }
}

# 同一门课各章复用入口，未命中也暂存，404 回退后立即修正。
export def route-index [id, kind, config?: record] {
    let known = recall $id $config
    if $known != null { return $known }
    let value = lookup $id | default 0
    if $env.CX_INTERNAL_REFRESH? != true { retain $id $kind $value }
    $value
}

export def preferred [s, kind, identity, urls] {
    if not (enabled) or ($urls | length) < 2 { return $urls }
    let id = key $s $kind $identity
    let i = if $kind == materials { route-index $id materials } else { lookup $id }
    if ($i | describe) != int or $i <= 0 or $i >= ($urls | length) { return $urls }
    [($urls | get $i)] | append ($urls | drop nth $i)
}

export def remember [s, kind, identity, urls, url] {
    if not (enabled) or ($urls | length) < 2 { return }
    let index = $urls | enumerate | where item == $url | get -o 0.index
    if $index != null { store (key $s $kind $identity) $kind $index }
}

def files [cfg] {
    let dir = $cfg.dir | path join downloads
    if not ($dir | path exists) or ($dir | path type) != 'dir' { return [] }
    ls $dir | where {|f| $f.type == 'file' and ($f.name | path basename) =~ '^[a-f0-9]{64}[.]sha256$' }
}

export def stats [] {
    let cfg = settings
    let db = database $cfg
    let cutoff = (date now) - $cfg.ttl | into int
    let entries = if ($db | describe) != 'nothing' {
        $db | query db 'SELECT kind, count(*) AS n, sum(stamp<=?) AS expired FROM cx_entries GROUP BY kind' -p [$cutoff]
    } else { [] }
    let memory = memory-db | query db 'SELECT kind,count(*) AS n,sum(stamp<=?) AS expired FROM cx_memory_v1 WHERE root=? GROUP BY kind' -p [(memory-cutoff $cfg) ($cfg.dir | hash sha256)]
    {enabled: (enabled) memory: $memory ttl: $cfg.ttl capacity: $cfg.size entries: $entries downloads: (files $cfg | length)}
}

export def purge [kind, expired] {
    let cfg = settings
    let db = database $cfg
    let n = if ($db | describe) != 'nothing' {
        let cutoff = (date now) - $cfg.ttl | into int
        let params = [$kind $kind ($expired | into int) $cutoff]
        $db | query db "DELETE FROM cx_entries WHERE (?='all' OR kind=?) AND (?=0 OR stamp<=?) RETURNING 1" -p $params | length
    } else { 0 }
    let args = [($cfg.dir | hash sha256) $kind $kind ($expired | into int) (memory-cutoff $cfg)]
    let ram = memory-db | query db "DELETE FROM cx_memory_v1 WHERE root=? AND (?='all' OR kind=?) AND (?=0 OR stamp<=?) RETURNING 1" -p $args | length
    let receipts = if not $expired and $kind in [all downloads] { files $cfg } else { [] }
    for file in $receipts { rm -f $file.name }
    {removed: ($n + $ram + ($receipts | length))}
}
