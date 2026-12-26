use net.nu
use jobs.nu
use errors.nu
use ../course_catalog.nu
use ../courseware.nu

# 明确识别阅读页，不把未知 other 一律当作阅读页。
export def classify-kind [item: record]: nothing -> string {
    let raw_type = (
        $item.type?
        | default ''
        | into string
        | str trim
        | str lowercase
    )
    let prop = $item.raw?.property? | default {}
    let k = (
        $item.kind?
        | default 'other'
        | into string
        | str trim
        | str lowercase
    )
    if $k == 'quiz' or $raw_type in ['quiz' 'workid' 'work' '章节测验'] {
        'quiz'
    } else if $k == 'video' or $raw_type in ['video' 'insertvideo' '视频'] {
        'video'
    } else if $k == 'audio' or $raw_type in ['audio' 'insertaudio' '音频'] {
        'audio'
    } else if $k == 'document' or $raw_type in ['document' 'insertdoc' '文档'] {
        'document'
    } else if $raw_type in [
        'read'
        'reading'
        'insertread'
        'readbook'
        'insertbook'
        '阅读'
    ] or $k == 'book' or ($prop.readid? != null) or ($prop.bookid? != null) {
        'reading'
    } else if $k in [
        'discussion'
        'homework'
        'link'
        'live'
        'image'
        'text'
        'archive'
    ] {
        $k
    } else {
        'other'
    }
}

export def decide [
    kind: string
    completed
    conflict: bool
    ambiguous: bool
    report_only: bool
]: nothing -> record<action: string, reason: string> {
    if $report_only {
        return {action: 'review', reason: '统计独有，未在卡片定位'}
    }
    if $ambiguous {
        return {action: 'review', reason: '任务关联不唯一，需复查'}
    }
    if $conflict {
        return {
            action: 'review'
            reason: '统计与卡片完成状态冲突，需复查'
        }
    }
    if $completed == null {
        return {action: 'review', reason: '完成状态缺失，需复查'}
    }
    if $completed == true {
        return {action: 'skip', reason: '已完成'}
    }
    match $kind {
        'quiz' => { {action: 'skip', reason: '跳过章节测验'} }
        'video' => { {action: 'play', reason: '播放视频'} }
        'audio' => { {action: 'play', reason: '播放音频'} }
        'document' => { {action: 'open', reason: '打开文档'} }
        'reading' => { {action: 'open', reason: '打开阅读页'} }
        'discussion' => { {action: 'manual', reason: '讨论任务留给用户处理'} }
        'homework' => { {action: 'manual', reason: '作业任务留给用户处理'} }
        'link' => { {action: 'manual', reason: '外部链接留给用户处理'} }
        'live' => { {action: 'manual', reason: '直播任务留给用户处理'} }
        _ => { {action: 'manual', reason: '未知类型留给用户处理'} }
    }
}

def task-key [course_id, class_id, chapter_id, job_id, card_index, attachment_index] {
    let cid = net id-key ($course_id | default '')
    let kid = net id-key ($class_id | default '')
    let chid = net id-key ($chapter_id | default '')
    let jid = jobs key $job_id
    if $jid != null {
        $"($cid):($kid):($chid):job:($jid)"
    } else {
        $"($cid):($kid):($chid):card:($card_index | default (-1)):($attachment_index | default (-1))"
    }
}

def entry-url [s, c, ch, card_index] {
    let root = $net.study
    let q = {
        courseId: $c.course_id
        clazzid: $c.class_id
        chapterId: $ch.chapter_id
        cpi: $c.cpi
        mooc2: "1"
        enc: $ch.study_enc?
        num: ($card_index | default 0)
    } | compact --empty
    let url = net query $"($root)/mycourse/studentstudy" $q
    if not (net trusted $s $url) {
        errors raise 'CX_UNSUPPORTED 任务入口不在允许的 HTTPS 主机范围内'
    }
    $url
}

# 逐章构建只读学习计划，供 plan、run、resume 复用。
# 仅在消费当前章节时请求该章卡片，支持下游 first/take 提前停止。
export def build [s: record, course: record] {
    let c = course_catalog ready $s $course
    $c | course_catalog course chapters --session $s --require-tasks | each --flatten {|ch|
        if ($ch.locked? == true) {
            return []
        }
        let report_jobs = $ch.jobs? | default []
        let cards = $ch | courseware chapter cards --session $s | collect
        mut matched_report_keys = []
        mut rows = []

        for card in $cards {
            let atts = courseware extract $card | enumerate
            for pair in $atts {
                let idx = $pair.index
                let a = $pair.item
                if $a.is_job? != true { continue }
                let jid = jobs key $a.job_id?
                let aid = jobs key $a.raw?.aid?
                if $jid != null {
                    $matched_report_keys = ($matched_report_keys | append $"job:($jid)")
                }
                if $aid != null {
                    $matched_report_keys = ($matched_report_keys | append $"aid:($aid)")
                }

                let kind = classify-kind $a
                let conflict = ($a.status_conflict? == true)
                let decision = decide $kind $a.completed? $conflict false false
                let tkey = task-key $c.course_id $c.class_id $ch.chapter_id $jid $card.card_index $idx
                let target_url = if $decision.action in ['play' 'open'] {
                    entry-url $s $c $ch $card.card_index
                }
                $rows = ($rows | append {
                    task_key: $tkey
                    course_id: $c.course_id
                    class_id: $c.class_id
                    course_name: $c.name?
                    chapter_id: $ch.chapter_id
                    chapter: $ch.number?
                    chapter_name: $ch.name?
                    card_index: $card.card_index
                    attachment_index: $idx
                    card_id: $a.card_id?
                    job_id: $jid
                    attachment_id: $aid
                    object_id: $a.object_id?
                    name: $a.name?
                    type: $a.type?
                    kind: $kind
                    is_job: true
                    completed: $a.completed?
                    card_completed: $a.card_completed?
                    completed_source: $a.completed_source?
                    status_conflict: $conflict
                    job_matched: ($a.job_matched? == true)
                    ambiguous: false
                    report_only: false
                    action: $decision.action
                    reason: $decision.reason
                    entry_url: $target_url
                })
            }
        }

        # 统计独有且未在卡片定位的任务列为待核对
        for j in $report_jobs {
            let jid = jobs key $j.job_id?
            let aid = jobs key $j.attachment_id?
            let hit = ($jid != null and ($"job:($jid)" in $matched_report_keys)) or ($aid != null and ($"aid:($aid)" in $matched_report_keys))
            if not $hit {
                let kind = classify-kind {type: $j.type? kind: (match $j.type? { 视频 => 'video', 章节测验 => 'quiz', 文档 => 'document', 音频 => 'audio', 讨论 => 'discussion', _ => 'other' })}
                let decision = decide $kind $j.completed? false false true
                let tkey = task-key $c.course_id $c.class_id $ch.chapter_id $jid null null
                $rows = ($rows | append {
                    task_key: $tkey
                    course_id: $c.course_id
                    class_id: $c.class_id
                    course_name: $c.name?
                    chapter_id: $ch.chapter_id
                    chapter: $ch.number?
                    chapter_name: $ch.name?
                    card_index: null
                    attachment_index: null
                    card_id: null
                    job_id: $jid
                    attachment_id: $aid
                    object_id: null
                    name: $j.name?
                    type: $j.type?
                    kind: $kind
                    is_job: true
                    completed: $j.completed?
                    card_completed: null
                    completed_source: (if $j.completed? != null { 'report' })
                    status_conflict: false
                    job_matched: false
                    ambiguous: false
                    report_only: true
                    action: $decision.action
                    reason: $decision.reason
                    entry_url: null
                })
            }
        }

        # 完整检查本章后再分派，避免重复任务的第一项先被执行。
        let report_duplicates = $report_jobs | where job_id != null | group-by job_id
            | items {|id group| if ($group | length) > 1 { $id } }
        let duplicates = $rows | where job_id != null | group-by job_id
            | items {|id group| if ($group | length) > 1 { $id } }
        $rows | each {|row|
            if $row.job_id in $duplicates or $row.job_id in $report_duplicates or ($row.job_id == null and $row.action in [play open]) {
                $row | merge {ambiguous: true action: review reason: '缺少唯一任务标识' entry_url: null}
            } else { $row }
        }
    }
}

# 单任务服务端状态复查（只读）：用于执行完成后核对服务端是否已确认完成。
export def verify-task [s: record, course: record, task: record]: nothing -> record<completed: oneof<bool, nothing>, completed_source: oneof<string, nothing>, status_conflict: bool> {
    let c = course_catalog ready $s $course
    let ch = $c | course_catalog course chapters --session $s --require-tasks | where chapter_id == $task.chapter_id | get -o 0
    if $ch == null {
        return {completed: null, completed_source: null, status_conflict: false}
    }
    let jid = jobs key $task.job_id?
    let report_hits = $ch.jobs? | default [] | where {|j| $jid != null and (jobs key $j.job_id?) == $jid }
    if ($report_hits | length) > 1 or $jid == null {
        return {completed: null, completed_source: null, status_conflict: true}
    }
    let matches = $ch
    | courseware chapter cards --session $s --index $task.card_index
    | each --flatten {|card| courseware extract $card }
    | where {|a| $a.is_job? == true and (jobs key $a.job_id?) == $jid }
    | collect
    if ($matches | length) != 1 {
        return {completed: null, completed_source: null, status_conflict: true}
    }
    $matches.0 | select completed completed_source status_conflict
}
