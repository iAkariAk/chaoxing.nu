use net.nu
use errors.nu
use assessments.nu
use ../course_catalog.nu
use ../courseware.nu

# 只使用当前会话重新取得的学习记录和卡片。调用方提供的 completed、链接和签名不作为查看依据。
export def candidates [session, timeout, scope] {
    let chapter = net id-key $scope.chapter_id?
    let job = $scope.job_id?
    let work = net id-key $scope.work_id?
    if $scope.locked? == true or $chapter in ['' '0'] { return [] }
    # 任务点和章节不携带课程主页的签名参数，按课程和班级从当前目录取回入口。
    let course = [root folders] | each --flatten {|part|
        if $part == 'root' {
            course_catalog courses --all --session $session --timeout $timeout
        } else {
            course_catalog course folders --session $session --timeout $timeout
            | where folder_id != '0' | each --flatten {|folder|
                course_catalog courses --all --folder $folder.folder_id --session $session --timeout $timeout
            }
        }
    }
        | where {|c| (net id-key $c.course_id?) == (net id-key $scope.course_id?) and (net id-key $c.class_id?) == (net id-key $scope.class_id?) }
        | first 1 | get -o 0
    if $course == null { return [] }
    $course | course_catalog course chapters --session $session --timeout $timeout --require-tasks
    | where {|ch| $ch.locked? != true and ($chapter == null or (net id-key $ch.chapter_id?) == $chapter) }
    | each --flatten {|ch|
        let done = $ch.jobs? | default [] | where {|j|
            $j.type? == '章节测验' and $j.completed? == true and ($j.job_id? | is-not-empty) and ($job == null or $job == $j.job_id)
        }
        if ($done | is-empty) { return [] }
        # 同一任务标识对应多个卡片时，无法唯一确认答卷归属。
        let quizzes = $ch | courseware chapter cards --session $session --timeout $timeout
            | each --flatten {|card|
                courseware extract $card
                | where {|a| $a.kind == 'quiz' and $a.job_id? in $done.job_id }
                | each {|a| $a | insert defaults ($card.raw.defaults? | default {}) }
            } | collect
        $quizzes | group-by job_id | values | each {|group|
            if ($group | length) != 1 { return null }
            let q = $group.0
            if not $q.job_matched or $q.status_conflict or $q.completed? != true { return null }
            if ($q.work_id? | is-empty) or ($work != null and (net id-key $q.work_id) != $work) { return null }
            let d = $q.defaults
            let p = $q.raw.property? | default {}
            if ([$q.raw.enc? $p._jobid? $d.ktoken? $d.cpi?] | any {|v| $v | is-empty}) { return null }
            if (net id-key $d.cpi) != (net id-key $ch.cpi?) { errors raise 'CX_PARSE_ERROR 测验课程上下文不一致' }
            let wid = if ($p.schoolid? | is-not-empty) { $"($p.schoolid)-($q.work_id)" } else { $q.work_id }
            let args = {
                api: 1 workId: $wid jobid: $q.job_id originJobId: $p._jobid needRedirect: true skipHeader: true
                knowledgeid: $ch.chapter_id ktoken: $d.ktoken ut: s clazzId: $ch.class_id
                enc: $q.raw.enc courseid: $ch.course_id cpi: $d.cpi mooc2: 1
            }
            $q | select -o name course_id class_id chapter_id job_id work_id
                | merge {review_source: quiz quiz_args: $args submitted: true}
        }
    }
}

# 只跟随平台的查询分发和已批阅页。最终页 workId 可能已转换为答卷关联标识。
def allowed [target, step, args] {
    let u = try { $target | url parse } catch { return false }
    if $u.scheme != 'https' or $u.host != 'mooc1.chaoxing.com' or $u.port? not-in [null '' 443 '443'] { return false }
    let paths = ['/mooc-ans/workHandle/handle' '/mooc-ans/work/selectWorkQuestionYiPiYue']
    if $u.path != ($paths | get -o $step) { return false }
    let expected = {courseid: $args.courseid clazzid: $args.clazzId knowledgeid: $args.knowledgeid jobid: $args.jobid}
    let fields = if $step == 0 { $expected | insert workid $args.workId } else { $expected }
    $fields | transpose key value | all {|pair|
        let values = $u.params | where {|p|
            let key = $p.key | str lowercase
            $key == $pair.key or ($pair.key == 'clazzid' and $key == 'classid')
        } | get value
        $values == [($pair.value | into string)]
    }
}

export def detail [session, timeout, item] {
    let s = net options $session $timeout false
    let url = net query $"($net.study)/mooc-ans/api/work" $item.quiz_args
    let ref = $"($net.study)/ananas/modules/work/index.html"
    let r = net fetch $s $url $ref --no-retry --redirect-allowed {|target step| allowed $target $step $item.quiz_args }
    if $r.body =~ '没有此页面访问权限|无权访问|无权限查看|尚未开放|未开放查看' { errors raise 'CX_PERMISSION_DENIED 平台未开放测验答卷' }
    if ($r.history | length) != 2 or $r.body !~ 'Zy_TItle|questionLi' {
        errors raise 'CX_PARSE_ERROR 未识别章节测验批阅页'
    }
    let detail = assessments homework-detail $r.body $r.url
    if ($detail.question_items | is-empty) { errors raise 'CX_PARSE_ERROR 未找到章节测验题目' }
    $detail
}
