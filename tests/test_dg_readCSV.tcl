#!/usr/bin/env dlsh
#
# test_dg_readCSV.tcl
#   dg_readCSV: a delimited text file into a dyngroup, one list per column.
#
#   Usage:  dlsh test_dg_readCSV.tcl        (exits non-zero on failure)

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
proc show {dl} {
    lmap v [dl_tcllist $dl] {
        if {[string match -nocase *nan* $v]} { string cat nan } else { set v }
    }
}
proc types {g} { lmap n [dg_tclListnames $g] { dl_datatype $g:$n } }

if {[info commands dg_readCSV] eq "" || [info commands dl_splitString] eq ""} {
    puts "FAIL dg_readCSV or dl_splitString missing (an old dlsh.zip loaded?)"
    exit 1
}

set dir [file tempdir]
proc write {name text {translation lf}} {
    set path [file join $::dir $name]
    set f [open $path w]
    fconfigure $f -translation $translation
    puts -nonewline $f $text
    close $f
    return $path
}

# --- inferred types --------------------------------------------------------
set p [write a.csv "id,rt,name,ok,big,blank\n1,0.5,alice,1,3000000000,\n2,,bob,0,1,\n\n3,0.25,carol,1,2,\n"]
set g [dg_readCSV $p]
check "header names" [dg_tclListnames $g] {id rt name ok big blank}
check "inferred types" [types $g] {long float string long double float}
check "empty line skipped" [dl_length $g:id] 3
check "empty numeric field is NaN" [show $g:rt] {0.5 nan 0.25}
check "strings" [dl_tcllist $g:name] {alice bob carol}
check "integers past a long are double, exact" \
    [dl_tcllist $g:big] {3000000000.0 1.0 2.0}
check "all-empty column is missing numbers" [show $g:blank] {nan nan nan}
check "-double" [types [dg_readCSV -double $p]] {long double string long double double}
check "-missing" [dl_tcllist [dg_readCSV -missing -1 $p]:rt] {0.5 -1.0 0.25}

# --- given types -----------------------------------------------------------
set g [dg_readCSV -types {int skip string int} $p]
check "-types with skip" [dg_tclListnames $g] {id name ok}
check "-types types" [types $g] {long string long}

# --- CRLF, leading blank lines, no header ------------------------------------
set p [write crlf.csv "\n\nx,y\n1,2\n3,4\n" crlf]
set g [dg_readCSV $p]
check "CRLF and leading blanks" [list [dg_tclListnames $g] [dl_tcllist $g:y]] \
    {{x y} {2 4}}
set g [dg_readCSV -header 0 $p]
check "-header 0: generated names" [dg_tclListnames $g] {col0 col1}
check "-header 0: header row is data" [dl_tcllist $g:col0] {x 1 3}
set g [dg_readCSV -header 0 -names {a b} -types {int int} [write nh.csv "1,2\n3,4\n"]]
check "-names" [list [dg_tclListnames $g] [dl_tcllist $g:b]] {{a b} {2 4}}

# --- whitespace separator --------------------------------------------------
set g [dg_readCSV -sep " " [write ws.dat "a b  c\n1 2.5   x\n3  4 y\n"]]
check "whitespace runs collapse" [list [types $g] [dl_tcllist $g:c]] \
    {{long float string} {x y}}

# --- quoting ---------------------------------------------------------------
set p [write q.csv "id,\"full name\",note\n1,\"smith, j\",\"say \"\"hi\"\"\"\n2,plain,x\n"]
set g [dg_readCSV $p]
check "quoted header name" [dg_tclListnames $g] {id {full name} note}
check "quoted field with separator" [dl_tcllist "$g:full name"] {{smith, j} plain}
check "doubled quote" [dl_get $g:note 0] {say "hi"}
raises "a quoted field spanning lines" \
    { dg_readCSV [write ml.csv "a,b\n1,\"two\nlines\"\n"] }

# --- text is data, never evaluated ------------------------------------------
set ::ran 0
set g [dg_readCSV [write br.csv "k,s\n1,a{b\n2,c}d\n3,p} ; set ::ran 1 ; {q\n4,\[set ::ran 1\]\n"]]
check "braces kept" [dl_tcllist $g:s] \
    [list "a\{b" "c\}d" "p\} ; set ::ran 1 ; \{q" {[set ::ran 1]}]
check "nothing evaluated" $::ran 0

# --- names, groups, edge cases ---------------------------------------------
set g [dg_readCSV [write nm.csv "a:b,,a\n1,2,3\n"]]
check "':' mapped, blank and repeated names generated" \
    [dg_tclListnames $g] {a_b col1 a}
set g [dg_readCSV -group csvtest [write e.csv "x,y\n"]]
check "-group, header only" [list $g [dg_tclListnames $g] [dl_length $g:x]] \
    {csvtest {x y} 0}
check "empty file" [dg_tclListnames [dg_readCSV [write z.csv ""]]] {}
raises "existing -group" { dg_readCSV -group csvtest [write e2.csv "x\n1\n"] }
raises "bad option" { dg_readCSV -bogus 1 [write e3.csv "x\n"] }
raises "missing file" { dg_readCSV [file join $dir nope.csv] }

proc load_it {p} { return [dg_readCSV $p] }
check "returned from a proc" [dl_tcllist [load_it [write r.csv "v\n7\n"]]:v] 7

file delete -force $dir
if {$::fail} { puts "FAILURE: $::fail check(s) failed"; exit 1 }
puts "all checks passed"
exit 0
