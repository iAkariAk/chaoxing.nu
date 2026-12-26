let portal_checks = {
    'conversation card': {||
        let payload = {
            bodies: [
                {type: txt, msg: ''}
            ]
            ext: {
                attachment: {
                    att_chat_course: {title: Card}
                }
            }
        } | to json -r
        let v = {
            data: {
                channel_infos: [
                    {
                        channel_id: A
                        unread_num: 0
                        meta: {payload: $payload}
                    }
                ]
            }
        }
        let rows = [$v $v] | each {|x| $x | to json -r} | cx parse messages
        ($rows | length) == 2 and $rows.0.unread == 0 and $rows.1.text == 'Card'
    }
    'conversation text': {||
        let row = {
            data: {
                channel_infos: [
                    {
                        channel_id: B
                        unread_num: 3
                        meta: {
                            payload: {
                                bodies: [
                                    {type: txt, msg: Plain}
                                ]
                            }
                        }
                    }
                ]
            }
        } | cx parse messages | first
        $row.text == 'Plain' and $row.unread == 3
    }
    'pan favorites': {||
        let ext = {
            content: ({title: Link, summary: Example} | to json -r)
        } | to json -r
        let rows = {
            list: [
                {type: 100000000}
                {type: 100000001, extinfo: $ext}
            ]
        } | cx parse favorites
        ($rows | length) == 1 and $rows.0.name == 'Link' and $rows.0.text == 'Example'
    }
    'topic response': {||
        let row = {
            status: true
            datas: [
                {uuid: sample, title: Topic, text_content: Content}
            ]
        } | cx parse discussions | first
        $row.id == 'sample' and $row.name == 'Topic' and $row.text == 'Content'
    }
    'topic permission': {||
        try {
            {status: false} | cx parse discussions | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_PERMISSION_DENIED'
        }
    }
    'grade visibility': {||
        let rows = {
            totalPage: 1
            data: [
                {
                    wrId: 4
                    status: 4
                    allow: 1
                    stuOriginScore: 0
                }
                {status: 4, allow: 0, stuOriginScore: 8}
                {
                    status: 4
                    allow: 1
                    selfMark: 1
                    stuOriginScore: 7
                }
            ]
        } | cx parse grades
        $rows.0.work_id == '4' and $rows.0.score == 0 and 'score' not-in $rows.1 and 'score' not-in $rows.2
    }
    'schedule conflicts': {||
        let rows = {
            data: {
                curriculum: {
                    lessonTimeConfigArray: ['8:00-8:45' '9:00-9:45']
                }
                lessonArray: [
                    {
                        name: A
                        beginNumber: 1
                        length: 2
                        conflictLessons: [
                            {name: B}
                        ]
                    }
                ]
            }
        } | cx parse schedule
        $rows.0.start_time == '8:00' and $rows.0.end_time == '9:45' and $rows.1.name == 'B'
    }
    'drive response': {||
        let rows = {
            list: [
                {id: 1, name: A, isfile: 0}
                {
                    id: 2
                    name: B
                    isfile: 1
                    size: 42
                }
            ]
        } | cx parse drive
        $rows.0.kind == 'folder' and $rows.1.kind == 'file' and $rows.1.size == 42b
    }
    'nested notebook': {||
        let row = {
            msg: {
                list: [
                    {
                        name: A
                        count: 2
                        cid: child
                        pcid: parent
                        category: 5
                    }
                ]
            }
        } | cx parse notes | first
        $row.kind == 'collection' and $row.parent_id == 'parent'
    }
    'course exam': {||
        let r = '<ul class="bottomList"><li><div onclick="goTest(1,2,3,2026-01-01,4)"><div class="right-content"><p>Test</p><p class="status">未开始</p></div></div></li></ul>' | cx parse exams | first
        $r.exam_id == '2' and $r.paper_id == '4' and $r.name == 'Test' and $r.deadline != null
    }
    'nested course': {|| (
        '<div class="course-list"><div class="course"><a href="?courseid=1"></a><h3><span class="course-name">Only</span></h3></div></div>'
        | cx parse courses
        | get 0.name
    ) == 'Only' }
    'nested article': {|| (
        '<main><article class="content">Only</article></main>'
        | cx parse homework detail
        | get text
    ) == 'Only' }
    'nested listing': {|| (
        '<ul><li><div><h3 class="title">Item</h3><span class="status">Ready</span></div></li></ul>'
        | cx parse listing
        | get 0.text
    ) == 'Item Ready' }
    'relative work link': {|| (cx homework --raw --collect | cx parse homework | get 0.work_id) == '040' }
    'absolute deadline': {||
        let r = '<ul class="bottomList"><li data="/task?workId=1"><div class="right-content"><p>Only</p><span class="stuStatus">已批阅</span><span class="score">0分</span><div class="time">2026-01-01 09:00 至 2026-01-01 10:00</div></div></li></ul>' | cx parse homework | first
        $r.score == 0 and $r.name == 'Only' and ($r.deadline - $r.start_time) == 1hr and not $r.deadline_estimated
    }
    'notice page two': {|| (cx notices --page 2 | get name) == [Second] }
}
