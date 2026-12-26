let study_plan_checks = {
    'study plan scenarios and lazy stop': {||
        # 1. 空课程
        $env.CX_FIXTURE_STUDY = 'empty'
        let empty_rows = $c | cx study plan --collect
        # 2. 多章复杂场景（空白首卡、已完成、待学、测验跳过、状态冲突、仅统计项、音频/文档/阅读页、未知类型、重复任务、缺失状态）
        $env.CX_FIXTURE_STUDY = 'rich'
        let rich_stream = $c | cx study plan | describe --no-collect
        let rows = $c | cx study plan --collect
        let by_id = {|jid|
            $rows | where job_id == $jid
        }
        let v_done = do $by_id 'v_done' | first
        let v_todo = do $by_id 'v_todo' | first
        let q1 = do $by_id 'q1' | first
        let c1 = do $by_id 'c1' | first
        let r_only = do $by_id 'r_only' | first
        let a1 = do $by_id 'a1' | first
        let d1 = do $by_id 'd1' | first
        let rd1 = do $by_id 'rd1' | first
        let u1 = do $by_id 'u1' | first
        let dups = do $by_id 'dup1'
        let m1 = do $by_id 'm1' | first
        # 3. 同名不同班级按 class_id 隔离
        let c_other = $c | upsert class_id '999' | upsert name 'Algebra'
        let other_rows = $c_other | cx study plan --collect
        # 4. 惰性提前停止：仅取第一条时不应请求第二章卡片
        $env.CX_STUDY_STOP_CH2 = true
        let first_lazy = $c | cx study plan | first
        $env.CX_STUDY_STOP_CH2 = null
        # 5. 脱敏
        let red = $c | upsert teacher '__INSTRUCTOR__' | cx study plan --collect --redact --session {cookie: '_uid=__ACCOUNT__' name: '__PERSON__' school: '__SCHOOL__'}
        $env.CX_FIXTURE_STUDY = null
        let checks = {
            empty: ($empty_rows | is-empty)
            stream: ($rich_stream == 'stream')
            len: (($rows | length) == 12)
            first: (
                $rows.0.chapter_id == '201' and $rows.0.card_index == 1 and $rows.0.job_id == 'v_done'
            )
            v_done: (
                $v_done.action == 'skip' and $v_done.reason == '已完成' and $v_done.completed == true
            )
            v_todo: (
                $v_todo.action == 'play' and $v_todo.kind == 'video' and $v_todo.completed == false and ('entry_url' not-in $v_todo)
            )
            q1: (
                $q1.action == 'skip' and $q1.reason == '跳过章节测验' and $q1.kind == 'quiz'
            )
            c1: (
                $c1.action == 'review' and ($c1.reason | str contains '冲突') and $c1.status_conflict == true
            )
            r_only: ($r_only.action == 'review' and $r_only.report_only == true)
            a1: ($a1.action == 'play' and $a1.kind == 'audio')
            d1: ($d1.action == 'open' and $d1.kind == 'document')
            rd1: ($rd1.action == 'open' and $rd1.kind == 'reading')
            u1: ($u1.action == 'manual' and $u1.kind == 'other')
            dups: (
                ($dups | length) == 2 and $dups.0.action == 'review' and $dups.1.action == 'review' and $dups.1.ambiguous == true
            )
            m1: ($m1.action == 'review' and ($m1.reason | str contains '缺失'))
            other: (
                $other_rows.0.class_id == '999' and $other_rows.0.course_id == $c.course_id
            )
            lazy: ($first_lazy.job_id == 'v_done')
            red: (($red | length) == 12)
        }
        $checks | transpose key value | all {|pair| expect-flag $pair.key $pair.value true }
    }
}
