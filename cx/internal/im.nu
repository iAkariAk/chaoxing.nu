use net.nu
use temporal.nu

const home = 'https://fe.chaoxing.com/front/webim/index.html'

export def conversations [obj] {
    let rows = $obj.data?.channel_infos?
    if ($rows | describe) !~ '^(list|table)' { error make {msg: 'CX_PARSE_ERROR 消息响应缺少会话列表'} }
    $rows | each {|r|
        let m = $r.meta? | default {}
        let payload = try { if ($m.payload? | describe) == 'string' { $m.payload | from json } else { $m.payload? } }
        let body = $payload.bodies?.0?
        let card = $payload.ext?.attachment?.att_chat_course?
        let text = if ($body.msg? | describe) == 'string' { $body.msg }
        {id: $r.channel_id? type: $r.session_type? unread: $r.unread_num? pinned: $r.is_top?
         message_id: $m.id? sender_id: $m.from? message_type: $body.type?
         name: $card.title? subtitle: $card.subTitle?
         text: ($text | default --empty $card.title? | default --empty $card.subTitle?)
         updated: (temporal instant $m.timestamp?) created: (temporal instant $r.created_at?) raw: $r}
    }
}

# 会话列表由网页的环信 SDK 提供。仅向固定服务发送 IM 凭证，不携带学习通 Cookie，不跟随重定向。
export def fetch [s, opts] {
    let info = try {
        let page = net fetch $s $home $home
        let src = $page.body | query web -q 'script[src]' -a src | where $it =~ 'main-[\w-]+\.js' | first
        let url = net absolute $home $src
        if $url !~ '^https://fe\.chaoxing\.com/' { error make {msg: 'unexpected host'} }
        let js_res = net send-once $s $url GET null false {} ($s.timeout? | default $net.default_timeout) --retry --phase 'im-bundle'
        if $js_res.status != 200 { error make {msg: 'CX_HTTP_ERROR 无法读取 IM 脚本'} }
        let js = $js_res.body | default ''
        let app = $js | parse -r 'VITE_HX_APPKEY\|\|"([a-zA-Z0-9_-]+)#([a-zA-Z0-9_-]+)"' | first
        let auth = net fetch $s 'https://learn.chaoxing.com/apis/user/getUserImToken' $home --xhr
        let user = $auth.body | from json | get msg
        if ($user.uid | into string) !~ '^\d+$' or ($user.hxToken | is-empty) { error make {msg: 'invalid session'} }
        {
            url: $"https://a3-vip6.easemob.com/($app.capture0)/($app.capture1)/sdk/user/($user.uid)/user_channels/list"
            token: $user.hxToken
        }
    } catch {|e|
        net check-fatal $e.msg
        error make {msg: 'CX_UNSUPPORTED 无法取得网页会话参数'}
    }
    net pages $opts '' --cursor {|i cursor|
        let url = net query $info.url {limit: 50 cursor: $cursor need_mark: 'true' needEmptySession: 'true'}
        let res = try {
            net send-once $s $url GET null false {Authorization: $"Bearer ($info.token)" Content-Type: 'application/json'} ($s.timeout? | default $net.default_timeout) --retry --phase 'im-channels'
        } catch {|e| if $e.msg =~ '^CX_' { error make {msg: $e.msg} } else { error make {msg: 'CX_HTTP_ERROR 会话查询失败'} } }
        if $res.status == 429 { error make {msg: 'CX_RATE_LIMITED 会话查询已限流'} }
        if $res.status == 401 { error make {msg: 'CX_AUTH_EXPIRED 消息凭据已过期'} }
        if $res.status != 200 { error make {msg: 'CX_HTTP_ERROR 会话列表不可用'} }
        let obj = try { $res.body | from json } catch { error make {msg: 'CX_PARSE_ERROR 消息响应格式异常'} }
        let rows = if $opts.full { $res | select status body } else if $opts.raw { $res.body } else { conversations $obj }
        {rows: $rows next: ($obj.data?.cursor? | default --empty null)}
    }
}
