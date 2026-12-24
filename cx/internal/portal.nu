use net.nu
use study.nu
use temporal.nu

const kb = 'https://kb.chaoxing.com'
const circle = 'https://groupweb.chaoxing.com'
const pan = 'https://pan-yz.chaoxing.com/pcuserpan/index'

def body [s, path, q, ref] {
    net fetch $s (net query $path $q) $ref --xhr
}

def parsed [r] {
    try {
        $r.body | from json
    } catch {
        error make {msg: 'CX_PARSE_ERROR 数据接口没有返回 JSON'}
    }
}

def id [v] {
    if $v != null {
        $v | into string
    }
}

def result-list [value] {
    if ($value | describe) !~ '^(list|table)' { error make {msg: 'CX_PARSE_ERROR 响应缺少预期列表'} }
    $value
}

export def profile [s, raw, full] {
    if $raw or $full { return (net output (net profile $s) $full) }
    net identity $s
}

export def lessons [payload, week?] {
    let data = $payload.data? | default $payload
    let context = $data.curriculum? | default {}
    let lessons = result-list $data.lessonArray?
    $lessons | each --flatten {|row|
        let parent = $row | reject -o conflictLessons?
        [$row] | append ($row.conflictLessons? | default []) | each {|x|
            let y = $parent | merge ($x | compact --empty)
            let periods = $context.lessonTimeConfigArray? | default []
            let first_slot = try { ($y.beginNumber | into int) - 1 }
            let last_slot = try { $first_slot + ($y.length | into int) - 1 }
            let start = try { $periods | get $first_slot | split row '-' | first | str trim }
            let end = try { $periods | get $last_slot | split row '-' | get 1 | str trim }
            {name: ($y.displayCourseName? | default --empty $y.name?) course_id: (id $y.courseId?)
             class_id: (id $y.classId?) lesson_id: (id $y.lessonId?) day: $y.dayOfWeek? date: $y.day?
             week: ($week | default $context.currentWeek?) current_week: $context.currentWeek?
             start_time: $start end_time: $end weeks: $y.weeks? school_year: $context.schoolYear? semester: $context.semester?
             teacher: $y.teacherName? room: $y.location? online_location: $y.onlineLocation?
             start_section: $y.beginNumber? sections: $y.length? raw: $x}
        }
    }
}

export def schedule [s, opts] {
    let now = date now | format date '%s%3f'
    let args = if $opts.week? != null { {curTime: $now, week: $opts.week} } else { {curTime: $now} }
    let res = (body
        $s
        $"($kb)/pc/curriculum/getMyLessons"
        $args
        $"($kb)/res/pc/curriculum/schedule.html"
    )
    if $opts.raw or $opts.full { return (net output $res $opts.full) }
    let payload = parsed $res
    let rows = lessons $payload $opts.week?
    if $opts.with_week? == true {
        let data = $payload.data? | default $payload
        {rows: $rows, current_week: $data.curriculum?.currentWeek?}
    } else { $rows }
}

export def activity-rows [payload, course] {
    result-list $payload.data?.activeList? | each {|x|
        {id: (id $x.id?) course_id: $course.course_id? class_id: $course.class_id?
         name: ($x.nameOne? | default --empty $x.nameFour?) type: $x.activeType?
         text: $x.content? status: $x.status? user_status: $x.userStatus?
         start_time: (temporal instant $x.startTime?) deadline: (temporal instant $x.endTime?) raw: $x}
    }
}

export def activities [s, course, opts] {
    let r = study module-page $s $course hd
    let fid = $r.url | url parse | get params | where key == fid | get -o 0.value
    let target = net absolute $r.url '/v2/apis/active/student/activelist'
    let res = body $s $target {
        courseId: $course.course_id
        classId: $course.class_id
        fid: ($fid | default '')
    } $r.url
    if $opts.raw or $opts.full { return (net output $res $opts.full) }
    activity-rows (parsed $res) $course
}

def script-value [html, name] {
    let re = '(?:var|let|const)\s*' + $name + '\s*=\s*[\x27"]?([^\x27";\s]*)'
    $html | parse -r $re | get -o 0.capture0
}

export def drive-rows [items] {
    result-list $items | each {|x|
        let is_dir = $x.isFolder? in [true 1 '1'] or $x.isfile? in [0 '0' false] or $x.type? in [afolder folder]
        let key = id ($x.id? | default $x.fileId?)
        {file_id: $key name: ($x.name? | default $x.filename? | default $x.fileName?)
         kind: (if $is_dir { 'folder' } else { 'file' })
         object_id: ($x.objectid? | default $x.objectId? | default $x.objectID?)
         size: (try { $x.size? | default $x.filesize? | into filesize })
         download_url: $x.downloadUrl? downloadable: ($x.downloadUrl? | is-not-empty)
         updated: ($x.updateTime? | default $x.modifyTime?) raw: $x}
    }
}

def decode-content [v] {
    if ($v | describe) =~ '^record' {
        $v
    } else {
        try {
            $v | from json
        } catch {
            {}
        }
    }
}

# 网盘网页以 favorite.condition.key 为收藏类型下界。
export def favorites [items] {
    result-list $items | where {|r| (try { $r.type | into int } catch { 0 }) > 100000000 } | each {|r|
        let ext = decode-content $r.extinfo?
        let value = decode-content $ext.content?
        {id: (id ($r.id? | default $r.fileId?)) type: $r.type
         name: ($r.name? | default --empty $r.filename? | default --empty $value.title?)
         text: ($value.text? | default $value.summary? | default $value.description?)
         url: ($value.url? | default $value.shareUrl?) updated: $r.updateTime? raw: $r}
    }
}

export def drive [s, folder, opts] {
    let home = net fetch $s $pan 'https://i.chaoxing.com/'
    let h = $home.body
    let root = script-value $h rootdir
    let fav_root = script-value $h userFavoriteDir
    let prefix = script-value $h visitPrefix | default ''
    let puid = script-value $h currentPuid
    let enc = script-value $h encstr
    if ($puid | is-empty) or $root == null or $enc == null or $prefix !~ '^([a-zA-Z0-9_-]+/)*$' {
        error make {msg: 'CX_PARSE_ERROR 网盘缺少目录参数'}
    }
    let default_parent = if $opts.favorites? == true and ($fav_root | is-not-empty) { $fav_root } else { $root }
    let base = net absolute $home.url $"/($prefix)opt/listres"
    net pages $opts null {|i token|
        let args = {puid: $puid shareid: 0 parentId: ($folder | default $default_parent) page: $i size: 60 enc: $enc filterType: '' orderField: '' orderType: ''}
        let r = body $s $base $args $home.url
        let data = parsed $r
        let current = if $opts.full or $opts.raw { net output $r $opts.full } else if $opts.favorites? == true { favorites $data.list? } else { drive-rows $data.list? }
        let list = $data.list? | default []
        let total = try { $data.totalCount? | default $data.total? | into int } catch { null }
        let more = if $opts.all and ($list | is-not-empty) {
            if $total != null { $i * 60 < $total } else { ($list | length) >= 60 }
        } else { false }
        {rows: $current next: (if $more { $i + 1 })}
    }
}

export def parse-quota [payload] {
    let data = $payload.data? | default $payload
    if ($data | describe) !~ '^record' { error make {msg: 'CX_PARSE_ERROR 网盘容量响应格式异常'} }
    let used_text = $data.usedTotalFileSizeFormatStr?
    let total_text = $data.maxCapacityFormatStr?
    let used = try {
        $used_text | str replace -r '\s+' '' | into filesize
    }
    let total = try {
        $total_text | str replace -r '\s+' '' | into filesize
    }
    let free = if $used != null and $total != null and $total >= $used { $total - $used }
    let percent = try {
        $data.percent? | into float
    }
    {
        used: $used
        total: $total
        free: $free
        used_text: $used_text
        total_text: $total_text
        percent: $percent
        raw: $payload
    }
}

export def drive-quota [s, opts] {
    let r = body $s (net absolute $pan '/pcuserpan/getCapacityInfo') {} $pan
    if $opts.raw or $opts.full { return (net output $r $opts.full) }
    let obj = parsed $r
    if $obj.result? == false { error make {msg: 'CX_HTTP_ERROR 网盘容量不可用'} }
    parse-quota $obj
}

export def groups [s, folder, opts] {
    let ref = $"($circle)/pc/circle/circleIndex"
    [circle_folder/getCircleFolderList circle/getCircleList] | each --flatten {|path|
        let r = body $s $"($circle)/pc/($path)" {folderId: $folder} $ref
        if $opts.raw or $opts.full { net output $r $opts.full } else {
            let obj = parsed $r
            if $obj.status? in [false 0 '0'] { error make {msg: 'CX_HTTP_ERROR 小组列表不可用'} }
            result-list $obj.data? | each {|x|
                {kind: (if $path =~ 'Folder' { 'folder' } else { 'group' })
                 name: ($x.name? | default $x.folderName? | default $x.groupName?)
                 id: (id ($x.id? | default $x.bbsid?)) raw: $x}
            }
        }
    }
}
