let exports_checks = {
    'extract images dedup and context': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let rec = {
            id: 'parent-99'
            source_url: $"($base)/work-detail"
            question_items: [
                {
                    id: 'q1'
                    stem_images: ['https://example.invalid/s.png']
                    material_images: ['https://example.invalid/m.png']
                    option_items: [
                        {
                            label: 'A'
                            parts: [
                                {
                                    type: 'image'
                                    url: 'https://example.invalid/o.png'
                                }
                            ]
                            images: ['https://example.invalid/o.png']
                        }
                    ]
                }
            ]
        }
        let imgs = $rec | cx extract images
        ($imgs | length) == 3 and ($imgs | get source_id | uniq) == ['parent-99'] and ($imgs | where field == 'stem_images' | length) == 1 and ($imgs | where field == 'material_images' | length) == 1
    }
    'extract links strips dangerous protocols': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let rec = {
            source_url: $"($base)/course/page"
            text: '<a href="javascript:alert(1)">Bad1</a><a href="data:text/html,x">Bad2</a><a href="/ok/path">Good</a>'
        }
        let links = $rec | cx extract links
        ($links | length) == 1 and $links.0.url == $"($base)/ok/path"
    }
    'render html escaping': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let out = {name: '<script>x</script>', text: 'A & B < C'} | cx render html
        ($out | describe --no-collect) == 'string' and ($out | str contains '&lt;script&gt;x&lt;/script&gt;') and ($out | str contains 'A &amp; B &lt; C') and (not ($out | str contains '<script>'))
    }
    'course search full-text lazy and materials': {||
        let hits = $c | cx course search 'Intro' --full-text --collect
        let hit_next = $c | cx course search 'Next' --full-text --collect
        let mat_only = $c | cx course search 'Intro' --full-text --only materials --collect
        (
            $hits
            | any {|r| $r.search_source? == 'content' and $r.matched_fields? == [text] }
        ) and (
            $hit_next
            | any {|r| $r.search_source? == 'content' and $r.card_index? == 1 }
        ) and ($mat_only | is-empty)
    }
    'calendar export timed items and rules': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let hw = {
            kind: 'homework'
            course_id: '1'
            class_id: '10'
            work_id: 'w1'
            name: 'Lab'
            deadline: ('2026-01-10T12:00:00Z' | into datetime)
            deadline_estimated: true
            submitted: false
        }
        let hw_other = {
            kind: 'homework'
            course_id: '1'
            class_id: '20'
            work_id: 'w1'
            name: 'Lab'
            deadline: ('2026-01-10T12:00:00Z' | into datetime)
            submitted: true
        }
        let exam = {
            kind: 'exam'
            course_id: '1'
            class_id: '10'
            exam_id: 'e1'
            name: 'Final'
            start_time: ('2026-01-12T01:00:00Z' | into datetime)
            deadline: ('2026-01-12T03:00:00Z' | into datetime)
        }
        let ics = [$hw $hw_other $exam] | cx calendar export
        let skipped = [$hw $hw_other] | cx calendar export --skip-completed
        let empty_ics = [] | cx calendar export
        let inv_err = try {
            [
                {
                    kind: 'exam'
                    name: 'Bad'
                    start_time: ('2026-01-12T05:00:00Z' | into datetime)
                    deadline: ('2026-01-12T03:00:00Z' | into datetime)
                }
            ] | cx calendar export | ignore
            false
        } catch {
            true
        }
        let miss_err = try {
            [
                {kind: 'homework', name: 'NoTime'}
            ] | cx calendar export | ignore
            false
        } catch {
            true
        }
        (
            ($ics | lines | where $it == 'BEGIN:VEVENT' | length) == 3 and
            ($ics | str contains 'DTSTART:20260110T120000Z') and
            ($ics | str contains 'DTEND:20260110T120000Z') and
            ($ics | str contains 'X-CX-ESTIMATED:TRUE') and
            ($skipped | lines | where $it == 'BEGIN:VEVENT' | length) == 1 and
            ($empty_ics | str contains 'BEGIN:VCALENDAR') and
            $inv_err and $miss_err
        )
    }
    'course export formats and locked section': {||
        let md = $c | cx course export --format markdown --collect
        let html = $c | cx course export --format html --collect
        let txt = $c | cx course export --format text --collect
        let st = $c | cx course export --format structured --collect
        ($md | length) == 1 and ($html.0.path | str ends-with '.html') and ($txt.0.path | str ends-with '.txt') and (($st.0.content | describe) =~ '^record')
    }
}
