use net.nu

def field [page, key] {
    $page.body | query web -q $"input#($key)" -a value | get -o 0 | default ''
}

export def flag [value] {
    if $value in [true 1 '1' 'true' 已完成] { true } else if $value in [false 0 '0' 'false' 未完成] { false }
}

export def key [v] {
    if $v != null {
        let id = $v | into string | str trim
        if $id not-in ['' '0' 'null' 'undefined' '-1'] { $id }
    }
}

# 只读个人学习记录。分页按任务点切分，一个章节可能出现在相邻两页。
export def report [s, c, index] {
    let enc = $index.body | parse -r 'jobEnc\s*=\s*["\x27]([^"\x27]+)' | get -o 0.capture0
    if ($enc | is-empty) { error make {msg: 'CX_UNSUPPORTED 未提供任务点明细入口'} }
    let url = net absolute $index.url ((field $index contextPath) + '/task/s/index')
    let q = {
        courseid: $c.course_id
        clazzid: $c.class_id
        cpi: $c.cpi
        ut: s
        pEnc: $enc
    }
    let t = net fetch $s (net query $url $q) $index.url
    let ids = {
        clazzid: (field $t enc-clazzId)
        courseid: (field $t enc-courseId)
        cpi: (field $t enc-cpi)
        pEnc: (field $t pEnc)
    }
    if $ids.cpi != (key $c.cpi) or $ids.courseid != (key $c.course_id) or $ids.clazzid != (key $c.class_id) or ($ids.pEnc | is-empty) {
        error make {msg: 'CX_PARSE_ERROR 任务点课程上下文不一致'}
    }
    let endpoint = net absolute $t.url ((field $t contextPath) + '/task/s/progress/detail')
    generate {|state|
        let i = $state.page
        let args = $ids | merge {page: $i pageSize: 16 status: 0 ut: s}
        let r = net fetch $s (net query $endpoint $args) $t.url --xhr
        let d = $r.body | from json | get data
        if $i == 1 and ($d.pageInfo.totalResult | into int) == 0 and ($d.results | is-empty) { return {} }
        if ($d.pageInfo.currentPageNo | into int) != $i or ($d.pageInfo.totalPage | into int) > 500 {
            error make {msg: 'CX_PARSE_ERROR 任务点分页异常'}
        }
        let jobs = $d.results | each --flatten {|g|
            $g.list | each {|j|
                let ch = key $g.id
                if (key $j.chapterId?) not-in [null $ch] { error make {msg: 'CX_PARSE_ERROR 任务点章节不一致'} }
                {chapter_id: $ch root_id: (key $g.rootId?) chapter: $g.label? job_id: (key $j.jobId?)
                 attachment_id: (key $j.attachmentId?) name: $j.name? type: $j.type? completed: (flag $j.status?)
                 status: $j.status? completed_at: $j.completeTime?}
            }
        }
        let total = $state.count + ($jobs | length)
        if $i >= ($d.pageInfo.totalPage | into int) {
            if $d.pageInfo.totalResult? != null and $total != ($d.pageInfo.totalResult | into int) {
                error make {msg: 'CX_PARSE_ERROR 任务点条数不一致'}
            }
            {out: $jobs}
        } else {
            {out: $jobs next: {page: ($i + 1) count: $total}}
        }
    } {page: 1 count: 0} | each --flatten { $in }
}

export def attach [groups, report] {
    let by_chapter = $report | group-by chapter_id
    $groups | each {|unit|
        let roots = $unit.children | where chapter_id != null | each --flatten {|ch|
            $by_chapter | get -o $ch.chapter_id | default [] | each {|job| $job.root_id? }
        } | uniq
        let root = if ($roots | length) == 1 { $roots.0 }
        let children = $unit.children | each {|ch|
            let rows = if $ch.chapter_id == null { [] } else { $by_chapter | get -o $ch.chapter_id | default [] }
            let direct = $ch.number =~ '^\d+\.\d+$' and $ch.parent_id == null and $root != null and $root != $ch.chapter_id
            let known = $rows | where completed != null
            let counts = if ($rows | is-not-empty) and ($known | length) == ($rows | length) {
                {total: ($rows | length) completed: ($rows | where completed == true | length) unfinished: ($rows | where completed == false | length)}
            } else { {} }
            $ch | merge $counts | merge {jobs: $rows root_id: $root
                parent_id: (if $direct { $root } else { $ch.parent_id })
                parent_source: (if $direct { 'task_root' } else { $ch.parent_source? })}
        }
        $unit | merge {root_id: $root children: $children}
    }
}

# _jobid 也会出现在普通资源上，只用它和 aid 查找已有的明细记录。
export def resolve [card, a] {
    let p = $a.property? | default {}
    let explicit = key $a.jobid? | default (key $p.jobid?) | default (key $a.jobId?)
    let hint = key $p._jobid? | default (key $a._jobid?)
    let aid = key $a.aid?
    let candidates = $card.jobs? | default [] | where {|j|
        $j.chapter_id? == $card.chapter_id? and (if $explicit != null { $j.job_id? == $explicit } else {
            ($hint != null and $j.job_id? == $hint) or ($aid != null and $j.attachment_id? == $aid)
        })
    }
    let job = if ($candidates | length) == 1 { $candidates.0 }
    let marked = flag $a.job?
    let id = $job.job_id? | default (
        if $marked != false {
            $explicit | default (if $marked == true { $hint })
        }
    )
    let passed = flag $a.isPassed? | default (flag $a.passed?) | default (flag $p.isPassed?)
    let is_job = $job != null or $id != null or $marked == true
    {
        job_id: $id
        is_job: $is_job
        card_completed: $passed
        completed: (
            if $is_job {
                $job.completed? | default $passed
            }
        )
        completed_source: (
            if $job.completed? != null { 'report' } else if $is_job and $passed != null { 'card' }
        )
        status_conflict: (
            $job.completed? != null and $passed != null and $job.completed != $passed
        )
        job_matched: ($job != null)
        job_status: $job.status?
        completed_at: $job.completed_at?
    }
}
