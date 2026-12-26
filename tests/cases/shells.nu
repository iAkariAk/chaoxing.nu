let shells_checks = {
    'drive shell': {||
        try {
            '<div class="login-down-content"><li>Exit</li></div>' | cx parse drive | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_UNSUPPORTED'
        }
    }
    'message shell': {||
        try {
            '<div class="app-loading"></div>' | cx parse messages | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_UNSUPPORTED'
        }
    }
    'schedule shell': {||
        try {
            '<ul class="settingSelectYear"><li>Year</li></ul>' | cx parse schedule | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_UNSUPPORTED'
        }
    }
    'groups shell': {||
        try {
            '<div class="groupIndexBox"><li>Menu</li></div>' | cx parse groups | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_UNSUPPORTED'
        }
    }
    'notes shell': {||
        try {
            '<div class="createNote"><li>New</li></div>' | cx parse notes | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_PARSE_ERROR'
        }
    }
    'notice shell': {||
        try {
            '<div class="noticeMain"><li>Menu</li></div>' | cx parse notices | ignore
            false
        } catch {|e|
            $e.msg =~ 'CX_PARSE_ERROR'
        }
    }
}
