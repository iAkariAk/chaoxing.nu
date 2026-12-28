let cards_checks = {
    'automatic traversal stops exactly at end marker': {||
        let counter = $dir | path join (random uuid)
        $env.CX_FIXTURE_CARD_COUNTER = $counter
        let cards = $ch | cx chapter cards --collect
        let after = open -r $counter | str length
        let brief = $c | cx course resources --quick --source chapter --collect
        let total = open -r $counter | str length
        $cards.card_index == [0 1] and $after == 3 and $total == 6 and ($brief | length) == 1
    }
    'resource projection equals full attachments': {||
        let chapters = $c | cx course chapters --quick --collect
        let reference = $chapters | cx chapter attachments --collect | where {|row| $row.object_id? != null }
        let optimized = $c | cx course resources --quick --source chapter --collect
        $reference == $optimized
    }
    'card cache bypass preserves prior entry': {||
        let counter = $dir | path join (random uuid)
        $env.CX_FIXTURE_OLD_ROUTE = $counter
        let chapter = $ch | update course_id bypass
        $chapter | cx chapter cards --pool --index 0 | ignore
        $chapter | cx chapter cards --pool --no-cache --index 0 | ignore
        with-env {CX_CACHE: false} { $chapter | cx chapter attachments --pool --index 0 | ignore }
        $chapter | cx chapter cards --pool --index 0 | ignore
        $chapter | cx chapter cards --pool --refresh | ignore
        (open -r $counter) == 'xxxx' and (cx config).cache
    }
    'explicit card indexes stop after first requested page': {||
        $env.CX_FIXTURE_FIRST_ONLY = true
        let first = $ch | cx chapter cards --indexes [0 1 2] | first
        $first.card_index == 0
    }
    'explicit card indexes preserve order in parallel': {||
        $env.CX_THREAD = 3
        let results = $ch | cx chapter cards --indexes [2 1 0 1] --raw --collect
        ($results | length) == 3 and $results.0 =~ 'mArg = \$mArg' and $results.1 =~ 'beta' and $results.2 =~ 'alpha'
    }
    'legacy cards reuse route and preserve manual pool scope': {||
        let counter = $dir | path join (random uuid)
        $env.CX_FIXTURE_OLD_ROUTE = $counter
        let chapter = $ch | update course_id legacy
        let first = $chapter | cx chapter cards --pool | get card_index
        let second = $chapter | cx chapter cards --pool --indexes [1 0 1] --collect
        let other = $chapter | update class_id other | cx chapter cards --pool --index 0 | length
        $first == [0 1] and $second.card_index == [1 0] and $other == 1 and (open -r $counter) == 'xx' and $env.CX_INTERNAL_POOL? == null
    }
    'numeric identifiers in raw JSON': {||
        let s = {
            cookie: '_uid=__NUMERIC__'
            extra: '{"uid":__NUMERIC__,"puid":__OTHER__,"count":0,"active":false}'
        }
        let x = cx session --session $s --redact
        let parsed = $x.extra | from json
        $parsed.uid == '******' and $parsed.puid == '******' and $parsed.count == 0 and not $parsed.active and $x.cookie == '_uid=******'
    }
    'valid blank card': {||
        let cards = $ch | upsert chapter_id blank | cx chapter cards --collect
        $cards.0.card_count == 2 and ($cards.0.attachments | is-empty) and $cards.1.card_index == 1
    }
    'unknown card template': {||
        try {
            $ch | upsert chapter_id unknown | cx chapter cards | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_PARSE_ERROR'
        }
    }
    'repeated card': {||
        try {
            $ch | upsert chapter_id repeat | cx chapter cards | ignore
            false
        } catch {|e|
            $e.msg =~ '重复卡片'
        }
    }
    'card end marker': {||
        try {
            $ch | cx chapter cards --index 2 | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_NOT_FOUND'
        }
    }
    'image alt and url': {||
        let row = '<div class="ans-cc"><img alt="Drawing" mid="sample" data-original="/im.png"></div><script>mArg = {"attachments":[{"property":{"module":"insertimage","mid":"sample"}}]};</script>' | cx parse attachments | first
        $row.name == 'Drawing' and $row.href == 'https://mooc1.chaoxing.com/im.png' and 'name_fallback' not-in $row
    }
    'whoami profile fallback': {||
        let me = cx whoami
        let masked = cx whoami --redact
        ($me | describe --no-collect) =~ '^record' and ($masked | describe --no-collect) =~ '^record' and $me.name == '__PERSON__' and $me.school == '__SCHOOL__' and $masked.name == '***' and $masked.school == '****' and $masked.uid == '****' and $masked.puid == '****'
    }
    'redacted raw teacher': {||
        let raw = cx api courses --collect --redact | to json -r
        ($raw | str contains '*****') and not ($raw | str contains '__TUTOR__')
    }
    'redacted nested values': {||
        let input = {
            msg: {
                list: [
                    {
                        title: '公告'
                        content: '__SHORT__在__SCHOOL__'
                        createrName: '__SHORT__'
                        schoolName: '__SCHOOL__'
                        items: [1 null false]
                    }
                ]
            }
        }
        let item = $input | cx parse notes --redact | first
        $item.name == '公告' and $item.author == '**' and $item.raw.schoolName == '****' and $item.text == '**在****' and $item.raw.items == [1 null false]
    }
    'redacted explicit session': {||
        let s = {cookie: '_uid=__ACCOUNT__', name: '__SHORT__', school: '__CAMPUS__'}
        let x = cx session --session $s --redact
        $x.name == '**' and $x.school == '***' and $s.name == '__SHORT__'
    }
    'text extension': {||
        let a = '<div class="ans-cc">Version 1.2</div>' | cx parse attachments | first
        $a.kind == 'text' and 'extension' not-in $a
    }
    'multiple raw cards': {||
        let chapter = $c | cx course chapters --require-tasks | first
        let pages = $chapter | cx chapter cards --indexes [1 0] --full
        let parsed = $pages | cx parse cards
        let rows = $pages | cx parse attachments --chapter $chapter
        ($parsed | get card_index) == [1 0] and ($rows | get card_index) == [1 0] and ($rows | get completed) == [false true]
    }
    'paged task report': {||
        let tasks = $c | cx course tasks
        ($tasks | get job_id) == [A B] and ($tasks | get completed) == [true false] and ($tasks | get parent_id) == ['10' '10']
    }
    'report precedence': {||
        let chapter = $c | cx course chapters --require-tasks | first
        let rows = {
            attachments: [
                {jobid: B, isPassed: true}
                {
                    property: {_jobid: A}
                }
                {
                    property: {_jobid: ordinary}
                    isPassed: true
                }
            ]
        } | cx parse attachments --chapter $chapter
        $rows.0.completed == false and $rows.0.status_conflict and $rows.1.completed == true and 'job_id' not-in $rows.2 and 'completed' not-in $rows.2
    }
    'task flags': {||
        let rows = {
            attachments: [
                {jobid: '0'}
                {jobid: X, isPassed: 'false'}
                {jobid: Y, isPassed: 'unknown'}
            ]
        } | cx parse attachments
        not $rows.0.is_job and $rows.1.completed == false and 'completed' not-in $rows.2
    }
    'multiple indexes': {||
        let cards = $ch | cx chapter cards --indexes [1 0 1]
        ($cards | get card_index) == [1 0] and ($cards | cx chapter attachments | get job_id) == [B A]
    }
    'automatic count': {|| ($ch | cx chapter cards --collect | get card_count) == [2 2] }
    'explicit parent': {||
        let rows = '<div class="chapter_item" id="cur11"><span class="catalog_sbar">1.1</span></div><div class="chapter_item" id="cur12" data-parent-id="10"><span class="catalog_sbar">1.1.1</span></div>' | cx parse chapters | get 0.children
        $rows.1.parent_id == '10' and $rows.1.parent_source == 'html'
    }
    'nested rich text': {||
        let card = '<div class="ans-cc"><div class="ans-cc"><p>A<b>B</b>C<br>D</p><img data-original="/image"><a href="/more">E</a><script>bad()</script></div></div>' | cx parse cards
        ($card.text | lines) == [ABC D E] and ($card.images | length) == 1 and ($card.links | length) == 1 and ($card.rich_html | str contains '<b>B</b>')
    }
    'text only card': {||
        let h = '<div class="ans-cc"><p>Intro</p></div><script>mArg = {"attachments":[]};</script>'
        let row = $h | cx parse attachments | first
        $row.kind == 'text' and $row.text == 'Intro' and 'size' not-in $row
    }
    'mixed card': {||
        let h = '<div class="ans-cc"><a href="https://example.org/">More</a></div><script>mArg = {"attachments":[{"property":{"module":"insertimage","objectid":"sample","size":"42"}}]};</script>'
        let card = $h | cx parse cards
        let rows = $card | cx parse attachments
        $card.text == 'More' and ($card.links | length) == 1 and ($rows | length) == 1 and $rows.0.kind == 'image' and $rows.0.size == 42b
    }
    'empty card': {||
        let card = '<div class="ans-cc"></div><script>mArg = "";</script>' | cx parse cards
        ($card.attachments | is-empty) and 'text' not-in $card
    }
}
