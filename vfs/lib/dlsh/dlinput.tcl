#
# NAME
#    dlinput.tcl
#
# DESCRIPTION
#    Routines for inputting data from external files
#
#

package provide dlsh 1.2

proc dg_dumpAsCSV { g { f "" } } {
    # %HELP%
    # NAME
    #  dg_dumpAsCSV
    #
    # DESCRIPTION
    #  Dump a dynamic group as a comma separated value list (for, e.g., Excel)
    # %END%

    if { $f == "" } { set f $g.csv }
    if { ![dg_exists $g] } { error "dg_dumpAsCSV: group $g not found" }
    set file [open $f w]
    dg_dump $g $file 44
    close $file
    return $f
}
proc dg_readCSV { args } {
    # %HELP%
    # NAME
    #  dg_readCSV
    #
    # SYNOPSIS
    #  dg_readCSV ?-sep chars? ?-types {type ...}? ?-header bool?
    #             ?-names {name ...}? ?-double? ?-missing value?
    #             ?-group name? file
    #
    # DESCRIPTION
    #  Reads a delimited text file into a new dyngroup, one list per
    #  column, and returns the group. The text is split into records by
    #  dl_splitString and the fields scanned by dl_scanFields, both in C,
    #  so there is no Tcl loop over rows or cells.
    #
    #  -sep chars   separator characters (default ","). All-whitespace
    #               separators collapse runs, as in dl_scanFields.
    #  -header b    1 (default): the first non-blank line names the
    #               columns. 0: no header; names come from -names or
    #               are col0, col1, ...
    #  -names list  column names, overriding the header.
    #  -types list  one type per field: float, double, int, string or
    #               skip (see dl_scanFields). Without it each column's
    #               type is inferred from the whole column: int when
    #               every value is integral, none is empty and all fit
    #               a long (double if they do not fit), float (double
    #               with -double) when every non-empty value is a
    #               number, else string.
    #  -missing v   value for empty or unparseable numeric fields (NaN).
    #  -group name  name of the group to create (default: generated).
    #
    #  Empty lines are skipped and CRLF line ends are accepted. Fields are
    #  trimmed of surrounding whitespace. With a one-character separator,
    #  lines holding double quotes are split by tcllib's csv::split, so
    #  quoted fields ("a, b" and "say ""hi""") work; a quoted field may
    #  not span lines. A ":" in a column name becomes "_".
    #
    # EXAMPLE
    #  set g [dg_readCSV -types {int float string} trials.csv]
    # %END%

    set usage "usage: dg_readCSV ?-sep chars? ?-types list? ?-header bool?\
	    ?-names list? ?-double? ?-missing value? ?-group name? file"
    set sep ,; set types {}; set header 1; set names {}
    set double 0; set missing {}; set group {}
    while { [llength $args] > 1 } {
	set args [lassign $args opt]
	switch -- $opt {
	    -sep     { set args [lassign $args sep] }
	    -types   { set args [lassign $args types] }
	    -header  { set args [lassign $args header] }
	    -names   { set args [lassign $args names] }
	    -double  { set double 1 }
	    -missing { set args [lassign $args missing] }
	    -group   { set args [lassign $args group] }
	    default  { error $usage }
	}
    }
    if { [llength $args] != 1 } { error $usage }
    set file [lindex $args 0]
    if { $sep eq "" } { error "dg_readCSV: -sep may not be empty" }

    # read's default -translation auto already turns CRLF into \n
    set f [open $file]
    set data [read $f]
    close $f

    # Quoted fields: re-split the lines that hold a quote with csv::split
    # and rejoin every line on \x1f, a separator no field contains. Only
    # this path makes a Tcl list of the lines.
    if { [string length $sep] == 1 && ![string is space $sep]
	 && [string first \" $data] >= 0 } {
	package require csv
	set lines [split $data \n]
	set qlines [lsearch -all -glob $lines *\"*]
	set conv [split [string map [list $sep \x1f] $data] \n]
	foreach i $qlines {
	    set line [lindex $lines $i]
	    if { [regexp -all \" $line] % 2 } {
		error "dg_readCSV: unbalanced quotes (a quoted field\
		    spanning lines is not supported): $line"
	    }
	    lset conv $i [join [csv::split $line $sep] \x1f]
	}
	set data [join $conv \n]
	unset lines conv
	set sep \x1f
    }

    # The header: the first non-empty line, split off the text in Tcl
    set hline ""
    if { $header } {
	set start 0
	set len [string length $data]
	while { $start < $len } {
	    set nl [string first \n $data $start]
	    if { $nl < 0 } { set nl $len }
	    set hline [string range $data $start $nl-1]
	    set start [expr { $nl + 1 }]
	    if { [string trim $hline] ne "" } break
	}
	set data [string range $data $start end]
    }

    set recs [dl_splitString $data]
    unset data
    set nrecs [dl_length $recs]

    # split a line as dl_scanFields will: whitespace separators collapse
    set fieldsOf { {line sep} {
	set fs [lmap h [split $line $sep] { string trim $h }]
	if { [string is space $sep] } {
	    set fs [lsearch -all -inline -not -exact $fs ""]
	}
	return $fs
    } }
    if { [string trim $hline] ne "" } {
	set hnames [apply $fieldsOf $hline $sep]
	if { $names eq "" } { set names $hnames }
	set nfields [llength $hnames]
    } elseif { $nrecs } {
	set nfields [llength [apply $fieldsOf [dl_get $recs 0] $sep]]
    } else {
	set nfields 0
    }
    set nfields [expr { max($nfields, [llength $names], [llength $types]) }]

    # Column names: trimmed, ":" -> "_", blank or repeated -> col<i>
    set used {}
    set colnames {}
    for { set i 0 } { $i < $nfields } { incr i } {
	set n [string map {: _} [string trim [lindex $names $i] " \t\""]]
	if { $n eq "" || [dict exists $used $n] } { set n col$i }
	dict set used $n 1
	lappend colnames $n
    }

    if { $group eq "" } { set g [dg_create] } { set g [dg_create $group] }
    if { $nfields == 0 } { return $g }

    set mopt [expr { $missing eq "" ? {} : [list -missing $missing] }]

    if { $types ne "" } {
	set cols [dl_scanFields -sep $sep -types $types {*}$mopt $recs]
	set j 0
	foreach t $types n $colnames {
	    if { $t eq "skip" || $t eq "" } continue
	    dg_addExistingList $g $cols:$j $n
	    incr j
	}
	return $g
    }

    # Inferred types: scan every field as a string, then test each column
    set ftype [expr { $double ? "double" : "float" }]
    set cols [dl_scanFields -sep $sep -types [lrepeat $nfields string] $recs]
    for { set j 0 } { $j < $nfields } { incr j } {
	set s $cols:$j
	set nempty [llength [lsearch -exact -all [dl_tcllist $s] ""]]
	if { $nempty == $nrecs } {
	    # all empty: a numeric column of missing values
	    dg_addExistingList $g \
		[dl_scanFields -sep \x1f -types $ftype {*}$mopt $s]:0 \
		[lindex $colnames $j]
	    continue
	}
	set d [dl_scanFields -sep \x1f -types double $s]:0
	set nnan [dl_sum [dl_noteq $d $d]]
	if { $nnan > $nempty } {
	    # a NaN beyond the empty fields is either text or a literal "nan"
	    set nlit [llength [lsearch -all -nocase -regexp [dl_tcllist $s] \
				   {^[-+]?nan}]]
	    if { $nnan > $nempty + $nlit } {
		dg_addExistingList $g $s [lindex $colnames $j]
		continue
	    }
	}
	set keep $double
	if { $nempty == 0 && $nnan == 0
	     && [dl_sum [dl_eq $d [dl_floor $d]]] == $nrecs } {
	    if { [dl_max [dl_abs $d]] < 2147483648 } {
		dg_addExistingList $g \
		    [dl_scanFields -sep \x1f -types int $s]:0 \
		    [lindex $colnames $j]
		continue
	    }
	    set keep 1   ;# integers past a long: double holds them exactly
	}
	if { $missing ne "" } {
	    set d [dl_scanFields -sep \x1f -types double {*}$mopt $s]:0
	}
	if { !$keep } { set d [dl_float $d] }
	dg_addExistingList $g $d [lindex $colnames $j]
    }
    return $g
}

proc dg_asciiWrite { g {f ""}  } {
    # %HELP%
    # NAME
    #  dg_asciiWrite
    #
    # DESCRIPTION
    #  Writes a tab separated ascii file.  If no output file is supplied
    #  the file "groupname".dat is created.
    # %END%

    if { $f == "" } { set f $g.dat }
    if { ![dg_exists $g] } { error "dg_asciiWrite: group $g not found" }
    set file [open $f w]
    dg_dump $g $file
    close $file
    return $f
}

proc dg_asciiRead { file group args } {
    # Create the group and add appropriate lists
    if { ![dg_exists $group] } { dg_create $group }

    set rewind 1
    set f [open $file]
    if { $args == "" } {
	gets $f headerline
	if { [regexp ^# $headerline] } {
	    regsub {^# *} $headerline {} header
	    set args [split $header]
	}
	set rewind 0
    }

    set splitchar " "
    # Parse the args
    #   Choices are:     name
    #                    name:datatype
    #                    name:datatype:col
    set id 0
    foreach arg $args {
	set spec [split $arg :]
	switch [llength $spec] {
	    3 {	set col($id) [lindex $spec 2]; set name($id) [lindex $spec 0]; \
		    set datatype($id) [lindex $spec 1] }
	    2 { set name($id) [lindex $spec 0]; \
		    set s [lindex $spec 1]; \
		    if { [catch { expr int($s) } result ] } { \
		    set datatype($id) $s; set col($id) $id } \
		    { set col($id) $s; set datatype($id) float } }
	    1 { set col($id) $id; set name($id) [lindex $spec 0]; \
		    set datatype($id) float } 
	    default { error "dl_asciiRead: bad arg spec" }
	}
	incr id
    }

    set maxcol 0
    for { set i 0 } { $i < $id } { incr i } {
	if { ![dl_exists $group:$name($i)] } {
	    dg_addNewList $group $name($i) $datatype($i)
	} elseif { [dl_datatype $group:$name($i)] != $datatype($i) } {
	    error "datatype mismatch between list \"$name($i)\" and \
		    list \"$group:$name($i)\""
	}
	if { $col($i) > $maxcol } { set maxcol $col($i) }
    }

    if { $rewind } { seek $f 0 start }
    set linenum -1
    foreach line [split [read $f] \n] {
	incr linenum
	set ncols [llength $line]
	if { [expr $ncols == 0] } continue
	if { [expr $ncols <= $maxcol] } {
	    close $f
	    dg_delete $group
	    error "too few columns in data file: line $linenum"
	}
	for { set i 0 } { $i < $id } { incr i } {
	    catch { dl_append $group:$name($i) [lindex $line $col($i)] } 
	}
    }
    close $f
    return $group
}