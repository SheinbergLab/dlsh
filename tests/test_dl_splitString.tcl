#!/usr/bin/env dlsh
#
# test_dl_splitString.tcl
#   dl_splitString: one string into a string list of records, in C.
#
#   Usage:  dlsh test_dl_splitString.tcl        (exits non-zero on failure)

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
proc raises {label script} {
    if {[catch {uplevel 1 $script} err]} { puts "OK   $label ($err)" } \
    else { puts "FAIL $label -> did not raise"; incr ::fail }
}

if {[info commands dl_splitString] eq ""} {
    puts "FAIL dl_splitString is not a command (an old libdlsh loaded?)"; exit 1
}

# --- lines, empty ones skipped by default -----------------------------------
set s [dl_splitString "a\nb\n\nc d\n"]
check "a string list" [dl_datatype $s] string
check "lines, empties skipped" [dl_tcllist $s] {a b {c d}}
check "-keepEmpty matches Tcl split" \
    [dl_tcllist [dl_splitString -keepEmpty "a\nb\n\nc d\n"]] \
    [split "a\nb\n\nc d\n" \n]
check "empty string: no records" [dl_length [dl_splitString ""]] 0
check "empty string with -keepEmpty: none either, as split" \
    [dl_length [dl_splitString -keepEmpty ""]] [llength [split "" \n]]
check "no separator: one record" [dl_tcllist [dl_splitString abc]] abc

# --- CRLF ------------------------------------------------------------------
check "CRLF: trailing CR dropped" \
    [dl_tcllist [dl_splitString "a\r\nb\r\n"]] {a b}
check "a line that is only CR is empty" \
    [dl_length [dl_splitString "a\r\n\r\nb"]] 2
check "CR kept when it is itself a separator" \
    [dl_tcllist [dl_splitString -sep "\r\n" "a\r\nb"]] {a b}
check "CR inside a line is kept" \
    [string length [dl_get [dl_splitString "a\rb\n"] 0]] 3

# --- other separators ------------------------------------------------------
check "any -sep character ends a record" \
    [dl_tcllist [dl_splitString -sep ",;" "1,2;;3"]] {1 2 3}
check "-keepEmpty with -sep" \
    [dl_tcllist [dl_splitString -keepEmpty -sep ",;" "1,2;;3"]] {1 2 {} 3}

# --- text is never evaluated ------------------------------------------------
# dl_slist evaluates each element as script; these would break or run there
set ::ran 0
set txt "a{b\nc}d\np} ; set ::ran 1 ; {q\nx\\y\n\[set ::ran 1\]"
set s [dl_splitString $txt]
check "braces, backslashes, brackets kept verbatim" \
    [dl_tcllist $s] [split $txt \n]
check "nothing evaluated" $::ran 0

# --- non-ASCII text, and options ------------------------------------------
check "UTF-8 records intact" \
    [dl_tcllist [dl_splitString "héllo\nwörld"]] [list héllo wörld]
check "a string that starts with -" \
    [dl_tcllist [dl_splitString "-1,2\n-3,4"]] {-1,2 -3,4}
check "a lone option-looking argument is the string" \
    [dl_tcllist [dl_splitString -keepEmpty]] -keepEmpty
raises "-sep without a value" { dl_splitString -sep x }
raises "empty -sep" { dl_splitString -sep "" x }
raises "non-ASCII -sep" { dl_splitString -sep é x }
raises "bad option" { dl_splitString -bogus x }
raises "no arguments" { dl_splitString }

# --- feeds dl_scanFields ---------------------------------------------------
set c [dl_scanFields -sep , -types {int string} [dl_splitString "1,a\n2,b\n"]]
check "lines into columns" [dl_tcllist $c] {{1 2} {a b}}

# --- large input: count and last record ------------------------------------
set lines {}
for {set i 0} {$i < 50000} {incr i} { lappend lines "$i,[expr {$i*2}]" }
set s [dl_splitString [join $lines \n]]
check "50000 records" [dl_length $s] 50000
check "last record" [dl_get $s 49999] "49999,99998"

proc lines_of {t} { return [dl_splitString $t] }
check "returned from a proc" [dl_tcllist [lines_of "x\ny"]] {x y}

if {$::fail} { puts "FAILURE: $::fail check(s) failed"; exit 1 }
puts "all checks passed"
exit 0
