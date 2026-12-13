#!/usr/bin/env dlsh
#
# test_dl_scanFields.tcl
#   dl_scanFields: text records scanned into aligned, typed columns.
#
#   Usage:  dlsh test_dl_scanFields.tcl        (exits non-zero on failure)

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
# NaN-safe rendering: NaN shows as "nan"
proc show {dl} {
    lmap col [dl_tcllist $dl] {
        # (not expr: it refuses a NaN operand even in an untaken branch)
        lmap v $col { if {[string match -nocase *nan* $v]} { string cat nan } else { set v } }
    }
}

if {[info commands dl_scanFields] eq ""} {
    puts "FAIL dl_scanFields is not a command (an old libdlsh loaded?)"; exit 1
}

# --- the basic shape: one column per field, one element per record ---------
set s [dl_slist "1.5,2,3" "4,5,6"]
set c [dl_scanFields -sep , $s]
check "comma records -> columns" [show $c] {{1.5 4.0} {2.0 5.0} {3.0 6.0}}
check "llength is the field count" [dl_length $c] 3
check "float columns by default" [dl_datatype $c:0] float
check "-double" [dl_datatype [dl_scanFields -sep , -double $s]:0] double
check "-double keeps precision" \
    [dl_tcllist [dl_scanFields -double [dl_slist 1234567.123456]]:0] 1234567.123456

# --- whitespace: runs collapse, ends ignored -------------------------------
check "default sep is whitespace, runs collapse" \
    [show [dl_scanFields [dl_slist "  1   2\t3 " "4 5 6"]]] {{1.0 4.0} {2.0 5.0} {3.0 6.0}}
check "-sep of whitespace characters collapses too" \
    [show [dl_scanFields -sep " " [dl_slist "1  2"]]] {1.0 2.0}

# --- a non-whitespace separator: every one ends a field --------------------
check "empty field is missing" \
    [show [dl_scanFields -sep , [dl_slist "1,,3"]]] {1.0 nan 3.0}
check "several separator characters" \
    [show [dl_scanFields -sep ",;" [dl_slist "1;2,3"]]] {1.0 2.0 3.0}
check "spaces around fields are trimmed" \
    [show [dl_scanFields -sep , [dl_slist " 1 , 2 "]]] {1.0 2.0}

# --- ragged and bad records stay aligned ------------------------------------
# (dl_slist drops an empty-string argument, so the empty record is put in)
set recs [dl_slist "1,2,3" "4" "x,5,6" "-" "7,8,9,10"]
dl_put $recs 3 ""
set r [dl_scanFields -sep , $recs]
check "columns = widest record" [dl_length $r] 4
check "short, non-numeric and empty records get missing in place" [show $r] \
    {{1.0 4.0 nan nan 7.0} {2.0 nan 5.0 nan 8.0} {3.0 nan 6.0 nan 9.0} {nan nan nan nan 10.0}}
check "a field must be entirely a number" \
    [show [dl_scanFields -sep , [dl_slist "1.5x,2"]]] {nan 2.0}
set n3 [dl_scanFields -sep , -n 3 [dl_slist "1,2,3,4" "5"]]
check "-n fixes the column count; extra fields are ignored" [show $n3] \
    {{1.0 5.0} {2.0 nan} {3.0 nan}}
check "-missing" [show [dl_scanFields -sep , -n 2 -missing -1 [dl_slist "1"]]] {1.0 -1.0}
check "-missing nan" [show [dl_scanFields -sep , -n 2 -missing nan [dl_slist "1"]]] {1.0 nan}

# the usable-record mask: every field a number
set m [dl_ones 5]
for {set j 0} {$j < 3} {incr j} {
    set m [dl_and $m [dl_eq $r:$j $r:$j]]
}
check "a NaN mask via dl_eq picks the complete records" [dl_tcllist $m] {1 0 0 0 1}

# --- -types: a type per field ------------------------------------------------
set rel [dl_slist "11.3,-2.5,1.0,touch" "0.5,3,0.4,stick" "1,2"]
set t [dl_scanFields -sep , -types {float double int string} $rel]
check "-types: one column per type" [dl_length $t] 4
check "-types: column datatypes" \
    [lmap j {0 1 2 3} { dl_datatype $t:$j }] {float double long string}
check "-types: string column" [dl_tcllist $t:3] {touch stick {}}
check "-types: int accepts an integral float" [dl_tcllist $t:2] {1 0 0}
check "-types: an int column's missing is 0" [dl_get $t:2 2] 0
set sk [dl_scanFields -sep , -types {skip float skip string} $rel]
check "skip drops a field's column" \
    [list [dl_length $sk] [show $sk:0] [dl_tcllist $sk:1]] {2 {-2.5 3.0 2.0} {touch stick {}}}
check "fields past -types are ignored" \
    [show [dl_scanFields -sep , -types {float} [dl_slist "1,2,3"]]] {1.0}
check "an int field must be integral" \
    [dl_tcllist [lindex [dl_tcllist [dl_scanFields -types {int int int} [dl_slist "1.5 7 0x10"]]] 0]] {0}
check "an int field: ints, integral floats and hex (as strtod), not 1.5" \
    [dl_tcllist [dl_scanFields -types {int int int int} [dl_slist "1.5 7 3.0 0x10"]]] {0 7 3 16}
check "-missing applies to an int column" \
    [dl_tcllist [dl_scanFields -types {int} -missing -1 [dl_slist "x"]]] {-1}
check "an out-of-range -missing gives an int column 0" \
    [dl_tcllist [dl_scanFields -types {int} -missing 1e20 [dl_slist "x"]]] {0}

# --- -valid: the complete-record mask, last --------------------------------
set v [dl_scanFields -sep , -types {float float float string} -valid $rel]
check "-valid adds a last column" [dl_length $v] 5
check "-valid: 1 where every requested field parsed" [dl_tcllist $v:4] {1 1 0}
check "-valid is long" [dl_datatype $v:4] long
check "-valid ignores skipped fields" \
    [dl_tcllist [dl_scanFields -sep , -types {float skip} -valid [dl_slist "1,x" "y,2"]]:1] {1 0}
check "-valid with untyped columns" \
    [dl_tcllist [dl_scanFields -sep , -valid $recs]:4] {0 0 0 0 1}
check "an empty string field is present, so valid" \
    [dl_tcllist [dl_scanFields -sep , -types {string float} -valid [dl_slist ",1"]]:2] {1}

# --- edges -----------------------------------------------------------------
check "an empty list gives no columns" [dl_length [dl_scanFields [dl_slist]]] 0
set e [dl_scanFields -n 2 [dl_slist]]
check "an empty list with -n gives empty columns" \
    [list [dl_length $e] [dl_length $e:0]] {2 0}
check "the state words of a mixed stream are missing" \
    [show [dl_scanFields -sep , [dl_slist idle "1,2"]]] {{nan 1.0} {nan 2.0}}
set long [string repeat 1 200]
check "a field longer than the scratch buffer" \
    [expr {[dl_get [dl_scanFields [dl_slist $long]]:0 0] > 1e199}] 1

raises "not a string list" { dl_scanFields [dl_flist 1 2] }
raises "no such list" { dl_scanFields nosuchlist }
raises "-n 0" { dl_scanFields -n 0 [dl_slist 1] }
raises "empty -sep" { dl_scanFields -sep {} [dl_slist 1] }
raises "option without its value" { dl_scanFields -sep }
raises "bad option" { dl_scanFields -bogus [dl_slist 1] }
raises "bad type" { dl_scanFields -types {float bogus} [dl_slist 1] }
raises "empty -types" { dl_scanFields -types {} [dl_slist 1] }
raises "-types with -n" { dl_scanFields -types {float} -n 2 [dl_slist 1] }
raises "-types with -double" { dl_scanFields -types {float} -double [dl_slist 1] }

# --- the columns are ordinary lists that live as long as the result --------
proc cols {} { return [dl_scanFields -sep , [dl_slist "1,2" "3,4"]] }
set kept [cols]
check "returned from a proc" [show $kept] {{1.0 3.0} {2.0 4.0}}

if {$::fail} { puts "FAILURE: $::fail check(s) failed"; exit 1 }
puts "all checks passed"
exit 0
