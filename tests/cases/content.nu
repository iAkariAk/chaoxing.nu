let content_checks = {
    'content caption and breaks': {||
        let page = {
            rich_html: '<p>A<br/>B</p><table><caption>Title</caption><tr><td>C</td></tr></table>'
        }
        (
            $page
            | cx chapter content --collect --format text
            | lines
            | where $it != ''
        ) == [A B Title C]
    }
    'content rich text': {||
        let page = '<div class="ans-cc"><h2>Intro</h2><p>A<b>B</b> C<br>D<img alt="Pic" src="/i.png">E</p><p><a href="/x">Help</a></p></div>' | cx parse cards
        let md = $page | cx chapter content --collect --format markdown
        let text = $page | cx chapter content --collect --format text
        ($md | str starts-with '## Intro') and ($md | str contains 'A**B** C') and ($md | str contains '[Help](<https://mooc1.chaoxing.com/x>)') and ($text | lines | where $it != '') == [
            Intro
            'AB C'
            D
            '【图片 Pic】'
            E
            Help
        ]
    }
    'content tables and lists': {||
        let page = '<div class="ans-cc"><ol><li>First</li><li>Second</li></ol><table><tr><th>Name</th><th>Count</th></tr><tr><td>A</td><td>2</td></tr></table></div>' | cx parse cards
        let blocks = $page | cx chapter content --collect --format json | from json | get cards.0.blocks
        $blocks.0.items == [First Second] and $blocks.1.rows.1 == [A '2'] and ($blocks.1.markdown | str contains '| --- | --- |')
    }
    'content inert html': {||
        let src = '<div class="ans-cc"><p onclick="action()">A &amp; B</p><script>bad()</script><iframe src="/open"></iframe><a href="javascript:bad()">Text</a></div>'
        let h = $src | cx parse cards | cx chapter content --collect --format html
        ($h | str contains '<p>A &amp; B</p>') and $h !~ 'script|onclick|iframe|bad|/open'
    }
    'content card order': {||
        let pages = $ch | cx chapter cards --indexes [1 0]
        let result = $pages | cx chapter content --collect
        ($result | length) == 1 and $result.0.cards.index == [0 1] and $result.0.cards.0.blocks.2.name == 'Lecture.mp4'
    }
    'content mixed sections': {|| (
        [
            {chapter_id: A, rich_html: '<p>A</p>'}
            {chapter_id: B, rich_html: '<p>B</p>'}
        ]
        | cx chapter content --collect --format text
    ) == [A B] }
    'content redact': {||
        let page = {rich_html: '<p>__PERSON__ __SCHOOL__</p>'}
        let s = {name: '__PERSON__', school: '__SCHOOL__'}
        ($page | cx chapter content --collect --session $s --redact --format text) == '*** ****'
    }
    'content invalid format': {||
        try {
            $ch | cx chapter content --collect --format bad | ignore
            false
        } catch {
            true
        }
    }
}
