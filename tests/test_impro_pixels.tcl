#!/usr/bin/env dlsh
#
# test_impro_pixels.tcl
#   The pixels impro draws, compared one by one with reference images.
#
#   The references (impro_pixels.ref) were recorded from impro 1.4 as shipped
#   on 2026-12-18.  They cover the shapes the experiments draw with impro --
#   the round aperture masks, the planko planks, blob outlines -- and polygons
#   that are concave, cross themselves or run off the image.
#
#   impro 2.0 draws them without the CImg library that 1.4 used, and its
#   outlines are closer to the true edge.  So an edge may be one pixel further
#   in or out, but no more: where an image and its reference differ, each must
#   have the other's color within one pixel (diagonals count).  That fails for
#   a shape moved by two pixels, holes, spills, missing lines and any new
#   color, such as the grays of an antialiased edge.
#
#   Only shapes impro 1.4 filled correctly are recorded: it could leave a
#   polygon empty or flood the wrong side of it (see test_impro.tcl).
#
#   SKIPs if this dlsh.zip has no libimpro (target impro not built).
#
#   Usage:  dlsh test_impro_pixels.tcl            (exits non-zero on failure)
#           dlsh test_impro_pixels.tcl -exact     every pixel must be the same
#           dlsh test_impro_pixels.tcl -record    rewrites the references from
#                                                 the impro that is loaded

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

if {[catch {package require impro} msg]} {
    puts "SKIP: impro not loadable: [string range $msg 0 100]"
    exit 0
}

set reffile [file join [file dirname [file normalize [info script]]] impro_pixels.ref]
set recording [expr {[lindex $argv 0] eq "-record"}]
set exact     [expr {[lindex $argv 0] eq "-exact"}]

###########################################################################
# shapes, as {xs ys} in pixels
###########################################################################

# the 64-sided circle all the motionpatch stimuli use for their aperture;
# prop is its size relative to the image
proc circle {size {prop 1.0}} {
    set half [expr {$size / 2.0}]
    set step [expr {2.0 * 3.14159265 / 64}]
    set a [dl_fromto 0 [expr {2.0 * 3.14159265}] $step]
    list [dl_tcllist [dl_add [dl_mult [dl_cos $a] [expr {$half*$prop}]] $half]] \
        [dl_tcllist [dl_add [dl_mult [dl_sin $a] [expr {$half*$prop}]] $half]]
}

# a planko plank: center, size (degrees) and angle in a patch 16 degrees wide
proc plank {size tx ty sx sy ang} {
    set xs {}; set ys {}
    foreach px {-1 1 1 -1} py {-1 -1 1 1} {
        set lx [expr {$px * $sx / 2.0}]; set ly [expr {$py * $sy / 2.0}]
        set wx [expr {$tx + cos($ang)*$lx - sin($ang)*$ly}]
        set wy [expr {$ty + sin($ang)*$lx + cos($ang)*$ly}]
        lappend xs [expr {($wx + 8.0) / 16.0 * $size}]
        lappend ys [expr {(8.0 - $wy) / 16.0 * $size}]
    }
    list $xs $ys
}

# a smooth concave outline, like the blobs of hapticvis and shapematch
proc blob {size r {cx 0.5} {cy 0.5}} {
    set xs {}; set ys {}
    for {set i 0} {$i < 100} {incr i} {
        set t [expr {2.0 * 3.14159265 * $i / 100}]
        set d [expr {$r * $size * (1 + 0.32*cos(3*$t + 0.7) + 0.17*sin(5*$t))}]
        lappend xs [expr {$cx*$size + $d*cos($t)}]
        lappend ys [expr {$cy*$size + $d*sin($t)}]
    }
    list $xs $ys
}

set planks {
    {-4.0 3.0 3.0 0.5  0.35} {2.5 2.0 2.5 0.5 -0.6} {0.0 -1.0 4.0 0.4 0.05}
    {-6.9 -4.0 3.0 0.5 1.1}  {5.0 -5.0 1.0 1.0 0.785} {7.8 7.7 2.0 0.5 0.3}
}

###########################################################################
# drawing
###########################################################################

proc draw {cmd image shape args} {
    lassign $shape xs ys
    if {$args eq ""} { set args {255 255 255 255} }
    set new [$cmd $image [dl_flist {*}$xs] [dl_flist {*}$ys] {*}$args]
    lappend ::made $new
    return $new
}

proc blank {w {h ""} {depth 4}} {
    if {$h eq ""} { set h $w }
    set i [img_create -width $w -height $h -depth $depth]
    lappend ::made $i
    return $i
}

# Each case is {name script}; the script returns the image to compare.
set cases {}
proc case {name script} { lappend ::cases $name $script }

# in use: apertures, planks
foreach s {128 256 512} {
    case "aperture $s Fast"   "draw img_drawPolygonFast \[blank $s\] \[circle $s\]"
    case "aperture $s"        "draw img_drawPolygon \[blank $s\] \[circle $s\]"
}
foreach p {0.2 0.375 0.5} {
    case "aperture 256 radius $p" "draw img_drawPolygon \[blank 256\] \[circle 256 $p\]"
}
case "planks 512 Fast, drawn over one another" {
    set im [blank 512]
    foreach p $::planks { set im [draw img_drawPolygonFast $im [plank 512 {*}$p]] }
    set im
}

# older hapticvis and shapematch stimuli
case "blob filled by outside + invert" {
    set im [draw img_fillPolygonOutside [blank 512] [blob 512 0.28]]
    img_invert $im
    set im
}
case "blob outline"  { draw img_drawPolyline [blank 512] [blob 512 0.28] 255 255 255 255 255 }
case "blob filled, colored" { draw img_drawPolygon [blank 256] [blob 256 0.28] 200 100 50 255 }
case "blob filled Fast"     { draw img_drawPolygonFast [blank 256] [blob 256 0.28] }
case "blob Fast, past the image edge"    { draw img_drawPolygonFast [blank 256] [blob 256 0.4 0.3 0.8] }
case "blob outline, past the image edge" { draw img_drawPolyline [blank 256] [blob 256 0.4 0.3 0.8] 255 255 255 255 255 }

# awkward polygons
set star {{50 61 98 68 79 50 21 32 2 39} {2 35 35 57 91 70 91 57 35 35}}
set bow  {{10 90 10 90} {10 80 80 10}}
set zig  {{5.5 40.5 40.5 60.49 60.5 95.51 95.5 5.5} {10.5 10.5 40 40 20.5 20.49 80.5 80.5}}
set thin {{10 90 90 10} {50.2 50.2 50.4 50.4}}
foreach n {star zig} {
    case "$n Fast"    "draw img_drawPolygonFast \[blank 100\] \$::$n"
    case "$n"         "draw img_drawPolygon \[blank 100\] \$::$n"
    case "$n outside" "draw img_fillPolygonOutside \[blank 100\] \$::$n"
}
case "crossing itself, Fast" { draw img_drawPolygonFast [blank 100] $::bow }
case "one pixel high, Fast"  { draw img_drawPolygonFast [blank 100] $::thin }
case "all outside the image, Fast" { draw img_drawPolygonFast [blank 50] {{60 90 90 60} {10 10 40 40}} }
case "larger than the image, Fast" { draw img_drawPolygonFast [blank 50] {{-9 90 90 -9} {-9 -9 90 90}} }
foreach {n t} {a {{10 80 30} {10 40 90}}  b {{10.4 60.6 95.5} {80.5 12.2 77.7}}  c {{-20 50 120} {60 -30 90}}} {
    case "triangle $n Fast" [list draw img_drawPolygonFast [list blank] $t]
    lset cases end [string map {{blank} {[blank 100]}} [lindex $cases end]]
}
case "triangle a" { draw img_drawPolygon [blank 100] {{10 80 30} {10 40 90}} }

# depths, channels, not square
foreach d {1 3} { case "star Fast, depth $d" "draw img_drawPolygonFast \[blank 100 100 $d\] \$::star" }
case "not square" { draw img_drawPolygon [blank 120 60 3] {{10 100 110 20} {8 5 50 55}} 10 20 30 }
case "channels, one after the other" {
    set im [blank 100]
    set im [draw img_drawPolygonChannel $im $::star 255 0 0 255 9]
    set im [draw img_drawPolygonChannel $im {{20 80 80 20} {20 20 70 70}} 1 90 200 7 6]
    draw img_drawPolygonChannel $im {{0 30 30 0} {0 0 30 30}} 5 6 7 8 0
}

###########################################################################
# compare with the references
###########################################################################

# the image as {w h d bytes}
proc pixels {image} {
    lassign [img_dims $image] w h d
    dl_toString [img_imgtolist $image] bytes
    list $w $h $d $bytes
}

# does an image have color c within one pixel of x,y ?
proc color_near {w h d bytes x y c} {
    for {set v [expr {max($y-1,0)}]} {$v <= min($y+1,$h-1)} {incr v} {
        for {set u [expr {max($x-1,0)}]} {$u <= min($x+1,$w-1)} {incr u} {
            set i [expr {($v*$w+$u)*$d}]
            if {[string range $bytes $i [expr {$i+$d-1}]] eq $c} { return 1 }
        }
    }
    return 0
}

# compare two images: {pixels that differ, those not explained by an edge one
# pixel further, where the first of these is}
proc difference {w h d a b} {
    set n 0; set far 0; set first ""
    set stride [expr {$w * $d}]
    for {set y 0} {$y < $h} {incr y} {
        set o [expr {$y * $stride}]
        set ra [string range $a $o [expr {$o+$stride-1}]]
        set rb [string range $b $o [expr {$o+$stride-1}]]
        if {$ra eq $rb} continue
        for {set x 0} {$x < $w} {incr x} {
            set i [expr {$x*$d}]; set j [expr {$i+$d-1}]
            set ca [string range $ra $i $j]; set cb [string range $rb $i $j]
            if {$ca eq $cb} continue
            incr n
            if {![color_near $w $h $d $b $x $y $ca] ||
                ![color_near $w $h $d $a $x $y $cb]} {
                incr far
                if {$first eq ""} { set first "$x,$y" }
            }
        }
    }
    list $n $far $first
}

# the comparison itself: what it must let pass, and what not
proc square {x0 x1 {fill 255}} {
    set b ""
    for {set y 0} {$y < 20} {incr y} {
        for {set x 0} {$x < 20} {incr x} {
            append b [binary format c \
                [expr {$x>=$x0 && $x<=$x1 && $y>=5 && $y<=14 ? $fill : 0}]]
        }
    }
    return $b
}
set failures 0
foreach {what other ok} [list \
    "an edge one pixel further"   [square 5 15] 1 \
    "an edge two pixels further"  [square 5 16] 0 \
    "a shape two pixels away"     [square 7 16] 0 \
    "an empty image"              [square 1 0]  0 \
    "gray instead of white"       [square 5 14 128] 0 \
    "a hole"                      [string replace [square 5 14] 209 209 \0] 0 \
    "a stray pixel"               [string replace [square 5 14] 22 22 \xff] 0] {
    set passes [expr {[lindex [difference 20 20 1 $other [square 5 14]] 1] == 0}]
    if {$passes != $ok} {
        puts "FAIL the comparison [expr {$ok ? {rejects} : {accepts}}] $what"
        incr failures
    }
}

if {!$recording} {
    set f [open $reffile]; set ref [read $f]; close $f
    set ref [regsub -all -line {^#.*$} $ref ""]
}

set lines {}
foreach {name script} $cases {
    set made {}
    lassign [pixels [eval $script]] w h d bytes
    img_delete {*}$made
    if {$recording} {
        lappend lines [list $name [list $w $h $d \
                          [binary encode base64 [zlib compress $bytes 9]]]]
        continue
    }
    if {![dict exists $ref $name]} {
        puts "FAIL $name -> no reference image"; incr failures; continue
    }
    lassign [dict get $ref $name] rw rh rd data
    set want [zlib decompress [binary decode base64 $data]]
    if {[list $w $h $d] ne [list $rw $rh $rd]} {
        puts "FAIL $name -> ${w}x${h}x$d, want ${rw}x${rh}x$rd"; incr failures
    } elseif {$bytes ne $want} {
        lassign [difference $w $h $d $bytes $want] n far first
        if {$far} {
            puts "FAIL $name -> $n pixels differ, $far by more than an edge, the first at $first"
            incr failures
        } elseif {$exact} {
            puts "FAIL $name -> $n edge pixels differ"; incr failures
        } else {
            puts "OK   $name ($n edge pixels differ)"
        }
    } else {
        puts "OK   $name"
    }
}

if {$recording} {
    set f [open $reffile w]
    puts $f "# Written by test_impro_pixels.tcl -record: name {w h depth pixels}"
    foreach l $lines { puts $f $l }
    close $f
    puts "recorded [llength $lines] images in $reffile"
    exit 0
}

# every reference has to be drawn, so a case cannot be dropped unnoticed
foreach name [dict keys $ref] {
    if {![dict exists $cases $name]} {
        puts "FAIL $name -> has a reference but is not drawn"; incr failures
    }
}

if {$failures} { puts "FAILED: $failures"; exit 1 }
puts "ALL PASSED"
exit 0
