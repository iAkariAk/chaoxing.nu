use course_catalog.nu
use courseware.nu
use chapter_content.nu
use pages.nu
use internal/privacy.nu
use internal/errors.nu

def keyword [value: string, span?: record<start: int, end: int>, --unsafe] {
    let q = $value | str trim | str lowercase
    if $q == '' {
        errors raise 'CX_UNSUPPORTED 搜索词不能为空' --unsafe=$unsafe --labels [
            (errors label '请输入非空搜索关键词' $span)
        ]
    }
    $q
}

# 仅匹配对用户可见的文字，不搜索原始响应、链接和标识。
def hits [query, origin] {
    $in | each {|row|
        let fields = [name teacher text] | where {|k|
            let value = $row | get -o $k
            ($value | describe) == 'string' and ($value | str lowercase | str contains $query)
        }
        if ($fields | is-not-empty) {
            $row | merge {search_source: $origin matched_fields: $fields}
        }
    }
}

def block-hits [chapter, query, session, timeout] {
    let section = $chapter | chapter_content chapter content --session $session --timeout $timeout --collect
    let ctx = $section | select -o course_id class_id course_name chapter_id parent_id number name | compact --empty
    $section.cards | each --flatten {|card|
        $card.blocks | enumerate | each {|pair|
            let text = $pair.item.text? | default ''
            if ($text | describe) == 'string' and ($text | str lowercase | str contains $query) {
                $ctx | merge {
                    card_index: $card.index
                    block_index: $pair.index
                    block_type: $pair.item.type?
                    text: $text
                    search_source: 'content'
                    matched_fields: [text]
                } | compact --empty
            }
        }
    }
}

# 搜索课程、作业、笔记和通知。
#
# 按来源依次读取列表，在本地进行不区分大小写的字面匹配。不会打开详情。
@example '查找标题或正文包含实验的笔记' { cx search 实验 --only notes | take 5 }
export def search [
    query: string # 匹配名称、教师或正文的关键词
    --only: string@[all courses homework notes notices] = 'all' # 限定查询来源
    --session: record # 默认使用已加载的会话
    --timeout: duration # 单次请求超时
    --collect # 收集全部命中记录
    --redact # 匹配后等长遮盖个人信息
]: nothing -> table<search_source: string, matched_fields: list<string>> {
    let query_span = (metadata $query).span
    let only_span = (metadata $only).span
    let unsafe = $session != null
    let q = keyword $query $query_span --unsafe=$unsafe
    if $only not-in [all courses homework notes notices] {
        errors raise 'CX_UNSUPPORTED 未知搜索来源' --unsafe=$unsafe --labels [
            (
                errors label '可选 all、courses、homework、notes 或 notices' $only_span
            )
        ]
    }
    privacy stream --collect=$collect $redact $session false true {
        let scopes = if $only == 'all' { [courses homework notes notices] } else { [$only] }
        $scopes | each --flatten {|scope|
            match $scope {
                courses => { null | course_catalog courses --all --session $session --timeout $timeout }
                homework => { null | pages homework --quick --all --session $session --timeout $timeout }
                notes => { null | pages notes --recursive --only-notes --all --session $session --timeout $timeout }
                notices => { null | pages notices --all --session $session --timeout $timeout }
            } | hits $q $scope
        }
    }
}

# 搜索课程的章节标题、资料名称，加 --full-text 时同时检索章节正文。
@example '查找一门课的 PDF 资料' { cx courses | first | cx course search ".pdf" --only materials }
@example '全文检索课程章节正文' { cx courses | first | cx course search "实验" --full-text | take 3 }
export def "course search" [
    query: string # 不区分大小写的字面关键词
    --only: string@[all chapters materials] = 'all' # 限定课程内的搜索范围
    --full-text # 同时检索章节卡片正文的可见文本
    --session: record # 默认使用已加载的会话
    --timeout: duration # 单次请求超时
    --collect # 收集全部命中记录
    --redact # 匹配后等长遮盖个人信息
]: [
    record -> table<search_source: string, matched_fields: list<string>>
    table -> table<search_source: string, matched_fields: list<string>>
] {
    let query_span = (metadata $query).span
    let only_span = (metadata $only).span
    let unsafe = $session != null
    let q = keyword $query $query_span --unsafe=$unsafe
    if $only not-in [all chapters materials] {
        errors raise 'CX_UNSUPPORTED 未知课程搜索范围' --unsafe=$unsafe --labels [
            (errors label '可选 all、chapters 或 materials' $only_span)
        ]
    }
    $in | privacy stream --per-row --collect=$collect $redact $session false true {
        let c = $in
        let scopes = if $only == 'all' { [chapters materials] } else { [$only] }
        $scopes | each --flatten {|scope|
            match $scope {
                chapters => {
                    let chapters = $c | course_catalog course chapters --quick --session $session --timeout $timeout
                    if not $full_text {
                        $chapters | hits $q chapters
                    } else {
                        $chapters | each --flatten {|ch|
                            [0 1] | each --flatten {|stage|
                                if $stage == 0 { [$ch] | hits $q chapters } else { block-hits $ch $q $session $timeout }
                            }
                        }
                    }
                }
                materials => { $c | courseware course materials --recursive --all --session $session --timeout $timeout | hits $q materials }
            }
        }
    }
}

# 列出课程页面公开的任课教师。
#
# 优先使用传入的教师字段。仅在缺少教师信息时读取课程主页。
@example '查看各门课程的任课教师' { cx courses | cx course teachers --redact }
export def "course teachers" [
    --session: record # 默认使用已加载的会话
    --timeout: duration # 单次请求超时
    --collect # 收集全部教师记录
    --redact # 等长遮盖个人信息
]: [
    record -> table<teacher: string>
    table -> table<teacher: string>
] {
    $in | privacy stream --per-row --collect=$collect $redact $session false false {
        let row = $in
        let c = if ($row.teachers? | is-empty) and ($row.teacher? | is-empty) {
            $row | course_catalog course --session $session --timeout $timeout
        } else { $row }
        let names = $c.teachers? | default --empty $c.teacher? | default []
        [$names] | flatten | each --flatten {|t| $t | split row -r '[、,，;；]' }
        | each { str trim } | where $it != '' | uniq | each {|name|
            {teacher: $name course_id: $c.course_id? class_id: $c.class_id? course_name: $c.name?}
        }
    }
}
