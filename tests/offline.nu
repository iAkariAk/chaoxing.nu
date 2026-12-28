# 仅由 run.nu 在临时副本中运行。所有响应均来自 fixtures/transport.nu。
use cx
use cx/resources.nu
use cx/internal/pacing.nu
use cx/internal/workers.nu
use cx/internal/study_browser.nu
use cx/internal/study_bank.nu
let base = 'https://mooc1.chaoxing.com'
let list = $"($base)/list"
let detail = $"($base)/detail"

let c = {
    course_id: '001'
    class_id: '002'
    cpi: '3'
    url: $"($base)/mycourse/stu"
}

let ch = $c | merge {chapter_id: '12' number: '1.1'}

const existing = path self

let dir = $existing | path dirname
if not ((open -r ($dir | path join 'cx/internal/net.nu')) | str contains '    fixture $target $method $form $json $h') {
    error make {msg: '请通过 tests/run.nu 运行隔离测试'}
}
cx load {cookie: '_uid=__ACCOUNT__'}

source assertions.nu
source fixtures/reviews.nu
source cases/commands.nu
source cases/study.nu
source cases/reviews.nu
source cases/streams.nu
source cases/content.nu
source cases/privacy.nu
source cases/queries.nu
source cases/calendar.nu
source cases/workers.nu
source cases/signatures.nu
source cases/cards.nu
source cases/portal.nu
source cases/shells.nu
source cases/assessments.nu
source cases/chapters_schedule.nu
source cases/media.nu
source cases/identity.nu
source cases/navigation.nu
source cases/exports.nu
source cases/pagination.nu
source cases/network.nu
source cases/errors.nu
source cases/returns.nu
source cases/study_plan.nu

let suites = {
    study: $study_checks
    reviews: $reviews_checks
    streams: $streams_checks
    content: $content_checks
    privacy: $privacy_checks
    queries: $queries_checks
    calendar: $calendar_checks
    workers: $workers_checks
    signatures: $signatures_checks
    cards: $cards_checks
    portal: $portal_checks
    shells: $shells_checks
    assessments: $assessments_checks
    chapters_schedule: $chapters_schedule_checks
    media: $media_checks
    identity: $identity_checks
    navigation: $navigation_checks
    exports: $exports_checks
    pagination: $pagination_checks
    network: $network_checks
    errors: $errors_checks
    returns: $returns_checks
    study_plan: $study_plan_checks
}
let edges = $suites | values | reduce --fold {} {|suite, acc|
    let duplicates = $suite | columns | where {|name| $name in $acc or $name in $cases }
    if ($duplicates | is-not-empty) {
        error make {msg: $"测试名称重复：($duplicates | str join ', ')"}
    }
    $acc | merge $suite
}
let checks = $cases | merge $edges

let commands = scope commands | where name =~ '^cx ' | where name !~ '^cx (session( |$)|load$)' | get name | str replace -r '^cx ' '' | sort | append ($edges | columns)

let group = $env.CX_TEST_SUITE
let selected = match $group {
    '' => $commands
    commands => ($commands | where {|n| $n not-in $edges })
    _ => ($suites | get -o $group | default {} | columns)
}
let filtered = $selected | where {|n| $n | str contains -i $env.CX_TEST_FILTER }
if ($filtered | is-empty) { error make {msg: '未匹配任何测试，请检查 --suite 和 --filter'} }
let order = if $env.CX_TEST_SHUFFLE == 'true' { $filtered | shuffle } else { $filtered }
let results = $order | each {|cmd|
    try {
        let check = $checks | get $cmd
        let ok = do $check
        {command: $cmd result: (if $ok == true { 'pass' } else { 'mismatch' })}
    } catch {|e|
        let failure = flag-failure $e.msg
        {command: $cmd result: 'error' assertion: $failure}
    }
}

let failures = $results | where result != pass
print ($results | to json -r)
if ($failures | is-not-empty) {
    print -e ($failures | to nuon)
    exit 1
}
