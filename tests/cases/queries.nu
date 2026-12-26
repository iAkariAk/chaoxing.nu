let queries_checks = {
    'detail permission and unknown': {||
        let denied = try {
            {code: 403} | cx parse detail group | ignore
            false
        } catch {|e|
            ($e | cx error info).code == 'CX_PERMISSION_DENIED'
        }
        let unknown = try {
            {success: true} | cx parse detail favorite | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_PARSE_ERROR'
        }
        $denied and $unknown
    }
    'message latest no requests': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let m = {
            text: Demo
            raw: {
                meta: {
                    payload: {
                        bodies: [
                            {msg: Demo}
                            {msg: Second}
                        ]
                    }
                }
            }
        }
        let result = $m | cx message detail --collect
        ($result.bodies | length) == 2 and $result.text == 'Demo'
    }
    'todo and history stop early': {||
        let s = $env.CX_SESSION | upsert endpoints {homework: $"($base)/todo" exams: 'invalid'}
        let a = cx todo --session $s | first
        let b = [1 2] | each {|n| if $n == 2 { error make {msg: 'early'} }; $c } | cx course history | first
        $a.name == 'Open' and $b.job_id == 'A'
    }
    'schedule empty week': {||
        $env.CX_EMPTY_WEEK = true
        (cx schedule next --at 2026-01-05T07:00:00Z | get name) == 'Demo'
    }
    'schedule following week': {|| (cx schedule next --at 2026-01-11T12:00:00Z | get name) == 'Demo' and (cx schedule today --at 2026-01-11T12:00:00Z | is-empty) }
    'search literal and empty keyword': {||
        let bad = try {
            cx search '  ' | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_UNSUPPORTED'
        }
        $bad and (cx search '.*' --only courses | is-empty) and (cx search 'body' --only notes | get 0.matched_fields) == [text]
    }
    'search stop at first match': {||
        let s = $env.CX_SESSION | upsert endpoints {homework: 'invalid'}
        let a = cx search ALG --session $s | first
        let b = [1 2] | each {|i| if $i == 2 { error make {msg: 'early'} }; $c } | cx course search Lesson | first
        $a.search_source == 'courses' and $b.search_source == 'chapters'
    }
    'teachers expand rows': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let rows = [
            {
                teachers: ['__FIRST__' '__SECOND__' '__FIRST__']
            }
            {teacher: '__TUTOR__'}
        ]
        ($rows | cx course teachers | get teacher) == ['__FIRST__' '__SECOND__' '__TUTOR__']
    }
}
