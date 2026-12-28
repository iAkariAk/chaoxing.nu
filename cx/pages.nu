use internal/workers.nu
use internal/detail.nu
use internal/privacy.nu
use internal/net.nu
use internal/errors.nu
use course_catalog.nu
use internal/assessments.nu
use internal/feeds.nu
use internal/portal.nu
use internal/study.nu
use internal/im.nu
use internal/topics.nu
use internal/temporal.nu

# 优先使用当前页面提供的地址，不复用其他课程的导航参数。
def locate [s, input, name, pattern] {
    if ($input | describe) == 'string' { return $input }
    let c = if 'links' in $input {
        $input
    } else {
        $input | course_catalog course --session $s
    }
    let link = $c.links? | default [] | where {|x|
        ($x.href | is-not-empty) and $x.href !~ '^(javascript:|#)' and ($x.name == $name or $x.href =~ $pattern)
    } | get -o 0.href
    if $link != null { return (net absolute $c.url $link) }
    if $name == '作业' and ($c.work_enc? | is-not-empty) and ($c.enc? | is-not-empty) {
        let query = {
            courseId: $c.course_id
            classId: $c.class_id
            cpi: $c.cpi
            ut: s
            stuenc: $c.enc
            enc: $c.work_enc
        } | url build-query
        return $"($net.study)/mooc2/work/list?($query)"
    }
    errors raise $"CX_UNSUPPORTED 未找到($name)静态入口，请用 --url 传入浏览器中的实际列表页或 iframe 地址"
}

# 入口由 session.endpoints 覆盖，动态页面可直接传 --url 指定其列表请求。
const routes = {
    homework: 'https://mooc1-api.chaoxing.com/mooc-ans/mooc2/work/all-task'
    exams: 'https://mooc1-2.chaoxing.com/exam-ans/exam/test/examcode/examlist'
    notices: 'https://notice.chaoxing.com/pc/notice/myNotice'
    schedule: 'https://kb.chaoxing.com/res/pc/curriculum/schedule.html'
    messages: 'https://fe.chaoxing.com/front/webim/index.html#/main/home'
    groups: 'https://groupweb.chaoxing.com/pc/circle/circleIndex'
    notes: 'https://noteyd.chaoxing.com/pc/note_notebook/myNotebooksLatest'
    drive: 'https://pan-yz.chaoxing.com/pcuserpan/index'
    profile: 'https://i.chaoxing.com/'
}

def date-field [value] {
    if ($value | is-empty) { return null }
    let date = temporal instant $value
    if $date != null {
        $date
    } else {
        assessments dates $value | get -o 0
    }
}

def rows [value] {
    if ($value | describe) =~ '^(list|table)' { return $value }
    if ($value | describe) !~ '^record' { errors raise 'CX_PARSE_ERROR JSON 中缺少列表' }
    for key in [
        list
        rows
        items
        records
        files
        data
        result
    ] {
        let nested = $value | get -o $key
        if $nested != null { return (rows $nested) }
    }
    errors raise 'CX_PARSE_ERROR 未识别 JSON 列表'
}

def absolute [base, link] {
    if ($link | is-not-empty) and $link !~ '^(javascript:|#)' {
        if $base == null { $link } else { net absolute $base $link }
    }
}

def parse-list [kind, data, base, course_id] {
    if ($data | describe) =~ '^(list|table)' and ($data | is-not-empty) and $kind in [homework exams discussions messages favorites] {
        let first = $data | first
        if ($first | describe) == 'string' or 'body' in $first {
            return (
                $data
                | each --flatten {|page| parse-list $kind $page $base $course_id }
            )
        }
    }
    let at = assessments response-time $data
    let payload = if ($data | describe) =~ '^record' and 'body' in $data { $data.body } else { $data }
    let markup = ($payload | describe) == 'string' and $payload !~ '^\s*[\[{]'
    if not $markup and $kind in [
        activities
        schedule
        drive
        grades
        messages
        favorites
        discussions
    ] {
        let obj = if ($payload | describe) == 'string' {
            $payload | from json
        } else {
            $payload
        }
        if ($obj | describe) =~ '^record' {
            if $kind == 'messages' and $obj.data?.channel_infos? != null { return (im conversations $obj) }
            if $kind == 'favorites' and $obj.list? != null { return (portal favorites $obj.list) }
            if $kind == 'discussions' and ($obj.datas? != null or $obj.status? in [false 0 '0' 'false']) { return (topics decode $obj {course_id: $course_id}) }
            if $kind == 'schedule' and $obj.data?.lessonArray? != null { return (portal lessons $obj) }
            if $kind == 'activities' and $obj.data?.activeList? != null { return (portal activity-rows $obj {course_id: $course_id}) }
            if $kind == 'drive' and $obj.list? != null { return (portal drive-rows $obj.list) }
            if $kind == 'grades' and $obj.totalPage? != null { return ($obj.data | each {|row| study grade-row $row }) }
        }
    }
    if $kind in [notes notices notebooks] and not $markup { return (feeds decode $kind $payload) }
    if $markup and $kind in [notes notices] and $payload =~ 'noticeMain|subNav_folderIcon|createNote' {
        errors raise 'CX_PARSE_ERROR 这是导航页，请传入 JSON 列表响应'
    }
    if $markup {
        # 动态入口包含菜单和弹窗，不能交给通用 li / tr 解析器。
        let shell = match $kind {
            drive => { $payload =~ 'login-down-content|userpan-line[.]js' and $payload !~ 'class="[^"]*file-item\b|data-fileid=' }
            groups => { $payload =~ 'groupIndexBox|circle_index[.]js' and $payload !~ 'class="[^"]*group-item\b|data-groupid=' }
            schedule => { $payload =~ 'settingSelectYear|schedule[.]pc[.]js' and $payload !~ 'class="[^"]*schedule-item\b|data-courseid=' }
            messages => { $payload =~ 'app-loading' and $payload !~ 'class="[^"]*message-item\b' }
            _ => { false }
        }
        if $shell {
            errors raise $"CX_UNSUPPORTED ($kind) 入口只返回导航框架，请通过 --url 指定实际列表接口"
        }
    }
    if $markup and $kind == 'homework' and $payload =~ 'bottomList|task-list|<li[^>]+data="[^"]*workId=' {
        return (assessments homework $payload $base $at)
    }
    if $markup and $kind == 'exams' and $payload =~ 'bottomList|null-data' {
        return (assessments course-exams $payload {course_id: $course_id})
    }
    if $markup and $kind == 'exams' and $payload =~ 'dataTr|dr_table' {
        return (assessments exams $payload $base)
    }
    let items = if ($payload | describe) != 'string' { rows $payload } else if $payload =~ '^\s*[\[{]' {
        rows ($payload | from json)
    } else { net parse-page listing $payload }
    $items | each {|r|
        let url = absolute $base ($r.href? | default $r.url? | default $r.workUrl? | default $r.examUrl?)
        let q = if ($url | default '') =~ '^https?://' { $url | url parse | get params | reduce -f {} {|p a| $a | upsert ($p.key | str lowercase) $p.value} } else { {} }
        let title = if $kind == 'grades' and ($r.columns? | is-not-empty) { $r.columns.0 } else { $r.name? | default $r.title? | default $r.fileName? | default $r.filename? | default $r.columns?.0? }
        let status = $r.status? | default $r.state? | default ''
        let score = try { $r.score? | default $r.score_text? | default --empty $r.columns?.1? | into float }
        let common = {name: $title url: $url course_id: ($r.courseId? | default $r.courseid? | default $r.course_id? | default $q.courseid? | default $course_id) status: $status raw: $r}
        let fields = match $kind {
            homework | exams => {
                let end = $r.deadline? | default --empty $r.endTime? | default $r.end_time? | default $r.deadline_text?
                let timing = assessments timing ($end | default '' | into string) $at
                let id = $r.id? | default $q.id?
                let specific = if $kind == 'homework' {
                    {work_id: ($r.workId? | default $r.work_id? | default $q.workid? | default $id) answer_id: ($r.answerId? | default $q.answerid?)}
                } else {
                    {exam_id: ($r.examId? | default $r.exam_id? | default $q.examid? | default $q.paperid? | default $id)}
                }
                $specific | merge {start_time: (date-field ($r.startTime? | default $r.start_time? | default $r.start?))
                    deadline: ($timing.deadline | default (date-field $end)) deadline_text: $end
                    remaining: $timing.remaining deadline_estimated: $timing.deadline_estimated submitted: ($r.submitted? | default (assessments submitted $status))
                    score: (assessments score ($r.score? | default $r.score_text?)) max_score: (assessments score $r.maxScore?)}
            }
            grades => { {score: $score max_score: $r.maxScore? columns: $r.columns?} }
            schedule => { {day: ($r.day? | default $r.weekday?) room: $r.room? teacher: $r.teacher? columns: $r.columns?} }
            drive => {
                let folder = $r.type? in [folder afolder] or $r.isFolder? == true
                let link = absolute $base ($r.download_url? | default $r.downloadUrl?)
                {file_id: ($r.id? | default $r.fileId?) kind: (if $folder { 'folder' } else { 'file' })
                 object_id: ($r.objectId? | default $r.objectid?) size: (try { $r.size? | default $r.size_text? | into filesize })
                 download_url: $link downloadable: ($link != null)}
            }
            _ => {
                {id: $r.id? author: ($r.author? | default $r.sender?) text: ($r.text? | default $r.content?)
                 published: ($r.published? | default $r.createTime?) unread: $r.unread?}
            }
        }
        $common | merge $fields
    }
}

def listing [s, input, url, name, pattern, kind, opts] {
    let course = if ($input | describe) =~ '^record' { $input } else { {} }
    let endpoints = $routes | merge ($s.endpoints? | default {})
    let default_route = $url == null and ($input | describe) != 'string' and $kind not-in ($s.endpoints? | default {} | columns)
    errors check-page $opts.page $opts.page_span?
    if $default_route {
        if $kind == 'messages' and $input == null { return (im fetch $s $opts) }
        if $kind == 'favorites' {
            return (
                portal drive $s ($opts.folder? | default $course.file_id?) ($opts | insert favorites true)
            )
        }
        if $kind == 'discussions' and $course.course_id? != null { return (topics fetch $s $course $opts) }
        if $kind == 'exams' and $course.course_id? != null {
            let res = study module-page $s $course ks
            if $opts.raw or $opts.full { return (net output $res $opts.full) }
            if $res.body !~ 'bottomList|null-data' { errors raise 'CX_PARSE_ERROR 无法识别课程考试列表' }
            return (assessments course-exams $res.body $course)
        }
        if $kind == 'schedule' { return (portal schedule $s $opts) }
        if $kind == 'drive' { return (portal drive $s ($opts.folder? | default $course.file_id?) $opts) }
        if $kind == 'groups' {
            return (
                portal groups $s ($opts.folder? | default $course.id? | default '') $opts
            )
        }
        if $kind in [grades activities] {
            if $course.course_id? == null {
                return (course_catalog courses --session $s | workers map {
                    let c = $in
                    try { listing $s $c null $name $pattern $kind $opts } catch {|e|
                        net check-fatal $e.msg
                        {course_id: $c.course_id error: 'CX_UNAVAILABLE'}
                    }
                })
            }
            if $kind == 'grades' { return (study grades $s $course $opts) }
            return (portal activities $s $course $opts)
        }
    }
    if $default_route and $kind == 'notices' and $input == null {
        return (feeds fetch-list $s notices '' $opts)
    }
    if $default_route and $kind == 'homework' {
        if $input == null {
            if $opts.raw or $opts.full or $opts.quick { return (assessments work-pages $s $routes.homework $opts {} $routes.homework) }
            return (
                assessments work-pages $s $routes.homework $opts {} $routes.homework
                | study enrich $s {}
            )
        }
        let page = $course | course_catalog course --session $s --full
        let detail = net parse-page details $page.body
        let endpoint = $detail.links | where href =~ '/work/list' | get -o 0.href
        if $endpoint == null or ($detail.work_enc? | is-empty) { errors raise 'CX_UNSUPPORTED 课程主页未提供作业入口' }
        let args = {
            courseId: $course.course_id
            classId: $course.class_id
            cpi: $course.cpi
            ut: s
            t: (
                $page.body
                | query web -q '#t' -a value
                | get -o 0
                | default ''
            )
            stuenc: $detail.enc
            enc: $detail.work_enc
        }
        let work_url = net query (net absolute $page.url $endpoint) $args
        if $opts.raw or $opts.full or $opts.quick { return (assessments work-pages $s $work_url $opts $course $page.url) }
        return (
            assessments work-pages $s $work_url $opts $course $page.url
            | study enrich $s $course
        )
    }
    let link = if $url != null { $url } else if ($input | describe) == 'string' { $input } else if $input != null {
        if $kind in [notes drive groups favorites messages] { $course.url? } else { locate $s $course $name $pattern }
    } else {
        $endpoints | get -o $kind
    }
    if ($link | is-empty) {
        errors raise $"CX_UNSUPPORTED 请提供($name)页面 --url 或设置 session.endpoints.($kind)"
    }
    net paginate $s $link ($course.url? | default $"($net.portal)/") $opts.page $opts.all false {|res|
        if $opts.raw or $opts.full { net output $res $opts.full } else { parse-list $kind $res.body $res.url $course.course_id? }
    } --page-span $opts.page_span?
}

# 查看个人资料。
@example '查看脱敏的姓名和学校' { cx user profile --redact | select name school }
export def "user profile" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --timeout: duration # 请求超时时间
    --debug # 显示请求诊断信息
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> oneof<record, string> {
    $in | privacy output --preserve=($raw or $full) $redact $session true false {
        let s = net options $session $timeout $debug
        if $url == null and $s.endpoints?.profile? == null { return (portal profile $s $raw $full) }
        let r = net fetch $s ($url | default $s.endpoints?.profile? | default $routes.profile) $net.portal
        if $raw or $full { return (net output $r $full) }
        if $r.body =~ '^\s*\{' { $r.body | from json } else { net parse-page profile $r.body }
    }
}

# 离线解析详情页或详情接口响应。
@example '解析本地通知详情' { open --raw notice.html | cx parse detail notice }
export def "parse detail" [
    kind: string@[exam note notice discussion group favorite message drive] # 详情类型
    --base: string # 解析相对附件链接时使用的页面地址
    --redact # 等长遮盖个人信息
]: [
    string -> oneof<record, table>
    record -> oneof<record, table>
    table -> table
] {
    let kind_span = (metadata $kind).span
    if $kind not-in [
        exam
        note
        notice
        discussion
        group
        favorite
        message
        drive
    ] {
        errors raise 'CX_UNSUPPORTED 未知详情类型' --labels [
            (
                errors label '可选 exam、note、notice、discussion、group、favorite、message 或 drive' $kind_span
            )
        ]
    }
    $in | privacy output $redact null false false {
        let value = $in
        if ($value | describe) =~ '^record' and 'body' in $value and 'status' in $value and 'url' in $value {
            detail decode $kind $value.body ($base | default $value.url)
        } else { detail decode $kind $value $base }
    }
}

def detail-input [url] {
    if $url != null { {} } else { $in | default {} }
}

def details [kind, s, input, url, raw, full] {
    let u = $url | default $input.url?
    if ($u | is-empty) {
        errors raise 'CX_UNSUPPORTED 需要记录中的详情链接或 --url' --hint '请从管道传入含 url 的记录，或使用 --url 指定详情地址'
    }
    let r = net fetch $s $u $"($net.study)/"
    if $raw or $full { return (net output $r $full) }
    let decoded = detail decode $kind $r.body $r.url
    if ($decoded | describe) =~ '^(list|table)' {
        let ctx = if ($input | describe) =~ '^record' {
            $input | select -o course_id class_id course_name work_id exam_id file_id group_id notebook_id | compact --empty
        } else { {} }
        let source = $ctx | merge ({source_url: $r.url} | compact --empty)
        $decoded | each {|item| if ($item | describe) =~ '^record' { $source | merge $item } else { $item } }
    } else { $decoded }
}

# 列出作业。
@example '列出全部作业的截止时间' { cx homework --all | select -o name deadline }
export def homework [
    --quick # 跳过学习记录查询
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        listing (net options $session $timeout $debug) $input $url 作业 '/work/list' homework {raw: $raw full: $full page: $page all: $all quick: $quick page_span: $page_span}
    }
}

# 解析作业列表。
@example '解析本地保存的作业列表' { open --raw homework.html | cx parse homework }
export def "parse homework" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        let source = if ($input | describe) =~ '^record' { $input.url? | default $base } else { $base }
        parse-list homework $input $source null
    }
}

# 列出考试。
@example '查看第一门课的考试' { cx courses | first | cx exams }
export def exams [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        listing (net options $session $timeout $debug) $input $url 考试 'exam-list|/exam/list' exams {raw: $raw full: $full page: $page all: $all page_span: $page_span}
    }
}

# 解析考试列表。
@example '解析本地保存的考试列表' { open --raw exams.html | cx parse exams }
export def "parse exams" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list exams $input $base null
    }
}

# 列出通知。
@example '查看收到的通知' { cx notices --redact }
export def notices [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        listing (net options $session $timeout $debug) $input $url 通知 '/notice/|/announcement/' notices {raw: $raw full: $full page: $page all: $all page_span: $page_span}
    }
}

# 解析通知列表。
@example '解析本地保存的通知列表' { open --raw notices.json | cx parse notices }
export def "parse notices" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list notices $input $base null
    }
}

# 列出课程讨论。
@example '查看第一门课的讨论' { cx courses | first | cx discussions --redact }
export def discussions [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        listing (net options $session $timeout $debug) $input $url 讨论 '/bbs/|/discussion/' discussions {raw: $raw full: $full page: $page all: $all page_span: $page_span}
    }
}

# 解析课程讨论。
@example '解析本地保存的课程讨论' { open --raw discussions.json | cx parse discussions }
export def "parse discussions" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list discussions $input $base null
    }
}

# 查询作业成绩。
@example '查看课程成绩汇总' { cx courses | first | cx grades --summary }
export def grades [
    --summary # 返回各课程的作业统计和可见权重
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    let input = $in
    if $summary and $url == null and ($input | describe) =~ '^record' and $input.course_id? != null {
        let s = net options $session $timeout $debug
        if 'grades' not-in ($s.endpoints? | default {} | columns) {
            return ($input | privacy output --preserve=($raw or $full) $redact $session false true {
                let c = $in
                listing $s $c null 成绩 '/grade/|/score/' grades {raw: $raw full: $full page: $page all: $all summary: true page_span: $page_span}
            })
        }
    }
    $input | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let item = $in
        listing (net options $session $timeout $debug) $item $url 成绩 '/grade/|/score/' grades {raw: $raw full: $full page: $page all: $all summary: $summary page_span: $page_span}
    }
}

# 解析作业成绩。
@example '解析本地保存的作业成绩' { open --raw grades.json | cx parse grades }
export def "parse grades" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list grades $input $base null
    }
}

# 查看课表。
@example '查看第一教学周的课表' { cx schedule --week 1 --redact }
export def schedule [
    --week: int # 教学周序号，默认查询当前周
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        listing (net options $session $timeout $debug) $input $url 课表 '/schedule/|/timetable/' schedule {raw: $raw full: $full page: $page all: $all week: $week page_span: $page_span}
    }
}

# 解析课表。
@example '解析本地保存的课表' { open --raw schedule.json | cx parse schedule }
export def "parse schedule" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list schedule $input $base null
    }
}

# 列出课程活动。
@example '查看第一门课的活动' { cx courses | first | cx activities }
export def activities [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        listing (net options $session $timeout $debug) $input $url 活动 '/activity/|/activities/' activities {raw: $raw full: $full page: $page all: $all page_span: $page_span}
    }
}

# 解析活动列表。
@example '解析本地保存的活动列表' { open --raw activities.json | cx parse activities }
export def "parse activities" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list activities $input $base null
    }
}

# 列出网盘内容。
@example '列出根目录的所有分页' { cx drive --all }
export def drive [
    --folder: string # 目录标识
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        listing (net options $session $timeout $debug) $input $url 网盘 'none' drive {raw: $raw full: $full page: $page all: $all folder: $folder page_span: $page_span}
    }
}

# 解析网盘目录。
@example '解析本地保存的网盘目录' { open --raw drive.json | cx parse drive }
export def "parse drive" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list drive $input $base null
    }
}

# 列出笔记和笔记本。
@example '递归列出所有笔记' { cx notes --recursive --only-notes --redact }
export def notes [
    --notebook: string # 笔记本或合集标识
    --only-notes # 只保留笔记，排除笔记本和合集
    --recursive # 递归遍历子目录
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let safe = $session == null
    let page_span = if $safe { (metadata $page).span }
    let recursive_span = if $safe and $recursive { (metadata $recursive).span }
    let raw_span = if $safe and $raw { (metadata $raw).span }
    let full_span = if $safe and $full { (metadata $full).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        let s = net options $session $timeout $debug
        let opts = {raw: $raw full: $full page: $page all: $all only_notes: $only_notes page_span: $page_span recursive_span: $recursive_span raw_span: $raw_span full_span: $full_span}
        if $url != null or ($input | describe) == 'string' or $s.endpoints?.notes? != null {
            return (listing $s $input $url 笔记 'none' notes $opts)
        }
        let parent = $notebook | default $input.notebook_id? | default 'root'
        if $recursive { return (feeds tree $s $parent $opts) }
        feeds fetch-list $s notes $parent $opts
    }
}

# 列出笔记本和合集。
@example '查看根目录的笔记本' { cx notebooks --all }
export def notebooks [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --notebook: string = 'root' # 笔记本或合集标识
    --all # 读取后续所有分页
    --page: int = 1 # 起始页码，从 1 开始
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> oneof<table, list<string>> {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let s = net options $session $timeout $debug
        feeds fetch-list $s notebooks $notebook {raw: $raw full: $full page: $page all: $all page_span: $page_span}
    }
}

# 解析笔记列表。
@example '解析本地保存的笔记列表' { open --raw notes.json | cx parse notes }
export def "parse notes" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list notes $input $base null
    }
}

# 列出网盘收藏。
@example '查看当前目录的全部收藏' { cx favorites --all }
export def favorites [
    --folder: string # 目录标识
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        listing (net options $session $timeout $debug) $input $url 收藏 'none' favorites {raw: $raw full: $full page: $page all: $all folder: $folder page_span: $page_span}
    }
}

# 解析收藏列表。
@example '解析本地保存的收藏列表' { open --raw favorites.json | cx parse favorites }
export def "parse favorites" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list favorites $input $base null
    }
}

# 列出会话和最新消息。
@example '统计未读消息数' { cx messages --all | get -o unread | math sum }
export def messages [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        listing (net options $session $timeout $debug) $input $url 消息 'none' messages {raw: $raw full: $full page: $page all: $all page_span: $page_span}
    }
}

# 解析消息会话。
@example '解析本地保存的消息会话' { open --raw messages.json | cx parse messages }
export def "parse messages" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list messages $input $base null
    }
}

# 列出小组和分组。
@example '查看小组根目录' { cx groups --redact }
export def groups [
    --folder: string # 目录标识
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, record, string, list<string>>
    record -> oneof<table, record, string, list<string>>
    string -> oneof<table, record, string, list<string>>
] {
    let page_span = if $session == null { (metadata $page).span }
    $in | privacy stream --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        listing (net options $session $timeout $debug) $input $url 小组 'none' groups {raw: $raw full: $full page: $page all: $all folder: $folder page_span: $page_span}
    }
}

# 解析小组列表。
@example '解析本地保存的小组列表' { open --raw groups.json | cx parse groups }
export def "parse groups" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | privacy output $redact null false false {
        let input = $in
        parse-list groups $input $base null
    }
}

# 查看作业详情。
#
# questions 按原顺序返回题干。question_items 保留可见的选项、图片、作答、正确答案、解析和分数。
@example '查看一条作业的详情' { cx homework | first | cx homework detail --redact }
@example '把已完成作业转换为 Markdown' { cx homework | first | cx homework detail --format markdown --redact }
export def "homework detail" [
    --format: string@[structured markdown] = 'structured' # 结构化详情或 Markdown
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, string>
    record -> oneof<record, string>
    table -> oneof<table, list<string>>
] {
    let format_span = (metadata $format).span
    let raw_span = if $raw { (metadata $raw).span }
    let full_span = if $full { (metadata $full).span }
    let unsafe = $session != null
    if $format not-in [structured markdown] {
        errors raise '作业详情格式仅支持 structured 和 markdown' --unsafe=$unsafe --labels [
            (errors label '仅支持 structured 或 markdown' $format_span)
        ]
    }
    if $format == markdown and ($raw or $full) {
        let labels = [
            (
                errors label 'Markdown 需要解析后的结构化结果' $format_span
            )
            (
                if $raw { errors label '不能与 --format markdown 同时使用' $raw_span }
            )
            (
                if $full { errors label '不能与 --format markdown 同时使用' $full_span }
            )
        ]
        errors raise 'Markdown 格式不能与 --raw 或 --full 一起使用' --unsafe=$unsafe --labels $labels
    }
    let fetch_one = {|row|
        let target = $url | default $row.url?
        if ($target | is-empty) {
            errors raise 'CX_UNSUPPORTED 需要作业记录中的详情链接或 --url' --hint '请从管道传入含 url 的作业记录，或使用 --url 指定详情地址'
        }
        let res = net fetch (net options $session $timeout $debug) $target $"($net.study)/"
        if $raw or $full { return (net output $res $full) }
        assessments homework-detail $res.body $res.url
    }
    $in
    | detail-input $url
    | privacy dispatch --collect=$collect --preserve=($raw or $full) $redact $session false true { do $fetch_one $in }
    | each {|item| if $format == markdown { assessments render-homework $item } else { $item } }
    | if $collect { $in | collect } else { $in }
}

# 查看考试详情。
@example '查看一条考试的详情' { cx courses | first | cx exams | first | cx exam detail --redact }
export def "exam detail" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, table, string>
    record -> oneof<record, table, string>
    table -> oneof<table, list<string>>
] {
    $in
    | detail-input $url
    | privacy dispatch --flatten --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        details exam (net options $session $timeout $debug) $input $url $raw $full
    }
}

# 查看笔记详情。
@example '查看一条笔记的详情' { cx notes --recursive --only-notes | first | cx note detail --redact }
export def "note detail" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, table, string>
    record -> oneof<record, table, string>
    table -> oneof<table, list<string>>
] {
    $in
    | detail-input $url
    | privacy dispatch --flatten --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        details note (net options $session $timeout $debug) $input $url $raw $full
    }
}

# 查看通知详情。
@example '查看一条通知的详情' { cx notices | first | cx notice detail --redact }
export def "notice detail" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, table, string>
    record -> oneof<record, table, string>
    table -> oneof<table, list<string>>
] {
    $in
    | detail-input $url
    | privacy dispatch --flatten --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        details notice (net options $session $timeout $debug) $input $url $raw $full
    }
}

# 查看课程讨论详情。
@example '查看一条课程讨论的详情' { cx courses | first | cx discussions | first | cx discussion detail --redact }
export def "discussion detail" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, table, string>
    record -> oneof<record, table, string>
    table -> oneof<table, list<string>>
] {
    $in
    | detail-input $url
    | privacy dispatch --flatten --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        details discussion (net options $session $timeout $debug) $input $url $raw $full
    }
}

# 查看小组详情。
@example '查看一条小组的详情' { cx groups | first | cx group detail --redact }
export def "group detail" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, table, string>
    record -> oneof<record, table, string>
    table -> oneof<table, list<string>>
] {
    $in
    | detail-input $url
    | privacy dispatch --flatten --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        details group (net options $session $timeout $debug) $input $url $raw $full
    }
}

# 查看收藏详情。
@example '查看一条收藏的详情' { cx favorites | first | cx favorite detail --redact }
export def "favorite detail" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, table, string>
    record -> oneof<record, table, string>
    table -> oneof<table, list<string>>
] {
    $in
    | detail-input $url
    | privacy dispatch --flatten --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        details favorite (net options $session $timeout $debug) $input $url $raw $full
    }
}

# 查看会话中最新一条消息的详情。
# 默认复用会话列表中的消息体。--url、--raw 或 --full 需要可用的详情链接。
@example '查看一条消息会话的详情' { cx messages | first | cx message detail --redact }
export def "message detail" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, table, string>
    record -> oneof<record, table, string>
    table -> oneof<table, list<string>>
] {
    $in
    | detail-input $url
    | privacy dispatch --flatten --collect=$collect --preserve=($raw or $full) $redact $session false false {
        let input = $in
        if $url == null and $input.raw?.meta? != null and not ($raw or $full) {
            return (detail latest $input)
        }
        details message (net options $session $timeout $debug) $input $url $raw $full
    }
}

# 查看网盘目录详情。
@example '查看一条网盘目录的详情' { cx drive | first | cx drive detail --redact }
export def "drive detail" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --raw # 返回未解析的响应正文
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 批量输入时收集完整结果
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<record, table, string>
    record -> oneof<record, table, string>
    table -> oneof<table, list<string>>
] {
    $in
    | detail-input $url
    | privacy dispatch --flatten --collect=$collect --preserve=($raw or $full) $redact $session false true {
        let input = $in
        details drive (net options $session $timeout $debug) $input $url $raw $full
    }
}
