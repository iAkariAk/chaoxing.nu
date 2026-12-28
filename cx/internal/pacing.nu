use errors.nu
# 按主机记录限流时间，不存会话、请求路径或页面正文。
def remember [key: string] {
    try {
        let db = stor open
        let sql = 'INSERT OR REPLACE INTO cx_route_v1 VALUES (?, ?)'
        let args = [$key (date now | into int)]
        try { $db | query db $sql -p $args | ignore } catch {
            $db | query db 'CREATE TABLE IF NOT EXISTS cx_route_v1 (k TEXT PRIMARY KEY, stamp INTEGER)' | ignore
            $db | query db $sql -p $args | ignore
        }
        $db | query db 'DELETE FROM cx_route_v1 WHERE k IN (SELECT k FROM cx_route_v1 WHERE k != ? ORDER BY stamp DESC LIMIT -1 OFFSET 256)' -p [pressure] | ignore
    } catch { null }
}

def age [key: string] {
    try {
        let stamp = stor open | query db 'SELECT stamp FROM cx_route_v1 WHERE k = ?' -p [$key] | get 0.stamp
        (date now) - ($stamp | into datetime)
    }
}

export def limited [host: string = 'pressure'] { remember $host }

export def width [ceiling: int, host: string = 'pressure'] {
    let elapsed = age $host
    if $elapsed == null or $elapsed >= 30sec { return $ceiling }
    if $elapsed < 10sec { 1 } else { (($ceiling + 1) // 2) }
}

export def host-limit [] {
    let value = $env.CX_HOST_THREADS? | default 32
    let n = try { $value | into int }
    if ($value | describe) not-in [int string] or ($value | into string) !~ '^[1-9][0-9]*$' or $n == null or $n > 32 {
        errors raise 'CX_CONFIG_ERROR CX_HOST_THREADS 必须是 1 到 32 之间的整数'
    }
    $n
}

# 在每一跳单独占用当前主机的名额，退避等待不占名额。
export def request [url: string, action: closure] {
    let db = stor open
    let host = $url | url parse | get host | str lowercase
    let limit = $env.CX_INTERNAL_REQUESTS?.limit? | default { host-limit }
    # 在同一条语句中检查退避窗口并占位，避免并发申请时读到旧上限。
    let claim = 'INSERT INTO cx_slots_v1 (host) SELECT ?1
        WHERE (SELECT count(*) FROM cx_slots_v1 WHERE host=?1) <
        (SELECT CASE WHEN max(stamp)>?2 THEN 1 WHEN max(stamp)>?3 THEN ?4 ELSE ?5 END
         FROM cx_route_v1 WHERE k=?1) RETURNING rowid AS ticket'
    mut pause = 1ms
    mut id = 0
    loop {
        let now = date now
        let args = [$host (($now - 10sec) | into int) (($now - 30sec) | into int) (($limit + 1) // 2) $limit]
        let grant = try { $db | query db $claim -p $args } catch {
            $db | query db 'CREATE TABLE IF NOT EXISTS cx_route_v1 (k TEXT PRIMARY KEY, stamp INTEGER)' | ignore
            $db | query db 'CREATE TABLE IF NOT EXISTS cx_slots_v1 (host TEXT)' | ignore
            $db | query db $claim -p $args
        }
        if ($grant | is-not-empty) { $id = $grant.0.ticket; break }
        sleep $pause
        if $pause < 8ms { $pause = $pause * 2 }
    }
    let ticket = $id
    try { do $action } finally {
        $db | query db 'DELETE FROM cx_slots_v1 WHERE rowid=?' -p [$ticket] | ignore
    }
}

# 每门课只有一行计数。提前停止时没有尾部回调，下一次启动时回收旧行。
export def --env begin-profile [] {
    let id = random uuid
    let db = stor open
    $db | query db 'CREATE TABLE IF NOT EXISTS cx_timing_v2 (id TEXT PRIMARY KEY, n INTEGER, retries INTEGER, elapsed INTEGER, wait_ns INTEGER, parse_ns INTEGER, dispatch_ns INTEGER, cache_ns INTEGER, tasks INTEGER)' | ignore
    $db | query db 'DELETE FROM cx_timing_v2 WHERE rowid IN (SELECT rowid FROM cx_timing_v2 ORDER BY rowid DESC LIMIT -1 OFFSET 127)' | ignore
    $db | query db 'INSERT INTO cx_timing_v2 VALUES (?,0,0,0,0,0,0,0,0)' -p [$id] | ignore
    $env.CX_INTERNAL_TIMING = $id
}

export def measure [id, attempt, elapsed, wait: duration = 0ns] {
    let retry = if $attempt > 0 { 1 } else { 0 }
    stor open | query db 'UPDATE cx_timing_v2 SET n=n+1, retries=retries+?, elapsed=elapsed+?,wait_ns=wait_ns+? WHERE id=?' -p [$retry ($elapsed | into int) ($wait | into int) $id] | ignore
}

# 各阶段均为累积时间，并发任务之间可以重叠。
export def stage [kind: string, started: datetime] {
    let sql = match $kind {
        parse => 'UPDATE cx_timing_v2 SET parse_ns=parse_ns+? WHERE id=?'
        dispatch => 'UPDATE cx_timing_v2 SET dispatch_ns=dispatch_ns+?,tasks=tasks+1 WHERE id=?'
        cache => 'UPDATE cx_timing_v2 SET cache_ns=cache_ns+? WHERE id=?'
    }
    let elapsed = (date now) - $started
    stor open | query db $sql -p [($elapsed | into int) $env.CX_INTERNAL_TIMING] | ignore
}

export def finish-profile [id] {
    $in | append [null] | each {|row|
        if $row != null { return $row }
        let db = stor open
        let totals = $db | query db 'DELETE FROM cx_timing_v2 WHERE id=? RETURNING *' -p [$id] | first
        let avg = if $totals.n > 0 { ($totals.elapsed // $totals.n) | into duration } else { 0sec }
        print -e $"[cx] HTTP请求=($totals.n) 重试=($totals.retries) 平均传输=($avg)"
        print -e $"[cx] 累计 传输=($totals.elapsed | into duration) 申请名额=($totals.wait_ns | into duration) 页面和卡片解析=($totals.parse_ns | into duration) 任务数=($totals.tasks) 派发=($totals.dispatch_ns | into duration) 摘要写入=($totals.cache_ns | into duration)"
    }
}
