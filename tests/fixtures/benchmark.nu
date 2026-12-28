use cx
use cx/courseware.nu
use cx/resources.nu
use cx/internal/pacing.nu
use cx/internal/cache.nu
use cx/internal/workers.nu

if not ((open -r cx/internal/net.nu) | str contains '未定义的基准页面') {
    error make {msg: '请运行 nu tests/bench.nu'}
}
cx load {cookie: 'synthetic'}
$env.CX_THREAD = 4
let course = {course_id: '1' class_id: '2' cpi: '3'}
let lookup = {|id| {name: $id} }
let rows = 0..9999 | each {|i| {object_id: ($i mod 128 | into string)} }
let html = '<div class="ans-cc"><a href="/a">A</a><img src="/x" alt="pic" mid="1"></div><script>mArg = {"defaults":{"cardid":"c"},"attachments":[]};</script>'

def measure [label, expected, action] {
    let start = date now
    let count = do $action
    if $count != $expected { error make {msg: $"基准结果数量不符 ($label) ($count)"} }
    print $"($label)    ($count)    ((date now) - $start)"
}

measure '批量写入摘要' 70 {
    1..70 | each {|i| {object_id: ($i | into string)} } | resources resolve-rows {|id| {name: $id size: 10b} } false --session {cookie: synthetic} | length
}
measure '批量读取摘要' 70 {
    1..70 | each {|i| {object_id: ($i | into string)} } | cx resource summaries --collect | length
}
let cfg = cache settings
measure '复用卡片入口' 50 { 1..50 | each { cache route-index synthetic cards $cfg } | length }
measure '主机调度' 129 { 1..129 | workers map --ready { pacing request 'https://example.invalid' { 1 } } | math sum }
measure '缓存查找' 10000 { $rows | resources resolve-rows $lookup false | length }
measure '重复资源' 1000 { $rows | first 1000 | resources resolve-rows $lookup false | length }
measure '首条输出' 1 { $rows | resources resolve-rows $lookup false | take 1 | length }
measure '章节卡片' 100 {
    1..100 | each {|i| $course | insert chapter_id ($i | into string) } | cx chapter cards --index 0 --collect | length
}
let resource_html = '<div class="ans-cc"><p>Demo</p><img src="/decoration"></div><script>mArg = {"attachments":[{"type":"video","objectid":"example"}]};</script>'
for brief in [false true] {
    measure $"资源解析 lightweight=($brief)" 500 {
        1..500 | each { courseware card-args $resource_html --resources=$brief | get attachments.0.objectid } | length
    }
}
measure '图文解析' 500 { 1..500 | each { courseware card-args $html | get images.0.alt } | length }
measure '收集多目录资源' 100 { $course | cx course resources --source material --quick --all --collect | length }
measure '递归资料目录' 100 { $course | cx course materials --recursive --all | where kind != folder | length }
for width in [1 2 4 8 16] {
    $env.CX_THREAD = $width
    measure $"并发 ($width)" 48 {
        1..48 | workers map --bulk { let n = $in; sleep 5ms; $n } | length
    }
}
for blocks in [1 16 64] {
    let file = $"fixture-($blocks).bin"
    let block = '' | fill -c x -w 1048576
    1..$blocks | each { $block } | str join | save -r $file
    let marker = $"($file).sha256"
    let stat = ls -l $file | first
    [(open -r $file | hash sha256) ($stat.size | into int) ($stat.modified | into int)] | str join ':' | save -r $marker
    for fast in [false true] {
        measure $"校验 ($blocks)MiB fast=($fast)" 1 { resources verified $marker $file $fast | into int }
    }
}
