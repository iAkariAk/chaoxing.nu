use cx

let manifest = open commands.nuon
let commands = scope commands | where name =~ '^cx '
let stale = $manifest | columns | where {|name| $name not-in $commands.name }
if ($stale | is-not-empty) {
    error make {msg: $"契约清单含失效命令：($stale | str join ', ')"}
}

# 按公开签名生成流断言，让 Nu 在隔离副本中解析实际命令。
let streams = $commands | each {|cmd|
    let name = $cmd.name
    let kind = $manifest | get -o $name
    let expected = match $kind {
        paged_stream | traversal_stream | dispatch | mode_dependent => true
        direct_record | direct_record_offline_skip | direct_scalar | direct_table | offline_list | offline_dispatch | nothing => false
        _ => { error make {msg: $"命令缺少有效契约：($name)"} }
    }
    let collect = 'collect' in ($cmd.signatures | values | first | get parameter_name)
    if $expected != $collect {
        error make {msg: $"($name) 的 --collect 与契约不符"}
    }
    if $kind in [paged_stream traversal_stream] {
        let prefix = if ($cmd.signatures | columns | first) != 'record' {
            ''
        } else if $kind == 'paged_stream' { '$c | ' } else { '$ch | ' }
        let suffix = if $name in ['cx search' 'cx course search' 'cx drive search'] { ' demo' } else { '' }
        'if (' + $prefix + $name + $suffix + ' | describe --no-collect) != "stream" { error make {msg: "' + $name + ' 应返回流"} }'
    }
}
# 共享运行期样本，再执行生成的流断言。
(['source runtime.nu'] | append $streams | str join (char nl)) | save contracts.nu
