let navigation_checks = {
    'all detail entry variants': {||
        let a = cx exam detail --url $"($base)/detail-json" --collect
        let b = cx note detail --url $"($base)/detail-json" --collect
        let c = cx notice detail --url $"($base)/detail-json" --collect
        let d = cx discussion detail --url $"($base)/detail-json" --collect
        let e = cx group detail --url $"($base)/detail-json" --collect
        let f = cx favorite detail --url $"($base)/detail-json" --collect
        let g = cx message detail --url $"($base)/detail-json" --collect
        let h = cx drive detail --url $"($base)/detail-json" --collect
        let rows = [
            $a
            $b
            $c
            $d
            $e
            $f
            $g
            $h
        ]
        let json_ok = $rows | all {|x| $x.title == 'JSON 详情' and $x.content == 'JSON 正文'}
        let perm = try {
            cx exam detail --url $"($base)/detail-permission" --collect | ignore
            false
        } catch {|err|
            $err.msg =~ 'CX_PERMISSION_DENIED'
        }
        let shell = try {
            cx drive detail --url $"($base)/detail-shell" --collect | ignore
            false
        } catch {|err|
            $err.msg =~ 'CX_PARSE_ERROR'
        }
        $json_ok and $perm and $shell
    }
    'portal drive folders and pagination': {||
        let all = cx drive --all --collect
        let child = cx drive --folder f1 --collect
        let empty = cx drive --folder f2 --collect
        let fav = cx favorites --folder fav --collect
        (
        ($all | length) == 62 and (($all | where name == 'Same') | get kind) == ['folder' 'file'] and
        (($all | get file_id) | uniq | length) == 62 and ($all | last | get name) == 'PageTwo' and
        ($child | length) == 1 and $child.0.name == 'Child' and $child.0.size == 0b and ($child.0 | get file_id) == '21' and
        ($empty | length) == 0 and
        ($fav | length) == 1 and $fav.0.name == 'Marked' and $fav.0.text == 'FavText'
        )
    }
    'portal groups folders and empty': {||
        let root = cx groups --collect
        let child = cx groups --folder f1 --collect
        let empty = cx groups --folder f2 --collect
        (
        ($root | get kind) == ['folder' 'folder' 'group'] and ($root | get name) == ['Same' 'Same' 'Same'] and
        (($root | get id) | uniq | length) == 3 and
        ($child | get kind) == ['folder' 'group'] and ($child | get name) == ['ChildFolder' 'ChildGroup'] and
        ($empty | length) == 0
        )
    }
    'folders same names and empty': {||
        let rows = '<div data-folderid="01" title="Same"></div><div data-folderid="02" title="Same"></div>' | cx parse folders
        (
        ($rows | get folder_id) == ['01' '02'] and ($rows | get name) == ['Same' 'Same'] and
        ('' | cx parse folders | length) == 0
        )
    }
    'pagination first take and full': {||
        let url = $"($base)/notices-test?mode=same"
        $env.CX_FIXTURE_FIRST_ONLY = true
        let one = cx notices --url $url --all | first
        let two = cx notices --url $url --all | take 1 | collect
        let failed = try {
            cx notices --url $url --all | collect | ignore
            false
        } catch {|e|
            $e.msg =~ 'Unexpected second request'
        }
        $env.CX_FIXTURE_FIRST_ONLY = null
        let same = cx notices --url $url --all | collect
        let dup = try {
            cx notices --url $"($base)/notices-test?mode=dup" --all | collect | ignore
            false
        } catch {|e|
            $e.msg =~ '重复的分页游标'
        }
        let last = cx notices --url $"($base)/notices-test?mode=last" --all | collect
        let empty = cx notices --url $"($base)/notices-test?mode=empty" --all | collect
        (
        $one.name == 'Same' and ($two | length) == 1 and $failed and
        ($same | length) == 2 and ($same | get name) == ['Same' 'Same'] and
        $dup and ($last | length) == 1 and $last.0.name == 'Only' and ($empty | length) == 0
        )
    }
    'lesson cross-course card isolation': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let cards = [
            {
                course_name: 'CourseA'
                chapter_id: '1'
                card_index: 0
                text: 'Alpha'
                attachments: []
            }
            {
                course_name: 'CourseB'
                chapter_id: '1'
                card_index: 0
                text: 'Beta'
                attachments: []
            }
        ]
        let out = $cards | cx chapter content --collect
        ($out | length) == 2 and $out.0.course_name == 'CourseA' and $out.1.course_name == 'CourseB'
    }
    'detail no-input errors cleanly': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let e1 = try {
            cx homework detail --collect | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_' or ($e.msg | is-not-empty)
        }
        let e2 = try {
            cx note detail --collect | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_' or ($e.msg | is-not-empty)
        }
        $e1 and $e2
    }
    'homework detail piped record without url flag': {||
        let rec = {url: $"($base)/work-detail"}
        let s = $rec | cx homework detail
        let c = $rec | cx homework detail --collect
        ($s | describe --no-collect) =~ '^record' and ($s.questions? | is-not-empty) and ($c.questions? | is-not-empty) and ($s.questions | length) == ($c.questions | length)
    }
}
