// 在已定位的播放器 frame 中运行。只提取可见题面，绝不读取选项的隐藏值。
async (request) => {
  const visible = e => e && e.getClientRects().length && getComputedStyle(e).visibility !== 'hidden'
  const text = e => e?.innerText?.trim() || ''
  const root = [...document.querySelectorAll('#videoquiz,.ans-videoquiz,.tkItem,#ext-comp-1046')]
    .find(e => visible(e) && e.querySelector('input[name="ans-videoquiz-opt"],.ans-videoquiz-opt input,.tkItem_ul input'))
  const snapshot = request?.snapshot === true
  if (!root && !snapshot) return request ? 'changed' : null
  // 只在播放器内选取可提交题块。页面快照中的其他题不会进入提交队列。
  const leaves = (parent, selector) => [...parent.querySelectorAll(selector)]
    .filter(block => visible(block) && ![...block.querySelectorAll(selector)].some(visible))
  const blocks = root && !snapshot ? leaves(root, '.tkItem,.ans-videoquiz,.questionLi,.TiMu') : []
  const read = block => {
    const fields = [...block.querySelectorAll('input[type=radio],input[type=checkbox]')]
      .filter(e => visible(e.closest('li,label,.ans-videoquiz-opt') || e))
    const title = block.querySelector('.ans-videoquiz-title,.tkTopic_title,.tkItem_title,.videoQuizTitle,.mark_name .qtContent,.mark_name,.Zy_TItle,.title')
    const options = fields.map((field,i) => ({
      key: String.fromCharCode(65+i),
      text: text(field.closest('li,label,.ans-videoquiz-opt') || field.parentElement)
    }))
    if (!fields.length) {
      for (const option of leaves(block, '.mark_letter .workTextWrap,.question-options li,.tkItem_ul li')) {
        options.push({key: String.fromCharCode(65+options.length), text: text(option)})
      }
    }
    const material = text(block.querySelector('.readDiv,.material,.reading-material'))
    return {block, fields, question: {
      ...(material ? {material} : {}),
      type: !fields.length ? 'unknown' : fields[0].type === 'checkbox' ? 'multiple_choice' : 'single_choice',
      text: text(title) || text(block), options,
      images: [...block.querySelectorAll('img')].filter(visible).map(e => e.alt || e.title || '')
    }}
  }
  const parts = snapshot ? [] : (blocks.length ? blocks : [root]).map(read).filter(p => p.fields.length)
  if (!snapshot && !parts.length) return request ? 'changed' : null
  const questions = parts.map(p => p.question)
  const key = JSON.stringify(questions)
  if (!request || snapshot) {
    const all = leaves(document, '#videoquiz,.ans-videoquiz,.tkItem,.questionLi,.TiMu,.singleQuesId')
      .filter(e => !parts.some(p => p.block.contains(e) || e.contains(p.block)))
      .map(read).filter(p => p.question.text || p.question.options.length)
    all.push(...parts)
    all.sort((a,b) => a.block.compareDocumentPosition(b.block) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1)
    return {key, questions, page: text(document.body), all_questions: all.map(p => p.question),
      indices: parts.map(p => all.indexOf(p))}
  }
  if (request.key !== key || request.answers.length !== parts.length) return 'changed'
  const button = root.querySelector('#videoquiz-submit,.ans-videoquiz-submit') || document.querySelector('#videoquiz-submit')
  if (!visible(button) || button.disabled) return 'interaction'
  for (const [i, {fields,question}] of parts.entries()) {
    const chosen = request.answers[i]
    for (const [j, field] of fields.entries()) {
      const want = chosen.includes(question.options[j].key)
      if (field.checked !== want && (want || field.type === 'checkbox')) field.click()
    }
    if (fields.some((f,j) => f.checked !== chosen.includes(question.options[j].key))) return 'interaction'
  }
  if (!visible(button) || JSON.stringify(parts.map(p => read(p.block).question)) !== key) return 'changed'
  const feedbackBlocks = parts.map(p => p.block)
  const before = feedbackBlocks.map(text)
  button.click()
  const results = questions.map(() => ({status:'unconfirmed'}))
  for (let i=0; i<25; i++) {
    await new Promise(resolve => setTimeout(resolve,120))
    const next = document.querySelector('#videoquiz-continue,.ans-videoquiz-continue')
    for (const [j,block] of feedbackBlocks.entries()) {
      if (!results[j] || !visible(block)) continue
      const result = results[j]
      const lines = text(block).split(/\n/).map(line => line.trim())
      for (const line of lines) {
        if (!line || before[j].includes(line)) continue
        const right = line.match(/^(?:正确答案|参考答案)\s*[:：]\s*(.+)$/)
        const analysis = line.match(/^(?:答案解析|解析)\s*[:：]\s*(.+)$/)
        if (right) result.correct_answer = right[1].trim()
        if (analysis) result.analysis = analysis[1].trim()
        if (/^(回答正确|答对了|回答错误|答错了)[！!。]?$/.test(line))
          result.is_correct = /正确|答对/.test(line)
        if (/^(待批阅|批阅中)$/.test(line)) result.status = 'pending_review'
        if (result.status === 'unconfirmed' && (right || /^提交成功[！!。]?$/.test(line)))
          result.status = 'submitted'
      }
    }
    if (visible(next) && i >= 4) { next.click(); break }
    if (!visible(root)) break
  }
  return {clicked:true,results}
}
