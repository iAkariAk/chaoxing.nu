use cache.nu
use errors.nu

def attr [html, css, key] {
    $html | query web -q $css -a $key | where $it != '' | get -o 0
}

def label [html, css] {
    $html | query web -q $css | flatten | str join ' ' | str replace -ar '\s+' ' ' | str trim
}

# 祖先和子节点都命中时只选一层，避免正文被重复拼接。
def preferred-label [html, selectors] {
    for css in $selectors {
        let value = label $html $css
        if $value != '' { return $value }
    }
    ''
}

def field [h, name] {
    attr $h $'input#($name), input[name="($name)"]' value
}

def courses [h] {
    let nodes = $h | query web -q 'ul.course-list > li, .course-list .course, .courseItem, .course-item' -m
    let items = if ($nodes | is-empty) {
        let covers = $h | query web -q '.course-cover' -m
        if ($covers | is-not-empty) { $covers } else {
            $h | query web -q 'a[href*="stucoursemiddle"],a[href*="mycourse/stu"]' -m
        }
    } else { $nodes }
    let data = $items | each {|item|
        let url = attr $item 'a[href*="courseid" i],a[href*="stucoursemiddle"]' href | default { attr $item 'a[href]' href }
        if $url != null and $url !~ '^javascript:' {
            let name = attr $item '.course-name[title],h3 span[title],h3 a[title]' title | default { preferred-label $item ['.course-name' 'h3' 'a'] }
            let teacher = label $item '.teacher,.teacher-name,.course-teacher' | default --empty {
                attr $item '.course-info p.color3[title]' title | default { label $item '.course-info p.color3' }
            }
            let period = label $item '.course-info p' | parse -r '开课时间\s*[:：]?\s*(?<start>\d{4}[-./]\d{1,2}[-./]\d{1,2}).*?(?<end>\d{4}[-./]\d{1,2}[-./]\d{1,2})' | get -o 0
            let status = label $item '.course-status,.course-state,.not-open-tip' | default --empty null
            {url: $url name: $name teacher: $teacher
             start_date: $period.start? end_date: $period.end?
             cover: (attr $item 'img' data-src | default { attr $item 'img' src })
             semester: (label $item '.semester,.term,.course-semester' | default --empty null) status: $status}
        }
    } | uniq-by url
    if ($data | is-empty) and $h !~ '暂无课程|没有课程' { errors raise '未识别课程列表' }
    $data
}

# 只复用完全匹配的目录结构，原始 HTML、进度和临时参数不进入缓存。
def chapter-layout [unit, items] {
    let title = attr $unit '.catalog_name span[title]' title
    let attrs = $unit | query web -q '.chapter_item' -a [onclick id title data-parent-id parentid]
    let rows = $items | enumerate | each {|pair|
        let node = $pair.item
        let fields = $attrs | get $pair.index
        let id = $fields.onclick | parse -r 'toOld\(\D*\d+\D+(?<id>\d+)' | get -o 0.id | default {
            $fields.id | parse -r '^cur(?<id>\d+)$' | get -o 0.id
        }
        let number = label $node '.catalog_sbar'
        if $id != null or $number != '' or $node =~ 'icon-dingshi' {
            let name = $fields.title | default --empty { label $node '.catalog_name' | str replace $number '' | str trim }
            let explicit = $fields.data-parent-id | default --empty $fields.parentid | default --empty null
            {position: $pair.index chapter_id: $id name: $name number: $number level: ($number | split row '.' | length)
             parent_id: (if ($explicit | default '') =~ '^[1-9]\d*$' and $explicit != $id { $explicit })}
        }
    }
    # 同编号只看前两次出现的位置，后续重复不能影响前面的章节。
    let numbers = $rows | enumerate | group-by { get item.number }
    let indexed = $rows | enumerate | each {|pair|
        let row = $pair.item
        let parent = $row.number | split row '.' | drop 1 | str join '.'
        let pid = $row.parent_id | default {
            if $parent != '' {
                let matches = $numbers | get -o $parent
                if $matches != null and $matches.0.index < $pair.index and ($matches.1?.index? == null or $matches.1.index >= $pair.index) {
                    $matches.0.item.chapter_id
                }
            }
        }
        $row | merge {index: $pair.index parent_id: $pid parent_source: (if $row.parent_id != null { 'html' } else if $pid != null { 'number' })}
    }
    {name: $title children: $indexed}
}

# 只拼接已经选中的节点，避免把单元外的统计误配给最后一章。
# 嵌套章节点无法按顺序归属，回退到逐节点选择。
def chapter-counts [items] {
    let markup = $items | str join
    if $markup !~ 'knowledgeJob(?:Count|Total)' { return [] }
    let attrs = $markup | query web -q '.chapter_item,input.knowledgeJobCount,input.knowledgeJobTotalCount,input.knowledgeJobTotal' -a [class value]
    let grouped = $attrs | append [null] | generate {|item state|
        if $item == null or $item.class =~ '(?:^|\s)chapter_item(?:\s|$)' {
            {out: $state next: {}}
        } else if $item.value == '' { {next: $state} } else {
            let pending = if $item.class =~ '\bknowledgeJobCount\b' { $state | upsert pending ($state.pending? | default $item.value) } else { $state }
            let both = if $item.class =~ '\bknowledgeJobTotal(?:Count)?\b' { $pending | upsert total ($pending.total? | default $item.value) } else { $pending }
            {next: $both}
        }
    } {} | skip 1
    if ($grouped | length) == ($items | length) { $grouped }
}

def chapters [h, layout] {
    let units = $h | query web -q '.chapter_unit' -m
    let groups = if ($units | is-empty) { [$h] } else { $units }
    if $h !~ 'chapter_item|暂无章节|暂无目录' { errors raise '未识别章节页面' }
    # 只剔除独立的进度输入框。标题、层级、顺序以及无法识别的标记变化仍使缓存失效。
    let fingerprint = if $layout != null {
        $groups | each {|unit|
            $unit | str replace -ar '<input\b[^<>]* class="knowledgeJob(?:Count|TotalCount|Total)"[^<>]*>' '' | hash sha256
        } | str join | hash sha256
    }
    let saved = if $layout != null { cache recall $layout }
    let hit = $saved != null and $saved.fingerprint? == $fingerprint
    let nodes = $groups | each {|unit| {items: ($unit | query web -q '.chapter_item' -m)} }
    let structure = if $hit { $saved.groups } else {
        let parsed = $groups | zip $nodes | each {|pair| chapter-layout $pair.0 $pair.1.items }
        if $layout != null { cache retain $layout chapters {fingerprint: $fingerprint groups: $parsed} }
        $parsed
    }
    $structure | zip $nodes | each {|pair|
        let items = $pair.1.items
        let counts_by_pos = chapter-counts $items
        let rows = $pair.0.children | each {|row|
            let node = $items | get $row.position
            let counts = if $counts_by_pos != null { $counts_by_pos | get -o $row.position } else {
                {pending: (attr $node 'input.knowledgeJobCount' value)
                 total: (attr $node 'input.knowledgeJobTotalCount,input.knowledgeJobTotal' value)}
            }
            let pending = $counts.pending? | try-int | default {
                if $node =~ '\bicon_yiwanc\b' and $node =~ '已完成' { 0 }
            }
            let total = $counts.total? | try-int
            let completed = if $total != null and $pending != null { $total - $pending }
            $row | reject position | merge {
                locked: ($row.chapter_id == null or $node =~ 'icon-dingshi')
                unfinished: $pending total: $total completed: $completed
            }
        }
        {name: $pair.0.name children: $rows}
    }
}

def try-int [] {
    let v = $in
    if $v != null and $v =~ '^\d+$' {
        $v | into int
    }
}

def materials [h] {
    let calls = if $h =~ 'toOpen|&#' { $h | query web -q '[onclick*="toOpen("]' -a onclick } else { [] }
    let items = $calls | each {|call|
        let m = $call | parse -r "toOpen\\(\\s*'(?<name>[^']*)'\\s*,\\s*'(?<type>[^']*)'\\s*,\\s*'?(?<data_id>\\d+)'?\\s*,(?<tail>.*)" | get -o 0
        if $m != null {
            let enc = $m.tail | parse -r "^(?:[^,]*,){6}\\s*'(?<enc>[^']*)'" | get -o 0.enc | default ''
            let name = try { $m.name | url decode } catch { $m.name }
            {name: $name type: $m.type data_id: $m.data_id enc: $enc object_id: null}
        }
    } | uniq-by data_id
    let objects = $h | query web -q '.dataBody_td, [objectid][dataname]' -m | each {|node|
        # 一次查询保留后代节点顺序。每个属性仍取第一个非空值。
        let attrs = $node | query web -q '.dataBody_td,[objectid],[type],[dataid],[dataname],[enc]' -a [class id objectid type dataid dataname enc]
        let oid = $attrs | where objectid != '' | get -o 0.objectid
        let t = $attrs | where type != '' | get -o 0.type | default 'object' | str lowercase
        let id = $attrs | where dataid != '' | get -o 0.dataid | default {
            $attrs | where class =~ '(?:^|\s)dataBody_td(?:\s|$)' and id != '' | get -o 0.id
        }
        let raw = $attrs | where dataname != '' | get -o 0.dataname | default $oid
        let name = try { $raw | url decode } catch { $raw }
        let size = if $node =~ 'size' { label $node '.dataBody_size_stu,.dataBody_size,.size' } else { '' }
        let folder = $t in [afolder folder]
        if $raw != null and ($id != null or $oid != null) and $t != 'tch-courseware' {
            {name: $name type: (if $folder { 'afolder' } else { $t })
             data_id: $id enc: ($attrs | where enc != '' | get -o 0.enc | default '') object_id: $oid size_text: $size}
        }
    }
    if ($items | is-not-empty) {
        let ids = $items | group-by data_id
        let by_id = $objects | where data_id != null | group-by data_id
        return ($items | each {|item|
            let meta = $by_id | get -o $item.data_id | get -o 0
            if $meta == null { $item } else { $item | merge ($meta | select object_id size_text) }
        } | append ($objects | where {|o| $o.data_id != null and $o.data_id not-in $ids }))
    }
    if ($objects | is-empty) and $h !~ '暂无资料|暂无数据|暂无文件|文件夹为空|没有资料|暂无内容|noData|no_data' {
        errors raise '未识别资料列表'
    }
    $objects
}

def listing [h] {
    let preferred = $h | query web -q 'tbody tr,.notice-item,.work-item,.exam-item,.discussion-item,.activity-item,.file-item,.note-item,.group-item,.message-item,.favorite-item,.schedule-item,li[data-id],li[workid],li[examid]' -m
    let rows = if ($preferred | is-empty) {
        $h | query web -q 'li:not(nav li):not(.nav li):not(.menu li):not(.pagination li)' -m
    } else {
        $preferred
    }
    let result = $rows | each {|fragment|
        let row = if $fragment =~ '^<tr' { $"<table>($fragment)</table>" } else { $fragment }
        let title = preferred-label $row ['.workName,.examName' '.title' '.name' 'h3,h4' 'a[title]']
        let text = $row | query web -d -q body | flatten | str join ' ' | str replace -ar '\s+' ' ' | str trim
        if $text != '' {
            {name: (if $title == '' { $text } else { $title }) text: $text
             id: (attr $row '[data-id]' data-id | default (attr $row '[workid]' workid) | default (attr $row '[examid]' examid))
             start: (label $row '.startTime,.start-time,.start')
             score_text: (label $row '.score,.grade,.mark')
             columns: ($row | query web -q 'td' | each { str join ' ' | str trim })
             author: (label $row '.author,.sender,.teacher')
             published: (label $row '.time,.date,.publish-time')
             size_text: (label $row '.size,.file-size')
             download_url: (attr $row 'a[download]' href)
             type: (attr $row '[data-type]' data-type)
             status: (label $row '.status,.state,.work-status,.exam-status')
             deadline: (label $row '.deadline,.endTime,.end-time,time')
             href: (attr $row 'a[href]' href | default (attr $row '[data-url]' data-url))}
        }
    }
    if ($result | is-empty) and $h !~ '暂无|没有数据' { errors raise '未找到列表，请使用实际列表 iframe URL' }
    $result
}

export def decode [mode: string, --layout: string] {
    let h = $in | collect | into string
    match $mode {
        next => {
            (attr
                $h
                'a[rel="next"],a.next:not(.disabled),.next:not(.disabled) a'
                href
            )
        }
        folders => {
            $h | query web -q '[coursefolderid],[data-folderid],.course-folder[folderid]' -m | each {|node|
                let id = attr $node '[coursefolderid]' coursefolderid | default (attr $node '[data-folderid]' data-folderid) | default (attr $node '[folderid]' folderid)
                {folder_id: $id name: (attr $node '[title]' title | default (label $node '[coursefolderid],[data-folderid],[folderid]'))}
            } | uniq-by folder_id
        }
        courses => { courses $h }
        details => {
            {
                course_id: (field $h courseid)
                class_id: (field $h clazzid)
                cpi: (field $h cpi)
                chapter_id: (
                    field $h chapterId
                    | default ''
                    | parse -r '^(?<id>[1-9]\d*)$'
                    | get -o 0.id
                )
                semester: (label $h '.semester,.term,.course-semester')
                status: (label $h '.course-status,.course-state')
                enc: (field $h enc)
                work_enc: (field $h workEnc)
                exam_enc: (field $h examEnc)
                old_enc: (field $h oldenc)
                uid: (field $h userId)
                bbs_id: (field $h bbsid)
                name: (label $h '.course-name,h1.courseName')
                description: (label $h '.course-intro,.course-description')
                teachers: (
                    $h
                    | query web -q '.teacher-name,.teacher'
                    | each {str join '' | str trim}
                )
                class_name: (label $h '.class-name,.clazzName')
                school: (label $h '.school-name')
                cover: (attr $h '.course-cover img,img.course-cover' src)
                links: ($h | query web -q 'a[href],[data-url],iframe[src]' -m | each {|node|
                 {name: (label $node 'a,span.nav_content') href: (attr $node '[data-url]' data-url | default (attr $node 'a' href) | default (attr $node 'iframe' src))}
             })
            }
        }
        chapters => { chapters $h $layout }
        materials => { materials $h }
        listing => { listing $h }
        count => {
            let tabs = $h | query web -q '#prev_tab li' | length
            field $h cardcount | try-int | default $tabs
        }
        frames => {
            $h | query web -q 'iframe[data]' -a data | each {|raw| try { $raw | from json } }
        }
        profile => {
            let row = {
                uid: (field $h userId | default (field $h uid))
                name: (
                    attr $h '#name' value
                    | default (label $h '.user-name,.userName,.real-name')
                )
                school: (label $h '.school-name,.school,.unitName')
                avatar: (attr $h '.avatar img,img.avatar,#photo' src)
            }
            if ($row | compact --empty | is-empty) { errors raise '未识别个人信息' }
            $row
        }
        detail => {
            if $h =~ '(?i)没有权限|无权限|权限不足|无权访问|访问受限|禁止访问' {
                errors raise 'CX_PERMISSION_DENIED 详情页拒绝访问'
            }
            let name = preferred-label $h [
                '.work-title'
                '.notice-title'
                '.note-title'
                '.topic-title'
                h1
                h2
            ]
            let body = preferred-label $h [
                '.work-detail'
                '.notice-content'
                '.note-content'
                '.topic-content'
                'article'
                '.content'
                main
            ]
            let text = if $body != '' { $body } else if $name != '' {
                $h | query web -d -q 'body' | flatten | str join ' '
            } else { '' }
            if ($name | is-empty) and ($text | is-empty) {
                errors raise 'CX_PARSE_ERROR 未识别详情页面'
            }
            let author = preferred-label $h ['.author' '.creator' '[rel="author"]']
            let published = attr $h time datetime | default --empty (preferred-label $h ['time' '.publish-time'])
            let files = $h | query web -q 'a[download],.attachment a[href],a.attachment[href]' -m | each {|node|
                let link = attr $node a href
                if ($link | is-not-empty) and $link !~ '(?i)^\s*(javascript:|data:|#)' {
                    {name: (label $node a) url: $link}
                }
            }
            {
                name: $name
                text: $text
                author: $author
                published: $published
                attachments: $files
                questions: (
                    $h
                    | query web -q '.questionLi,.question-item'
                    | each {str join ' '}
                )
            }
        }
        _ => { errors raise $"CX_UNSUPPORTED ($mode)" }
    }
}
