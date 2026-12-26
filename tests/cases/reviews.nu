let reviews_checks = {
    'review stems and scores': {||
        let r = $review | cx parse homework detail
        let q = $r.question_items.0
        $r.questions == [甲与乙 题干] and $q.options == ['A. 甲' 'B. 乙'] and $q.answer == B and $q.correct_answer == 'A' and $q.analysis == 解释 and $r.text !~ '我的答案|正确答案|解释' and $r.score == 0 and $r.max_score == 10 and $q.score == 0 and 'score' not-in $r.question_items.1
    }
    'review attachments': {||
        let q = $review | cx parse homework detail | get question_items.1
        $q.material == 阅读材料内容 and $q.answer_files.0.name == 'demo.pdf' and $q.answer_images == ['https://example.invalid/1.png']
    }
    'review markdown': {||
        let md = $review | cx parse homework detail --format markdown
        ($md | str starts-with '# 练习') and ($md | str contains '**正确答案** A') and ($md | str contains '- B. 乙') and ($md | str contains 'demo.pdf') and (
            $md
            | lines
            | where $it =~ '^## 第'
            | length
        ) == 2 and $md !~ '<iframe'
    }
    'review markdown stream': {||
        let md = cx homework detail --url $detail --format markdown
        ($md | describe --no-collect) == 'string' and $md == (cx homework detail --url $detail --format markdown --collect) and ($md | str contains 'Question')
    }
    'review markdown conflict': {||
        try {
            cx homework detail --url $detail --format markdown --raw | ignore
            false
        } catch {
            true
        }
    }
    'review shell': {||
        try {
            '<html><body>Navigation only</body></html>' | cx parse homework detail | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_PARSE_ERROR'
        }
    }
    'review hidden score': {||
        let r = $review | str replace '<span class="resultNum">0分</span>' '' | cx parse homework detail
        'score' not-in $r and $r.max_score == 10
    }
}
