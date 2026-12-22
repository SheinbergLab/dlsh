#!/usr/bin/env dlsh
#
# test_impro.tcl
#   The impro package in a process with several interpreters, as in dserv, and
#   its flood-filled polygons.
#
#   1. Images belong to the interpreter that made them.  The table of images
#      used to be shared by the whole process and was emptied whenever any
#      interpreter loaded impro.
#   2. Deleting an interpreter frees its images.
#   3. Threads working on images at once do not disturb each other.
#   4. img_drawPolygon and img_fillPolygonOutside fill the polygon whatever
#      the random seed.  They used to flood fill from a random point, at times
#      on the outline, which left the polygon empty, or on its wrong side.
#   5. Polygons that did fill correctly have the same pixels as before.
#      (test_impro_pixels.tcl compares many more with impro 1.4.)
#   6. A polygon that runs off the image is filled on the right side only.
#      Its outline had one-pixel gaps at the border, and the flood fill leaked
#      out.  And every part is filled when the border cuts it into several.
#   7. img_equalize and img_edgeDetect use the arguments they are given.
#
#   SKIPs if this dlsh.zip has no libimpro (target impro not built).
#
#   Usage:  dlsh test_impro.tcl        (exits non-zero on failure)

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

set ::failures 0
proc check {label got want} {
    if {$got eq $want} { puts "OK   $label" } \
    else { puts "FAIL $label -> got {$got} want {$want}"; incr ::failures }
}

proc child {} {
    set i [interp create]
    $i eval [list set ::auto_path $::auto_path]
    $i eval {package require dlsh; package require impro}
    return $i
}

###########################################################################
# 1. each interpreter has its own images
###########################################################################

set a [img_create -width 8 -height 4]
set c [child]
check "an image survives another interp loading impro" \
    [catch {img_dims $a} r] 0
check "  ...with its size" $r {8 4 1}
check "a new interp starts with no images" [$c eval img_dir] {}
check "  ...and counts from img0" \
    [$c eval {img_create -width 2 -height 3}] img0
check "same name, different image" \
    [list [img_dims img0] [$c eval {img_dims img0}]] {{8 4 1} {2 3 1}}
$c eval {img_create -width 5 -height 5 mine}
check "an image is not visible in another interp" \
    [list [catch {img_dims mine} r] $r] {1 {image "mine" not found}}
$c eval {img_delete ALL}
check "img_delete ALL stays in its interp" \
    [list [img_dir] [$c eval img_dir]] [list $a {}]
$c eval {img_create gone}
interp delete $c
check "images survive the end of another interp" [img_dims $a] {8 4 1}

# load the library into this interp a second time
load [lindex [lsearch -inline -index 1 -nocase [info loaded {}] impro] 0] Impro
check "images survive loading impro again" [img_dir] $a
img_delete ALL

###########################################################################
# 2. an interpreter's images are freed with it
###########################################################################

proc rss_kb {} {
    if {![catch {open /proc/self/status} f]} {
        set d [read $f]; close $f
        if {[regexp {VmRSS:\s+(\d+)\s+kB} $d -> rss]} { return $rss }
    }
    if {![catch {exec ps -o rss= -p [pid]} rss]} { return [string trim $rss] }
    return ""
}

# 8 MB of touched pixels per interp
proc one_interp {} {
    set i [child]
    $i eval {
        img_invert [img_create -width 1024 -height 1024 -depth 4]
        img_invert [img_create -width 1024 -height 1024 -depth 4 named]
    }
    interp delete $i
}
for {set k 0} {$k < 5} {incr k} one_interp
set before [rss_kb]
if {$before eq ""} {
    puts "SKIP memory check: no way to read this process's size"
} else {
    for {set k 0} {$k < 25} {incr k} one_interp
    set mb [expr {([rss_kb] - $before) / 1024}]
    check "25 interps with 8 MB of images each: growth under 80 MB ($mb MB)" \
        [expr {$mb < 80}] 1
}

###########################################################################
# 3. threads
###########################################################################

if {[catch {package require tpool} err]} {
    puts "SKIP thread checks: tpool not loadable (build target tpool)"
} else {
    # Each thread scales a white image by its own color matrix, over and over,
    # and reports every distinct pixel sum it saw and the images it has left.
    set work {
        package require dlsh; package require impro
        set k [expr {($worker_id + 1) / 10.0}]
        set m3 [dl_flist $k 0 0  0 $k 0  0 0 $k]
        set m4 [dl_flist $k 0 0 0  0 $k 0 0  0 0 $k 0  0 0 0 $k]
        set seen {}
        for {set i 0} {$i < 150} {incr i} {
            foreach {d m} [list 3 $m3 4 $m4] {
                set im [img_create -width 64 -height 64 -depth $d]
                img_invert $im
                set new [img_recolor $im $m]
                set px [img_img2list $new]
                dict set seen $d,[dl_min $px],[dl_max $px] 1
                dl_delete $px
                img_delete $im $new
            }
        }
        list $worker_id [dict keys $seen] [img_dir]
    }
    set r [tpool_map 8 {package require dlsh} $work -threads 8 -seed 0]
    check "threads ran without errors" [dict get $r errors] {}
    set want {}
    # what one thread alone gives
    for {set worker_id 0} {$worker_id < 8} {incr worker_id} {
        lappend want [eval $work]
    }
    check "8 threads each got their own images" \
        [lsort [dict get $r results]] [lsort $want]
}

# a 4x4 matrix used to be copied into space for 9 values
set im [img_create -width 1 -height 1 -depth 4]; img_invert $im
set new [img_recolor $im [dl_flist 0 0 0 0  0 1 0 0  0 0 0 0  0 0 0 1]]
set want [expr {[dl_tcllist [img_img2list $im]] eq {255 255 255 255} ?
                {0 255 0 255} : {0 0 0 0}}]
check "img_recolor with a 4x4 matrix" [dl_tcllist [img_img2list $new]] $want
img_delete ALL

###########################################################################
# 4. polygons are filled, for every seed
###########################################################################

# fill (or fill around) a polygon in an 80x80 image; crc of the red channel
# as a string of 0s and 1s, and the number of pixels filled
proc draw {cmd xs ys {depth 4}} {
    set im [img_create -width 80 -height 80 -depth $depth]
    set p [$cmd $im [dl_flist {*}$xs] [dl_flist {*}$ys] 255 0 0 255]
    set px [img_img2list $p]
    set red [dl_choose $px [dl_mult $depth [dl_fromto 0 6400]]]
    set bits [string map {255 1 { } {}} [dl_tcllist $red]]
    img_delete $im $p
    return $bits
}

# the same string from a rule: 1 where $in is true for pixel x y
proc region {in} {
    set bits ""
    for {set y 0} {$y < 80} {incr y} {
        for {set x 0} {$x < 80} {incr x} { append bits [expr $in] }
    }
    return $bits
}

proc shift {vals d} { lmap v $vals {expr {$v + $d}} }

# number of seeds, out of $n, that do not give the wanted pixels
proc bad_seeds {n cmd xs ys want} {
    set bad 0
    for {set seed 1} {$seed <= $n} {incr seed} {
        dl_srand $seed
        if {[draw $cmd $xs $ys] ne $want} { incr bad }
    }
    return $bad
}

# An L: neither its centroid nor the image center is inside.  Its corners are
# rounded to whole pixels, so 0.6 moves it by one pixel.
set lx {4 60 60 10 10 4}; set ly {4 4 10 10 60 60}
foreach {d s} {0 0  0.3 0  0.6 1  -0.4 0} {
    set lo [expr {4+$s}]; set mid [expr {10+$s}]; set hi [expr {60+$s}]
    set want [region "\$x>=$lo && \$y>=$lo && \$x<=$hi && \$y<=$hi &&
                      (\$x<=$mid || \$y<=$mid)"]
    check "L shape moved by $d: seeds that fill it wrong" \
        [bad_seeds 150 img_drawPolygon [shift $lx $d] [shift $ly $d] $want] 0
}

# A C that covers all but a slot at the right.
set cx {-5 85 85 30 30 85 85 -5}; set cy {-5 -5 30 30 50 50 85 85}
foreach {d s} {0 0  0.3 0  0.6 1  -0.4 0} {
    set l [expr {30+$s}]; set r [expr {50+$s}]
    set want [region "\$x>=$l && \$y>=$l && \$y<=$r"]
    check "around a C shape moved by $d: seeds that fill it wrong" \
        [bad_seeds 150 img_fillPolygonOutside \
             [shift $cx $d] [shift $cy $d] $want] 0
}

check "a polygon with no inside is just its outline" \
    [draw img_drawPolygon {10 20 20 10} {10 10 11 11}] \
    [region {$x>=10 && $x<=20 && $y>=10 && $y<=11}]

# drawing must not shift a script's random numbers
dl_srand 5; set want [dl_tcllist [dl_urand 6]]
dl_srand 5; set got [dl_tcllist [dl_urand 3]]
draw img_drawPolygon $lx $ly
lappend got {*}[dl_tcllist [dl_urand 3]]
check "drawing does not shift the dl_ random stream" $got $want

###########################################################################
# 5. unchanged pixels: crcs recorded when these were flood filled
###########################################################################

foreach {name xs ys inside outside} {
    diamond  {40 70 40 10} {10 40 70 40}
        2275939803 2949655022
    octagon  {30 50 60 60 50 30 20 20} {20 20 30 50 60 60 50 30}
        729986682 171099431
    arrow    {10 40 40 70 40 40 10} {30 30 10 40 70 50 50}
        4104036676 2314620193
    offcenter {2 14 14 2} {60 60 75 75}
        1375427981 1594393780
} {
    foreach depth {3 4} {
        dl_srand 1
        check "$name, depth $depth: inside and outside as before" \
            [list [zlib crc32 [draw img_drawPolygon $xs $ys $depth]] \
                 [zlib crc32 [draw img_fillPolygonOutside $xs $ys $depth]]] \
            [list $inside $outside]
    }
}

###########################################################################
# 6. polygons cut off by the image border
###########################################################################

# number of pixels img_drawPolygon colors outside the scan-line fill, and that
# img_fillPolygonOutside colors inside it.  The outline and the pixels next to
# it do not count: CImg's lines and scan-line fills round slanted edges
# differently, by one pixel.
proc wrong_side {w h xs ys} {
    set x [dl_flist {*}$xs]; set y [dl_flist {*}$ys]
    set im [img_create -width $w -height $h]
    set in   [img_img2list [img_drawPolygon $im $x $y 255 0 0]]
    set out  [img_img2list [img_fillPolygonOutside $im $x $y 255 0 0]]
    set fast [img_img2list [img_drawPolygonFast $im $x $y 255 0 0]]
    set line [dl_zeros [expr {$w*$h}]]
    foreach {dx dy} {0 0  1 0  -1 0  0 1  0 -1} {
        set l [img_drawPolyline $im [dl_add $x $dx] [dl_add $y $dy] 1 255 0 0]
        set line [dl_add $line [img_img2list $l]]
    }
    img_delete ALL
    set off_line [dl_eq $line 0]
    list [dl_sum [dl_and $in [dl_eq $fast 0] $off_line]] \
         [dl_sum [dl_and $out $fast $off_line]]
}

foreach {name w h xs ys} {
    "eight corners" 81 22
        {66.335 76.705 51.543 38.000 31.284 26.303 51.543 53.949}
        {19.345 44.506 57.935 32.888 19.345 -5.896 16.395 16.938}
} {
    lassign [wrong_side $w $h $xs $ys] in out
    check "$name, off the edge: at most 3 pixels on the wrong side ($in, $out)" \
        [expr {$in <= 3 && $out <= 3}] 1
}

# rectangles at every angle, across each border
set most 0
foreach {cx cy} {0 30 79 30 40 0 40 59} {
    for {set deg 0} {$deg < 180} {incr deg 3} {
        set a [expr {$deg * 3.14159265 / 180}]
        set xs {}; set ys {}
        foreach p {-1 1 1 -1} q {-1 -1 1 1} {
            lappend xs [expr {$cx + 25*$p*cos($a) - 9*$q*sin($a)}]
            lappend ys [expr {$cy + 25*$p*sin($a) + 9*$q*cos($a)}]
        }
        set most [::tcl::mathfunc::max $most {*}[wrong_side 80 60 $xs $ys]]
    }
}
check "240 rectangles across a border: at most 3 pixels on the wrong side ($most)" \
    [expr {$most <= 3}] 1

# a U whose bottom is below the image leaves two bars, and a band across it
# leaves two parts outside
set ux {10 20 20 60 60 70 70 10}; set uy {10 10 90 90 10 10 99 99}
check "a U cut in two: both bars are filled" \
    [expr {[draw img_drawPolygon $ux $uy] eq
           [region {$y>=10 && (($x>=10 && $x<=20) || ($x>=60 && $x<=70))}]}] 1
check "around a band across the image: both parts are filled" \
    [expr {[draw img_fillPolygonOutside {-5 85 85 -5} {30 30 50 50}] eq
           [region {$y<=30 || $y>=50}]}] 1

###########################################################################
# 7. arguments
###########################################################################

# a gray ramp from 100 to 131, 100 pixels high
set ramp [dl_uchar [dl_add 100 [dl_mod [dl_fromto 0 6400] 32]]]
proc range {im} { set px [img_img2list $im]; list [dl_min $px] [dl_max $px] }
set im [img_imgfromlist $ramp 64 100]
check "img_equalize keeps the size" [img_dims [set eq [img_equalize $im 0 255 2 4]]] {64 100 1}
lassign [range $eq] lo hi
check "img_equalize spreads grays 100-131 over a wide range ($lo-$hi)" \
    [expr {$hi - $lo > 150}] 1
check "img_equalize names the new image" \
    [img_equalize $im 0 255 2 4 128 255 mine] mine
check "img_edgeDetect names the new image" \
    [img_edgeDetect $im 1 13.5 13.6 edges] edges
img_delete ALL

###########################################################################

if {$::failures} {
    puts "FAILED: $::failures"
    exit 1
}
puts "ALL PASSED"
exit 0
