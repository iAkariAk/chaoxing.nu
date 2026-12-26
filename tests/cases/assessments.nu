let assessments_checks = {
    'homework detail option media': {||
        let online = cx homework detail --url $"($base)/work-detail" --collect
        let offline = {
            url: $"($base)/work-detail"
            body: $optionHtml
        } | cx parse homework detail
        let raw = $optionHtml | cx parse homework detail
        let md = cx homework detail --url $"($base)/work-detail" --format markdown --collect
        let md2 = {
            url: $"($base)/work-detail"
            body: $optionHtml
        } | cx parse homework detail --format markdown
        let stream = cx homework detail --url $"($base)/work-detail"
        let red = cx homework detail --url $"($base)/work-detail" --redact --collect --session {cookie: '_uid=__ACCOUNT__' name: '__PERSON__' school: '__SCHOOL__'}
        let red_md = cx homework detail --url $"($base)/work-detail" --format markdown --redact --collect --session {cookie: '_uid=__ACCOUNT__' name: '__PERSON__' school: '__SCHOOL__'}
        let q = $online.question_items.0
        let lines = $md | lines
        let ai = $lines | enumerate | where item =~ '^- A\.' | get 0.index
        let bi = $lines | enumerate | where item =~ '^- B\.' | get 0.index
        let ci = $lines | enumerate | where item =~ '^- C\.' | get 0.index
        (
        ($offline.questions == ["题干\n第二行" "第二题"]) and
        ($online.questions == $offline.questions) and
        ($offline.question_items | to json -r) == ($online.question_items | to json -r) and
        ($q.options == ['A.' 'B. 文字尾' 'C.']) and
        (($q.option_items | get images) == [[$"($base)/a1.png"] [$"($base)/b2.png"] [$"($base)/a1.png"]]) and
        ($q.stem_images == [$"($base)/stem.png"] and $q.material_images == [$"($base)/mat.png"]) and
        ($q.images == [$"($base)/stem.png" $"($base)/mat.png"]) and
        ($q.answer_images == [$"($base)/answer.png"] and $q.correct_answer_images == [$"($base)/right.png"]) and
        ($q.text == "题干\n第二行" and $q.material == "材料\n第二行" and $q.analysis == '解析') and
        ($online.question_items.1.option_items.0.images == [$"($base)/d.png"]) and
        ($online.question_items.1.answer == "第一空\n第二空") and
        ($raw.question_items.0.option_items.0.images == ['/a1.png'] and $raw.question_items.0.images == ['/stem.png' '/mat.png']) and
        (($optionHtml | cx parse homework detail --format markdown) | str contains '【选项图片】') and
        (($optionHtml | cx parse homework detail --format markdown) !~ 'https://mooc1\.chaoxing\.com/a1') and
        ($md == $md2) and ($ai < $bi and $bi < $ci) and
        (($md | split row $"($base)/a1.png" | length) == 3) and
        (($md | split row $"($base)/stem.png" | length) == 2) and
        ($stream.question_items == $online.question_items) and
        ($red.name == '*** 练习' and ($red.question_items | length) == 2 and $red.question_items.0.option_items == $q.option_items) and
        ($red_md | str starts-with '# \*\*\* 练习') and (($red_md | lines | where $it =~ '^## 第') | length) == 2 and ($red_md | str contains $"($base)/a1.png")
        )
    }
    'ordered list start': {||
        let page = '<div class="ans-cc"><p>Before</p><ol start="3"><li>X</li><li>Y</li></ol><p>After</p></div>' | cx parse cards
        let data = $page | cx chapter content --collect
        let md = $page | cx chapter content --collect --format markdown
        let html = $page | cx chapter content --collect --format html
        (
        ($md == "Before\n\n3. X\n4. Y\n\nAfter") and
        ($data.cards.0.blocks.1.type == 'list' and $data.cards.0.blocks.1.start == 3) and
        ($data.cards.0.blocks.1.markdown == "3. X\n4. Y") and
        ($html | str contains '<ol start="3"><li>X</li><li>Y</li></ol>') and
        ($data.cards.0.blocks.0.text == 'Before' and $data.cards.0.blocks.2.text == 'After')
        )
    }
    'ordered list variants': {||
        let p = {|h| ($h | cx parse cards) }
        let d = (do $p '<div class="ans-cc"><ol><li>A</li><li>B</li></ol></div>') | cx chapter content --collect
        let u = (do $p '<div class="ans-cc"><ul><li>A</li><li>B</li></ul></div>') | cx chapter content --collect
        let zero = (do $p '<div class="ans-cc"><ol start="0"><li>A</li></ol></div>') | cx chapter content --collect
        let nested = (
            do $p '<div class="ans-cc"><ol><li>A<ul><li>B<ol start="3"><li>C</li></ol></li></ul></li></ol></div>'
        ) | cx chapter content --collect
        let bad = (
            do $p '<div class="ans-cc"><ol start="abc" onclick="bad()"><li value="bad" onclick="bad()">X</li><li>Y</li></ol></div>'
        ) | cx chapter content --collect
        let valued = (
            do $p '<div class="ans-cc"><ol start="3"><li>X</li><li value="5">Y</li><li>Z</li></ol></div>'
        ) | cx chapter content --collect
        let negative = (do $p '<div class="ans-cc"><ol start="-2"><li>X</li></ol></div>') | cx chapter content --collect
        let unsafe = (
            do $p '<div class="ans-cc"><ol start="3" style="color:red" onclick="bad()"><li onclick="bad()" value="4">X</li></ol></div>'
        ) | cx chapter content --collect
        (
        ($d.cards.0.blocks.0.markdown == "1. A\n2. B") and
        ($u.cards.0.blocks.0.markdown == "- A\n- B") and
        ($zero.cards.0.blocks.0.markdown == "0. A") and
        ($nested.cards.0.blocks.0.markdown | str contains '- B') and
        ($nested.cards.0.blocks.0.markdown | str contains '3. C') and
        ($nested.cards.0.blocks.0.html | str contains '<ol start="3">') and
        ($bad.cards.0.blocks.0.markdown == "1. X\n2. Y") and
        ($bad.cards.0.blocks.0.html == '<ol><li>X</li><li>Y</li></ol>') and
        ($valued.cards.0.blocks.0.markdown == '<ol start="3"><li>X</li><li value="5">Y</li><li>Z</li></ol>') and
        ($valued.cards.0.blocks.0.html == $valued.cards.0.blocks.0.markdown) and
        ($negative.cards.0.blocks.0.markdown == '<ol start="-2"><li>X</li></ol>') and
        ($zero.cards.0.blocks.0.html == '<ol start="0"><li>A</li></ol>') and
        ($unsafe.cards.0.blocks.0.html == '<ol start="3"><li value="4">X</li></ol>' and $unsafe.cards.0.blocks.0.html !~ 'style|onclick|bad')
        )
    }
    'inline textarea answer': {||
        let h = '<div class="fanyaMarking"><div class="mark_title">练习</div><div class="questionLi padBom50 singleQuesId"><h3 class="mark_name workTextWrap"><span class="colorShallow">（简答题，10分）</span><div class="colorDeep">题干<br>第二行</div></h3><div class="stem_answer"><div class="eidtDiv"><textarea name="answer">&lt;p&gt;第一行&lt;br&gt;第二行&lt;/p&gt;&lt;img src="/ans.png"&gt;&lt;pre&gt;&lt;code&gt;int main() {&#10;  return 0;&#10;}&lt;/code&gt;&lt;/pre&gt;</textarea></div></div></div></div>'
        let item = {url: 'https://example.invalid/work/detail', body: $h} | cx parse homework detail
        let q = $item.question_items.0
        let md = {url: 'https://example.invalid/work/detail', body: $h} | cx parse homework detail --format markdown
        (
        $item.questions == ["题干\n第二行"] and $q.type == '简答题' and $q.max_score == 10 and
        ($q.answer | str contains '第一行') and ($q.answer | str contains "return 0;") and
        ($q.answer_markdown | str contains '~~~') and ($q.answer_markdown | str contains 'return 0;') and
        $q.answer_images == ['https://example.invalid/ans.png'] and
        ($md | str contains '**我的答案**') and ($md | str contains '~~~') and ($md | str contains 'return 0;')
        )
    }
    'homework states and links': {||
        let h = '<ul class="bottomList"><li data="/task?courseId=001&amp;workId=010"><div class="right-content"><p>未交作业</p><span class="stuStatus">未提交</span><span class="courseName">C1</span><div class="time">剩余 2小时</div></div></li><li data="/task?courseId=001&amp;workId=011&amp;answerId=07"><div class="right-content"><p>待批</p><span class="stuStatus">待批阅</span><div class="time">2026-01-01 09:00 至 2026-01-01 10:00</div><span class="score">0分</span></div></li><li data="/task?courseId=001&amp;workId=012&amp;activeId=090"><div class="right-content"><p>活动</p><span class="stuStatus">已完成</span><div class="time">剩余 30小时</div></div></li><li data="/task?courseId=001&amp;workId=013"><div class="right-content"><p>打回</p><span class="stuStatus">打回重做</span></div></li><li data="/task?courseId=001&amp;workId=014"><div class="right-content"><h3><span class="title">重复标题</span></h3><span class="stuStatus">已批阅</span></div></li></ul>'
        let rows = $h | cx parse homework
        (
        $rows.0.name == '未交作业' and $rows.0.name !~ '未提交|C1|剩余' and not $rows.0.submitted and $rows.0.work_id == '010' and $rows.0.kind == 'homework' and
        $rows.1.name == '待批' and $rows.1.submitted and $rows.1.answer_id == '07' and $rows.1.score == 0 and
        $rows.2.kind == 'activity' and $rows.2.activity_id == '090' and $rows.2.submitted and
        not $rows.3.submitted and
        $rows.4.name == '重复标题' and $rows.4.submitted
        )
    }
    'homework timing fixed date': {||
        let body = '<ul class="bottomList"><li data="/task?courseId=1&amp;workId=1"><div class="right-content"><p>倒计时</p><span class="time">剩余 49小时30分钟</span><span class="stuStatus">未提交</span></div></li><li data="/task?courseId=1&amp;workId=2"><div class="right-content"><p>区间</p><span class="time">2026-01-02 09:00 至 2026-01-03 10:00</span></div></li><li data="/task?courseId=1&amp;workId=3"><div class="right-content"><p>截止</p><span class="time">截止：2026-01-05 12:00</span></div></li></ul>'
        let page = {
            url: 'https://mooc1.chaoxing.com/work/list'
            headers: {
                response: [
                    {name: 'Date', value: 'Thu, 01 Jan 2026 00:00:00 GMT'}
                ]
            }
            body: $body
        }
        let rows = $page | cx parse homework
        let start = ('2026-01-01T00:00:00Z' | into datetime) + (49hr + 30min)
        (
        ($rows.0.remaining == (49hr + 30min)) and ($rows.0.deadline == $start) and $rows.0.deadline_estimated and 'start_time' not-in $rows.0 and
        ($rows.1.start_time == ('2026-01-02 09:00' | into datetime)) and ($rows.1.deadline == ('2026-01-03 10:00' | into datetime)) and (not $rows.1.deadline_estimated) and
        ('start_time' not-in $rows.2) and ($rows.2.deadline == ('2026-01-05 12:00' | into datetime)) and (not $rows.2.deadline_estimated)
        )
    }
    'grade leading zero enrichment': {||
        $env.CX_FIXTURE_GRADES = 'leading'
        let r = cx homework | first
        $env.CX_FIXTURE_GRADES = null
        $r.work_id == '040' and $r.statistics_matched and $r.score == 0 and $r.max_score == 10 and $r.score_visible
    }
    'grade duplicate and cross class': {||
        $env.CX_FIXTURE_GRADES = 'duplicate'
        let dup = cx homework | first
        $env.CX_FIXTURE_GRADES = 'cross'
        let cross = cx homework | first
        $env.CX_FIXTURE_GRADES = 'answer'
        $env.CX_FIXTURE_HOMEWORK = 'answer'
        let answer = cx homework | first
        $env.CX_FIXTURE_GRADES = null
        $env.CX_FIXTURE_HOMEWORK = null
        (
        (not $dup.statistics_matched) and ('score' not-in $dup) and
        (not $cross.statistics_matched) and ('score' not-in $cross) and
        ($answer.answer_id == '11') and (not $answer.statistics_matched)
        )
    }
    'grade page and hidden score': {||
        $env.CX_FIXTURE_GRADES = 'pages'
        let pages = cx homework | first
        $env.CX_FIXTURE_GRADES = 'repeat'
        let repeat = cx homework | first
        $env.CX_FIXTURE_GRADES = 'hidden'
        let hidden = cx homework | first
        $env.CX_FIXTURE_GRADES = null
        (
        $pages.statistics_matched and $pages.score == 7 and
        (not $repeat.statistics_matched) and
        $hidden.statistics_matched and (not $hidden.score_visible) and ('score' not-in $hidden)
        )
    }
    'exam table headers': {||
        let h = '<table><tr><th>操作</th><th>分数</th><th>考试名称</th><th>考试时间</th><th>考试时长</th><th>作答状态</th></tr><tr class="dataTr"><td>查看</td><td>0</td><td>补考</td><td>2026-01-01 09:00 至 2026-01-01 10:00</td><td>60</td><td>已提交</td></tr></table>'
        let r = $h | cx parse exams | first
        (
        $r.name == '补考' and $r.score == 0 and $r.duration == 60min and $r.answer_status == '已提交' and $r.submitted and
        $r.start_time != null and $r.deadline != null and ('status' not-in $r)
        )
    }
}
