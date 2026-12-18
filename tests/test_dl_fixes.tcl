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
# dl_writeAs: SIGBUS on int64/double/string lists (unterminated
# Tcl_AppendResult), and an open channel name was taken as a filename
###########################################################################

proc read_ushorts {path} {
    set f [open $path rb]; binary scan [read $f] su* v; close $f
    return $v
}
close [file tempfile tmp]
foreach {label l want} [list \
    int    [dl_ilist 1 70000]           {1 4464} \
    int64  [dl_int64 [dl_ilist 3 4]]    {3 4} \
    double [dl_double [dl_flist 5.7 6]] {5 6} \
    char   [dl_char [dl_ilist 200]]     {200}] {
    check "dl_writeAs ushort on $label" \
        [list [catch {dl_writeAs ushort $l $tmp} e] [read_ushorts $tmp]] \
        [list 0 $want]
}
check "dl_writeAs on a string list is an error, not a crash" \
    [list [catch {dl_writeAs ushort [dl_slist a b] $tmp} e] $e] \
    {1 {dl_writeAs: binary dump only supported for numeric lists}}
set f [open $tmp wb]
set chan $f
dl_writeAs ushort [dl_ilist 9 10] $f
close $f
check "dl_writeAs writes to an open channel" [read_ushorts $tmp] {9 10}
check "  ...and does not create a file named after the channel" \
    [file exists $chan] 0
file delete $tmp

###########################################################################
# dl_idiff on lists of lists: a shorter second list was read past its end
###########################################################################

check "dl_idiff with one sublist in arg 2 uses it for every row" \
    [dl_tcllist [dl_idiff [dl_llist [dl_ilist 1 2] [dl_ilist 3]] \
                         [dl_llist [dl_ilist 0]]]] {{1 2} 3}
check "dl_idiff with one sublist in arg 1 uses it for every row" \
    [dl_tcllist [dl_idiff [dl_llist [dl_ilist 5]] \
                         [dl_llist [dl_ilist 1] [dl_ilist 2]]]] {4 3}
check "dl_idiff with equal sublist counts pairs them" \
    [dl_tcllist [dl_idiff [dl_llist [dl_ilist 1 2] [dl_ilist 3]] \
                         [dl_llist [dl_ilist 0] [dl_ilist 1]]]] {{1 2} 2}
check "dl_idiff with mismatched sublist counts is an error" \
    [catch {dl_idiff [dl_llist [dl_ilist 1] [dl_ilist 2] [dl_ilist 3]] \
                     [dl_llist [dl_ilist 0] [dl_ilist 1]]}] 1

###########################################################################
# dl_cycle / dl_bcycle hung forever on an empty list or sublist
###########################################################################

check "dl_cycle on an empty list" [dl_length [dl_cycle [dl_ilist] 0]] 0
check "dl_cycle on an empty list, negative shift" \
    [dl_length [dl_cycle [dl_ilist] -3]] 0
check "dl_bcycle on an empty list" [dl_length [dl_bcycle [dl_ilist] 1]] 0
check "dl_bcycle with an empty sublist" \
    [dl_tcllist [dl_bcycle [dl_llist [dl_ilist] [dl_ilist 1 2 3]] 1]] \
    {{} {3 1 2}}
check "dl_cycle wraps large shifts"    [dl_tcllist [dl_cycle [dl_ilist 1 2 3] 7]]  {3 1 2}
check "dl_cycle wraps large negatives" [dl_tcllist [dl_cycle [dl_ilist 1 2 3] -7]] {2 3 1}

###########################################################################
# dl_gte on strings was inverted (computed <=)
###########################################################################

set s [dl_slist a b c]
check "dl_gte list, scalar"  [dl_tcllist [dl_gte $s b]] {0 1 1}
check "dl_gte scalar, list"  [dl_tcllist [dl_gte b $s]] {1 1 0}
check "dl_gte list, list"    [dl_tcllist [dl_gte $s [dl_slist b b b]]] {0 1 1}
check "dl_lte unchanged"     [dl_tcllist [dl_lte $s b]] {1 1 0}
check "dl_gteIndex"          [dl_tcllist [dl_gteIndex $s b]] {1 2}
check "dl_gteIndex scalar first" [dl_tcllist [dl_gteIndex b $s]] {0 1}
check "dl_gteIndex list, list" \
    [dl_tcllist [dl_gteIndex $s [dl_slist b b b]]] {1 2}
check "dl_betweenEq on strings" \
    [dl_tcllist [dl_betweenEq [dl_slist a b c d] b c]] {0 1 1 0}

###########################################################################
# dl_andIndex / dl_orIndex with 3+ lists fed the index result of the first
# pair back in as a mask
###########################################################################

set a [dl_ilist 1 1 0 1]
set b [dl_ilist 1 0 1 1]
set c [dl_ilist 1 1 1 0]
check "dl_andIndex of 2"  [dl_tcllist [dl_andIndex $a $b]] {0 3}
check "dl_andIndex of 3"  [dl_tcllist [dl_andIndex $a $b $c]] {0}
check "dl_andIndex of 3 (a b a)" [dl_tcllist [dl_andIndex $a $b $a]] {0 3}
check "dl_orIndex of 3" \
    [dl_tcllist [dl_orIndex [dl_ilist 0 0 0 1] [dl_ilist 0 1 0 0] \
                            [dl_ilist 0 0 0 0]]] {1 3}
check "dl_orIndex of 4" \
    [dl_tcllist [dl_orIndex [dl_ilist 1 0 0 0 0] [dl_ilist 0 0 0 0 0] \
                            [dl_ilist 0 0 1 0 0] [dl_ilist 0 0 0 0 1]]] {0 2 4}

###########################################################################
# dl_toJSON / dl_json with an element index: float and double elements
# came back as 0.0, and negative indexes other than -1 were not checked
###########################################################################

check "dl_toJSON float element"  [dl_toJSON [dl_flist 1.5 2.25] 1] 2.25
check "dl_json double element"   [dl_json [dl_double [dl_flist 3.5]] 0] 3.5
check "dl_toJSON int element"    [dl_toJSON [dl_ilist 4 5] 1] 5
check "dl_toJSON int64 element keeps 64 bits" \
    [dl_toJSON [dl_int64 [dl_slist 5000000000]] 0] 5000000000
check "dl_toJSON string element" [dl_toJSON [dl_slist x yz] 1] yz
check "dl_toJSON -1 is the whole list" [dl_toJSON [dl_ilist 1 2] -1] {[1, 2]}
check "dl_toJSON -2 is out of range" \
    [list [catch {dl_toJSON [dl_ilist 1 2] -2} e] $e] \
    {1 {dl_toJSON: element -2 out of range (list has 2)}}
check "dl_toJSON past the end is out of range" \
    [catch {dl_toJSON [dl_ilist 1 2] 2}] 1
check "dl_toJSON with too many args is a usage error" \
    [catch {dl_toJSON [dl_ilist 1 2] 0 0}] 1

###########################################################################
# msgpack writers packed char columns as signed int8 (200 -> -56)
###########################################################################

set g [dg_create]
dg_addExistingList $g [dl_char [dl_ilist 200 5]] c
dg_toMsgpackData $g mp
binary scan $mp cu* bytes
# {"c": [200, 5]}: 0xcc 200 is uint8, 5 a positive fixint
check "dg_toMsgpackData packs chars unsigned" $bytes {129 161 99 146 204 200 5}
dg_toHybridMsgpackData $g hmp
binary scan $hmp cu* hbytes
check "dg_toHybridMsgpackData packs chars unsigned" \
    [expr {[string first "204 200" $hbytes] >= 0 &&
           [string first "208 200" $hbytes] < 0}] 1
dg_delete $g

###########################################################################
# dl_scanFloat took a blank string as success (sscanf EOF) and stored an
# uninitialized or stale value
###########################################################################

check "dl_scanFloat on a blank string is an error" \
    [catch {dl_scanFloat [dl_slist 1.5 "  " 2]}] 1
check "dl_scanFloat on an empty string is an error" \
    [catch {dl_scanFloat [dl_replace [dl_slist 1.5 x] [dl_ilist 0 1] [dl_slist ""]]}] 1
check "dl_scanFloat on numbers" [dl_tcllist [dl_scanFloat [dl_slist 1.5 2]]] {1.5 2.0}
check "dl_scanFloat on non-numbers is still an error" \
    [catch {dl_scanFloat [dl_slist abc]}] 1

###########################################################################
# dl_rename $x $x deleted the list
###########################################################################

set x [dl_ilist 1 2 3]
check "dl_rename onto itself succeeds" [catch {dl_rename $x $x}] 0
check "  ...list still exists" [dl_exists $x] 1
check "  ...data intact" [dl_tcllist $x] {1 2 3}
dl_set named [dl_ilist 4 5]
dl_rename named named
check "named list renamed onto itself survives" [dl_tcllist named] {4 5}
dl_delete named
check "dl_rename of a missing list onto itself is an error" \
    [catch {dl_rename no_such_list no_such_list}] 1

###########################################################################
# dl_multRows / dl_divRows passed their args as one word to dl_mult/dl_div
# and always failed with a usage error
###########################################################################

check "dl_multRows" [dl_tcllist [dl_multRows [dl_ilist 1 2] [dl_ilist 3 4]]] {3 8}
check "dl_divRows"  [dl_tcllist [dl_divRows [dl_flist 4 6] 2]] {2.0 3.0}
check "dl_multRows on rows" \
    [dl_tcllist [dl_multRows [dl_llist [dl_ilist 1 2] [dl_ilist 3 4]] [dl_ilist 10 100]]] \
    {{10 20} {300 400}}

###########################################################################
# dl_gaussian2D used the width's offset for rows and the height's for
# columns: wrong for any non-square grid
###########################################################################

# width 3, height 2: x = -1 0 1, y = -0.5 0.5; value = exp(-(x^2+y^2)/sd^2)
set want {}
foreach y {-0.5 0.5} {
    foreach x {-1 0 1} { lappend want [format %.4f [expr {exp(-($x*$x+$y*$y))}]] }
}
check "dl_gaussian2D 3 2 1" [rnd [dl_gaussian2D 3 2 1]] $want
check "dl_gaussian2D 3 1 1" [rnd [dl_gaussian2D 3 1 1]] {0.3679 1.0000 0.3679}
check "dl_gaussian2D 1 3 1" [rnd [dl_gaussian2D 1 3 1]] {0.3679 1.0000 0.3679}

###########################################################################
# dl_zeroCrossings: a 2-element list missed its crossing (and returned one
# element); an empty list printed "out of memory" and failed
###########################################################################

check "dl_zeroCrossings, 2 elements up"   [dl_tcllist [dl_zeroCrossings [dl_ilist -1 1]]] {0 1}
check "dl_zeroCrossings, 2 elements down" [dl_tcllist [dl_zeroCrossings [dl_flist 2 -1]]] {0 -1}
check "dl_zeroCrossings, 2 doubles"       [dl_tcllist [dl_zeroCrossings [dl_double [dl_flist -2 1]]]] {0 1}
check "dl_zeroCrossings, 3 elements"      [dl_tcllist [dl_zeroCrossings [dl_flist 1 -1 2]]] {0 -1 1}
check "dl_zeroCrossings, 1 element"       [dl_tcllist [dl_zeroCrossings [dl_ilist 3]]] {0}
check "dl_zeroCrossings, empty list"      [dl_length [dl_zeroCrossings [dl_ilist]]] 0
check "dl_zeroCrossings, empty sublist" \
    [dl_tcllist [dl_zeroCrossings [dl_llist [dl_flist] [dl_flist -1 1]]]] {{} {0 1}}

###########################################################################
# with dl_setMatherr 1, dl_atan rejected input outside [-1,1]
###########################################################################

dl_setMatherr 1
check "dl_atan outside \[-1,1\] with matherr on" \
    [rnd [dl_atan [dl_flist 2 -5]]] [list [format %.4f [expr {atan(2)}]] [format %.4f [expr {atan(-5)}]]]
check "dl_atan on ints outside \[-1,1\]" \
    [rnd [dl_atan [dl_ilist 3]]] [format %.4f [expr {atan(3)}]]
check "dl_asin outside \[-1,1\] still errors" [catch {dl_asin [dl_flist 2]}] 1
dl_setMatherr 0

###########################################################################
# dl_srand did not reseed the ran1/gasdev generator behind dl_zrand, and
# ran1 overwrote the stored seed on every draw
###########################################################################

dl_srand 5
set z1 [dl_tcllist [dl_zrand 5]]
set u1 [dl_tcllist [dl_urand 3]]
dl_srand 5
set z2 [dl_tcllist [dl_zrand 5]]
set u2 [dl_tcllist [dl_urand 3]]
check "dl_srand replays dl_zrand" $z2 $z1
check "dl_srand replays dl_urand" $u2 $u1
dl_srand 5
dl_zrand 1      ;# leaves gasdev's second deviate cached
dl_srand 5
check "reseeding discards a cached gaussian deviate" [dl_tcllist [dl_zrand 5]] $z1
dl_srand 7
check "a different seed gives a different dl_zrand" \
    [expr {[dl_tcllist [dl_zrand 5]] ne $z1}] 1
dl_srand 7
dl_zrand 10
check "dl_srand with no args still returns the seed after draws" [dl_srand] 7
set z [dl_zrand 20000]
check "dl_zrand mean near 0" [expr {abs([dl_mean $z]) < 0.05}] 1
check "dl_zrand sd near 1"   [expr {abs([dl_std $z] - 1) < 0.05}] 1

###########################################################################
# auto-chosen seeds (load time, dl_srand 0, negative seeds) could be
# negative, and a negative seed passed back to dl_srand means "auto", so
# the run could not be replayed
###########################################################################

set ok 1
foreach i [lrange [dl_tcllist [dl_fromto 0 200]] 0 end] {
    set s [dl_srand [expr {$i % 2 ? 0 : -$i - 1}]]
    if {$s <= 0} { set ok 0; puts "  auto seed $s" }
}
check "auto-chosen seeds are always positive" $ok 1
set s [dl_srand 0]
set u1 [dl_tcllist [dl_urand 3]]
set z1 [dl_tcllist [dl_zrand 3]]
check "dl_srand passes an auto seed back unchanged" [dl_srand $s] $s
check "  ...and it replays dl_urand" [dl_tcllist [dl_urand 3]] $u1
check "  ...and dl_zrand" [dl_tcllist [dl_zrand 3]] $z1
check "positive seeds are still used as given" [dl_srand 2147483647] 2147483647

###########################################################################

if {$::failures} {
    puts "FAILED: $::failures"
    exit 1
}
puts "ALL PASSED"
exit 0
