const work_sample = path self | path dirname | path dirname | path dirname | path join fixtures samples work.html
# 只在临时模块副本中使用，不接受真实会话。
def fixture [target, method, form, json, headers] {
    if $env.CX_FIXTURE_NO_REQUESTS? == true { error make {msg: 'Unexpected request while building pipeline'} }
    if $headers.Cookie != '_uid=__ACCOUNT__' and not ($env.CX_FIXTURE_ALLOW_COOKIE? == true) { error make {msg: 'unexpected cookie'} }
    let uri = $target | url parse
    let path = $uri.path
    if $env.CX_EXPECT_POOL? != null and $env.CX_EXPECT_POOL != $env.CX_INTERNAL_POOL? {
        error make {msg: 'CX_CONFIG_ERROR unexpected pool scope'}
    }
    if $env.CX_FIXTURE_CARD_COUNTER? != null and $path =~ '/knowledge/cards$' {
        'x' | save -ra $env.CX_FIXTURE_CARD_COUNTER
    }
    if $env.CX_FIXTURE_FIRST_ONLY? == true and $uri.query =~ '(?:pageNum=2|num=1|lastValue=next)' {
        error make {msg: 'Unexpected second request'}
    }
    if $env.CX_FIXTURE_OLD_ROUTE? != null and $path in ['/mooc-ans/knowledge/cards' '/knowledge/cards'] {
        if $env.CX_INTERNAL_POOL? != true { error make {msg: 'pool scope missing'} }
        if $path == '/mooc-ans/knowledge/cards' {
            'x' | save -ra $env.CX_FIXTURE_OLD_ROUTE
            return {status: 404 headers: {response: []} body: ''}
        }
    }
    if $path == '/ananas/status/obj' and $env.CX_FIXTURE_OBJECT_COUNT? != null {
        'x' | save -ra $env.CX_FIXTURE_OBJECT_COUNT
    }
    if $env.CX_FIXTURE_BATCH? == true {
        if $path =~ '/knowledge/cards$' and $uri.query =~ 'num=0(&|$)' {
            let files = 1..70 | each {|i| {type: video property: {objectid: $"obj($i)" name: 'Demo.mp4'}} }
            let data = {defaults: {cardid: 'batch'} attachments: $files} | to json -r
            return {status: 200 body: $'<script>mArg = ($data);</script>' headers: {response: []}}
        }
        if $path =~ '/ananas/status/obj[0-9]+$' {
            stor open | query db 'INSERT OR IGNORE INTO fixture_pool VALUES (?)' -p [(job id)] | ignore
            return {status: 200 body: '{"filename":"Demo.mp4","length":123}' headers: {response: []}}
        }
    }
    let html = match $path {
        '/pc/curriculum/getMyLessons' => {
            let week = $uri.params | where key == week | get -o 0.value | default $form.week? | default 1 | into int
            let item = {
                name: Demo
                beginNumber: 1
                length: 1
                dayOfWeek: 1
            }
            let next = $item | merge {name: Later dayOfWeek: 2}
            {
                data: {
                    curriculum: {
                        currentWeek: 1
                        lessonTimeConfigArray: ['8:00-8:45']
                    }
                    lessonArray: (
                        if $week == 2 { [$item] } else if $env.CX_EMPTY_WEEK? == true { [] } else { [$next $item] }
                    )
                }
            } | to json -r
        }
        '/todo' => { '{"data":{"list":[{"name":"Open","submitted":false},{"name":"Done","submitted":true},{"name":"Unknown"}]}}' }
        '/echo' => {
            {
                method: $method
                data: $form
                json: $json
                params: $uri.params
            } | to json -r
        }
        '/visit/interaction' => { '<div data-folderid="09" title="Folder">Folder</div>' }
        '/mooc2-ans/visit/courselistdata' => {
            '<div class="course-list"><div><div class="course"><div class="course-cover"><a href="/mycourse/stu?courseid=001&amp;clazzid=002&amp;cpi=3"><img src="/image"></a></div><div class="course-info"><h3><span class="course-name" title="Algebra">Short</span></h3><p class="color2">Unit</p><p class="color3">__TUTOR__</p><p>开课时间：2026-01-01 至 2026-03-01</p></div></div></div></div>'
        }
        '/mycourse/backclazzdata' => { '{"channelList":[{"content":{"id":"002","name":"Class","state":0,"isstart":true,"course":{"data":[{"id":"001","name":"Algebra"}]}}}]}' }
        '/mycourse/stu' => { '<input id="courseid" value="001"><input id="clazzid" value="002"><input id="cpi" value="3"><input id="enc" value="test"><input id="chapterId" value="0"><a data-url="/study-data/index"><i class="cj"></i></a><a data-url="/hd?fid=1"><i class="hd"></i></a>' }
        '/mycourse/stu-plain' => { '<input id="courseid" value="004"><input id="clazzid" value="005"><input id="cpi" value="3"><input id="enc" value="test"><input id="chapterId" value="0">' }
        '/hd' => { '<html><body>hd</body></html>' }
        '/v2/apis/active/student/activelist' => {
            '{"data":{"activeList":[{"id":101,"nameOne":"课堂签到1","activeType":2,"status":2,"userStatus":1,"startTime":1767225600000,"endTime":1767229200000},{"id":101,"nameOne":"课堂签到1","activeType":2,"status":2,"userStatus":1,"startTime":1767225600000,"endTime":1767229200000},{"id":102,"nameOne":"课堂签到2","activeType":2,"status":2,"userStatus":2,"startTime":1767312000000},{"id":103,"nameOne":"课堂签到3","activeType":2,"status":2,"userStatus":3},{"id":104,"nameOne":"课堂签到4","activeType":2,"status":1,"userStatus":4},{"id":105,"nameOne":"课堂签到5","activeType":2,"status":2,"userStatus":0},{"id":106,"nameOne":"课堂签到6","activeType":2,"status":2},{"id":201,"nameOne":"课堂投票","activeType":14,"status":2,"userStatus":1}]}}'
        }
        '/study-data/index' => {
            if $env.CX_FIXTURE_GRADES? != null {
                '<script>var jobEnc = "demo";</script><input id="contextPath" value=""><input id="enc-clazzId" value="002"><input id="enc-courseId" value="001"><input id="enc-cpi" value="3"><input id="enc-ut" value="s"><input id="pEnc" value="ok">'
            } else { '<script>var jobEnc = "demo";</script>' }
        }
        '/study-data/work' => { '{"data":{"receivedNum":5,"finishCount":4,"finishPer":80.0,"workScore":88.5}}' }
        '/study-data/score' => {
            if $env.CX_FIXTURE_SCORE_HIDDEN? == true {
                '{"data":{"showScore":false,"score":{"score":"91.5"},"weightList":[{"name":"作业","weight":50}]}}'
            } else {
                '{"data":{"showScore":true,"score":{"score":"91.5"},"weightList":[{"name":"作业","weight":40},{"name":"考试","weight":60}]}}'
            }
        }
        '/work-stastics/stu-index' => {
            if $env.CX_FIXTURE_GRADES? == null { error make {msg: 'unexpected fixture route'} }
            '<input id="contextPath" value=""><input id="enc-clazzId" value="002"><input id="enc-courseId" value="001"><input id="enc-cpi" value="3"><input id="enc-ut" value="s"><input id="pEnc" value="ok">'
        }
        '/work-stastics/stu-works' => {
            let mode = $env.CX_FIXTURE_GRADES? | default ''
            if $mode == '' { error make {msg: 'unexpected fixture route'} }
            let page = try {
                $uri.params | where key == page | get -o 0.value | into int
            } catch {
                1
            }
            let row = {|wrId clazzId score allow answer|
                {
                    title: 'Report'
                    wrId: $wrId
                    clazzId: $clazzId
                    status: 4
                    allow: $allow
                    selfMark: 0
                    stuOriginScore: $score
                    totalScore: 10
                    statusStr: '已完成'
                    workRelationAnswerId: $answer
                }
            }
            let data = match $mode {
                'duplicate' => [
                    (do $row 40 2 5 1 null)
                    (do $row 40 2 6 1 null)
                ]
                'cross' => [
                    (do $row 40 9 7 1 null)
                ]
                'answer' => [
                    (do $row 40 2 8 1 '12')
                ]
                'hidden' => [
                    (do $row 40 2 8 0 null)
                ]
                'pages' => [
                    (
                        if $page == 1 { do $row 99 2 3 1 null } else { do $row 40 2 7 1 null }
                    )
                ]
                'repeat' => [
                    (
                        if $page == 1 { do $row 40 2 5 1 null } else { do $row 40 2 6 1 null }
                    )
                ]
                _ => [
                    (do $row 40 2 0 1 null)
                ]
            }
            let total = if $mode in [pages repeat] { 2 } else { 1 }
            {data: $data, totalPage: $total} | to json -r
        }
        '/task/s/index' => {
            let cid = $uri.params | where key == courseid | get -o 0.value | default '001'
            let kid = $uri.params | where key == clazzid | get -o 0.value | default '002'
            let cpi = $uri.params | where key == cpi | get -o 0.value | default '3'
            $'<input id="enc-courseId" value="($cid)"><input id="enc-clazzId" value="($kid)"><input id="enc-cpi" value="($cpi)"><input id="pEnc" value="ok">'
        }
        '/task/s/progress/detail' => {
            let study_mode = $env.CX_FIXTURE_STUDY? | default ''
            if $study_mode == 'empty' {
                {
                    data: {
                        pageInfo: {totalPage: 1, currentPageNo: 1, totalResult: 0}
                        results: []
                    }
                } | to json -r
            } else if $study_mode == 'rich' {
                let done_raw = if ($env.CX_FIXTURE_STUDY_DONE_FILE? | is-not-empty) and ($env.CX_FIXTURE_STUDY_DONE_FILE | path exists) {
                    open --raw $env.CX_FIXTURE_STUDY_DONE_FILE | str trim
                } else {
                    $env.CX_FIXTURE_STUDY_DONE? | default ''
                }
                let done_ids = $done_raw | split row ',' | where $it != ''
                let st = {|jid base_status|
                    if $jid in $done_ids { '已完成' } else { $base_status }
                }
                {
                    data: {
                        pageInfo: {totalPage: 1, currentPageNo: 1, totalResult: 10}
                        results: [
                            {
                                id: 201
                                rootId: 200
                                label: '1.1'
                                list: [
                                    {
                                        jobId: v_done
                                        status: 已完成
                                        type: 视频
                                        name: 'Done.mp4'
                                    }
                                    {
                                        jobId: v_todo
                                        status: ((do
                                            $st
                                            v_todo
                                            未完成
                                        ))
                                        type: 视频
                                        name: 'Todo.mp4'
                                    }
                                    {
                                        jobId: q1
                                        status: 未完成
                                        type: 章节测验
                                        name: 'Quiz 1'
                                    }
                                    {
                                        jobId: c1
                                        status: 已完成
                                        type: 视频
                                        name: 'Conflict.mp4'
                                    }
                                    {
                                        jobId: r_only
                                        status: 未完成
                                        type: 视频
                                        name: 'ReportOnly.mp4'
                                    }
                                ]
                            }
                            {
                                id: 202
                                rootId: 200
                                label: '1.2'
                                list: [
                                    {
                                        jobId: a1
                                        status: ((do
                                            $st
                                            a1
                                            未完成
                                        ))
                                        type: 音频
                                        name: 'Audio.mp3'
                                    }
                                    {
                                        jobId: d1
                                        status: ((do
                                            $st
                                            d1
                                            未完成
                                        ))
                                        type: 文档
                                        name: 'Doc.pdf'
                                    }
                                    {
                                        jobId: rd1
                                        status: ((do
                                            $st
                                            rd1
                                            未完成
                                        ))
                                        type: 阅读
                                        name: 'Read.html'
                                    }
                                    {
                                        jobId: u1
                                        status: 未完成
                                        type: 未知组件
                                        name: 'Unknown'
                                    }
                                    {
                                        jobId: dup1
                                        status: 未完成
                                        type: 视频
                                        name: 'Dup.mp4'
                                    }
                                ]
                            }
                        ]
                    }
                } | to json -r
            } else {
                let page = $uri.params | where key == page | get 0.value | into int
                let job = if $page == 1 {
                    {jobId: A, status: 已完成, type: 视频}
                } else {
                    {jobId: B, status: (if $env.CX_FIXTURE_QUIZ? == true { '已完成' } else { '未完成' }), type: 章节测验}
                }
                {
                    data: {
                        pageInfo: {totalPage: 2, currentPageNo: $page, totalResult: 2}
                        results: [
                            {
                                id: 12
                                rootId: 10
                                label: '1.1'
                                list: [$job]
                            }
                        ]
                    }
                } | to json -r
            }
        }
        '/mooc2-ans/mycourse/studentcourse' => {
            let study_mode = $env.CX_FIXTURE_STUDY? | default ''
            if $study_mode == 'many' {
                let parts = 31..50 | each {|i| $'<div id="cur($i)" class="chapter_item" title="Lesson"><span class="catalog_sbar">($i)</span></div>' } | str join
                $'<div class="chapter_unit">($parts)</div>'
            } else if $study_mode == 'empty' {
                '<div class="chapter_unit">暂无章节</div>'
            } else if $study_mode == 'rich' {
                '<div class="chapter_unit"><div id="cur201" class="chapter_item" title="First"><span class="catalog_sbar">1.1</span><input class="knowledgeJobCount" value="3"></div><div id="cur202" class="chapter_item" title="Second"><span class="catalog_sbar">1.2</span><input class="knowledgeJobCount" value="4"></div></div>'
            } else {
                let n = if $study_mode == 'done' { 0 } else { 1 }
                $'<div class="chapter_unit"><div id="cur12" class="chapter_item" title="Lesson"><span class="catalog_sbar">1.1</span><input class="knowledgeJobCount" value="($n)"></div></div>'
            }
        }
        '/mooc-ans/knowledge/cards' | '/knowledge/cards' => {
            if $method != 'GET' { error make {msg: 'expected a read-only card request'} }
            if $env.CX_FIXTURE_QUIZ? != null and $uri.query =~ 'knowledgeid=12(&|$)' and $uri.query =~ 'num=1(&|$)' {
                '<div class="ans-cc"></div><script>mArg = {"defaults":{"cardid":"beta","ktoken":"sample","cpi":"3"},"attachments":[{"type":"workid","jobid":"B","enc":"sample","property":{"workid":"independent","_jobid":"original"}}]};</script>'
            } else if $env.CX_FIXTURE_HOMEWORK? == 'scopes' and $uri.query =~ 'knowledgeid=12(&|$)' and $uri.query =~ 'num=1(&|$)' {
                '<div class="ans-cc"></div><script>mArg = {"defaults":{"cardid":"beta"},"attachments":[{"type":"work","jobid":"B","isPassed":true,"property":{"workId":"40"}}]};</script>'
            } else if $uri.query =~ 'knowledgeid=201(&|$)' {
                if $uri.query =~ 'num=0(&|$)' {
                    '<div class="ans-cc"></div><script>mArg = {"defaults":{"cardid":"blank0"},"attachments":[]};</script>'
                } else if $uri.query =~ 'num=1(&|$)' {
                    let passed = ($env.CX_FIXTURE_STUDY_DONE_FILE? | is-not-empty) and ($env.CX_FIXTURE_STUDY_DONE_FILE | path exists)
                    '<div class="ans-cc"><p>Ch1</p></div><script>mArg = {"defaults":{"cardid":"c201_1"},"attachments":[{"type":"image","property":{"name":"Pic.png"}},{"type":"video","jobid":"v_done","isPassed":true,"property":{"objectid":"obj","name":"Done.mp4"}},{"type":"video","jobid":"v_todo","isPassed":false,"property":{"objectid":"obj","name":"Todo.mp4"}},{"type":"work","jobid":"q1","isPassed":false,"property":{"title":"Quiz 1"}},{"type":"video","jobid":"c1","isPassed":false,"property":{"objectid":"obj","name":"Conflict.mp4"}}]};</script>' | str replace '"v_todo","isPassed":false' (
                        if $passed { '"v_todo","isPassed":true' } else { '"v_todo","isPassed":false' }
                    )
                } else {
                    '<div class="ans-cc"></div><script>
                    mArg = $mArg;
                    </script>'
                }
            } else if $uri.query =~ 'knowledgeid=202(&|$)' {
                if $env.CX_STUDY_STOP_CH2? == true {
                    error make {msg: 'Unexpected ch202 request'}
                }
                if $uri.query =~ 'num=0(&|$)' {
                    '<div class="ans-cc"><p>Ch2</p></div><script>mArg = {"defaults":{"cardid":"c202_0"},"attachments":[{"type":"audio","jobid":"a1","isPassed":false,"property":{"objectid":"obj","name":"Audio.mp3"}},{"type":"document","jobid":"d1","isPassed":false,"property":{"objectid":"sheet","name":"Doc.pdf"}},{"type":"read","jobid":"rd1","isPassed":false,"property":{"title":"Read Page","readid":"r9"}},{"type":"mystery","jobid":"u1","isPassed":false,"property":{"name":"Unknown"}},{"type":"video","jobid":"dup1","isPassed":false,"property":{"objectid":"obj","name":"Dup.mp4"}},{"type":"video","jobid":"dup1","isPassed":false,"property":{"objectid":"obj","name":"Dup.mp4"}},{"type":"video","jobid":"m1","job":true,"property":{"objectid":"obj","name":"MissingStatus.mp4"}}]};</script>'
                } else {
                    '<div class="ans-cc"></div><script>
                    mArg = $mArg;
                    </script>'
                }
            } else if $uri.query =~ 'knowledgeid=blank(&|$)' and $uri.query =~ 'num=0(&|$)' {
                '<div class="ans-cc"></div><script>mArg = {"defaults":{"cardid":"empty"},"attachments":[]};</script>'
            } else if $uri.query =~ 'knowledgeid=unknown(&|$)' {
                '<div class="ans-cc"></div>'
            } else if $uri.query =~ 'knowledgeid=repeat(&|$)' {
                '<script>mArg = {"defaults":{"cardid":"same"},"attachments":[]};</script>'
            } else if $uri.query =~ 'num=0(&|$)' {
                '<div class="ans-cc"><h2>Intro</h2><p>Before<iframe data="{&quot;objectid&quot;:&quot;obj&quot;}"></iframe>After</p></div><script>mArg = {"defaults":{"cardid":"alpha"},"attachments":[{"type":"video","jobid":"A","isPassed":true,"property":{"objectid":"obj","name":"Lecture.mp4"}}]};</script>'
            } else if $uri.query =~ 'num=1(&|$)' {
                '<div class="ans-cc"><p>Next</p><iframe data="{&quot;mid&quot;:&quot;test&quot;}"></iframe></div><script>mArg = {"defaults":{"cardid":"beta"},"attachments":[{"type":"work","mid":"test","jobid":"B","isPassed":false}]};</script>'
            } else {
                '<div class="ans-cc"></div><script>
                mArg = $mArg;
                </script>'
            }
        }
        '/mooc2-ans/coursedata/stu-datalist' => {
            if $env.CX_FIXTURE_TREE? == true {
                if $uri.query =~ 'dataId=9' {
                    '<div class="dataBody_td" type="folder" dataname="Deep" dataid="10"></div>'
                } else if $uri.query =~ 'dataId=10' {
                    '<div class="dataBody_td" type="pdf" dataname="First.pdf" dataid="7"></div>'
                } else if $uri.query =~ 'dataId=8' {
                    '<div class="dataBody_td" type="pdf" dataname="Third.pdf" dataid="6"></div>'
                } else {
                    '<div class="dataBody_td" type="folder" dataname="Left" dataid="9"></div><div class="dataBody_td" type="pdf" dataname="Second.pdf" dataid="5"></div><div class="dataBody_td" type="folder" dataname="Right" dataid="8"></div>'
                }
            } else if $uri.query =~ 'dataId=9' { '<div class="dataBody_td" type="pdf" dataname="Sheet.pdf" dataid="7" objectid="sheet"><span class="size">2 MB</span></div>' } else {
                '<div class="dataBody_td" type="folder" dataname="Pages" dataid="9"></div>'
            }
        }
        '/ananas/status/obj' => { '{"objectid":"obj","filename":"Lecture.mp4","length":1234,"duration":92,"screenshot":"cover.png","http":"https://example.invalid/video","subtitles":["sub.vtt"],"download":"https://example.invalid/file"}' }
        '/ananas/status/sheet' => { '{"filename":"Sheet.pdf","pageCount":2,"pages":["a.png","b.png"],"pdf":"https://example.invalid/preview"}' }
        '/mooc-ans/mooc2/work/all-task' => {
            if $env.CX_FIXTURE_HOMEWORK? == 'scopes' {
                '<ul class="bottomList">
                <li data="/work-detail?courseId=001&amp;classId=003&amp;workId=040&amp;answerId=12"><div class="right-content"><p>Report</p><span class="stuStatus">已批阅</span></div></li>
                <li data="/work-detail?courseId=001&amp;classId=002&amp;workId=041&amp;answerId=13"><div class="right-content"><p>Report</p><span class="stuStatus">已批阅</span></div></li>
                <li data="/work-detail?courseId=001&amp;classId=002&amp;workId=040&amp;answerId=11"><div class="right-content"><p>Report</p><span class="stuStatus">已批阅</span></div></li>
                </ul>'
            } else if $env.CX_FIXTURE_HOMEWORK? in [bank paged-bank] {
                let prefix = if $env.CX_FIXTURE_HOMEWORK == 'paged-bank' { '<script>pageNum:2</script>' } else { '' }
                $prefix + '<ul class="bottomList"><li data="/work-detail?courseId=001&amp;classId=002&amp;workId=040&amp;answerId=11"><div class="right-content"><p>Report</p><span class="stuStatus">已批阅</span></div></li></ul>'
            } else {
                let answer = if $env.CX_FIXTURE_HOMEWORK? == 'answer' { '&amp;answerId=11' } else { '' }
                $"<script>pageNum:2</script><ul class=\"bottomList\"><li data=\"/task?courseId=001&amp;classId=002&amp;workId=040($answer)\"><div class=\"right-content\"><p>Report</p><span class=\"stuStatus\">待批阅</span><span class=\"courseName\">Algebra</span><div class=\"time\">剩余218小时25分钟</div></div></li></ul>"
            }
        }
        '/mooc-ans/api/work' | '/mooc-ans/workHandle/handle' => {
            let start = $path == '/mooc-ans/api/work'
            if $start and ($uri.query !~ 'originJobId=original' or $uri.query !~ 'needRedirect=true' or $uri.query !~ 'skipHeader=true') {
                error make {msg: 'missing quiz context'}
            }
            let endpoint = if $start { 'workHandle/handle' } else {
                match $env.CX_FIXTURE_QUIZ_REDIRECT? {
                    attempt => 'work/start'
                    _ => 'work/selectWorkQuestionYiPiYue'
                }
            }
            let class = if $env.CX_FIXTURE_QUIZ_REDIRECT? == 'other-class' { '999' } else { '002' }
            let target = $"/mooc-ans/($endpoint)?workId=independent&courseId=001&clazzId=($class)&knowledgeid=12&jobid=B"
            return {status: 302 headers: {response: [{name: Location value: $target}]} body: ''}
        }
        '/mooc-ans/work/selectWorkQuestionYiPiYue' => {
            if $env.CX_FIXTURE_QUIZ_REDIRECT? == 'denied' { '<p>没有此页面访问权限</p>' } else {
                '<div class="TiMu"><div class="Zy_TItle"><i>1.</i><div class="clearfix"><span>【单选题】</span>合成题干</div></div>
                 <ul class="Zy_ulTop"><li><i>A、</i><a>甲</a></li><li><i>B、</i><a>乙</a></li></ul>
                 <span class="fl">我的答案：</span><div class="fl">B</div>
                 <span class="fl">正确答案：</span><div class="fl">A</div>
                 <span class="fl">答案解析：</span><div class="fl">示例解析</div></div>'
            }
        }
        '/work-detail' => {
            open -r $work_sample
        }
        '/detail-json' => { '{"title":"JSON 详情","content":"JSON 正文","list":[{"id":"A"}]}' }
        '/discussion-replies' => { '{"id":"t1","topicname":"讨论主题","text_content":"主帖","replies":[{"id":"r1","createrName":"__AUTHOR_A__","content":"一级回复","createTime":1767225600000,"attachments":[{"name":"a.pdf","url":"https://example.invalid/a.pdf"}],"children":[{"id":"r2","createrName":"__AUTHOR_B__","content":"二级子回复","createTime":1767229200000}]}]}' }
        '/detail-permission' => { '<html><body><div class="error">没有权限访问该页面</div></body></html>' }
        '/detail-shell' => { '<html><body><div class="app-loading"></div></body></html>' }
        '/pcuserpan/index' => {
            let fav = if ($env.CX_FIXTURE_FAV_DIR? | is-not-empty) { $' var userFavoriteDir = "($env.CX_FIXTURE_FAV_DIR)";' } else { '' }
            $'<script>var rootdir = "-1";($fav) var visitPrefix = "pan/"; var currentPuid = "__DRIVEID__"; var encstr = "enc1";</script>'
        }
        '/pcuserpan/getCapacityInfo' => {
            '{"result":true,"code":1,"newCode":1,"data":{"usedTotalFileSizeFormatStr":"12.5MB","maxCapacityFormatStr":"150GB","percent":0.01}}'
        }
        '/pan/opt/listres' => {
            let folder = $uri.params | where key == parentId | get -o 0.value | default '-1'
            let page = try {
                $uri.params | where key == page | get -o 0.value | into int
            } catch {
                1
            }
            if $folder == 'fav_root_1' {
                {
                    list: [
                        {
                            id: 901
                            type: 100000002
                            name: '收藏条目'
                            updateTime: 1767225600000
                        }
                    ]
                    totalCount: 1
                } | to json -r
            } else if $folder == 'f2' {
                {
                    list: []
                    totalCount: 0
                } | to json -r
            } else if $folder == 'f1' {
                {
                    list: [
                        {
                            id: 21
                            name: 'Child'
                            isfile: 1
                            size: 0
                            downloadUrl: 'https://example.invalid/f1'
                        }
                    ]
                    totalCount: 1
                } | to json -r
            } else if $folder == '100' {
                {
                    list: [
                        {
                            id: 201
                            name: 'Nested.pdf'
                            isfile: 1
                            size: 0
                        }
                    ]
                    totalCount: 1
                } | to json -r
            } else if $folder == 'loop' {
                {
                    list: [
                        {id: 'loop', name: 'SelfLoop', isFolder: true}
                        {
                            id: 301
                            name: 'CycleDoc.pdf'
                            isfile: 1
                            size: 0
                        }
                    ]
                    totalCount: 2
                } | to json -r
            } else if $folder == 'fav' {
                let ext = {
                    content: ({title: 'FavTitle', summary: 'FavText'} | to json -r)
                } | to json -r
                {
                    list: [
                        {id: 1, name: 'Plain', type: 1}
                        {
                            id: 2
                            name: 'Marked'
                            type: 100000001
                            extinfo: $ext
                        }
                    ]
                    totalCount: 2
                } | to json -r
            } else if $page == 1 {
                let rows = 1..59 | each {|i| {id: $i name: $"Item ($i)" isfile: 1 size: 0 downloadUrl: 'https://example.invalid/item'}}
                let list = (
                    [
                        {id: 100, name: 'Same', isFolder: true}
                        {
                            id: 101
                            name: 'Same'
                            isfile: 1
                            size: 0
                        }
                    ]
                    | append $rows
                )
                {list: $list, totalCount: 62} | to json -r
            } else {
                {
                    list: [
                        {
                            id: 999
                            name: 'PageTwo'
                            isfile: 1
                            size: 0
                        }
                    ]
                    totalCount: 62
                } | to json -r
            }
        }
        '/pc/circle_folder/getCircleFolderList' => {
            let folder = $uri.params | where key == folderId | get -o 0.value | default ''
            if $folder == 'f2' {
                {
                    status: true
                    data: []
                } | to json -r
            } else if $folder == 'f1' {
                {
                    status: true
                    data: [
                        {id: 'fchild', name: 'ChildFolder'}
                    ]
                } | to json -r
            } else {
                {
                    status: true
                    data: [
                        {id: 'f1', name: 'Same'}
                        {id: 'f2', name: 'Same'}
                    ]
                } | to json -r
            }
        }
        '/pc/circle/getCircleList' => {
            let folder = $uri.params | where key == folderId | get -o 0.value | default ''
            if $folder == 'f2' {
                {
                    status: true
                    data: []
                } | to json -r
            } else if $folder == 'f1' {
                {
                    status: true
                    data: [
                        {id: 'gchild', name: 'ChildGroup'}
                    ]
                } | to json -r
            } else {
                {
                    status: true
                    data: [
                        {id: 'g1', name: 'Same'}
                    ]
                } | to json -r
            }
        }
        '/notices-test' => {
            if ($env.CX_FIXTURE_FIRST_ONLY? == true) and ($uri.query =~ '(?:^|&)page=2(?:&|$)') {
                error make {msg: 'Unexpected second request'}
            }
            let mode = $uri.params | where key == mode | get -o 0.value | default 'last'
            let page = try {
                $uri.params | where key == page | get -o 0.value | into int
            } catch {
                1
            }
            match $mode {
                'empty' => { '{"notices":{"list":[]}}' }
                'last' => { '{"notices":{"list":[{"uuid":"A","title":"Only","isread":1}]}}' }
                'dup' => { '{"notices":{"lastPage":0,"list":[{"uuid":"A","title":"Only","isread":1}]},"next":"https://mooc1.chaoxing.com/notices-test?mode=dup2"}' }
                'dup2' => { '{"notices":{"lastPage":0,"list":[{"uuid":"A","title":"Only","isread":1}]},"next":"https://mooc1.chaoxing.com/notices-test?mode=dup2"}' }
                'same' => {
                    if $page == 1 {
                        '{"notices":{"list":[{"uuid":"A","title":"Same","isread":1}]},"next":"https://mooc1.chaoxing.com/notices-test?mode=same&page=2"}'
                    } else { '{"notices":{"list":[{"uuid":"A","title":"Same","isread":1}]}}' }
                }
                _ => { '{"notices":{"list":[]}}' }
            }
        }
        '/exam-ans/exam/test/examcode/examlist' => {
            '<table class="dr_table"><tr><th>序号</th><th>考试名称</th><th>考试时间</th><th>考试时长</th><th>考试状态</th><th>作答状态</th><th>分数</th></tr><tr class="dataTr"><td>1</td><td>Test</td><td>2026-01-01 09:00 至 2026-01-01 10:00</td><td>60</td><td>已结束</td><td>已提交</td><td>0</td></tr></table>'
        }
        '/pc/notice/getNoticeList' => {
            if $uri.query =~ 'lastValue=tail' { '{"status":true}' } else if $uri.query =~ 'lastValue=next' and $env.CX_FIXTURE_NOTICE_TAIL? == true {
                '{"notices":{"lastPage":0,"lastGetId":"tail","list":[{"uuid":"b","title":"Second","isread":1}]},"status":true}'
            } else if $uri.query =~ 'lastValue=next' { '{"notices":{"lastPage":1,"list":[{"uuid":"b","title":"Second","isread":1}]}}' } else {
                '{"notices":{"lastPage":0,"lastGetId":"next","list":[{"uuid":"a","title":"First","isread":0,"sendTime":"2026-01-02 09:00:00"}]}}'
            }
        }
        '/pc/note_notebook/getNotebooksLatest' => { '{"msg":{"list":[{"cid":"X","name":"Folder","count":1}],"pos":{"lastPage":1}}}' }
        '/pc/note_note/myNotesLatest' => { '{"msg":{"user":{"uid":"__PROFILE__","puid":"__ACCOUNT__","name":"__PERSON__","schoolname":"__SCHOOL__"},"list":[{"cid":"Y","title":"Text","content":"Body","notebookCid":"X"}],"pos":{"lastPage":1}}}' }
        '/profile' => { '<span class="user-name">__PERSON__</span><span class="school">__SCHOOL__</span>' }
        '/detail' => { '<h1>Item</h1><main>Body</main><div class="questionLi">Question</div>' }
        '/list' => { '{"data":{"list":[{"id":"A","title":"Item","courseId":"001","grade":15,"score":15,"body":"text","content":"Body","url":"/detail","day":2,"room":"Here","isFolder":true,"unread":false}]}}' }
        '/retry-test' => {
            let file = $env.CX_RETRY_COUNTER_FILE? | default ''
            let count = (
                if ($file | is-not-empty) and ($file | path exists) {
                    open -r $file | str trim | into int
                } else {
                    0
                }
            ) + 1
            if ($file | is-not-empty) {
                $count | into string | save -f $file
            }
            let mode = $uri.params | where key == mode | get -o 0.value | default 'ok'
            return (match $mode {
                'transient-503' => { if $count == 1 { {status: 503 headers: {response: []} body: 'busy'} } else { {status: 200 headers: {response: []} body: '{"ok":true}'} } }
                'transient-null' => { if $count == 1 { {status: null headers: {response: []} body: ''} } else { {status: 200 headers: {response: []} body: '{"ok":true}'} } }
                'retry-429' => { if $count == 1 { {status: 429 headers: {response: [{name: 'Retry-After' value: '0'}]} body: 'slow'} } else { {status: 200 headers: {response: []} body: '{"ok":true}'} } }
                'retry-429-long' => { {status: 429 headers: {response: [{name: 'Retry-After' value: '600'}]} body: 'slow'} }
                'auth-401' => { {status: 401 headers: {response: []} body: 'unauth'} }
                'perm-403' => { {status: 403 headers: {response: []} body: 'denied'} }
                'always-502' => { {status: 502 headers: {response: []} body: 'bad gateway'} }
                _ => { {status: 200 headers: {response: []} body: '{"ok":true}'} }
            })
        }
        _ => { error make {msg: 'unexpected fixture route'} }
    }
    {
        status: 200
        headers: {
            response: [
                {name: date, value: 'Thu, 01 Jan 2026 00:00:00 GMT'}
            ]
        }
        body: $html
    }
}

