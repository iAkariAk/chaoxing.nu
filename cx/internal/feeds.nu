use net.nu
use temporal.nu
use errors.nu

const inbox = 'https://notice.chaoxing.com/pc/notice/getNoticeList'
const noticeHome = 'https://notice.chaoxing.com/pc/notice/myNotice'
const noteHome = 'https://noteyd.chaoxing.com/pc/note_notebook/myNotebooksLatest'
const books = 'https://noteyd.chaoxing.com/pc/note_notebook/getNotebooksLatest'
const notes = 'https://noteyd.chaoxing.com/pc/note_note/myNotesLatest'

def as-bool [value] {
    if $value in [1 true '1' 'true'] { true } else if $value in [0 false '0' 'false'] { false }
}

def render [kind, r] {
    if $kind == 'notices' {
        let key = $r.uuid? | default --empty $r.idCode? | default $r.id?
        let read = as-bool $r.isread?
        let dest = if ($key | is-not-empty) {
            let id = $key | into string | url encode
            net query $"https://notice.chaoxing.com/pc/notice/($id)/detail" {sendTag: ($r.sendTag? | default 0)}
        }
        let href = $r.sourceUrl? | default --empty $r.url? | default --empty $dest
        return {
            id: $key
            name: ($r.title? | default $r.name?)
            author: ($r.createrName? | default $r.author?)
            text: ($r.content? | default $r.text?)
            status: $r.status?
            published: (temporal instant ($r.sendTime? | default $r.insertTime?))
            unread: (if $read != null { not $read })
            course_id: ($r.courseId? | default $r.courseid?)
            url: $href
            raw: $r
        }
    }
    let book = $kind == 'notebooks' or (
        ('count' in $r) and ('name' in $r) and (
            ('title' not-in $r) or (('content' not-in $r) and ('notebookCid' not-in $r))
        )
    )
    let cid = $r.cid? | default $r.id?
    let link = if $cid != null {
        let id = $cid | into string | url encode
        if $book { $"($noteHome)/($id)" } else { $"https://noteyd.chaoxing.com/pc/($id)" }
    }
    let title = $r.title? | default --empty $r.name? | default --empty $r.noteTitle?
    let flags = [$r.top? $r.isTop? $r.is_top? $r.setTop? $r.pinned?] | where {|v| $v != null and $v != '' }
    let pinned = (as-bool ($flags | get -o 0)) | default false
    {
        kind: (
            if $book and $r.category? in [5 '5'] { 'collection' } else if $book { 'notebook' } else { 'note' }
        )
        id: $cid
        pinned: $pinned
        parent_id: ($r.pcid? | default $r.notebookCid?)
        category: $r.category?
        notebook_id: (
            if $book {
                $cid
            } else {
                $r.notebookCid? | default $r.parentCid?
            }
        )
        name: $title
        count: $r.count?
        author: ($r.createrName? | default $r.creatorName?)
        text: ($r.content? | default $r.text?)
        updated: (temporal instant ($r.updateTime? | default $r.ftime?))
        published: (temporal instant ($r.createTime? | default $r.insertTime?))
        url: ($r.url? | default $r.shareUrl? | default $link)
        raw: $r
    }
}

def unpack [kind, obj] {
    if ($obj | describe) =~ '^(list|table)' { return {list: $obj} }
    # 通知接口在最后一页之后只返回 {status: true}，表示列表已结束。
    if ($obj | describe) =~ '^record' and ($obj | columns) == [status] and $obj.status == true {
        return {
            list: []
        }
    }
    let payload = $obj.notices? | default $obj.msg? | default $obj.data? | default $obj
    if ($payload | describe) =~ '^(list|table)' { return {list: $payload} }
    if ($payload | describe) !~ '^record' or 'list' not-in $payload {
        errors raise $"CX_PARSE_ERROR ($kind) 响应缺少列表"
    }
    $payload
}

# 支持离线解析原始响应、--full 响应或多页响应。
export def decode [kind, value] {
    if ($value | describe) =~ '^(list|table)' {
        return ($value | each --flatten {|v|
            if ($v | describe) == 'string' or 'body' in $v or 'msg' in $v or 'notices' in $v { decode $kind $v } else { render $kind $v }
        })
    }
    let input = if ($value | describe) =~ '^record' and 'body' in $value { $value.body } else { $value }
    let obj = if ($input | describe) == 'string' {
        $input | from json
    } else {
        $input
    }
    let page = unpack $kind $obj
    $page.list | each {|r| render $kind $r }
}

def stream-pages [s, kind, parent, top, opts] {
    let notice = $kind == 'notices'
    let book = $kind == 'notebooks'
    let base = if $notice { $inbox } else if $book { $books } else { $notes }
    let ref = if $notice { $noticeHome } else { $noteHome }
    net pages $opts '' --cursor {|page cursor|
        let args = if $notice { {lastValue: $cursor sort: 1} } else {
            let common = {notebookCid: $parent offsetValue: $cursor top: $top pageSize: 20 showCollection: 1 kw: ''}
            if $book { $common | insert querySubFolder 0 } else { $common | merge {maxW: 80 searchType: ''} }
        }
        let res = net fetch $s (net query $base $args) $ref --xhr
        let obj = try { $res.body | from json } catch { errors raise $"CX_PARSE_ERROR ($kind) 需要 JSON 响应" }
        let data = unpack $kind $obj
        let rows = if $opts.raw or $opts.full { net output $res $opts.full } else {
            let rendered = $data.list | each {|r| render $kind $r }
            let normalized = if $notice or $book { $rendered } else if $top == 1 {
                $rendered | update pinned true
            } else { $rendered }
            if not $notice and not $book and ($parent | is-not-empty) and $parent != 'root' {
                $normalized | each {|row|
                    if ($row.parent_id? | is-empty) { $row | insert parent_id $parent } else { $row }
                }
            } else { $normalized }
        }
        let pos = $data.pos? | default $data
        let next = $pos.lastGetId? | default $pos.lastValue?
        if (as-bool $pos.lastPage?) == true or ($data.list | is-empty) or ($next | is-empty) {
            {rows: $rows}
        } else { {rows: $rows next: $next} }
    }
}

export def fetch-list [s, kind, parent, opts] {
    if $kind == 'notices' { return (stream-pages $s notices '' 0 $opts) }
    let kinds = if $kind == 'notebooks' { [notebooks] } else if $opts.only_notes? == true { [notes] } else { [notebooks notes] }
    $kinds | each --flatten {|k|
        [1 0] | each --flatten {|top| stream-pages $s $k $parent $top $opts }
    } | unique-items ($opts.raw or $opts.full)
}

def unique-items [preserve] {
    $in | generate {|item seen|
        if $preserve { return {out: $item next: $seen} }
        let key = [$item.kind $item.id] | to nuon
        if $key in $seen { {next: $seen} } else { {out: $item next: ($seen | append $key)} }
    } []
}

export def tree [s, parent, opts] {
    if $opts.raw or $opts.full or $opts.page != 1 {
        let labels = [
            (
                errors label '递归模式需要从第 1 页解析目录结构' $opts.recursive_span?
            )
            (
                if $opts.raw { errors label '不能与 --recursive 同时使用' $opts.raw_span? }
            )
            (
                if $opts.full { errors label '不能与 --recursive 同时使用' $opts.full_span? }
            )
            (
                if $opts.page != 1 { errors label '递归模式必须从第 1 页开始' $opts.page_span? }
            )
        ]
        errors raise '递归笔记需要从第一页读取解析结果，不支持 --raw 或 --full' --labels $labels
    }
    let query = $opts | merge {only_notes: false all: true}
    # 广度优先，每次消费一个目录，保留待访问目录和已输出条目的键。
    generate {|state|
        if ($state.pending | is-empty) { return {} }
        let key = $state.pending.0
        let rest = $state.pending | skip 1
        if $key in $state.seen { return {next: {pending: $rest seen: $state.seen}} }
        let items = fetch-list $s notes $key $query
        let folders = $items | where {|item| $item.kind != 'note' and ($item.id | is-not-empty) } | get -o id | default []
        let rows = $items | where {|item| not $opts.only_notes or $item.kind == 'note' }
        {out: $rows next: {pending: ($rest | append $folders) seen: ($state.seen | append $key)}}
    } {pending: [$parent] seen: []} | each --flatten { $in } | unique-items false
}
