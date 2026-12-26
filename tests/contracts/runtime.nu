use cx
cx load {cookie: "_uid=__ACCOUNT__"}
$env.CX_FIXTURE_GRADES = "ok"
let base = "https://mooc1.chaoxing.com"
let list = $"($base)/list"
let detail = $"($base)/detail"
let c = {course_id: "001" class_id: "002" cpi: "3" url: $"($base)/mycourse/stu"}
let ch = ($c | merge {chapter_id: "12" number: "1.1"})
$c | cx study run --collect | ignore
if (cx session check | describe --no-collect) !~ "^record" { error make {msg: "session check must return record"} }
if (cx whoami | describe --no-collect) !~ "^record" { error make {msg: "whoami must return record"} }
if (cx user profile --url $"($base)/profile" | describe --no-collect) !~ "^record" { error make {msg: "user profile must return record"} }
if ($c | cx course | describe --no-collect) !~ "^record" { error make {msg: "course must return record"} }
if (cx resource metadata obj | describe --no-collect) !~ "^record" { error make {msg: "resource metadata must return record"} }
if (cx drive quota | describe --no-collect) !~ "^record" { error make {msg: "drive quota must return record"} }
if ([{type: "chat" unread: 1}] | cx messages unread | describe --no-collect) !~ "^record" { error make {msg: "messages unread must return record"} }
if (cx api get $"($base)/echo" | describe --no-collect) != "string" { error make {msg: "api get must return string"} }
if (cx api object obj | describe --no-collect) != "string" { error make {msg: "api object must return string"} }
if (cx schedule next --at 2026-01-05T08:10:00Z | describe --no-collect) !~ "^record" { error make {msg: "schedule next must return record"} }
if (cx course folders | describe --no-collect) !~ "^(table|list)" { error make {msg: "course folders must return table"} }
if ($c | cx attendance summary | describe --no-collect) !~ "^(table|list)" { error make {msg: "attendance summary must return table"} }
if (cx schedule today --at 2026-01-05T08:00:00Z | describe --no-collect) !~ "^(table|list)" { error make {msg: "schedule today must return table"} }
if (cx schedule tomorrow --at 2026-01-11T08:00:00Z | describe --no-collect) !~ "^(table|list)" { error make {msg: "schedule tomorrow must return table"} }
if (cx schedule current --at 2026-01-05T08:00:00Z | describe --no-collect) !~ "^(table|list)" { error make {msg: "schedule current must return table"} }
if ("obj" | cx video | describe --no-collect) !~ "^record" { error make {msg: "video single must return record"} }
if ([{object_id: "obj"}] | cx video | describe --no-collect) != "stream" { error make {msg: "video batch must stream"} }
if (cx homework detail --url $detail | describe --no-collect) !~ "^record" { error make {msg: "homework detail single must return record"} }
if ([{url: $detail}] | cx homework detail | describe --no-collect) != "stream" { error make {msg: "homework detail batch must stream"} }
if ($c | cx course chapters --raw | describe --no-collect) != "string" { error make {msg: "course chapters --raw single must return string"} }
if ([$c] | cx course chapters --quick | describe --no-collect) != "stream" { error make {msg: "course chapters batch must stream"} }
if (cx grades --url $list | describe --no-collect) != "stream" { error make {msg: "grades list must stream"} }
if ($c | cx grades --summary | describe --no-collect) !~ "^record" { error make {msg: "grades --summary single must return record"} }
if ($c | cx course assessment | describe --no-collect) !~ "^record" { error make {msg: "course assessment single must return record"} }
if ([$c] | cx course assessment | describe --no-collect) != "stream" { error make {msg: "course assessment batch must stream"} }
