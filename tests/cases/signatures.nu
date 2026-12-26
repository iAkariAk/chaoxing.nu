let signatures_checks = {
    'all commands documented': {||
        scope commands | where name =~ '^cx ' | all {|cmd| ($cmd.description | is-not-empty) and ($cmd.examples | is-not-empty) }
    }
    'documented parameter help': {||
        scope commands | where name =~ '^cx ' | all {|cmd|
            $cmd.signatures | values | flatten | where parameter_type in [named positional switch] | all {|p| $p.description | is-not-empty}
        }
    }
    'example syntax': {||
        let vars = 'let $video = {}; let $audio = {}; let $document = {}; let $item = {}; '
        scope commands | where name =~ '^cx ' | each --flatten {get examples} | all {|x| ($vars + $x.example) | nu-check}
    }
    'enum candidates': {||
        let flags = scope commands | where name =~ '^cx ' | each --flatten {get signatures | values | first}
        let sources = $flags | where parameter_name == source | get 0.completion
        let conflicts = $flags | where parameter_name == conflict | get 0.completion
        let formats = $flags | where parameter_name == format | get completion | flatten
        $sources == [all material chapter] and $conflicts == [skip overwrite rename error] and 'UTF8i' in $formats and 'markdown' in $formats
    }
    'typed command boundaries': {||
        scope commands | where name =~ '^cx ' | all {|cmd|
            $cmd.signatures | values | all {|params|
                let bounds = $params | where parameter_type in [input output]
                ($bounds | length) == 2 and ($bounds | all {|p| $p.syntax_shape not-in [any null ''] })
            }
        }
    }
    'typed card pipeline': {||
        let record = $ch | cx chapter cards --index 0 | first | cx chapter attachments
        let rows = [$ch] | cx chapter cards | cx chapter attachments
        let pages = [$ch] | cx chapter cards --raw | cx parse cards | cx parse attachments
        ($record | length) == 1 and ($rows.job_id == $pages.job_id) and ($rows | length) == 2
    }
    'typed response modes': {||
        let raw = cx courses --collect --raw
        let full = cx courses --collect --full
        let many = cx courses --raw --all
        ($raw | describe) == 'string' and $full.status == 200 and ($many | first) == $raw and (($full | cx parse courses | first).name == 'Algebra')
    }
    'no invented file name': {||
        let a = {
            attachments: [
                {
                    type: image
                    property: {objectid: example, size: 0}
                }
            ]
        } | cx parse attachments | first
        'name' not-in $a and 'name_fallback' not-in $a and 'job_id' not-in $a and $a.size == 0b and not $a.is_job
    }
}
