let pagination_checks = {
    'discussion replies permission propagates': {||
        try {
            cx discussion replies --url $"($base)/detail-permission" --collect | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_PERMISSION_DENIED'
        }
    }
    'notices end with status only': {||
        $env.CX_FIXTURE_NOTICE_TAIL = true
        let rows = cx notices --all --collect
        let bad = try {
            '{"status":false}' | cx parse notices
            false
        } catch {|e|
            $e.msg =~ 'CX_PARSE_ERROR'
        }
        ($rows | get name) == [First Second] and $bad
    }
    'course assessment keeps going when a course lacks the entry': {||
        $env.CX_FIXTURE_GRADES = 'ok'
        let plain = {
            course_id: '004'
            class_id: '005'
            cpi: '3'
            url: $"($base)/mycourse/stu-plain"
        }
        let rows = [$plain $c] | cx course assessment --collect
        let single = try {
            $plain | cx course assessment --collect
            false
        } catch {|e|
            $e.msg =~ 'CX_UNSUPPORTED'
        }
        ($rows | length) == 2 and $rows.0.error == 'CX_UNSUPPORTED' and $rows.0.course_id == '004' and $rows.1.overall_visible == true and $single
    }
    'course assessment hidden score not inferred': {||
        $env.CX_FIXTURE_GRADES = 'ok'
        $env.CX_FIXTURE_SCORE_HIDDEN = false
        let visible = $c | cx course assessment
        $env.CX_FIXTURE_SCORE_HIDDEN = true
        let hidden = $c | cx course assessment
        $visible.overall_visible == true and $visible.overall_score == 91.5 and $visible.finish_percent == 80.0 and $hidden.overall_visible == false and ($hidden.overall_score? == null) and ($hidden.weights? == null)
    }
    'favorites uses userFavoriteDir': {||
        $env.CX_FIXTURE_FAV_DIR = 'fav_root_1'
        let rows = cx favorites --collect
        ($rows | length) == 1 and $rows.0.id == '901' and $rows.0.name == '收藏条目'
    }
    'drive tree cycle guard and search': {||
        let tree = cx drive tree --folder loop --collect
        let found = cx drive search 'cycledoc' --folder loop --kind file --collect
        ($tree | length) == 2 and ($found | length) == 1 and $found.0.name == 'CycleDoc.pdf'
    }
}
