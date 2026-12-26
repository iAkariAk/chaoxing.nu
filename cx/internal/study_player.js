// playwright-cli run-code 模板。首次调用定位任务，后续调用只观察同一播放器。
async page => {
  const task = __TASK__
  const context = page.context()
  const allowed = url => /^https:\/\/([\w-]+\.)*(chaoxing|cldisk)\.com\//i.test(url)
  const quiz = /\/(?:work|exam|quiz|test)(?:[/.?]|$)/i
  if (task.url) {
    await context.route('**/*', route => {
      const r = route.request()
      if (r.isNavigationRequest() && (!allowed(r.url()) || quiz.test(r.url()))) return route.abort()
      return route.continue()
    })
    await page.goto(task.url, {waitUntil:'domcontentloaded', timeout:20000})
  }
  for (let attempt = 0; attempt < 16; attempt++) {
    if (/passport|login/i.test(page.url())) return 'login'
    const candidates = []
    for (const frame of page.frames()) {
      if (!allowed(frame.url()) || quiz.test(frame.url())) continue
      const id = new URL(frame.url()).searchParams
      let matched = [id.get('jobid'), id.get('jobId')].includes(task.job)
      if (frame.parentFrame()) {
        const el = await frame.frameElement()
        const data = await el.evaluate(e => {
          let p = {}
          try { p = JSON.parse(e.getAttribute('data') || '{}') } catch {}
          return [p.jobid, p.jobId, p._jobid, e.getAttribute('jobid'), e.dataset.jobid]
        })
        matched ||= data.some(v => v != null && String(v) === task.job)
        if (matched && !(await el.isVisible())) continue
      }
      if (matched) candidates.push(frame)
    }
    if (candidates.length > 1) return 'ambiguous'
    if (candidates.length === 1) {
      const frame = candidates[0]
      if (['document','reading'].includes(task.kind)) {
        if (frame.parentFrame()) await (await frame.frameElement()).scrollIntoViewIfNeeded({timeout:3000})
        return 'reading'
      }
      const inspect = __POPUP__
      const popup = await frame.evaluate(inspect, task.response)
      if (popup?.questions) {
        const all = []
        popup.pages = []
        for (const f of page.frames()) {
          if (!allowed(f.url()) || quiz.test(f.url())) continue
          if (f.parentFrame() && !await (await f.frameElement()).isVisible()) continue
          const data = f === frame ? popup : await f.evaluate(inspect, {snapshot:true})
          if (f === frame) popup.indices = popup.indices.map(i => i + all.length)
          popup.pages.push(data.page)
          all.push(...data.all_questions)
        }
        popup.all_questions = all
      }
      if (popup) return typeof popup === 'string' ? popup : encodeURIComponent(JSON.stringify(popup))
      const media = frame.locator(task.kind)
      if (await media.count() === 1) {
        const result = await media.evaluate(async (m, start) => {
          if (m.error) return 'failed'
          if (m.ended) return 'ended'
          if (start && m.paused) {
            try {
              await Promise.race([m.play(), new Promise(resolve => setTimeout(resolve, 2000))])
            } catch { return 'interaction' }
          }
          if (m.paused) return 'interaction'
          return m.currentTime
        }, task.start)
        return result
      }
    }
    await page.waitForTimeout(500)
  }
  return 'missing'
}
