use cx
use cx\internal\util.nu check-command

const BANNER_FONT = "ANSI Shadow"

def check-dependencies [] {
    let chaos_dependencies = [
        [command feature];
        [figlet  生成AsciiArt]
        [glow    markdown预览]
    ]

    let missing_commands = $chaos_dependencies | check-command | append (cx doctor) | where not available

    if ($missing_commands | is-not-empty) {
        print $"缺失命令: \n($missing_commands | each { |{$command, $feature}|
        $"($command): \(($feature)\)"
    } | str join '\n')"
        exit 1
    }
}

def require-font [] {
    let font_dir = figlet -list | lines | first | parse -r 'Fonts in (?<font_dir>.*)\:' | first | get font_dir | path parse
    let font_file = $font_dir | path join $"($BANNER_FONT).flf"
    if not ($font_file | path exists) {
        print $"未安装($BANNER_FONT)字体, 将自动安装到($font_file)"
        http get $"https://raw.githubusercontent.com/xero/figlet-fonts/refs/heads/main/($BANNER_FONT | url encode --all).flf" | save $font_file -f
    }
}

check-dependencies
require-font

let session_file = "~/.chaos/session.json"
let session = if ($session_file | path exists) {
    $session_file | open
} else {
    let session = cx session login
    $session | save -f $session_file
    $session
}

$session | cx load

let banner = figlet -f $BANNER_FONT Chaos-TUI
let banner_height = $banner | lines | length

def "tui searchable-table" [
    --title: string
    --search-placeholder: string
    --search-columns: list<string>
    --table-columns: list<string>
    --table-column-sizes: list<any>
    --border: string
    --id: string
    --data: any
    --from: string
    --on-select: closure
    --index(-i)
    --icons(-o)
    --multi(-m)
    --focus
] {
    let search_flags = {
        bind: '/'
        columns: $search_columns
        border: $border
        placeholder: $search_placeholder
        id: (if $id != null { $"($id)_search" } else { null })
    } | compact

    let table_flags = {
        title: $title
        columns: $table_columns
        column-sizes: $table_column_sizes
        border: $border
        data: $data
        id: $id
        from: $from
        on-select: $on_select
        index: $index
        icons: $icons
        multi: $multi
        focus: $focus
    } | compact

    $in | tui split --vertical --sizes [3] [
        (tui search -f ...$search_flags
       | tui table ...$table_flags)
    ]
}

def "cx profile" [] {
    [
        {|| cx whoami | into record  }
        {|| cx user profile | into record }
    ]
    | par-each { |f| do $f }
    | reduce --fold {} { |it, acc| $acc | merge $it}
    | select name school avatar course_count logged_in
}

def map-keys [transform: closure]: record -> record {
    transpose key value
    | update key { do $transform $in }
    | transpose -r -d
}

def preview-markdown []: string -> string {
    glow -s dark -
}

def profile [] {
    tui tab "Profile" --id "profile" [
        (cx profile | tui split --sizes [6] --vertical [
            (tui label $banner --id banner)
            (tui split --sizes [16 1fr] [
                (tui image --id avatar --title 头像 (cx api get --raw --collect $in.avatar))
                ($in | reject avatar | map-keys {|key|
                    match $key {
                        "name"         => "姓名"
                        "school"       => "学校"
                        "course_count" => "课程总数"
                        "logged_in"    => "登录"
                    }
                }
                | transpose key value
                | each {|entry| $"($entry.key): ($entry.value)"}
                | tui tree --title "我是谁" --id profile_info)
            ])
        ])
    ]
}

def message [] {
    tui tab "Message" --id "message" [
        (tui split --sizes [70%] [
            (cx messages | tui table --columns [name text] --id current_message --title "消息")
            (tui preview -t --id message_preview --from current_message {|message| $message.text? | default --empty '暂无消息摘要' })
        ])
    ]
}

def homework [] {
    tui tab "Homework" --id homework [
        (cx homework --all | tui split --sizes [60%] [
            (tui searchable-table --search-columns [course_name name] --table-columns [course_name name status deadline] --id current_homework --title 作业)
            (tui preview -t --id current_homework_preview --from current_homework {|row| $row | cx homework detail --format markdown --collect | preview-markdown })
        ])
    ]
}

def course [] {
    tui tab "Course" --id course [
        (tui split --sizes [20% 20%] [
            (cx courses | tui table --columns [name] --id current_course --title "课程")
            (tui table --from current_course --columns [name] --title "课程章节" --id current_chapter {|row| $row | cx course chapters --quick })
            (tui preview -t --id current_course_content_preview --from current_chapter --title "章节内容" {|chapter| $chapter | cx chapter content --format markdown | first | preview-markdown })
        ])
    ]
}
def keybind [] {
    tui bind c {|state|
        let page_copyable_contents = [
            [page, source];
            [($.profile) ($.values.profile_info.value)]
            [($.homework) ($.values.current_homework_preview.text)]
        ]
        for {$page, $source} in $page_copyable_contents {
            if ($state.values | get $page) {
                $state | get $source | clip copy 
            }
        }
    } | tui bind v { |state|
        if $state.values.homework {
            {action: suspend, hook: {|state| $state.context.detail | ^code -}}
        }
    }
}

tui label --titlebar --id topbar ChaosTUI
| profile
| message
| homework
| course
| keybind
| tui label --id bottom_version --status $"cx (cx version)"
| tui run -d
