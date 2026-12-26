export def execute [s, task, visible, solve] {
    if $task.kind == 'quiz' { error make {msg: '测验不能启动'} }
    if $env.CX_FIXTURE_PAUSE? == true { return 'interaction' }
    if $task.kind == 'audio' { return 'failed' }
    if $task.job_id == 'v_todo' and ($env.CX_FIXTURE_STUDY_DONE_FILE? | is-not-empty) {
        'v_todo' | save -f $env.CX_FIXTURE_STUDY_DONE_FILE
    }
    'ended'
}
