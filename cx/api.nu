use internal/privacy.nu
use internal/net.nu
use internal/errors.nu
use internal/assessments.nu
use course_catalog.nu
use courseware.nu
use resources.nu

# 发送 GET 请求。
@example '查看课程入口的响应状态' 'cx api get "https://mooc2-ans.chaoxing.com/visit/interaction" --full | get status'
export def "api get" [
    url: string # 请求地址
    --session: record # 本次使用的会话，默认使用已加载的会话
    --query: record # 附加的查询参数
    --headers: record # 附加的 HTTP 请求头
    --referer: string # 来源页面地址
    --full # 返回包含状态码和正文的完整响应
    --raw # 返回未解析的响应正文
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --xhr # 添加 XMLHttpRequest 请求头
    --retry # 允许对当前自定义 GET 请求执行有限重试
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> oneof<list<any>, string, binary, record> {
    let url_span = if $session == null { (metadata $url).span }
    let timeout_span = if $session == null and $timeout != null { (metadata $timeout).span }
    $in | privacy stream --collect=$collect --preserve $redact $session false true {
        let s = net options $session $timeout $debug --timeout-span $timeout_span
        let r = net fetch $s (net query $url $query) ($referer | default $"($net.portal)/") --headers $headers --xhr=$xhr --inspect=$full --no-retry=(not $retry) --url-span $url_span
        net output $r $full
    }
}

# 发送 POST 请求。
@example '以表单格式查询课程列表' 'cx api post "https://mooc2-ans.chaoxing.com/mooc2-ans/visit/courselistdata" {courseType: 1 courseFolderId: "0" courseFolderSize: 0} --redact'
export def "api post" [
    url: string # 请求地址
    data: record # 请求数据，默认按表单发送
    --session: record # 本次使用的会话，默认使用已加载的会话
    --query: record # 附加的查询参数
    --headers: record # 附加的 HTTP 请求头
    --referer: string # 来源页面地址
    --full # 返回包含状态码和正文的完整响应
    --raw # 返回未解析的响应正文
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --xhr # 添加 XMLHttpRequest 请求头
    --json # 使用 JSON 格式发送请求
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> oneof<list<any>, string, binary, record> {
    let url_span = if $session == null { (metadata $url).span }
    let timeout_span = if $session == null and $timeout != null { (metadata $timeout).span }
    $in | privacy stream --collect=$collect --preserve $redact $session false true {
        let s = net options $session $timeout $debug --timeout-span $timeout_span
        let r = net fetch $s (net query $url $query) ($referer | default $"($net.portal)/") --form $data --headers $headers --json=$json --xhr=$xhr --inspect=$full --no-retry --url-span $url_span
        net output $r $full
    }
}

# 更新会话中的 Cookie。
@example '更新当前会话' 'cx session refresh | cx load'
export def "session refresh" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --url: string # 自定义接口或页面地址
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> record<cookie: string>
    record -> record<cookie: string>
] {
    let url_span = if $session == null and $url != null { (metadata $url).span }
    let timeout_span = if $session == null and $timeout != null { (metadata $timeout).span }
    $in | privacy output --preserve $redact $session true false {
        let input = $in
        let s = net auth $session
        let res = if $input == null {
            let req = net options $s $timeout $debug --timeout-span $timeout_span
            net fetch $req ($url | default $"($net.portal)/visit/interaction") 'https://i.chaoxing.com/' --no-retry --url-span $url_span
        } else { $input }
        net renewed $s $res.set_cookies
    }
}

# 获取课程列表原文。
@example '获取并解析课程列表' 'cx api courses | cx parse courses'
export def "api courses" [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --folder: string = '0' # 课程文件夹标识
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --debug # 显示请求诊断信息
    --full # 返回包含状态码和正文的完整响应
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> oneof<string, record, list<string>, table> {
    let page_span = (metadata $page).span
    let unsafe = $session != null
    $in | privacy stream --collect=$collect --preserve $redact $session false true {
        errors check-page $page $page_span --unsafe=$unsafe
        course_catalog courses --session $session --raw --folder $folder --all=$all --page $page --timeout $timeout --debug=$debug --full=$full
    }
}

# 获取课程主页原文。
@example '获取并解析课程主页' 'cx courses | first | cx api course | cx parse course'
export def "api course" [
    value?: oneof<record, string> # 课程主页对应的记录，默认读取管道
    --session: record # 本次使用的会话，默认使用已加载的会话
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, list<string>, string, record>
    record -> oneof<table, list<string>, string, record>
    string -> oneof<table, list<string>, string, record>
] {
    $in | privacy stream --collect=$collect --preserve $redact $session false true {
        let input = $in
        $value | default $input | course_catalog course --session $session --raw --full=$full --debug=$debug --timeout $timeout
    }
}

# 获取章节目录原文。
@example '获取并解析章节目录' 'cx courses | first | cx api chapters | cx parse chapters'
export def "api chapters" [
    value?: oneof<record, string> # 章节目录对应的记录，默认读取管道
    --session: record # 本次使用的会话，默认使用已加载的会话
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, list<string>, string, record>
    record -> oneof<table, list<string>, string, record>
    string -> oneof<table, list<string>, string, record>
] {
    $in | privacy stream --collect=$collect --preserve $redact $session false true {
        let input = $in
        $value | default $input | course_catalog course chapters --session $session --raw --full=$full --debug=$debug --timeout $timeout
    }
}

# 获取章节卡片原文。
@example '获取并解析章节卡片' 'cx courses | first | cx course chapters | first | cx api cards | cx parse cards'
export def "api cards" [
    value?: oneof<record, table> # 章节卡片对应的记录，默认读取管道
    --session: record # 本次使用的会话，默认使用已加载的会话
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --index: int = 0 # 卡片索引，从 0 开始
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, list<string>, string, record>
    record -> oneof<table, list<string>, string, record>
    table -> oneof<table, list<string>>
] {
    let index_span = (metadata $index).span
    let unsafe = $session != null
    if $value != null { $value } else { $in }
    | privacy stream --collect=$collect --per-row --preserve $redact $session false true {
        if $index < 0 {
            errors raise '卡片索引不能为负数' --unsafe=$unsafe --labels [
                (errors label '索引不能小于 0' $index_span)
            ]
        }
        $in | courseware chapter cards --session $session --raw --full=$full --debug=$debug --timeout $timeout --index $index | first
    }
}

# 获取课程资料原文。
@example '获取并解析课程资料' 'cx courses | first | cx api materials | cx parse materials'
export def "api materials" [
    value?: oneof<record, string> # 课程资料对应的记录，默认读取管道
    --session: record # 本次使用的会话，默认使用已加载的会话
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --folder: string # 目录标识
    --enc: string # 资料目录的校验参数
    --page: int = 1 # 起始页码，从 1 开始
    --all # 读取后续所有分页
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<string, record, list<string>, table>
    record -> oneof<string, record, list<string>, table>
    string -> oneof<string, record, list<string>, table>
] {
    let page_span = (metadata $page).span
    let unsafe = $session != null
    $in | privacy stream --collect=$collect --preserve $redact $session false true {
        errors check-page $page $page_span --unsafe=$unsafe
        let input = $in
        $value | default $input | courseware course materials --session $session --raw --full=$full --debug=$debug --timeout $timeout --folder $folder --enc $enc --page $page --all=$all
    }
}

# 获取资源元数据原文。
@example '获取并解析资源元数据' 'cx api object "example" | cx parse object'
export def "api object" [
    value?: oneof<record, string> # 资源元数据对应的记录，默认读取管道
    --session: record # 本次使用的会话，默认使用已加载的会话
    --full # 返回包含状态码和正文的完整响应
    --debug # 显示请求诊断信息
    --timeout: duration # 请求超时时间
    --collect # 收集完整结果，单条查询恢复为记录或标量
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    nothing -> oneof<table, list<string>, string, record>
    record -> oneof<table, list<string>, string, record>
    string -> oneof<table, list<string>, string, record>
] {
    $in | privacy stream --collect=$collect --preserve $redact $session false true {
        let input = $in
        $value | default $input | resources resource metadata --session $session --raw --full=$full --debug=$debug --timeout $timeout
    }
}

# 单页解析器也可直接消费 cx api 的响应流，按页解析，避免把多页正文串在一起。
def parse-responses [redact, handler] {
    $in | each --flatten {|res| $res | privacy output $redact null false false $handler }
}

def body [] {
    let x = $in
    if ($x | describe) =~ '^record' and 'body' in $x { $x.body } else { $x }
}

# 解析课程列表。
#
# 除 url 外，页面可能提供 name、teacher、semester、status、cover、start_date、end_date 及课程链接参数。
@example '解析本地保存的课程列表' 'open --raw courses.html | cx parse courses'
export def "parse courses" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table<url: string>
    record -> table<url: string>
    list<oneof<string, record>> -> table<url: string>
] {
    $in | parse-responses $redact {
        let h = $in | body
        course_catalog parse-courses $h ($base | default $"($net.portal)/visit/interaction")
    }
}

# 解析章节卡片。
#
# 解析 attachments、links、images。正文非空时保留 text 或 rich_html，多卡片还返回 card_index。
@example '解析本地保存的章节卡片' 'open --raw cards.html | cx parse cards'
export def "parse cards" [
    --base: string # 解析相对链接使用的基准地址
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> record<attachments: table, links: list<string>, images: table>
    record -> record<attachments: table, links: list<string>, images: table>
    list<oneof<string, record>> -> table<card_index: int, attachments: table, links: list<string>, images: table>
] {
    $in | privacy output $redact null false false {
        let data = $in | body
        if ($data | describe) =~ '^(list|table)' {
            return ($data | enumerate | each {|pair|
                let page = $pair.item
                let url = if ($page | describe) =~ '^record' { $page.url? }
                let index = try { $url | url parse | get params | where key == num | get 0.value | into int }
                courseware card-args ($page | body) ($url | default $base) | merge {card_index: ($index | default $pair.index)}
            })
        }
        courseware card-args $data $base
    }
}

# 解析卡片附件。
#
# 可选字段包括 name、object_id、work_id、job_id、completed、completed_source、completed_at 和章节上下文。
@example '解析本地保存的卡片附件' 'open --raw attachments.html | cx parse attachments'
export def "parse attachments" [
    --chapter: record # 所属章节记录，用于关联任务点
    --index: int = 0 # 卡片索引，从 0 开始
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table<kind: string, source: string, is_job: bool, raw: record, status_conflict: bool, job_matched: bool>
    record -> table<kind: string, source: string, is_job: bool, raw: record, status_conflict: bool, job_matched: bool>
    list<oneof<string, record>> -> table<kind: string, source: string, is_job: bool, raw: record, status_conflict: bool, job_matched: bool>
] {
    $in | privacy output $redact null false false {
        let x = $in | body
        if ($x | describe) =~ '^(list|table)' {
            return ($x | enumerate | each --flatten {|p|
                let page = $p.item
                let n = if ($page | describe) =~ '^record' { $page.card_index? }
                let data = if ($page | describe) =~ '^record' and 'body' in $page {
                    [$page] | parse cards | first
                } else { $page }
                $data | parse attachments --chapter $chapter --index ($n | default ($index + $p.index))
            })
        }
        let data = if ($x | describe) == 'string' { courseware card-args $x } else { $x }
        let card = {course_id: null class_id: null chapter_id: null card_index: $index} | merge ($chapter | default {}) | merge $data
        courseware extract $card
    }
}

# 解析资源元数据。
#
# 返回 downloadable 和 raw。可选字段包括 object_id、name、size、duration、download_url、pdf、http 和 status。
@example '解析本地保存的资源元数据' 'open --raw object.json | cx parse object'
export def "parse object" [
    --id: string # 资源对象标识
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> record<downloadable: bool, raw: record>
    record -> record<downloadable: bool, raw: record>
    list<oneof<string, record>> -> table
] {
    $in | parse-responses $redact {
        let x = $in | body
        resources parse-metadata $id $x $net.study
    }
}

# 解析课程主页。
#
# 返回 teachers 和 links。按页面内容补充 name、class_name、school、semester、status、description、cover 及导航参数。
@example '解析本地保存的课程主页' 'open --raw course.html | cx parse course'
export def "parse course" [
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> record<teachers: list<string>, links: table>
    record -> record<teachers: list<string>, links: table>
    list<oneof<string, record>> -> table
] {
    $in | parse-responses $redact {
        let h = $in | body
        net parse-page details $h
    }
}

# 解析章节目录。
@example '解析本地保存的章节目录' 'open --raw chapters.html | cx parse chapters'
export def "parse chapters" [
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table<children: table>
    record -> table<children: table>
    list<oneof<string, record>> -> table<children: table>
] {
    $in | parse-responses $redact {
        let h = $in | body
        net parse-page chapters $h
    }
}

# 解析课程资料。
@example '解析本地保存的课程资料' 'open --raw materials.html | cx parse materials'
export def "parse materials" [
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | parse-responses $redact {
        let h = $in | body
        net parse-page materials $h
    }
}

# 解析课程文件夹。
@example '解析本地保存的课程文件夹' 'open --raw folders.html | cx parse folders'
export def "parse folders" [
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table<folder_id: string>
    record -> table<folder_id: string>
    list<oneof<string, record>> -> table<folder_id: string>
] {
    $in | parse-responses $redact {
        let h = $in | body
        net parse-page folders $h
    }
}

# 解析通用列表。
@example '解析本地保存的通用列表' 'open --raw listing.html | cx parse listing'
export def "parse listing" [
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> table
    record -> table
    list<oneof<string, record>> -> table
] {
    $in | parse-responses $redact {
        let h = $in | body
        net parse-page listing $h
    }
}

# 解析作业详情。
#
# questions 只含题干。question_items 包含每题的可用字段，完整响应还会用于解析相对图片地址。
@example '解析本地保存的作业详情' 'open --raw homework-detail.html | cx parse homework detail'
@example '将本地作业详情转成 Markdown' 'open --raw homework-detail.html | cx parse homework detail --format markdown'
export def "parse homework detail" [
    --format: string@[structured markdown] = 'structured' # 结构化详情或 Markdown
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    string -> oneof<record<questions: list<string>, question_items: table>, string>
    record -> oneof<record<questions: list<string>, question_items: table>, string>
    list<oneof<string, record>> -> oneof<table, list<string>>
] {
    let format_span = (metadata $format).span
    if $format not-in [structured markdown] {
        errors raise '作业详情格式仅支持 structured 和 markdown' --labels [
            (errors label '仅支持 structured 或 markdown' $format_span)
        ]
    }
    $in | parse-responses $redact {
        let source = $in
        let base = if ($source | describe) =~ '^record' { $source.url? }
        assessments homework-detail ($source | body) $base
    } | each {|item| if $format == markdown { assessments render-homework $item } else { $item } }
}
