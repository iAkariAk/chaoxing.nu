let calendar_checks = {
    'calendar fold and escape': {||
        let title = 1..33 | each { '课' } | str join
        let r = {
            date: '2026-01-01'
            name: $title
            room: "A\r\nB"
            start_time: '8:05'
            end_time: '10:05'
        }
        let out = $r | cx calendar export
        let unfolded = $out | str replace -a ((char crlf) + ' ') ''
        (($out | lines | all {|l| ($l | str length -b) <= 75 }) and ($unfolded | str contains ('SUMMARY:' + $title)) and
         ($unfolded | str contains 'LOCATION:A\nB') and ($unfolded | str contains 'DTSTART:20260101T080500'))
    }
    'calendar year boundary': {||
        let r = {
            day: 4
            date: '1/1'
            name: Demo
            start_time: '08:30'
            end_time: '09:00'
        }
        let out = $r | cx calendar export --week-start 2025-12-29
        $out | str contains 'DTSTART:20260101T083000'
    }
    'calendar rejects conflicting dates and times': {||
        let r = {
            day: 1
            name: Demo
            start_time: '8:00'
            end_time: '9:00'
        }
        [
            {date: '1/6'}
            {start_time: '9:30'}
            {end_time: '9:61'}
            {day: 0}
        ] | all {|bad|
            try { $r | merge $bad | cx calendar export --week-start 2026-01-05 | ignore; false } catch {|e| $e.msg =~ 'CX_PARSE_ERROR'}
        }
    }
}
