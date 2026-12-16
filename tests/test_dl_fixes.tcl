#!/usr/bin/env dlsh
#
# test_dl_fixes.tcl
#   Regression tests for bugs found while writing the dserv help entries
#   for undocumented dl_/dg_ commands (2026-12).  Each section names the
#   command and the old wrong behavior.
#
#   Usage:  dlsh test_dl_fixes.tcl
#   Exits non-zero on any failure.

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

set ::failures 0
proc check {label got want} {
    if {$got eq $want} {
        puts "OK   $label"
    } else {
        puts "FAIL $label -> got {$got} want {$want}"
        incr ::failures
    }
}
# values rounded, for float results
proc rnd {l {digits 4}} {
    lmap v [dl_tcllist $l] {format %.${digits}f $v}
}

###########################################################################
# dg_toHybridJSON with no args segfaulted; extra args were ignored
###########################################################################

check "dg_toHybridJSON with no args is a usage error" \
    [catch {dg_toHybridJSON} e] 1
check "  ...message" $e {wrong # args: should be "dg_toHybridJSON dyngroup"}
set g [dg_create]
dg_addExistingList $g [dl_ilist 1 2] x
check "dg_toHybridJSON with an extra arg is a usage error" \
    [catch {dg_toHybridJSON $g extra}] 1
check "dg_toHybridJSON still works" [dg_toHybridJSON $g] \
    "{\"name\": \"$g\", \"rows\": \[{\"x\": 1}, {\"x\": 2}\], \"arrays\": {}}"
check "dg_toJSON with too many args is a usage error" \
    [catch {dg_toJSON $g 0 extra}] 1
dg_delete $g

###########################################################################

if {$::failures} {
    puts "FAILED: $::failures"
    exit 1
}
puts "ALL PASSED"
exit 0
