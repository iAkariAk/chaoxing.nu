let cases = {
    'cache info': {||
        let stats = cx cache info
        $stats.enabled and $stats.capacity == 1000 and $stats.ttl == 30min
    }
    'cache clear': {||
        $env.CX_CACHE_DIR = ($dir | path join (random uuid))
        cx resource metadata obj | ignore
        let before = cx cache info
        let cleared = cx cache clear --type metadata
        $before.entries.0.n == 1 and $cleared.removed == 1 and ((cx cache info).entries | is-empty)
    }
    'parse detail': {||
        let page = '<h1>Test</h1><article>Body</article><time datetime="2026-01-01"></time><a download href="/f">F</a>'
        let r = $page | cx parse detail notice --base $base
        $r.name == 'Test' and $r.text == 'Body' and $r.attachments.0.url == $"($base)/f" and ($r.published | describe) == 'datetime'
    }
    'search': {|| (cx search ALGEBRA --only courses --collect | get 0.matched_fields) == [name] }
    'course search': {|| ($c | cx course search '.PDF' --only materials | get name) == [Sheet.pdf] }
    'course teachers': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let c = {teacher: '__FIRST__、__SECOND__,__FIRST__'}
        ($c | cx course teachers --redact --collect | get teacher) == ['****' '******']
    }
    'calendar export': {||
        let lesson = {
            day: 1
            name: 'A;B'
            teacher: '__TUTOR__'
            room: 'A,B'
            start_time: '8:00'
            end_time: '9:00'
        }
        let out = [$lesson $lesson] | cx calendar export --week-start 2026-01-05 --redact
        (($out | str contains 'DTSTART:20260105T080000') and ($out | str contains 'DESCRIPTION:*****') and
         ($out | str contains 'SUMMARY:A\;B') and ($out | str contains 'LOCATION:A\,B') and
         ($out | lines | where $it == 'BEGIN:VEVENT' | length) == 1 and ($out | str ends-with (char crlf)))
    }
    'extract questions': {|| ({
        work_id: w
        questions: [One Two]
    } | cx extract questions | get number) == [1 2] }
    'extract images': {|| (
        {rich_html: '<p><img src="https://example.invalid/a"></p>'}
        | cx chapter content
        | cx extract images
        | get 0.url
    ) == 'https://example.invalid/a' }
    'extract links': {|| ({text: '<a href="/x">Demo</a>'} | cx extract links | get 0.url) == '/x' }
    'extract attachments': {|| ({
        attachments: [
            {name: A}
        ]
    } | cx extract attachments | get name) == [A] }
    'render markdown': {|| ({name: Demo, text: Test} | cx render markdown) =~ '^# Demo' }
    'render text': {|| ([
        {text: A}
        {text: B}
    ] | cx render text) == [A B] }
    'render html': {|| ({text: '<script>'} | cx render html) =~ '&lt;script&gt;' }
    'version': {|| (cx version) =~ '^\d+\.\d+\.\d+' }
    'doctor': {|| (cx doctor | where command == 'query web' | get 0.available) }
    'error info': {|| ({msg: 'CX_RATE_LIMITED HTTP 429'} | cx error info) == {code: CX_RATE_LIMITED, http_status: 429, retryable: true} }
    'todo': {||
        let s = $env.CX_SESSION | upsert endpoints {homework: $"($base)/todo" exams: $"($base)/todo" activities: $list}
        let rows = cx todo --session $s --collect
        (($rows | length) == 5 and ($rows | get name) == [Open Unknown Open Unknown Item] and
        ($rows.0.completed == false) and ('completed' not-in $rows.1) and
        (cx todo --session $s --only homework --include-completed | length) == 3)
    }
    'course history': {|| ($c | cx course history | get job_id) == [A] }
    'schedule today': {|| (cx schedule today --at 2026-01-05T08:00:00Z | get name) == [Demo] }
    'schedule tomorrow': {|| (cx schedule tomorrow --at 2026-01-11T08:00:00Z | get name) == [Demo] }
    'schedule current': {|| (cx schedule current --at 2026-01-05T08:00:00Z | length) == 1 and (cx schedule current --at 2026-01-05T08:45:00Z | is-empty) }
    'schedule next': {|| (cx schedule next --at 2026-01-05T08:10:00Z | get name) == 'Later' }
    'chapter content': {||
        let result = $ch | cx chapter content --collect
        let parts = $result.cards | each --flatten {get blocks}
        $result.cards.index == [0 1] and $parts.type == [
            heading
            paragraph
            video
            paragraph
            paragraph
            quiz
        ] and $parts.2.job_id == 'A' and $parts.5.job_id == 'B'
    }
    'api get': {|| (
        cx api get $"($base)/echo" --query {q: 'a b'}
        | from json
        | get params.0.value
    ) == 'a b' }
    'api post': {||
        let r = cx api post $"($base)/echo" {item: 'test'} --json | from json
        $r.method == 'POST' and $r.json and $r.data.item == 'test'
    }
    'api courses': {|| (cx api courses --collect) =~ 'course-cover' }
    'api course': {|| (cx api course $c) =~ 'chapterId' }
    'api chapters': {|| (cx api chapters $c) =~ 'chapter_item' }
    'api materials': {|| (cx api materials --collect $c) =~ 'folder' }
    'api cards': {|| (cx api cards --collect $ch) =~ 'mArg' }
    'api object': {|| (cx api object obj | from json | get duration) == 92 }
    'courses': {||
        let a = cx courses | first
        $a.name == 'Algebra' and $a.teacher == '__TUTOR__' and $a.class_name == 'Class' and $a.status == '已开课'
    }
    'course': {|| ($c | cx course | get enc) == 'test' }
    'course folders': {|| (cx course folders | get 0.folder_id) == '09' }
    'course from-url': {|| (
        cx course from-url 'https://example.invalid/?courseId=004&classId=05'
        | get class_id
    ) == '05' }
    'course chapters': {|| ($c | cx course chapters | get 0.chapter_id) == '12' }
    'course progress': {|| ($c | cx course progress --collect | get unfinished) == 1 }
    'chapter cards': {|| ($ch | cx chapter cards | get card_index) == [0 1] }
    'chapter attachments': {|| ($ch | cx chapter attachments | get kind) == [video quiz] }
    'course tasks': {|| ($c | cx course tasks --from-cards | get completed) == [true false] }
    'course materials': {||
        let x = $c | cx course materials --recursive
        ($x | length) == 2 and $x.1.path == 'Pages' and $x.1.size == 2mb
    }
    'course resources': {|| ($c | cx course resources | get source) == [material chapter] }
    'resource summaries': {||
        let input = [{object_id: obj}]
        ($input | cx resource summaries | describe --no-collect) == stream and ($input | cx resource summaries --collect | get size) == [1234b]
    }
    'resource metadata': {||
        let x = cx resource metadata obj
        ($x | describe --no-collect) =~ '^record' and $x.duration == 92sec and $x.size == 1234b and $x.downloadable
    }
    'video': {|| ('obj' | cx video --collect | get duration) == 92sec }
    'video cover': {|| ('obj' | cx video cover --collect) == 'cover.png' }
    'video sources': {|| ('obj' | cx video sources | get url) == ['https://example.invalid/video' 'https://example.invalid/file'] }
    'video subtitles': {|| ('obj' | cx video subtitles | get 0.url) == 'sub.vtt' }
    'audio': {|| (
        {
            raw: {http: 'https://example.invalid/a.mp3'}
            download_url: null
        }
        | cx audio --collect
        | get sources.0.url
    ) == 'https://example.invalid/a.mp3' }
    'document': {|| ('sheet' | cx document --collect | get page_count) == 2 }
    'document pages': {|| ('sheet' | cx document pages | get url) == [a.png b.png] }
    'document preview': {|| ('sheet' | cx document preview --collect) == 'https://example.invalid/preview' }
    'download url': {|| ({object_id: obj} | cx download url --collect) == 'https://example.invalid/file' }
    'download': {|| ({name: 'offline.nu', data_id: 'X'} | cx download -o $dir | get 0.status) == 'skipped' }
    'resource manifest': {||
        try {
            [] | cx resource manifest $existing
            false
        } catch {|e|
            $e.msg =~ '支持'
        }
    }
    'user profile': {||
        let user = cx user profile --url $"($base)/profile"
        (expect-flag profile_name ($user.name? == '__PERSON__') true) and (expect-flag profile_school ($user.school? == '__SCHOOL__') true)
    }
    'whoami': {||
        let me = cx whoami
        let output = scope commands | where name == 'cx whoami' | get 0.signatures.nothing | where parameter_type == output | get 0.syntax_shape
        ($me | describe --no-collect) =~ '^record' and $me.uid == '__ACCOUNT__' and ($me | columns | all {|key| $output | str contains ($key + ': ')})
    }
    'homework': {||
        let x = cx homework | first
        $x.name == 'Report' and $x.submitted and $x.work_id == '040' and $x.remaining == (218hr + 25min) and $x.deadline == 2026-01-10T02:25:00Z and $x.deadline_estimated
    }
    'exams': {||
        let x = cx exams | first
        $x.name == 'Test' and $x.submitted and $x.score == 0 and ($x.deadline - $x.start_time) == 1hr
    }
    'notices': {|| (cx notices --all | get unread) == [true false] }
    'notes': {|| (cx notes | get kind) == [notebook note] }
    'notebooks': {|| (cx notebooks | get name) == [Folder] }
    'parse courses': {||
        let x = cx api courses --collect | cx parse courses | first
        $x.start_date == '2026-01-01' and $x.course_id == '001'
    }
    'parse course': {||
        let x = cx api course $c | cx parse course
        'chapter_id' not-in $x and $x.class_id == '002'
    }
    'parse folders': {|| (
        '<div data-folderid="01" title="Group"></div>'
        | cx parse folders
        | get 0.name
    ) == 'Group' }
    'parse chapters': {|| (cx api chapters $c | cx parse chapters | get 0.children.0.name) == 'Lesson' }
    'parse nested material attributes': {||
        let html = '<div class="x dataBody_td" id="22"><b type="pdf" dataname="D.pdf"></b><i objectid="obj" enc="e"></i></div>'
        let item = $html | cx parse materials | first
        $item.name == 'D.pdf' and $item.object_id == 'obj' and $item.enc == 'e' and $item.data_id == '22'
    }
    'parse materials': {|| (
        cx api materials --collect $c --folder '9'
        | cx parse materials
        | get 0.object_id
    ) == 'sheet' }
    'parse cards': {|| (
        cx api cards --collect $ch
        | cx parse cards
        | get attachments.0.property.objectid
    ) == 'obj' }
    'parse attachments': {|| (cx api cards --collect $ch | cx parse attachments | get 0.completed) == true }
    'parse object': {|| (cx api object obj | cx parse object | get object_id) == 'obj' }
    'parse homework': {|| (cx homework --full | cx parse homework | get 0.status) == '待批阅' }
    'parse homework detail': {|| (cx api get $detail | cx parse homework detail | get questions) == ['Question'] }
    'parse exams': {|| (cx exams --raw | cx parse exams | get 0.duration) == 60min }
    'parse notices': {|| (cx notices --raw | cx parse notices | get 0.name) == 'First' }
    'parse notes': {|| (
        cx notes --raw
        | cx parse notes
        | get kind
        | uniq
    ) == [notebook note] }
    'parse listing': {|| (
        '<ul><li><h3>Title</h3><a href="/one">Open</a></li></ul>'
        | cx parse listing
        | get 0.text
    ) == 'Title Open' }
    'grades': {|| (cx grades --url $list | get 0.score) == 15 }
    'parse grades': {|| (cx api get $list | cx parse grades --base $base | get 0.score) == 15 }
    'activities': {|| (cx activities --url $list | get 0.url) == $detail }
    'parse activities': {|| (cx api get $list | cx parse activities --base $base | get 0.url) == $detail }
    'schedule': {|| (cx schedule --url $list | get 0.room) == 'Here' }
    'parse schedule': {|| (cx api get $list | cx parse schedule --base $base | get 0.room) == 'Here' }
    'drive': {|| (cx drive --url $list | get 0.kind) == 'folder' }
    'parse drive': {|| (cx api get $list | cx parse drive --base $base | get 0.kind) == 'folder' }
    'favorites': {|| (cx favorites --url $list | get 0.text) == 'Body' }
    'parse favorites': {|| (cx api get $list | cx parse favorites --base $base | get 0.text) == 'Body' }
    'discussions': {|| (cx discussions --url $list | get 0.id) == 'A' }
    'parse discussions': {|| (cx api get $list | cx parse discussions --base $base | get 0.id) == 'A' }
    'groups': {|| (cx groups --url $list | get 0.name) == 'Item' }
    'parse groups': {|| (cx api get $list | cx parse groups --base $base | get 0.name) == 'Item' }
    'messages': {|| (cx messages --url $list | get 0.unread) == false }
    'parse messages': {|| (cx api get $list | cx parse messages --base $base | get 0.unread) == false }
    'homework detail': {||
        let r = cx homework detail --collect --url $detail
        $r.name == 'Item' and $r.text == 'Body'
    }
    'exam detail': {||
        let r = cx exam detail --collect --url $detail
        $r.name == 'Item' and $r.text == 'Body'
    }
    'note detail': {||
        let r = cx note detail --collect --url $detail
        $r.name == 'Item' and $r.text == 'Body'
    }
    'notice detail': {||
        let r = cx notice detail --collect --url $detail
        $r.name == 'Item' and $r.text == 'Body'
    }
    'discussion detail': {||
        let r = cx discussion detail --collect --url $detail
        $r.name == 'Item' and $r.text == 'Body'
    }
    'group detail': {||
        let r = cx group detail --collect --url $detail
        $r.name == 'Item' and $r.text == 'Body'
    }
    'favorite detail': {||
        let r = cx favorite detail --collect --url $detail
        $r.name == 'Item' and $r.text == 'Body'
    }
    'message detail': {||
        let r = cx message detail --collect --url $detail
        $r.name == 'Item' and $r.text == 'Body'
    }
    'drive detail': {||
        let r = cx drive detail --collect --url $detail
        $r.name == 'Item' and $r.text == 'Body'
    }
    'mode': {||
        let before = cx mode
        let ok = [
            [name threads jobs hosts];
            [low 1 1 1]
            [normal 3 1 32]
            [fast 6 2 32]
            [ultra 32 32 32]
            [default 3 1 32]
        ] | all {|item|
            let result = cx mode $item.name
            let actual = cx config | select mode threads download_jobs host_threads
            $result == $actual and (cx mode) == $actual and $actual.threads == $item.threads and $actual.download_jobs == $item.jobs and $actual.host_threads == $item.hosts and (workers download-width) == $item.jobs
        }
        $before.mode == 'normal' and $ok
    }
    'config': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let cfg = cx config
        $cfg.session_loaded == true and $cfg.threads >= 1 and 'cookie' not-in $cfg
    }
    'course export': {||
        let rows = $c | cx course export --format markdown --collect
        ($rows | length) == 1 and ($rows.0.path | str ends-with '.md')
    }
    'chapter quizzes': {||
        let q = $ch | cx chapter quizzes --collect
        ($q | length) == 1 and $q.0.kind == 'quiz' and $q.0.job_id == 'B'
    }
    'discussion replies': {||
        let r = cx discussion replies --url $"($base)/discussion-replies" --collect
        ($r | length) == 2 and $r.1.parent_reply_id == 'r1'
    }
    'attendance': {||
        let a = $c | cx attendance --collect
        ($a | length) == 6 and ($a | where attendance_status == 'signed' | length) == 1
    }
    'attendance summary': {||
        let s = $c | cx attendance summary
        ($s | describe --no-collect) =~ '^(table|list)' and $s.0.total == 6 and $s.0.signed == 1 and $s.0.late == 1 and $s.0.leave == 1 and $s.0.absent == 1 and $s.0.unsigned == 1 and $s.0.unknown == 1
    }
    'course assessment': {||
        $env.CX_FIXTURE_GRADES = 'ok'
        let a = $c | cx course assessment
        ($a | describe --no-collect) =~ '^record' and $a.overall_visible == true and ($a.weights | length) == 2
    }
    'drive tree': {||
        let t = cx drive tree --folder f1 --collect
        ($t | length) == 1 and $t.0.path == 'Child'
    }
    'drive search': {||
        let s = cx drive search '.pdf' --folder 100 --kind file --collect
        ($s | length) == 1 and $s.0.name == 'Nested.pdf'
    }
    'drive quota': {||
        let q = cx drive quota
        let rec_ok = (cx drive quota | describe --no-collect) =~ '^record'
        $rec_ok and $q.used_text == '12.5MB' and $q.total_text == '150GB' and $q.used == 12.5MB and $q.total == 150GB and $q.free == (150GB - 12.5MB) and $q.percent == 0.01
    }
    'notebook tree': {||
        let n = cx notebook tree --collect
        ($n | length) >= 2
    }
    'messages unread': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let u = [
            {type: 'chat', unread: 3}
            {type: 'chat', unread: 0}
            {type: 'group', unread: 2}
        ] | cx messages unread
        ($u | describe --no-collect) =~ '^record' and $u.conversations == 3 and $u.unread_conversations == 2 and $u.unread_total == 5 and ($u.by_type | length) == 2
    }
    'study run': {|| ($c | cx study run --collect | last).state == 'finished' }
    'study resume': {||
        $c | cx study run --collect | ignore
        ($c | cx study resume --collect | last).state == 'finished'
    }
    'study status': {||
        $c | cx study run --collect | ignore
        ($c | cx study status).discovered == 2
    }
    'study stream-export': {||
        let dest = $dir | path join 过程题库.jsonl
        let solve = {|item| 'A' } | cx study stream-export --output $dest
        let q = {
            type: single_choice
            text: Q
            options: [
                {key: A, text: first}
                {key: B, text: second}
            ]
        }
        let frame = {
            questions: [$q]
            page: Q
            pages: [Q]
        }
        let pending = study_browser solve-popup $frame $c $solve
        let deferred = not ($dest | path exists)
        study_browser finish-popup $pending {clicked: true results: [{status: submitted correct_answer: B is_correct: false analysis: explanation}]}
        let again = study_browser solve-popup $frame $c $solve
        study_browser finish-popup $again {clicked: true results: [{status: unconfirmed}]}
        let skip = cx study stream-export {|item| null} --output $dest
        study_browser finish-popup (study_browser solve-popup $frame $c $skip) {}
        let rows = open -r $dest | lines | each { from json }
        ($deferred and ($rows | length) == 3 and $rows.0.correct_answer == [B] and $rows.0.answer == [A]
            and $rows.0.correct_answer_source == 'platform' and $rows.0.is_correct == false and $rows.0.status == 'graded'
            and $rows.1.status == 'unconfirmed' and $rows.1.is_correct? == null and $rows.1.correct_answer? == null
            and $rows.2.status == 'not_submitted' and $rows.2.answer? == null and 'event' not-in $rows.0)
    }
    'study export homework': {||
        $env.CX_FIXTURE_HOMEWORK = 'bank'
        let w = cx homework --quick | first
        let rows = $w | cx study export homework --collect
        (($rows | length) == 2 and $rows == ([$w $w] | cx study export --collect))
    }
    'study export course': {||
        $env.CX_FIXTURE_HOMEWORK = 'scopes'
        let rows = cx courses | first | cx study export course --collect
        (($rows | length) == 4 and $rows == (cx courses | first | cx study export --collect))
    }
    'study export chapter': {||
        $env.CX_FIXTURE_HOMEWORK = 'scopes'
        let rows = $c | cx course chapters --quick | first | cx study export chapter --collect
        let empty = $ch | update chapter_id blank | cx study export --collect
        (($rows | length) == 2 and $rows.0.source == 'quiz' and $rows.0.answer_source == 'platform'
            and $rows == ($ch | cx study export --collect) and ($empty | is-empty))
    }
    'study export task': {||
        $env.CX_FIXTURE_HOMEWORK = 'scopes'
        let tasks = $c | cx course tasks --collect
        let rows = $tasks | cx study export task --collect
        (($rows | length) == 2 and $rows == ($tasks | cx study export --collect)
            and ($tasks | where kind == video | cx study export | is-empty))
    }
    'study export quiz': {||
        $env.CX_FIXTURE_HOMEWORK = 'scopes'
        let q = $ch | cx chapter quizzes | first
        let rows = $q | cx study export quiz --collect
        let out = $dir | path join quiz.jsonl
        let one = [$q $ch] | cx study export --output $out | first
        (($rows | length) == 2 and $one == $rows.0 and (open -r $out | lines | length) == 1
            and $rows == ([$q $ch] | cx study export --collect)
            and ($q | update work_id '999' | cx study export | is-empty))
    }
    'study export': {||
        $env.CX_FIXTURE_HOMEWORK = 'bank'
        let file = $dir | path join history.jsonl
        let rows = $c | cx study export --output $file --collect
        (($rows | length) == 2 and $rows.0.correct_answer == [B] and $rows.0.answer == [A]
            and $rows.0.question.type == 'single_choice' and $rows.0.question.options.0.key == 'A'
            and $rows.0.status == 'graded' and $rows.0.is_correct? == null
            and $rows.1.correct_answer? == null and ($rows.0.ctx.questions | length) == 2
            and (open -r $file | lines | length) == 2)
    }
    'study plan': {||
        let s = $c | cx study plan | describe --no-collect
        let rows = $c | cx study plan --collect
        ($s == 'stream') and (($rows | length) == 2) and (
            $rows.0.job_id == 'A' and $rows.0.action == 'skip' and $rows.0.completed == true
        ) and (
            $rows.1.job_id == 'B' and $rows.1.action == 'skip' and $rows.1.kind == 'quiz' and $rows.1.completed == false
        )
    }
    'extract wrong': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let rec = {
            question_items: [
                {text: 'Q1', score: 3, max_score: 5}
                {text: 'Q2', score: 5, max_score: 5}
                {text: 'Q3', score: null, max_score: 5}
                {
                    text: 'Q4'
                    score: 0
                    max_score: 5
                    score_visible: false
                }
                {text: 'Q5', is_correct: false}
            ]
        }
        let w = $rec | cx extract wrong
        ($w | get text) == ['Q1' 'Q5']
    }
}
