use internal/privacy.nu
use internal/session.nu resolve
use internal/errors.nu
export use api.nu *
export use login.nu *
export use course_catalog.nu [
    "course folders"
    courses
    course
    "course from-url"
    "course chapters"
    "course progress"
    "session check"
    whoami
]
export use courseware.nu ["course materials" "chapter cards" "chapter attachments" "course tasks"]
export use chapter_content.nu "chapter content"
export use resources.nu ["resource summaries" "resource metadata" "course resources" "download url" download]
export use pages.nu *
export use media.nu *

# 获取当前会话。
@example '检查是否已加载会话' { cx session | is-not-empty }
export def session [
    --session: record # 本次使用的会话，默认使用已加载的会话
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: nothing -> record {
    $in | privacy output --preserve $redact $session true false {
        resolve $session
    }
}

# 导出资源清单。
@example '导出脱敏的资料清单' { cx courses | first | cx course materials | cx resource manifest materials.json --redact }
export def "resource manifest" [
    file: path # 输出文件路径，支持 JSON、NUON 和 CSV
    --force(-f) # 覆盖已有文件
    --redact # 用等长星号遮盖姓名、学校、UID 和 PUID
]: [
    record -> nothing
    list -> nothing
] {
    let input = $in
    let file_span = (metadata $file).span
    let rows = if $redact { privacy mask $input null false false } else { $input }
    match (
        $file
        | path parse
        | get extension
        | str lowercase
    ) {
        json => {
            $rows | to json | save -r --force=$force $file
        }
        nuon => {
            $rows | to nuon | save -r --force=$force $file
        }
        csv => {
            $rows | reject -o raw | to csv | save -r --force=$force $file
        }
        _ => {
            errors raise '仅支持 .json、.nuon 或 .csv 文件' --labels [
                (
                    errors label '请使用 .json、.nuon 或 .csv 后缀' $file_span
                )
            ]
        }
    }
}

# 加载当前会话。
@example '从本地文件加载会话' { open session.json | cx load }
export def --env load [
    value?: record # 会话记录，默认读取管道
]: [
    nothing -> nothing
    record -> nothing
] {
    let input = $in
    let selected = if $value == null { $input } else { $value }
    if $selected == null {
        errors raise "请使用 cx load $session 或 $session | cx load" --hint "例如：open session.json | cx load"
    }
    $env.CX_SESSION = (resolve $selected)
}

export use tools.nu *
export use planner.nu *
export use lookup.nu *
export use calendar.nu *

# 已有环境设置优先，1 表示按需串行读取。
export-env {
    $env.CX_HEADED = ($env.CX_HEADED? | default false)
    $env.CX_POOL = ($env.CX_POOL? | default true)
    $env.CX_CACHE = ($env.CX_CACHE? | default true)
    $env.CX_THREAD = ($env.CX_THREAD? | default 3)
}
export use presentation.nu *
export use export.nu "course export"
export use study.nu *
export use trees.nu *
