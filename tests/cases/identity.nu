let identity_checks = {
    'whoami distinct identifiers': {||
        $env.CX_FIXTURE_ALLOW_COOKIE = true
        let s = {
            cookie: '_uid=__PAD__'
            name: '__AUTHOR_A__'
            school: '__AUTHOR_B__'
            uid: '0__PAD__'
            puid: '__PUID__'
        }
        let a = cx whoami --session $s
        let b = cx whoami --session {cookie: 'foo=bar' name: '__AUTHOR_A__' school: '__AUTHOR_B__'}
        $env.CX_FIXTURE_ALLOW_COOKIE = null
        (
        $a.uid == '__PAD__' and $a.puid == '__PUID__' and ($a.uid != $a.puid) and
        $b.uid == '__PROFILE__' and $b.puid == '__ACCOUNT__'
        )
    }
    'privacy equal length redaction': {||
        let s = {
            cookie: '_uid=__ALT__'
            name: '__SHORT__'
            school: '__SCHOOL__'
            uid: '__PAD__'
            puid: '__PUID__'
        }
        let x = cx session --session $s --redact
        $x.name == '**' and $x.school == '****' and $x.cookie == '_uid=***' and $x.uid == '***' and $x.puid == '****'
    }
    'detail variants': {||
        let j = cx note detail --url $"($base)/detail-json" --collect
        let p = try {
            cx group detail --url $"($base)/detail-permission" --collect | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_PERMISSION_DENIED'
        }
        let s = try {
            cx message detail --url $"($base)/detail-shell" --collect | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_PARSE_ERROR'
        }
        $j.title == 'JSON 详情' and $j.content == 'JSON 正文' and $p and $s
    }
    'favorites filter and same names': {||
        let ext = {
            content: ({title: 'Fav', summary: 'S'} | to json -r)
        } | to json -r
        let rows = {
            list: [
                {
                    id: 1
                    name: 'Same'
                    type: 100000001
                    extinfo: $ext
                }
                {
                    id: 2
                    name: 'Same'
                    type: 100000001
                    extinfo: $ext
                }
                {id: 3, name: 'Plain', type: 1}
                {id: 4, name: 'Folder', isFolder: true}
            ]
        } | cx parse favorites
        (
        ($rows | length) == 2 and ($rows | get id) == ['1' '2'] and ($rows | get name) == ['Same' 'Same'] and
        ({list: []} | cx parse favorites | length) == 0
        )
    }
    'drive same names and empty': {||
        let rows = {
            list: [
                {
                    id: 1
                    name: 'Same'
                    isFolder: 1
                    size: 0
                }
                {
                    id: 2
                    name: 'Same'
                    isfile: 1
                    objectId: 'o'
                    size: 0
                    downloadUrl: 'https://example.invalid/f'
                }
            ]
        } | cx parse drive --base 'https://example.invalid'
        (
        ($rows | get kind) == ['folder' 'file'] and ($rows | get file_id) == ['1' '2'] and ($rows | get name) == ['Same' 'Same'] and $rows.1.size == 0b and
        ({list: []} | cx parse drive | length) == 0
        )
    }
    'no requests while building stream': {||
        $env.CX_FIXTURE_NO_REQUESTS = true
        let a = cx homework --all | describe --no-collect
        let b = [
            {url: $"($base)/work-detail"}
        ] | cx homework detail --format markdown | describe --no-collect
        let c = [$ch] | cx chapter content --format markdown | describe --no-collect
        let d = cx notices --all | describe --no-collect
        let e = cx courses | describe --no-collect
        $env.CX_FIXTURE_NO_REQUESTS = null
        $a == 'stream' and $b == 'stream' and $c == 'stream' and $d == 'stream' and $e == 'stream'
    }
    'privacy cleanup keeps zero false and empty list': {||
        let note = {
            msg: {
                list: [
                    {
                        cid: '1'
                        title: 'N'
                        content: ''
                        count: 0
                        top: false
                        note: {
                            empty: null
                            zero: 0
                            flag: false
                            items: []
                        }
                    }
                ]
            }
        } | cx parse notes | first
        (
        $note.count == 0 and $note.pinned == false and 'text' not-in $note and
        $note.raw.note.empty == null and $note.raw.note.zero == 0 and $note.raw.note.flag == false and
        ($note.raw.note.items | length) == 0
        )
    }
}
