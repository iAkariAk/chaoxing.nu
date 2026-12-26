let privacy_checks = {
    'nested UID and PUID': {||
        let data = {
            msg: {
                list: [
                    {
                        title: 'Note'
                        uid: __NESTED__
                        puid: '__PUID__'
                        content: 'uid=__NESTED__&puid=__PUID__'
                        raw: {createrPuid: __NESTED__}
                    }
                ]
            }
        }
        let x = $data | cx parse notes --redact | first
        $x.raw.uid == '*****' and $x.raw.puid == '****' and $x.raw.raw.createrPuid == '*****' and $x.text == 'uid=*****&puid=****'
    }
    'raw profile identifiers': {||
        let u = cx user profile --raw --redact | from json | get msg.user
        (expect-flag uid_masked ($u.uid == '****') true) and (expect-flag puid_masked ($u.puid == '****') true)
    }
    'detail full response': {||
        let page = {
            url: $"($base)/dir/detail"
            status: 200
            body: '<article>Body</article><a download href="file">F</a><a download href="data:,X">skip</a>'
        }
        ($page | cx parse detail notice | get attachments.url) == [$"($base)/dir/file"]
    }
    'nested detail fields': {||
        let n = {
            data: {
                note: {
                    noteTitle: N
                    content: T
                    notebookCid: book
                    creatorName: Demo
                }
            }
        } | cx parse detail note --redact
        let d = {
            data: {
                topicname: D
                replyList: [
                    {content: R}
                ]
            }
        } | cx parse detail discussion
        let f = {
            data: {fileName: F, fileId: file, size: 0}
        } | cx parse detail drive
        let e = {
            data: {examId: test, score: 0, startTime: 1700000000000}
        } | cx parse detail exam
        ($n.author == '****' and $n.data.note.creatorName == '****' and $n.name == 'N' and $n.text == 'T' and $n.notebook_id == 'book' and
         $d.replies.0.content == 'R' and $f.file_id == 'file' and $f.size == 0b and $e.score == 0 and ($e.start_time | describe) == 'datetime')
    }
}
