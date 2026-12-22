#!/usr/bin/env dlsh
#
# test_dg_view.tcl
#   The dg_view / dl_view table viewer (dgview.tcl), which fetches the text of
#   each cell when it is drawn.
#
#   1. Cell text: titles, values, nested lists, short columns.
#   2. A window shows the data as it was when opened, and frees its copy.
#   3. In real windows: size, nested lists by mouse and keyboard, and opening
#      a large group without fetching all of it.
#
#   Part 3 needs Tk, a display and Tktable. Tktable is not built by CMake, so
#   ctest's own zip lacks it and part 3 SKIPs there. To run it, point DLSH_ZIP
#   at a release dlsh.zip or one with libtcl9Tktable added.
#
#   Usage:  dlsh test_dg_view.tcl        (exits non-zero on failure)

package require dlsh

set ::failures 0
proc check {label got want} {
    if {$got eq $want} { puts "OK   $label" } \
    else { puts "FAIL $label -> got {$got} want {$want}"; incr ::failures }
}

# Load Tk only if Tktable's library is there: no windows for nothing.
set gui 0
if {[llength [glob -nocomplain [file join [file dirname $dlsh_library] \
	Tktable $tcl_platform(os) $tcl_platform(machine) *Tktable*]]]} {
    if {[catch {package require Tk; package require Tktable} msg]} {
	puts "SKIP: windows: [string range $msg 0 100]"
    } else {
	set gui 1
    }
} else {
    puts "SKIP: windows: no Tktable in this dlsh.zip"
}
source [file join $dlsh_library dgview.tcl]

proc sample {} {
    set g [dg_create]
    dl_set $g:id   [dl_ilist 10 20 30]
    dl_set $g:rt   [dl_flist 1.5 2.5]
    dl_set $g:side [dl_slist left {two words} right]
    dl_set $g:em   [dl_llist [dl_ilist 1 2 3] [dl_flist] \
	    [dl_llist [dl_slist x y]]]
    return $g
}

###########################################################################
# 1. cell text (no window needed)
###########################################################################

set g [sample]
::groupview::setColumns T [dg_tclListnames $g] \
    [lmap n [dg_tclListnames $g] {set _ $g:$n}]
proc row {r} { lmap c {0 1 2 3} { ::groupview::cellText T $r $c } }
check "title row"               [row 0] {id rt side em}
check "values, nested list"     [row 1] {10 1.5 left {long (3)}}
check "string with a space"     [row 2] {20 2.5 {two words} {float (0)}}
check "short column is blank"   [row 3] {30 {} right {list (1)}}
check "past the end"            [row 9] {{} {} {} {}}
check "no such column"          [::groupview::cellText T 1 7] {}
check "a bad cell gives no error" [::groupview::cellCommand nosuch 1 1] {}
dg_delete $g
unset ::groupview::names(T) ::groupview::cols(T)

###########################################################################
# 2. and 3. real windows
###########################################################################

if {$gui} {
    wm withdraw .
    proc viewers {pat} { lsearch -all -inline [winfo children .] $pat }

    set g [sample]
    set w [dg_view $g]
    set t $w.table
    update
    check "window size" [list [$t cget -rows] [$t cget -cols]] {4 4}
    check "get through the widget" [$t get 1,0 1,3] {10 1.5 left {long (3)}}
    check "window title" [wm title $w] "Dynamic Group Viewer: $g"

    # the window keeps what it opened with
    set copy [lindex $::groupview::own($t) 1]
    dl_put $g:id 0 -1
    dg_delete $g
    check "unchanged by edits to the group" [$t get 1,0] 10

    # nested lists: mouse, keyboard, and one level further down
    lassign [$t bbox 1,3] x y
    ::groupview::openListMouse $t [expr {$x+3}] [expr {$y+3}]
    set d [viewers .dlview*]
    check "double click opens the list" [$d.table get 0,0 3,0] \
	[list $g:em:0 1 2 3]
    destroy $d
    $t selection clear all
    $t selection set 3,3
    ::groupview::openListKeys $t
    set d [viewers .dlview*]
    check "Return opens the list" [$d.table get 1,0] {string (2)}
    destroy $w
    $d.table selection set 1,0
    ::groupview::openListKeys $d.table
    set d2 [lindex [viewers .dlview*] end]
    check "nested deeper, first window closed" \
	[$d2.table get 0,0 2,0] [list $g:em:2:0 x y]
    dg_closeViewers
    check "all windows closed" [viewers .d?view*] {}

    check "closing frees the copy" [dg_exists $copy] 0
    check "nothing left behind" [list [array size ::groupview::own] \
	[array size ::groupview::cols] [array size ::groupview::names] \
	[array size ::groupview::groups]] {0 0 0 0}

    # cells that hold no list, and no selection: nothing opens, no error
    set g [sample]
    set w [dg_view $g]
    set t $w.table
    update
    ::groupview::openListKeys $t
    ::groupview::openCell $t 0 3	;# double click on a title
    foreach cell {1,0 3,1} {
	$t selection clear all; $t selection set $cell
	::groupview::openListKeys $t
    }
    check "no list there, nothing opens" [viewers .dlview*] {}
    destroy $w
    check "the caller's group is not deleted" [dg_exists $g] 1

    # an empty group, a group of empty lists, and a given parent
    set e [dg_create]
    destroy [dg_view $e]
    dl_set $e:a [dl_ilist]
    set w [dg_view $e]
    check "empty column still has its title" [$w.table get 0,0] a
    destroy $w
    toplevel .mine
    check "given parent" [dg_view $g .mine] .mine
    destroy .mine

    # dl_view shows a list's elements as columns
    set w [dl_view [dl_llist [dl_ilist 1 2] [dl_slist a b]]]
    check "dl_view" [$w.table get 1,0 2,1] {1 a 2 b}
    destroy $w

    # only what is on screen is fetched
    set n 200000
    set big [dg_create]
    dl_set $big:a [dl_fromto 0 $n]
    set ::fetched 0
    trace add execution ::groupview::cellText enter {incr ::fetched ;#}
    set w [dg_view $big]
    update
    check "$n rows: only visible cells fetched" [expr {$::fetched < 2000}] 1
    trace remove execution ::groupview::cellText enter {incr ::fetched ;#}
    check "$n rows: last row" [$w.table get $n,0] [expr {$n-1}]
    destroy $w
}

if {$::failures} { puts "$::failures FAILED"; exit 1 }
puts "all passed"
exit 0
