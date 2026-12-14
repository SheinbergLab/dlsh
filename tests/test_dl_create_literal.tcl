#!/usr/bin/env dlsh
#
# test_dl_create_literal.tcl
#   dl_create and its shorthands (dl_slist, dl_ilist, dl_llist, ...) take
#   their elements as data. They used to evaluate "dl_append name {elem}"
#   per element, so braces broke them and an element could run as script.
#
#   Usage:  dlsh test_dl_create_literal.tcl        (exits non-zero on failure)

# --- dlsh bootstrap ---
if {[catch {package require dlsh}]} {
    foreach path {/usr/local/dlsh/dlsh.zip /usr/local/lib/dlsh.zip} {
        if {[file exists $path]} {
            catch {zipfs mount $path /dlsh}
            set base [file join [zipfs root] dlsh]
            set ::auto_path [linsert $::auto_path 0 ${base}/lib]
            break
        }
    }
    package require dlsh
}

set ::fail 0
proc check {label got want} {
    if {$got eq $want} { puts "OK   $label" } \
    else { puts "FAIL $label -> got {$got} want {$want}"; incr ::fail }
}
proc raises {label script {pattern *}} {
    if {[catch {uplevel 1 $script} err]} {
        if {[string match $pattern $err]} { puts "OK   $label ($err)" } \
        else { puts "FAIL $label -> raised {$err}, wanted $pattern"; incr ::fail }
    } else { puts "FAIL $label -> did not raise"; incr ::fail }
}

# --- string elements are kept exactly ---------------------------------------
set odd [list "a\{b" "c\}d" "\{\}" "tail\\" "x\\\ny" "p\} ; set ::ran 1 ; \{q" \
             {[set ::ran 2]} {$::ran} "-1" "a b"]
set ::ran 0
set s [dl_slist {*}$odd]
check "braces, backslashes, brackets kept" [dl_tcllist $s] $odd
check "nothing evaluated" $::ran 0
check "dl_create string too" [dl_tcllist [dl_create string {*}$odd]] $odd
check "empty strings still skipped" [dl_tcllist [dl_slist "" a "" b ""]] {a b}
check "no elements" [dl_length [dl_slist]] 0

# --- numbers parse as before ------------------------------------------------
check "ints" [dl_tcllist [dl_ilist " 4 " 0x10 -7 +3]] {4 16 -7 3}
check "chars wrap" [dl_tcllist [dl_clist 255 -1 256]] {255 255 0}
check "floats" [dl_tcllist [dl_flist 1 2.5]] {1.0 2.5}
check "int64" [dl_tcllist [dl_wlist 5000000001]] 5000000001
check "double" [dl_tcllist [dl_dlist 0.1]] 0.1
check "dl_create short" [dl_tcllist [dl_create short 1 2]] {1 2}
raises "bad int" { dl_ilist 1 x 3 } {expected integer but got "x"}
raises "a list is not an int" { dl_ilist "1 2" } {expected integer*}
raises "a brace is just a bad int" { dl_ilist "1\}" } {expected integer*}
raises "bad datatype" { dl_create bogus 1 } {dl_create: bad datatype}

# a bare dl_create once overran its argument array
for {set i 0} {$i < 200} {incr i} { dl_create; dl_create long }
check "bare dl_create" [dl_datatype [dl_create]] long

# --- lists of lists: names and literal lists as before ----------------------
set I [dl_ilist 7 8]
set W [dl_wlist 5000000001 2]
proc shape {l} {
    lmap i [dl_tcllist [dl_fromto 0 [dl_length $l]]] {
        list [dl_datatype $l:$i] [dl_tcllist $l:$i]
    }
}
check "by name" [shape [dl_llist $I $I]] {{long {7 8}} {long {7 8}}}
check "literal lists" [shape [dl_llist "1 2" "3.5 4"]] {{long {1 2}} {float {3.5 4.0}}}
check "a literal after a wide list is wide" \
    [shape [dl_llist $W "1 5000000001"]] {{int64 {5000000001 2}} {int64 {1 5000000001}}}
check "a literal before it is not" \
    [shape [dl_llist "1 5000000001" $W]] {{float {1.0 5000000000.0}} {int64 {5000000001 2}}}
raises "unknown name" { dl_llist nosuchlist } {dynlist "nosuchlist" not found}
raises "a brace is just an unknown name" { dl_llist "a\{b" } {dynlist "a\{b" not found}
check "empty skipped" [shape [dl_llist "" $I]] {{long {7 8}}}

# --- many elements --------------------------------------------------------
set many {}
for {set i 0} {$i < 100000} {incr i} { lappend many "r$i,\{$i\}" }
set s [dl_slist {*}$many]
check "100000 strings" [list [dl_length $s] [dl_get $s 99999]] [list 100000 "r99999,\{99999\}"]

proc made {} { return [dl_slist "x\}" y] }
check "returned from a proc" [dl_tcllist [made]] [list "x\}" y]

if {$::fail} { puts "FAILURE: $::fail check(s) failed"; exit 1 }
puts "all checks passed"
exit 0
