const root = path self | path dirname

# 在临时副本中执行，退出工作目录后再清理。
export def isolated [body: closure] {
    let dir = mktemp -d -t cx-test-XXXXXXXX | path expand
    try {
        cp -r ($root | path join .. cx) $dir
        do {
            cd $dir
            for key in ($env | columns | where {|key| $key =~ '(?i)^CX_' }) {
                hide-env $key
            }
            $env.CX_CACHE_DIR = ($dir | path join test-cache)
            do $body $root
        }
    } finally {
        if ($dir | path basename) =~ '^cx-test-[a-zA-Z0-9]{8}$' and ($dir | path expand) == $dir {
            rm -r --permanent $dir
        }
    }
}

export def check [script: path] {
    ^$nu.current-exe $script
    if $env.LAST_EXIT_CODE != 0 {
        error make {msg: $"测试失败：($script | path basename)"}
    }
}

export def require-anchor [src: string, anchor: string] {
    if ($src | split row $anchor | length) != 2 {
        error make {msg: $"隔离锚点缺失或重复：($anchor)"}
    }
}

# 只向临时副本写入固定字符集的合成值，保留各字段长度和前导零。
export def identities [files: list<path>] {
    let values = {
        ACCOUNT: (random int 1000..3999)
        PROFILE: (random int 4000..6999)
        PAD: ('0' + (random int 10..49 | into string))
        PUID: ('00' + (random int 50..99 | into string))
        NUMERIC: (random int 100000..499999)
        OTHER: (random int 500000..999999)
        NESTED: (random int 10000..99999)
        PERSON: ('测' + (random chars -l 2))
        SCHOOL: ('校' + (random chars -l 3))
        CAMPUS: ('院' + (random chars -l 2))
        SHORT: ('名' + (random chars -l 1))
        AUTHOR_A: (random int 0..4)
        AUTHOR_B: (random int 5..9)
        TUTOR: ('T' + (random chars -l 4))
        FIRST: ('A' + (random chars -l 3))
        SECOND: ('B' + (random chars -l 5))
        INSTRUCTOR: ('C' + (random chars -l 10))
        DRIVEID: (random int 10000..99999)
        ALT: (random chars -l 3)
    }
    for file in $files {
        let src = open -r $file
        let patched = $values | transpose key value | reduce --fold $src {|pair, text|
            $text | str replace -a ('__' + $pair.key + '__') ($pair.value | into string)
        }
        if ($patched | str replace -a '__WAV__' '') =~ '__[A-Z_]+__' {
            error make {msg: '样本中存在未登记的占位符'}
        }
        if $src != $patched { $patched | save -f $file }
    }
}
