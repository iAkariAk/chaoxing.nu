use net.nu
use temporal.nu
use portal.nu

# 只补充来源明确的字段。保留服务端已有的同名字段和嵌套载荷。
def normalize [kind, obj] {
    if ($obj | describe) !~ '^record' { error make {msg: 'CX_PARSE_ERROR 详情应为记录'} }
    if $obj.code? in [401 '401'] { error make {msg: 'CX_AUTH_EXPIRED 详情需要登录'} }
    if $obj.code? in [403 '403'] { error make {msg: 'CX_PERMISSION_DENIED 无权查看详情'} }
    if $obj.code? in [429 '429'] { error make {msg: 'CX_RATE_LIMITED 详情请求受限'} }
    if $obj.success? == false or $obj.status? == false or $obj.result? == false {
        error make {msg: 'CX_HTTP_ERROR 详情接口返回失败'}
    }
    let data = if ($obj.data? | describe) =~ '^record' { $obj.data } else { $obj }
    let nested = $data | get -o $kind
    let r = if ($nested | describe) =~ '^record' { $nested } else { $data }
    let common = {
        name: ($r.name? | default $r.title?)
        text: ($r.text? | default $r.content?)
        author: ($r.author? | default $r.createrName? | default $r.creatorName?)
        published: (
            temporal instant ($r.sendTime? | default $r.createTime? | default $r.insertTime?)
        )
        updated: (temporal instant $r.updateTime?)
        attachments: ($r.attachments? | default $r.attachmentList?)
    }
    let fields = match $kind {
        note => {
            {
                name: ($common.name | default $r.noteTitle?)
                notebook_id: $r.notebookCid?
                id: $r.cid?
            }
        }
        notice => {
            {
                id: ($r.uuid? | default $r.idCode?)
                course_id: $r.courseId?
            }
        }
        discussion => {
            {
                name: ($common.name | default $r.topicname?)
                text: ($r.text_content? | default $common.text)
                replies: ($r.replies? | default $r.replyList?)
                published: ($common.published | default (temporal instant $r.create_time?))
            }
        }
        exam => {
            {
                exam_id: $r.examId?
                start_time: (temporal instant $r.startTime?)
                deadline: (temporal instant $r.endTime?)
                score: $r.score?
            }
        }
        group => {
            {
                name: ($common.name | default $r.groupName?)
                member_count: $r.memberCount?
            }
        }
        drive => {
            if $r.fileId? != null or $r.objectId? != null or $r.fileName? != null {
                portal drive-rows [$r] | first | reject raw
            } else { {} }
        }
        favorite => {
            {
                url: ($r.url? | default $r.shareUrl?)
            }
        }
        message => {
            {
                message_id: $r.messageId?
                text: ($common.text | default $r.msg?)
            }
        }
        _ => { error make {msg: 'CX_UNSUPPORTED 未知详情类型'} }
    }
    let mapped = $common | merge ($fields | compact) | compact
    if ($mapped | is-empty) and ($r.id? == null) and ($r.list? == null) {
        error make {msg: 'CX_PARSE_ERROR 未识别详情响应'}
    }
    $mapped | merge $obj
}

export def decode [kind, payload, base] {
    if ($payload | describe) == 'string' and $payload !~ '^\s*[\[{]' {
        let row = net parse-page detail $payload
        let files = $row.attachments | each {|file|
            let link = if $base == null { $file.url } else { try { net absolute $base $file.url } }
            if $link != null and ($link !~ '(?i)^\s*[a-z][a-z0-9+.-]*:' or $link =~ '(?i)^https?://') {
                $file | update url $link
            }
        }
        return (
            $row
            | update attachments $files
            | update published (temporal instant $row.published | default $row.published)
        )
    }
    let obj = if ($payload | describe) == 'string' {
        try {
            $payload | from json
        } catch {
            error make {msg: 'CX_PARSE_ERROR 无效详情 JSON'}
        }
    } else { $payload }
    if ($obj | describe) =~ '^(list|table)' {
        $obj | each {|row| normalize $kind $row }
    } else {
        normalize $kind $obj
    }
}

# 已有会话记录仅解析最新一条消息，不打开会话、不请求历史消息。
export def latest [row] {
    let meta = $row.raw.meta
    let payload = if ($meta.payload? | describe) == 'string' {
        try {
            $meta.payload | from json
        }
    } else {
        $meta.payload?
    }
    $row | reject -o raw | merge ({bodies: $payload.bodies?, attachment: $payload.ext?.attachment?} | compact)
}
