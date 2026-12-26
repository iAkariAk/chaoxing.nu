# 只读抽查。只输出命令名、字段名、计数与预定义错误分类。
# 从项目根目录运行 nu tests/readonly.nu，禁止开启请求调试。
use ../cx

def coverage [rows, keys] {
    $keys | reduce -f {rows: ($rows | length)} {|key summary|
        $summary | upsert $key ($rows | where {|r| ($r | get -o $key | is-not-empty) } | length)
    }
}

def check [label, handler] {
    try {
        let counts = do $handler
        print ([$label $counts] | to nuon)
    } catch {|e|
        let code = $e.msg | parse -r '(?<code>CX_(?:AUTH_EXPIRED|HTTP_ERROR|RATE_LIMITED|PERMISSION_DENIED|UNSUPPORTED|PARSE_ERROR|NOT_FOUND))' | get -o 0.code | default 'unconfirmed'
        print ([$label $code] | to nuon)
    }
}

def main [--whole-course] {
    try {
        open session.json | upsert debug false | reject -o endpoints | cx load
        let courses = cx courses
        check courses {||
            coverage $courses [
                name
                teacher
                course_id
                class_id
                status
                semester
                start_date
                end_date
            ]
        }
        check 'course folders' {|| coverage (cx course folders) [folder_id name] }
        let c = $courses | first
        check 'masked profile' {||
            let actual = cx whoami
            let hidden = cx whoami --redact
            let check = [name school uid puid] | all {|field|
                let value = $actual | get $field
                let masked = $hidden | get $field
                $masked =~ '^\*+$' and ($masked | str length -c) == ($value | str length -c)
            }
            {same_length_and_masked: $check}
        }
        if $whole_course {
            check 'all cards' {||
                let rows = $c | cx course chapters --require-tasks | where locked == false
                let before = $rows | each --flatten {get jobs}
                let cards = $rows | cx chapter cards --collect
                let groups = $cards | group-by chapter_id | values
                let sections = $groups | each {|pages|
                    let result = $pages | cx chapter content --collect | first
                    let blocks = $result.cards | each --flatten {get blocks}
                    {ordered: ($result.cards.index == ($pages | get card_index))
                     blocks: ($blocks | length)}
                }
                let items = $cards | cx chapter attachments
                let after = $c | cx course tasks
                {
                    chapters: ($rows | length)
                    with_cards: ($groups | length)
                    multiple: ($groups | where {|g| ($g | length) > 1} | length)
                    wrong_count: (
                        $groups
                        | where {|g| ($g | length) != $g.0.card_count}
                        | length
                    )
                    cards: (coverage $cards [card_id rich_html text images attachments])
                    content_blocks: ($sections.blocks | math sum)
                    ordered_sections: ($sections | where ordered == true | length)
                    items: (
                        coverage $items [
                            job_id
                            completed
                            object_id
                            size
                            href
                            work_id
                        ]
                    )
                    task_conflicts: ($items | where status_conflict == true | length)
                    same_tasks: (
                        (
                            $before
                            | select -o chapter_id job_id completed completed_at
                        ) == (
                            $after
                            | select -o chapter_id job_id completed completed_at
                        )
                    )
                }
            }
        }
        check course {||
            coverage [
                ($c | cx course)
            ] [name enc chapter_id class_id cpi]
        }
        check chapters {||
            let response = $c | cx api chapters --full
            let parsed = $response | cx parse chapters | each --flatten {get children}
            let expected = $response.body | query web -q '.chapter_item[id^="cur"],.chapter_item[onclick*="toOld"]' | length
            coverage $parsed [
                chapter_id
                number
                name
                total
                completed
                unfinished
            ] | insert source_rows $expected
        }
        check progress {||
            $c | cx course progress | select chapters locked reported unfinished
        }
        check 'task report' {||
            let rows = $c | cx course tasks
            coverage $rows [job_id chapter_id parent_id completed] | merge {
                unique_jobs: ($rows | uniq-by chapter_id job_id | length)
                pending: ($rows | where completed == false | length)
            }
        }
        check 'first cards' {||
            let sample = $courses | each --flatten {|course|
                $course | cx course chapters --quick | where locked == false | first 2 | each --flatten {|ch|
                    try { $ch | cx chapter cards --index 0 } catch {|e|
                        if $e.msg !~ 'CX_NOT_FOUND 卡片索引超出范围' { error make {msg: $e.msg} }
                        []
                    }
                }
            }
            let items = $sample | cx chapter attachments
            coverage $sample [chapter_id text links attachments] | merge {
                empty_cards: ($sample | where {|r| ($r.attachments | is-empty) and ($r.text? | is-empty) and ($r.links | is-empty)} | length)
                items: (coverage $items [kind name object_id size work_id])
                unknown_types: ($items | where kind == other | length)
            }
        }
        let files = $c | cx course materials
        check materials {||
            coverage $files [name kind data_id object_id size]
        }
        check 'resources (material only)' {||
            coverage ($c | cx course resources --source material) [name type extension size]
        }
        check 'resource metadata' {||
            let file = $files | where object_id? != null | first
            let raw = $file | cx api object
            let meta = $raw | cx parse object
            let live = $file | cx resource metadata
            let same = $meta.object_id == $file.object_id and $live.object_id == $file.object_id
            coverage [$meta] [name size duration download_url] | insert same_object $same
        }
        check homework {||
            let pages = cx homework --all --full
            let expected = $pages | each {|p| $p.body | query web -q '.bottomList li[data]' | length } | math sum
            let rows = cx homework --all
            let bad = $rows | where {|r| ($r.name | str contains '剩余') or (($r.status | is-not-empty) and ($r.name | str contains $r.status)) }
            coverage $rows [
                name
                url
                course_id
                work_id
                activity_id
                submitted
                status
                start_time
                deadline
                remaining
                score
            ] | merge {
                source_rows: $expected mixed_titles: ($bad | length)
                unique_links: ($rows | get url | uniq | length)
                estimates: ($rows | where deadline_estimated == true | length)
                matched: ($rows | where statistics_matched == true | length)
                invalid_times: ($rows | where {|r| $r.start_time? != null and $r.deadline? != null and $r.start_time > $r.deadline } | length)
            }
        }
        check exams {||
            coverage (cx exams) [
                name
                url
                exam_id
                course_id
                start_time
                deadline
                submitted
                score
            ]
        }
        check notices {||
            let r = cx notices --full --collect
            let n = $r | cx parse notices
            coverage $n [
                id
                name
                url
                text
                author
                unread
                published
            ] | insert source_rows (
                $r.body
                | from json
                | get notices.list
                | length
            )
        }
        check notes {||
            let rows = cx notes
            let dirs = $rows | where kind == notebook
            let with_items = $dirs | where count > 0
            let sample = if ($with_items | is-empty) {
                []
            } else {
                $with_items | first | cx notes
            }
            coverage $rows [name id url] | merge {notebooks: ($dirs | length) sample_notebook_rows: ($sample | length) reported_items: ($with_items | get -o 0.count)}
        }
        check 'recursive notes' {||
            coverage (cx notes --recursive --only-notes) [
                name
                id
                text
                parent_id
                published
                updated
            ]
        }
        check 'user profile' {||
            coverage [
                (cx user profile)
            ] [name uid school avatar]
        }
        check drive {||
            coverage (cx drive --all) [name file_id kind size]
        }
        check groups {|| coverage (cx groups) [name id url] }
        check schedule {||
            coverage (cx schedule) [
                name
                day
                room
                week
                start_time
                end_time
                teacher
            ]
        }
        check messages {||
            let before = cx messages --full --collect | cx parse messages
            let after = cx messages
            coverage $after [id unread text updated message_type] | insert same_unread (($before | select id unread) == ($after | select id unread))
        }
        check favorites {|| coverage (cx favorites --all) [name id url] }
        check discussions {|| coverage ($c | cx discussions) [id name text] }
        check grades {|| coverage ($c | cx grades) [name score] }
        check activities {|| coverage ($c | cx activities) [id name status] }
    } catch {
        print '只读检查中止，未输出响应或会话。'
        exit 1
    }
}
