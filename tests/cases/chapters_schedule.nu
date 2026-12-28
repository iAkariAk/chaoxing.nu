let chapters_schedule_checks = {
    'batched counts preserve gaps and ignore unrelated inputs': {||
        let html = '<div class="chapter_item" id="cur1"><input class="knowledgeJobCount" value="0"></div><input class="knowledgeJobCount" value="9"><div class="chapter_item" id="cur2"></div><div class="chapter_item" id="cur3"><input class="knowledgeJobTotalCount extra" value="5"><input class="knowledgeJobCount" value=""><input class="other knowledgeJobCount" value="2"></div>'
        let rows = $html | cx parse chapters | get 0.children
        $rows.0.unfinished == 0 and 'unfinished' not-in $rows.1 and $rows.2.completed == 3
    }
    'chapter parents only consider preceding numbers': {||
        let items = ['1' '1.1' '1' '1.2'] | enumerate | each {|p|
            $'<div class="chapter_item" id="cur($p.index + 1)"><span class="catalog_sbar">($p.item)</span><input class="knowledgeJobCount" value="2"><input class="knowledgeJobTotal" value="3"></div>'
        } | str join
        let part = $items | cx parse chapters | get 0.children
        $part.1.parent_id == '1' and 'parent_id' not-in $part.3 and $part.3.unfinished == 2 and $part.3.completed == 1
    }
    'course chapter zero': {||
        let zero = cx course from-url 'https://mooc1.chaoxing.com/mycourse/stu?courseid=007&clazzid=008&cpi=9&chapterId=0'
        let some = cx course from-url 'https://mooc1.chaoxing.com/mycourse/stu?courseid=007&clazzid=008&cpi=9&chapterId=05'
        let page = '<input id="courseid" value="007"><input id="clazzid" value="008"><input id="cpi" value="9"><input id="chapterId" value="0">' | cx parse course
        let page5 = '<input id="courseid" value="007"><input id="clazzid" value="008"><input id="cpi" value="9"><input id="chapterId" value="12">' | cx parse course
        (
        $zero.course_id == '007' and 'chapter_id' not-in $zero and
        $some.chapter_id == '05' and 'chapter_id' not-in $page and $page5.chapter_id == '12'
        )
    }
    'chapters unit parents': {||
        let h = '<div class="chapter_unit"><div class="chapter_item" id="cur10"><span class="catalog_sbar">1.1</span></div><div class="chapter_item" id="cur11"><span class="catalog_sbar">1.1.1</span></div></div><div class="chapter_unit"><div class="chapter_item" id="cur20"><span class="catalog_sbar">1.1</span></div><div class="chapter_item" id="cur21"><span class="catalog_sbar">1.1.1</span></div></div><div class="chapter_unit"><div class="chapter_item" id="cur30"><span class="catalog_sbar">2.1.1</span></div></div>'
        let rows = $h | cx parse chapters
        (
        $rows.0.children.1.parent_id == '10' and $rows.0.children.1.parent_source == 'number' and
        $rows.1.children.1.parent_id == '20' and $rows.1.children.1.parent_source == 'number' and
        'parent_id' not-in $rows.2.children.0
        )
    }
    'notes pinned and kinds': {||
        let h = '{"msg":{"list":[{"cid":"1","title":"Pinned","content":"A","top":1},{"cid":"2","title":"Normal","content":"B"},{"cid":"3","name":"Book","count":0},{"cid":"4","name":"Coll","count":0,"category":5}]}}'
        let rows = $h | cx parse notes
        ($rows | get kind) == ['note' 'note' 'notebook' 'collection'] and ($rows | get pinned) == [true false false false]
    }
    'schedule empty and conflict': {||
        let r = {
            data: {
                curriculum: {
                    currentWeek: 2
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
        let empty = {
            data: {
                curriculum: {
                    currentWeek: 2
                    lessonTimeConfigArray: []
                }
                lessonArray: []
            }
        } | cx parse schedule
        (
        $r.0.week == 2 and ($r.0.day? == null) and $r.0.start_section == 1 and $r.0.sections == 2 and $r.0.start_time == '8:00' and $r.0.end_time == '9:45' and
        $r.1.name == 'B' and $r.1.start_time == '8:00' and $r.1.end_time == '9:45' and ($empty | length) == 0
        )
    }
}
