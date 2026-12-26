use ../cx
use ../cx/internal/session.nu
use std/assert

def probe [--session: record] {
    session resolve $session
}

hide-env --ignore-errors CX_SESSION
let a = {cookie: 'test=a'}
let b = {cookie: 'test=b'}
assert error { probe }
assert equal (probe --session $b) $b
assert equal $env.CX_SESSION? null
cx load $a
assert equal (probe) $a
assert equal (probe --session null) $a
let empty = null
assert equal (probe --session $empty) $a
assert equal (probe --session {}) {}
assert equal (probe --session $b) $b
assert equal (probe) $a
$b | cx load
assert equal (probe) $b
assert error { cx load }
assert error { do {|| 'invalid' } | cx load }
assert equal (probe) $b

