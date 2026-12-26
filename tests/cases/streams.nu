let streams_checks = {
    'lazy chained input': {||
        let missing = {chapter_id: unknown}
        let downstream = $missing | cx chapter cards | cx chapter content | describe --no-collect
        let chapters = cx courses | cx course chapters --quick | first
        let videos = cx resource metadata obj | cx video
        $downstream == 'stream' and $chapters.chapter_id == '12' and ($videos | describe --no-collect) =~ '^record' and $videos.duration == 92sec
    }
    'api streams into parsers': {||
        let courses = cx api courses | cx parse courses
        let chapters = cx api chapters $c --full | cx parse chapters
        let object = cx api object obj | cx parse object
        $courses.0.name == 'Algebra' and $chapters.0.children.0.name == 'Lesson' and ($object | describe --no-collect) =~ '^record' and $object.duration == 92sec
    }
    'full stream chain': {||
        let stream = cx courses | cx course chapters --quick | cx chapter cards | cx chapter attachments | describe --no-collect
        let material = $c | cx course materials --recursive --all | first
        $stream == 'stream' and $material.kind == 'folder'
    }
    'lazy enriched homework': {||
        $env.CX_FIXTURE_FIRST_ONLY = true
        (cx homework --all | first).work_id == '040'
    }
    'lazy raw and full pagination': {||
        $env.CX_FIXTURE_FIRST_ONLY = true
        let raw = cx notices --all --raw | first
        let full = cx homework --all --full | first
        $raw =~ 'notices' and $full.status == 200
    }
    'lazy once': {||
        let kind = cx whoami | describe --no-collect
        let me = cx whoami --redact
        $kind =~ '^record' and ($me | describe --no-collect) =~ '^record' and $me.name == '***' and $me.uid == '****'
    }
    'lazy text and raw': {||
        let text = $ch | cx chapter content --format text | first
        let raw = cx api courses | first
        let data = cx api courses --full | first
        $text =~ 'Lecture' and $raw =~ 'course-cover' and $raw == $data.body
    }
    'lazy scalar commands': {||
        let m = 'obj' | cx video
        let p = $c | cx course progress
        let status = cx session check
        ($m | describe --no-collect) =~ '^record' and $m.duration == 92sec and ($p | describe --no-collect) =~ '^record' and $p.unfinished == 1 and ($status | describe --no-collect) =~ '^record' and $status.logged_in
    }
    'lazy homework': {||
        $env.CX_FIXTURE_FIRST_ONLY = true
        let row = cx homework --all --quick | first
        $row.name == 'Report'
    }
    'lazy cursor': {||
        $env.CX_FIXTURE_FIRST_ONLY = true
        (cx notices --all --redact | first).unread
    }
    'lazy cards': {||
        $env.CX_FIXTURE_FIRST_ONLY = true
        let row = $ch | cx chapter cards | first
        let attachment = [$ch] | cx chapter cards | cx chapter attachments | first
        $row.card_index == 0 and 'card_count' not-in $row and $attachment.kind == 'video'
    }
    'page error propagates': {||
        $env.CX_FIXTURE_FIRST_ONLY = true
        try {
            cx homework --all --quick | ignore
            false
        } catch {|e|
            $e.msg =~ 'Unexpected second request'
        }
    }
    'all homework pages': {|| (cx homework --all --quick | length) == 2 and (cx homework --all --quick --raw | length) == 2 }
    'typed sparse results': {||
        let link = cx course from-url 'https://example.invalid/'
        let course = '<h1>Title</h1>' | cx parse course
        let card = '<div class="ans-cc"></div>' | cx parse cards
        let attachments = {
            attachments: [
                {type: image}
            ]
        } | cx parse attachments
        'course_id' not-in $link and 'chapter_id' not-in $course and 'text' not-in $card and 'job_id' not-in $attachments.0
    }
    'typed card output variants': {||
        let single = $ch | cx chapter cards --index 0
        let full = $ch | cx chapter cards --full
        let pages = $full | cx parse cards
        let lesson = $pages | cx chapter content --collect
        'card_count' not-in $single.0 and $full.0.status == 200 and ($lesson | length) == 1 and $lesson.0.cards.index == [0 1]
    }
    'typed media results': {||
        let video = 'obj' | cx video --collect
        let object = cx api object obj | cx parse object
        let doc = 'sheet' | cx document --collect
        $video.resolution != null and $object.downloadable and $object.raw != null and ($doc.pages | length) == 2
    }
}
