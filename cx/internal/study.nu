use net.nu
use ../course_catalog.nu
use assessments.nu
use temporal.nu

def field [h, key] {
    $h | query web -q $"input#($key)" -a value | get -o 0 | default ''
}

def string-id [v] {
    if $v != null {
        $v | into string
    }
}

export def module-page [s, c, mode] { course_catalog module-page $s $c $mode }

def stat [s, page, path, args] {
    let h = $page.body
    let base = net absolute $page.url ((field $h contextPath) + $path)
    let ids = {
        clazzid: (field $h enc-clazzId)
        courseid: (field $h enc-courseId)
        cpi: (field $h enc-cpi)
        ut: (field $h enc-ut)
        pEnc: (field $h pEnc)
    }
    if ($ids.courseid | is-empty) or ($ids.clazzid | is-empty) { error make {msg: 'CX_UNSUPPORTED 未找到学习记录参数'} }
    net fetch $s (net query $base ($ids | merge $args)) $page.url --xhr
}

export def grade-row [r] {

    # 与学习记录页面的成绩显示条件一致，未批阅时不将占位值当作零分。
    let visible = $r.status? in [4 '4'] and $r.allow? in [1 '1' true] and $r.selfMark? not-in [1 '1' true]
    let start = temporal instant $r.beginTimeLong? | default (assessments dates $r.startTime? | get -o 0)
    let end = temporal instant $r.endTimeLong? | default (assessments dates $r.endTime? | get -o 0)
    {
        name: $r.title?
        class_id: (string-id $r.clazzId?)
        work_id: (string-id $r.wrId?)
        activity_id: (string-id $r.activeId?)
        answer_id: (string-id $r.workRelationAnswerId?)
        status: $r.statusStr?
        start_time: $start
        deadline: $end
        deadline_estimated: false
        score: (if $visible { assessments score $r.stuOriginScore? })
        max_score: (assessments score $r.totalScore?)
        score_visible: $visible
    }
}

export def grades [s, c, opts] {
    let index = module-page $s $c cj
    if $opts.summary? == true {
        let work = stat $s $index '/study-data/work' {}
        let grade = stat $s $index '/study-data/score' {}
        if $opts.raw or $opts.full {
            return [
                (net output $work $opts.full)
                (net output $grade $opts.full)
            ]
        }
        let a = $work.body | from json | get data
        let b = $grade.body | from json | get data
        let visible = $b.showScore? == true
        let raw_overall = if ($b.score? | describe) =~ '^record' { $b.score.score? } else { $b.score? }
        return {
            course_id: $c.course_id
            class_id: $c.class_id
            work_count: $a.receivedNum?
            completed: $a.finishCount?
            finish_percent: $a.finishPer?
            work_score: (assessments score $a.workScore?)
            overall_visible: $b.showScore?
            overall_score: (if $visible { assessments score $raw_overall })
            weights: (if $visible { $b.weightList? })
        }
    }
    let page = stat $s $index '/work-stastics/stu-index' {}
    let person = field $page.body enc-cpi
    if $person != ($c.cpi | into string) { error make {msg: 'CX_PARSE_ERROR 课程上下文不一致'} }
    net pages $opts null {|i token|
        let res = stat $s $page '/work-stastics/stu-works' {personId: $person page: $i pageSize: 16}
        let data = $res.body | from json
        if ($data.data? | describe) !~ '^(list|table)' { error make {msg: 'CX_PARSE_ERROR 作业统计响应缺少记录'} }
        let current = if $opts.full or $opts.raw { net output $res $opts.full } else {
            $data.data | each {|r| grade-row $r | merge {course_id: $c.course_id course_name: $c.name?} }
        }
        {rows: $current next: (if $opts.all and $i < ($data.totalPage? | default 1 | into int) { $i + 1 })}
    }
}

# 作业列表链接中的 workId 对应学习记录的 wrId。绝不按标题合并。
# 一次消费只查询当前作业所属班级。相同班级跨页复用统计，保留重复标识的歧义检查。
def grade-index [s, found, k] {
    mut index = {}
    if $found != null {
        let report = try {
            grades $s $found {
                page: 1
                all: true
                raw: false
                full: false
            } | collect
        } catch {|e|
            net check-fatal $e.msg
            if $s.debug? == true { print -e '[cx] 作业统计不可用，保留列表字段' }
            []
        }
        let kc = net id-key ($k.course_id? | default '')
        let kk = net id-key ($k.class_id? | default '')
        for g in $report {
            if (net id-key ($g.class_id? | default '')) != $kk { continue }
            for field in [work_id activity_id] {
                let value = net id-key ($g | get -o $field)
                if $value in [null '' '0'] { continue }
                let key = $"c($kc)_($kk)_($field)_($value)"
                if $key in $index { $index = ($index | upsert $key null) } else { $index = ($index | upsert $key $g) }
            }
        }
    }
    $index
}

export def enrich [s, course] {
    $in | generate {|x cache|
        let courses = if $cache.courses? != null { $cache.courses } else if $course.course_id? != null {
            [$course]
        } else { course_catalog courses --session $s }
        let xc = net id-key ($x.course_id? | default '')
        let xk = net id-key ($x.class_id? | default '')
        let key = $"c($xc)_($xk)"
        let entries = $cache.entries? | default {}
        let lookup = if $key in $entries { $entries | get $key } else {
            let found = $courses | where {|c|
                (net id-key ($c.course_id? | default '')) == $xc and (net id-key ($c.class_id? | default '')) == $xk
            } | get -o 0
            grade-index $s $found {course_id: $xc class_id: $xk}
        }
        let field = if $x.kind == 'activity' { 'activity_id' } else { 'work_id' }
        let value = net id-key ($x | get -o $field)
        let g = if $value in [null '' '0'] { null } else { $lookup | get -o $"c($xc)_($xk)_($field)_($value)" }
        let xa = net id-key ($x.answer_id? | default null)
        let ga = net id-key ($g.answer_id? | default null)
        let mismatch = $g != null and $xa not-in [null '' '0'] and $ga not-in [null '' '0'] and $xa != $ga
        let out = if $g == null or $mismatch {
            $x | merge {statistics_matched: false score_visible: null}
        } else {
            $x | merge {statistics_matched: true score_visible: $g.score_visible score: $g.score
                max_score: $g.max_score start_time: ($g.start_time | default $x.start_time)
                deadline: ($g.deadline | default $x.deadline)
                deadline_estimated: ($g.deadline == null and $x.deadline_estimated)}
        }
        {out: $out next: {courses: $courses entries: ($entries | upsert $key $lookup)}}
    } {}
}
