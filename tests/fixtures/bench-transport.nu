    # 只允许两类合成页面，不访问任何主机。
    let uri = $target | url parse
    let body = if $uri.path =~ '/knowledge/cards$' {
        '<div class="ans-cc"><p>Demo</p></div><script>mArg = {"defaults":{"cardid":"demo"},"attachments":[]};</script>'
    } else if $uri.path =~ '/coursedata/stu-datalist$' {
        if $uri.query =~ 'dataId=' {
            '<div class="dataBody_td" type="pdf" dataname="Doc.pdf" dataid="101" objectid="sheet"></div>'
        } else {
            1..100 | each {|i| $'<div class="dataBody_td" type="folder" dataname="Folder($i)" dataid="($i)"></div>' } | str join
        }
    } else { error make {msg: '未定义的基准页面'} }
    {status: 200 body: $body headers: {response: []}}
