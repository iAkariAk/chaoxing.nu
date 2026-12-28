use internal/cache.nu
use internal/workers.nu
use internal/privacy.nu
use internal/net.nu
use internal/jobs.nu
use internal/temporal.nu
use internal/errors.nu

export def context [url: string] {
    let u = $url | str replace -a '&amp;' '&' | url parse
    let params = $u.params | reduce -f {} {|p a| $a | upsert ($p.key | str lowercase) $p.value }
    let chapter = $params.chapterid? | default $params.knowledgeid?
    let chapter_id = if ($chapter | default '') == '0' { null } else { $chapter }
    {
        url: $url
        host: $u.host
        course_id: ($params.courseid? | default $params.moocid?)
        class_id: ($params.clazzid? | default $params.classid?)
        cpi: $params.cpi?
        enc: ($params.stuenc? | default $params.enc?)
        chapter_id: $chapter_id
    }
}

# 解析课程链接。
#
# 返回 url，从链接中提取可用的 host、course_id、class_id、cpi、enc 和 chapter_id。
@example '提取课程与班级标识' { cx course from-url "https://mooc1.chaoxing.com/mycourse/stu?courseid=1&clazzid=2" }
export def "course from-url" [
    url?: string # 课程链接，默认读取管道
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> record<url: string>
    string -> record<url: string>
] {
    $in | privacy output $redact null false false {
        let src = $in
        context ($url | default $src)
    }
}

export def home [c] {
    $c.url? | default $"($net.portal)/mooc2-ans/mycourse/stu?(params $c | url build-query)"
}

export def params [c] {
    if ($c.course_id? | is-empty) or ($c.class_id? | is-empty) {
        errors raise '缺少 course_id 或 class_id，请传入课程记录或使用 cx course 解析课程主页' --hint '例如：cx courses | first | ...'
    }
    {
        courseid: $c.course_id
        clazzid: $c.class_id
        cpi: ($c.cpi? | default '')
        ut: s
    }
}

export def origins [c] {
    let host = $c.host? | default 'mooc2-ans.chaoxing.com'
    [$"https://($host)" $net.portal] | uniq
}

export def parse-courses [html, base] {
    net parse-page courses $html | each {|row|
        let u = net absolute $base $row.url
        $row | merge (context $u)
    } | uniq-by url
}

# 列出课程文件夹。
@example '统计课程文件夹数量' { cx course folders | length }
export def "course folders" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> table<folder_id: string> {
    $in | privacy output $redact $session false true {
        let s = net options $session $timeout $debug
        let r = net fetch $s $"($net.portal)/visit/interaction" 'https://i.chaoxing.com/'
        net parse-page folders $r.html
    }
}

# 查看课程主页信息。
@example '查看第一门课的主页信息' { cx courses | first | cx course --redact }
export def course [
    url?: string # 课程主页地址，默认读取管道
    --session: record # 本次使用的会话，默认使用已加载的会话
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, string>
    string -> oneof<record, string>
    record -> oneof<record, string>
] {
    $in | privacy output --preserve=($raw or $full) $redact $session false true {
        let input = $in
        let s = net options $session $timeout $debug
        let x = $url | default $input
        let c = if ($x | describe) == 'string' { context $x } else { $x }
        let link = if ($c.url? | is-empty) { home $c } else { $c.url }
        let page = net fetch $s $link $"($net.portal)/visit/interaction"
        if $raw or $full { return (net output $page $full) }
        let detail = net parse-page details $page.html
        let extra = (context $page.url) | compact --empty | merge ($detail | compact --empty)
        let merged = $c | merge $extra
        let result = if ($merged.chapter_id? | default '' | into string) in ['' '0'] { $merged | reject -o chapter_id } else { $merged }
        params $result | ignore
        $result
    }
}

export def ready [s, c] {
    if ($c.course_id? | is-empty) or ($c.class_id? | is-empty) or ($c.cpi? | is-empty) {
        $c | course --session $s
    } else { $c }
}

def class-index [s] {
    let page = net fetch $s 'https://mooc1-api.chaoxing.com/mycourse/backclazzdata' $"($net.portal)/visit/interaction"
    let entries = $page.body | from json | get channelList
    mut result = {}
    for entry in $entries {
        let cl = $entry.content?
        let info = $cl.course?.data?.0?
        if $cl.id? == null or $info.id? == null { continue }
        let status = if $cl.state? in [1 '1'] { '课程已结束' } else if $cl.state? in [0 '0'] {
            if $cl.isstart? in [true 'true'] { '已开课' } else if $cl.isstart? in [false 'false'] { '未开课' }
        }
        let ci = net id-key ($info.id? | default '')
        let clk = net id-key ($cl.id? | default '')
        let key = $"c($ci)_($clk)"
        let row = {
            name: $info.name?
            teacher: $info.teacherfactor?
            class_name: $cl.name?
            status: $status
            semester: (
                $cl.semesterName?
                | default $cl.termName?
                | default $info.semesterName?
            )
            start_time: (temporal instant $cl.beginDate?)
            end_time: (temporal instant $cl.endDate?)
        }
        $result = ($result | upsert $key ($row | compact --empty))
    }
    $result
}

# 列出课程。
@example '查看课程名称与脱敏教师信息' { cx courses --redact | select name teacher }
export def courses [
    --no-cache # 本次不读写入口和进程内缓存
    --refresh # 重新探测入口并更新进程内缓存
    --pool # 本次开启 Nu HTTP 连接复用，外层命令重置全局池为手动跳转
    --no-pool # 本次关闭 Nu HTTP 连接复用，优先于 CX_POOL
    --session: record # 本次使用的会话，默认使用已加载的会话
    --folder: string = '0' # 课程文件夹标识
    --quick # 只用课程列表字段，跳过班级补充查询
    --details # 同时读取各门课的详细信息
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> oneof<table, string, record, list<string>> {
    net configure-pool $pool $no_pool
    if $no_cache { $env.CX_CACHE = false }
    if $refresh { $env.CX_INTERNAL_REFRESH = true }
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let s = net options $session $timeout $debug
        let root = $net.portal
        let links = [
            $"($root)/mooc2-ans/visit/courselistdata?courseType=1&courseFolderId=($folder | url encode)&courseFolderSize=0"
            $"($root)/visit/courses/list?v=(date now | format date '%s%3f')"
            $"($root)/visit/interaction"
        ]
        let targets = if $folder == '0' { $links } else { $links | first 1 }
        let ref = $"($root)/visit/interaction"
        if $raw or $full {
            return (net paginate $s $targets $ref $page $all true {|res| net output $res $full } --page-span $page_span)
        }
        let listing = {||
            net paginate $s $targets $ref $page $all true {|res| parse-courses $res.html $res.url } --page-span $page_span --route {kind: courses id: $folder}
        }
        let supplement_key = cache key $s courses 'class-index'
        let prior = if not $quick { cache recall $supplement_key }
        let supplement = {||
            try {
                let extra = class-index $s
                if ($extra | is-not-empty) { cache retain $supplement_key courses $extra }
                $extra
            } catch {|e|
                net check-fatal $e.msg
                if $s.debug { print -e '[cx] 课程补充信息不可用，保留列表字段' }
                {}
            }
        }
        # 仅在显式收集时并发请求独立的补充信息，流式模式仍在首行后按需获取。
        let both = if $collect and not $quick and $prior == null and (workers limit) > 1 and $env.CX_INTERNAL_WORKER? != true {
            [false true] | workers map --ready {
                if $in { {extra: (do $supplement)} } else { {rows: (do $listing)} }
            }
        }
        let initial = if $quick { {} } else if $prior != null { $prior } else if $both != null { $both.1.extra } else { false }
        if $both != null { $both.0.rows } else { do $listing }
        | generate {|row cache|
            let extra = if $cache == false { do $supplement } else { $cache }
            let rc = net id-key ($row.course_id? | default '')
            let rk = net id-key ($row.class_id? | default '')
            let key = $"c($rc)_($rk)"
            let meta = $extra | get -o $key | default {}
            let merged = if ($meta | is-empty) { $row } else {
                $row | merge ($meta | merge ($row | compact --empty))
            }
            {out: $merged next: $extra}
        } $initial | workers map --serial=(not $details) {
            if $details { $in | course --session $s | reject -o links } else { $in }
        }
    }
}

def field [h, key] {
    $h | query web -q $"input#($key)" -a value | get -o 0 | default ''
}

# 仅使用本人课程主页提供的导航参数。
export def module-page [s, c, mode] {
    let home = $c | course --session $s --full
    let h = $home.body
    let link = $h | query web -q 'a[data-url]' -m | where {|node|
        ($node | query web -q $".($mode)" | is-not-empty)
    } | get -o 0 | default '' | query web -q 'a' -a data-url | get -o 0
    let path = match $mode {
        cj => '/study-data/index'
        hd => '/active/stuActiveList'
        tl => '/topic/topicList'
        ks => '/exam-list'
    }
    let url = $link | default (
        $h
        | query web -q 'a[data-url]' -a data-url
        | where $it =~ $path
        | get -o 0
    )
    if ($url | is-empty) { errors raise 'CX_UNSUPPORTED 课程未提供此入口' }
    let args = {
        courseid: $c.course_id
        clazzid: $c.class_id
        cpi: $c.cpi
        ut: s
        t: (field $h t)
        userId: (field $h userId)
        enc2: (field $h enc2)
        stuenc: (field $h enc)
    }
    let q = match $mode {
        hd => {
            $args | insert fid (field $h cfid)
        }
        ks => {
            $args | merge {enc: (field $h examEnc) openc: (field $h openc)}
        }
        tl => {
            $args | merge {enc: (field $h enc) bbsid: (field $h bbsid)}
        }
        _ => { $args }
    }
    net fetch $s (net query (net absolute $home.url $url) $q) $home.url
}

# 列出课程章节。
@example '按教学单元查看章节' { cx courses | first | cx course chapters --tree }
export def "course chapters" [
    --no-cache # 本次不读写入口和进程内缓存
    --refresh # 重新探测入口并更新进程内缓存
    --pool # 本次开启 Nu HTTP 连接复用，外层命令重置全局池为手动跳转
    --no-pool # 本次关闭 Nu HTTP 连接复用，优先于 CX_POOL
    --session: record # 本次使用的会话，默认使用已加载的会话
    --tree # 按教学单元组织章节
    --quick # 跳过学习记录查询
    --require-tasks # 无法取得任务明细时报告错误
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> oneof<table, string, record>
    string -> oneof<table, string, record>
    table -> oneof<table, list<string>>
] {
    net configure-pool $pool $no_pool
    if $no_cache { $env.CX_CACHE = false }
    if $refresh { $env.CX_INTERNAL_REFRESH = true }
    $in | privacy dispatch --flatten --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        let s = net options $session $timeout $debug
        let c = ready $s $input
        let args = params $c
        let query = (if ($c.enc? | is-empty) { $args } else { $args | insert stuenc $c.enc }) | url build-query
        let urls = origins $c | each {|root|
            [$"($root)/mooc2-ans/mycourse/studentcourse?($query)" $"($root)/mycourse/studentcourse?($query)"]
        } | flatten
        let identity = [$c.course_id $c.class_id $c.host?]
        let candidates = if $raw or $full { $urls } else { cache preferred $s chapters $identity $urls }
        let groups = net attempt $candidates {|u|
            let page = net fetch $s $u (home $c)
            if $raw or $full { return (net output $page $full) }
            let enc = $page.html | parse -r "var\\s+enc\\s*=\\s*['\"](?<v>[^'\"]+)" | get -o 0.v | default $c.old_enc?
            let layout = if (cache enabled) { cache key $s chapters $identity }
            let parsed = net parse-page chapters $page.html --layout $layout
            if $u != $candidates.0 or $env.CX_INTERNAL_REFRESH? == true { cache remember $s chapters $identity $urls $u }
            $parsed | each {|g|
                $g | update children {|group| $group.children | each {|ch|
                    $ch | merge {course_id: $c.course_id class_id: $c.class_id cpi: $c.cpi? course_name: $c.name? study_enc: $enc}
                }}
            }
        }
        if $raw or $full { return $groups }
        let enriched = if $quick or ($groups | is-empty) { $groups } else {
            try {
                let report = jobs report $s $c (module-page $s $c cj)
                jobs attach $groups $report
            } catch {|e|
                net check-fatal $e.msg
                if $require_tasks { errors raise $e.msg }
                if $s.debug { print -e '[cx] 任务统计不可用，保留章节目录' }
                $groups
            }
        }
        if $tree { $enriched } else { $enriched | each --flatten {|g| $g.children | each {|ch| $ch | insert unit $g.name }} }
    }
}

# 汇总章节学习进度。
#
# chapters、locked、reported 为章节计数，items 为章节表。有任务统计时还返回 unfinished 未完成任务数。
@example '查看课程的未完成任务数' { cx courses | first | cx course progress | get -o unfinished }
export def "course progress" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --collect # 收集批量结果为完整表，不改变单条输入返回类型
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> record<chapters: int, locked: int, reported: int, items: table>
    string -> record<chapters: int, locked: int, reported: int, items: table>
    table -> table<chapters: int, locked: int, reported: int, items: table>
] {
    $in | privacy dispatch --collect=$collect $redact $session false true {
        let rows = $in | course chapters --session $session
        let known = $rows | where unfinished != null
        {chapters: ($rows | length) locked: ($rows | where locked | length)
         reported: ($known | length) unfinished: (if ($known | is-not-empty) { $known | get unfinished | math sum })
         items: $rows}
    }
}

# 检查登录状态。
@example '检查会话是否有效' { cx session check }
export def "session check" [
    --session: record # 本次使用的会话，默认使用已加载的会话
]: nothing -> record<logged_in: bool, course_count: int> {
    privacy output false $session false false {
        let rows = courses --session $session
        {logged_in: true course_count: ($rows | length)}
    }
}

# 查看当前登录身份。
#
# 返回登录状态、课程数、UID、PUID、姓名和学校。未获取到的身份字段可为 null。
@example '查看脱敏后的身份信息' { cx whoami --redact }
export def whoami [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --timeout: duration # 请求超时时间
    --debug # 显示请求诊断信息
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> record<logged_in: bool, course_count: int, uid: oneof<string, int, nothing>, puid: oneof<string, int, nothing>, name: oneof<string, nothing>, school: oneof<string, nothing>> {
    $in | privacy output --preserve $redact $session true false {
        let s = net options $session $timeout $debug
        let status = session check --session $s
        let cookie_uid = $s.cookie | parse -r '(?:^|;\s*)_uid=(?<uid>[^;]+)' | get -o 0.uid
        let sid = if ($s.uid? | is-empty) { null } else { $s.uid | into string }
        let spuid = if ($s.puid? | is-empty) { null } else { $s.puid | into string }
        let need_profile = ($s.name? | is-empty) or ($s.school? | is-empty) or ($cookie_uid | default '') == '' or $spuid == null
        let profile = if $need_profile { net identity $s } else { {} }
        let uid = $cookie_uid | default --empty $sid | default --empty $profile.uid?
        let puid = $spuid | default --empty $profile.puid?
        $status | merge {uid: $uid puid: $puid
            name: ($s.name? | default --empty $profile.name?) school: ($s.school? | default --empty $profile.school?)}
    }
}
