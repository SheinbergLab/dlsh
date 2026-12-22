# This is a tcl script program to display dynamic groups, two
# bindings exist for use: double left click for viewing and 
# double right for opening other files

package provide dlsh 1.2

if { ![catch {package present Tk}] } {
    package require Tktable
}

# How the viewer works
#
# Tktable asks for the text of a cell when it draws it (-command), so opening
# a window costs the same for ten rows as for a million. Nothing is copied
# into a Tcl array.
#
# Each window owns a private copy of the data it shows, made when it opens and
# freed when it closes. Changing or deleting the group afterwards does not
# change the window.
#
# All cell text comes from cellText. The viewer is read-only; a version that
# allowed editing would write through the same column table (cols), then have
# to decide when the copy goes back to the original group.

namespace eval groupview {

    variable count 0
    set runstate 0

    # Per window, indexed by the table widget's path:
    variable own		;# what to free on close: {dg name} or {dl list}
    variable names		;# column titles
    variable cols		;# per column: {list-reference length is-nested}
    variable groups		;# windows showing a group -> name of that group
    array set own {}
    array set names {}
    array set cols {}
    array set groups {}

    # Record the columns a table shows. refs are dynlist references, such as
    # group0:rt, that stay valid for as long as the window is open.
    proc setColumns { table titles refs } {
	variable names
	variable cols
	set names($table) $titles
	set cols($table) {}
	foreach ref $refs {
	    lappend cols($table) [list $ref [dl_length $ref] \
		    [string equal [dl_datatype $ref] list]]
	}
    }

    # Text of one cell; row 0 is the title row. Cells below the end of a
    # short column are empty. A nested list shows as its type and length.
    proc cellText { table row col } {
	variable names
	variable cols
	if {$row == 0} { return [lindex $names($table) $col] }
	lassign [lindex $cols($table) $col] ref length nested
	incr row -1
	if {$ref eq "" || $row >= $length} { return "" }
	if {$nested} {
	    return "[dl_datatype $ref:$row] ([dl_length $ref:$row])"
	}
	return [dl_get $ref $row]
    }

    # What Tktable calls. It must not raise an error: Tktable answers one by
    # turning -command off for good, which would leave the table blank.
    proc cellCommand { table row col } {
	if {[catch { cellText $table $row $col } text]} { return "" }
	return $text
    }

    # Create the table, its scrollbars and the entry line below it in window t.
    proc makeTable { t color anchor } {
	set table [table $t.table -width 0 -height 0 -yscrollcommand \
		[list $t.vs set ] -xscrollcommand [list $t.hs set ] \
		-roworigin 0 -colorigin 0 -colstretchmode none -titlerows 1 \
		-state disabled -cursor arrow -borderwidth 2 -pady 1 \
		-colwidth 15 -cache 0 -usecommand 1 \
		-command [list ::groupview::cellCommand $t.table %r %c] \
		-selectmode extended \
		-selecttype cell \
		-rowseparator \n -colseparator \t  \
		-browsecommand [list ::groupview::updateEntry $t.table $t.text %S]]
	scrollbar $t.vs -orient vertical -command [list $table yview ] 
	scrollbar $t.hs -orient horizontal -command [list $table xview ]
	label $t.text -background $color -relief sunken -justify left \
		-anchor $anchor
	
	grid $table $t.vs -sticky news 
	grid $t.text -sticky news -columnspan 2
	grid $t.hs -sticky ew -columnspan 2
	grid columnconfig $t 0 -weight 1
	grid rowconfig $t 0 -weight 1    

	bind $table <Destroy> [list ::groupview::cleanUp $table]
	bind $table <Double-1> [list ::groupview::openListMouse $table %x %y]
	bind $table <Return> [list ::groupview::openListKeys $table]
	return $table
    }

    # This procedure opens a table-based window for group viewing. With
    # openflag set the viewer takes the group over instead of copying it, and
    # deletes it when the window closes.
    proc viewGroup { group {openflag 0} { parent "" } } {
	variable count
	variable own
	variable groups

	if { $parent == "" } {
	    set t [toplevel .dgview$count]
	} else {
	    set t $parent
	}
	incr count

	set table [makeTable $t orange sw]
	if { [winfo toplevel $t] == $t } {
	    wm title $t "Dynamic Group Viewer: $group"   
	}
	bind $table <Button-2> \
	    "switch_selection_mode $table;
             event generate $table <Button-1> -button 1 -state %s -x %x -y %y"
	bind $table <Double-3> [list ::groupview::openFile ]

	if { $openflag } { set data $group } else { set data [dg_copy $group] }
	set own($table) [list dg $data]
	set groups($table) $group

	set titles [dg_tclListnames $data]
	set refs {}
	set maxlength 0
	foreach name $titles {
	    lappend refs $data:$name
	    set maxlength [expr {max($maxlength, [dl_length $data:$name])}]
	}
	setColumns $table $titles $refs

	if {$maxlength == 0} {
	    $table configure -rows 5 -cols [expr {max(3, [llength $titles])}]
	} else {
	    $table configure -rows [expr {$maxlength + 1}] \
		    -cols [llength $titles]
	}
	return $t
    }

    # This procedure opens a table-based window for list viewing. title is
    # what to call the list, which may be a sublist of a window's own copy.
    proc viewList { list {title ""} } {
	variable count
	variable own

	if {$title eq ""} { set title $list }
	set data [dl_copy $list]

	set t [toplevel .dlview$count]
	incr count
	set table [makeTable $t lightgray w]
	wm title $t "Dynamic List Viewer: $title"   

	set own($table) [list dl $data]
	setColumns $table [list $title] [list $data]
	$table configure -rows [expr {[dl_length $data] + 1}] -cols 1
	return $t
    }
        
    # This procedure frees a window's copy of the data as it is destroyed.
    proc cleanUp { table } {
	variable own
	variable names
	variable cols
	variable groups
	variable runstate

	if {![info exists own($table)]} { return }
	lassign $own($table) type data
	unset -nocomplain names($table) cols($table)
	if {$type eq "dg"} {
	    if {[dg_exists $data]} { dg_delete $data }
	} else {
	    if {[dl_exists $data]} { dl_delete $data }
	}
	unset own($table)

	if {[info exists groups($table)]} {
	    unset groups($table)
	    if {[array size groups] == 0 && $runstate} { exit }
	}
    }

    # Open the nested list shown in a cell in a window of its own. Does
    # nothing for the title row, an empty cell or a cell holding a value.
    proc openCell { table row col } {
	variable names
	variable cols
	variable groups
	lassign [lindex $cols($table) $col] ref length nested
	incr row -1
	if {$ref eq "" || !$nested || $row < 0 || $row >= $length} { return }
	set title [lindex $names($table) $col]:$row
	if {[info exists groups($table)]} { set title $groups($table):$title }
	viewList $ref:$row $title
    }

    # These two procedures determine which list the user has selected to
    # view, by double click or by keyboard, and open it.
    proc openListMouse { w x y } {	
	openCell $w [$w index @$x,$y row] [$w index @$x,$y col]
    }

    proc openListKeys { w } {	
	set cell [lindex [$w curselection] 0]
	if {$cell eq ""} { return }
	openCell $w [$w index $cell row] [$w index $cell col]
    }

    # This procedure is used to keep the viewers' entries up to date.
    proc updateEntry { w entryw index} {
	set label [$w get $index]
	$entryw configure -text $label
    }
    
    # This procedure opens a dg file through a dialog.
    proc openFile { } {
	set filename [tk_getOpenFile -filetype {{"Dynamic Groups" {".dgz"}}}]
	if {$filename != ""} {
	    ::groupview::viewGroup [dg_read $filename] 1
	}
    }
    proc getRow { g } {
	set table $g.table
	if { [scan [$table curselection] "%d,%d" row col] != 2 } { return -1 }
	return [expr $row-1]
    }

    proc getCol { g } {
	set table $g.table
	if { [scan [$table curselection] "%d,%d" row col] != 2 } { return -1 }
	return [expr $col]
    }
}

proc dg_view { g { parent "" } } {
    if {![dg_exists $g]} { error "dyngroup $g does not exist" }
    if { $parent != "" } { 
	set w [::groupview::viewGroup $g 0 $parent]
    } else {
	set w [::groupview::viewGroup $g]
    }
    return $w
}

proc dl_view { l } { 
    if {![dl_exists $l]} { error "dynlist $l does not exist" }
    set g [dl_to_dg $l]
    set w [::groupview::viewGroup $g 1]	;# g is a temporary; the viewer frees it
    return $w
}

proc dg_closeViewers { {which sub} } {
    # %HELP%
    #  dg_closeViewers ?which?
    #     closes all dl_view windows, which are sub windows of dg_view.
    #     if ?which? == all, then all dg_view windows will also be closed
    # %END%
    foreach w [winfo children .] {
	if {[string range $w 0 6] == ".dlview"} {
	    destroy $w
	}
	if {[string range $w 0 6] == ".dgview" && \
		$which == "all"} {
	    destroy $w
	}
    }
}

if { 0 } { 
    wm withdraw .
    
    if {$argc == 1} {
	set ::groupview::runstate 1
	::groupview::viewGroup [dg_read [lindex $argv 0]]
    } 
}

# Added by Sergey. Switches the cell selection mode between extended (area select)
# and row (whole row is selected.)
proc switch_selection_mode { t } {
    if [string equal [$t cget -selecttype] cell ] {
	$t configure -selecttype row 
    } elseif [string equal [$t cget -selecttype] row ] {
	$t configure -selecttype col
    } elseif [string equal [$t cget -selecttype] col] {
	$t configure -selecttype cell
    }
    
}




# A hack to override tkTable.tcl's MoveCell proc.
# This was added by Sergey to fix the problem where tkTable jumps the active cell
# to the top-left corner of the table when using the keyboard to move between cells.
if { ![catch {package present Tk}] } {
proc ::tktable::MoveCell {w x y} {
    if {[catch {$w index active row} r]} return
    set c [$w index active col]
    set cell [$w index [incr r $x],[incr c $y]]
    while {[string compare [set true [$w hidden $cell]] {}]} {
	# The cell is in some way hidden
	if {[string compare $true [$w index active]]} {
	    # The span cell wasn't the previous cell, so go to that
	    set cell $true
	    break
	}
	if {$x > 0} {incr r} elseif {$x < 0} {incr r -1}
	if {$y > 0} {incr c} elseif {$y < 0} {incr c -1}
	if {[string compare $cell [$w index $r,$c]]} {
	    set cell [$w index $r,$c]
	} else {
	    # We couldn't find a non-hidden cell, just don't move
	    return
	}
    }
    $w activate $cell
    #    $w see active      This line caused the old problem

    # These lines handle reaching the edge of visible screen much better.
    if {$c >= [$w index bottomright col]} {$w xview scroll 1 units}
    if {$c <= [$w index topleft col]} {$w xview scroll -1 units}
    if {$r >= [$w index bottomright row]} {$w yview scroll 1 units}
    if {$r <= [$w index topleft row]} {$w yview scroll -1 units}


    switch [$w cget -selectmode] {
	browse {
	    $w selection clear all
	    $w selection set active
	}
	extended {
	    variable Priv
	    $w selection clear all
	    $w selection set active
	    $w selection anchor active
	    set Priv(tablePrev) [$w index active]
	}
    }
}
}
