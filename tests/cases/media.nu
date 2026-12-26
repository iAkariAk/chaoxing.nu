let media_checks = {
    'content linked image and merged table': {||
        let page = '<div class="ans-cc"><p><a href="/img"><img src="/pic.png" alt="P"></a></p><table><tr><th colspan="2" onclick="bad()">H</th></tr><tr><td rowspan="2">A</td><td>B</td></tr></table></div>' | cx parse cards
        let md = $page | cx chapter content --collect --format markdown
        let html = $page | cx chapter content --collect --format html
        let data = $page | cx chapter content --collect --format json | from json
        (
        ($md | str contains '](<https://mooc1.chaoxing.com/img>)') and
        ($md | str contains '![P](<https://mooc1.chaoxing.com/pic.png>)') and
        ($md | str contains 'colspan="2"') and ($md | str contains 'rowspan="2"') and
        ($md !~ 'onclick|bad\(\)') and ($html !~ 'onclick|bad\(\)') and
        ($data.cards.0.blocks.1.rows.1 == ['A' 'B'])
        )
    }
    'attachment downloadable': {||
        let a = {
            attachments: [
                {
                    type: pdf
                    property: {objectid: obj}
                }
            ]
        } | cx parse attachments | first
        let b = {
            attachments: [
                {
                    type: pdf
                    property: {objectid: obj, url: 'https://example.invalid/f'}
                }
            ]
        } | cx parse attachments | first
        (not $a.downloadable) and $b.downloadable and $b.href == 'https://example.invalid/f'
    }
    'media metadata and document pages': {||
        let raw = {
            objectid: 'v'
            filename: 'V.mp4'
            duration: 125
            size: 2048
            width: 1920
            height: 1080
            http: 'https://example.invalid/a.mp4'
            hls: 'https://example.invalid/a.m3u8'
            download: 'https://example.invalid/d.mp4'
            screenshot: 'https://example.invalid/c.png'
            subtitles: [
                {url: 'https://example.invalid/s.vtt', language: 'zh'}
                'https://example.invalid/e.srt'
            ]
            sources: [
                {quality: '720p', url: 'https://example.invalid/720.mp4'}
            ]
        }
        let v = {
            raw: $raw
            download_url: 'https://example.invalid/d.mp4'
            duration: 125sec
            size: 2048b
        } | cx video --collect
        let doc = {
            raw: {
                filename: 'D.pdf'
                pageCount: 2
                pages: ['p1.png' 'p2.png']
                preview: 'https://example.invalid/preview'
                download: 'https://example.invalid/orig'
            }
            download_url: 'https://example.invalid/orig'
        } | cx document --collect
        (
        $v.duration == 125sec and $v.size == 2048b and $v.resolution == {width: 1920 height: 1080} and
        (($v.sources | get quality) | any {|q| $q == '720p'}) and
        (($v.subtitles | get number) == [1 2]) and $v.subtitles.0.language == 'zh' and $v.cover == 'https://example.invalid/c.png' and
        $doc.original_url == 'https://example.invalid/orig' and $doc.preview_url == 'https://example.invalid/preview' and
        ($doc.original_url != $doc.preview_url) and ($doc.pages | get number) == [1 2] and ($doc.pages | get url) == ['p1.png' 'p2.png']
        )
    }
}
