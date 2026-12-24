use net.nu
use study.nu
use temporal.nu

export def decode [o, course] {
    if $o.status? in [false 0 '0' 'false'] { error make {msg: 'CX_PERMISSION_DENIED 讨论列表请求未获许可'} }
    if ($o.datas? | describe) !~ '^(list|table)' { error make {msg: 'CX_PARSE_ERROR 缺少讨论列表'} }
    $o.datas | each {|x|
        {id: ($x.id? | default $x.topicid? | default $x.uuid?) uuid: $x.uuid?
         course_id: $course.course_id? class_id: $course.class_id?
         name: ($x.title? | default $x.topicname?) author: $x.createrName?
         text: ($x.text_content? | default $x.content? | default $x.text?)
         published: (temporal instant $x.create_time? | default $x.create_time?)
         url: $x.shareUrl? raw: $x}
    }
}

export def fetch [s, course, opts] {
    let h = study module-page $s $course tl
    let bbs = $h.url | url parse | get params | where key == bbsid | get -o 0.value
    let tag = $h.body | parse -r 'classTag\s*[:=]\s*["\x27](classId\d+)["\x27]' | get -o 0.capture0
    if ($bbs | default '') !~ '^[\w-]+$' or $tag != ('classId' + ($course.class_id | into string)) {
        error make {msg: 'CX_UNSUPPORTED 讨论页面缺少当前班级参数'}
    }
    let src = $h.body | query web -q 'script[src]' -a src | where $it =~ 'discuss\.list' | get -o 0
    if $src == null { error make {msg: 'CX_UNSUPPORTED 缺少讨论列表配置'} }
    let js = net fetch $s (net absolute $h.url $src) $h.url
    let common = $js.body | parse -r 'return .(classId\d+),' | get -o 0.capture0
    if $common == null { error make {msg: 'CX_UNSUPPORTED 缺少讨论标签配置'} }
    let form = {tags: $"($common),($tag),courseId($course.course_id)"}
    let url = net absolute $h.url $"/course/topic/($bbs)/getTopicList"
    net pages $opts {} --cursor {|i cursor|
        let args = {folder_uuid: '' page: $i pageSize: 20 kw: '' courseId: $course.course_id isSetTop: ''
            selectedStartTime: '' selectedEndTime: '' selectedType: '' learnSilverStartTime: '' learnSilverEndTime: '' lastAuxValue: ''}
        let res = net fetch $s (net query $url ($args | merge $cursor)) $h.url --form $form
        let obj = try { $res.body | from json } catch { error make {msg: 'CX_PARSE_ERROR 讨论列表格式异常'} }
        let rows = decode $obj $course
        let page = if $opts.raw or $opts.full { net output $res $opts.full } else { $rows }
        let next = if ($rows | is-not-empty) and $obj.poff?.lastPage? not-in [true 1 '1'] and $obj.poff?.lastValue? != null {
            {last_reply_time: $obj.poff.lastValue lastAuxValue: ($obj.poff.lastAuxValue? | default '')}
        }
        {rows: $page next: $next}
    }
}
