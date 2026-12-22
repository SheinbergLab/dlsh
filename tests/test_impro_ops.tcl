#!/usr/bin/env dlsh
#
# test_impro_ops.tcl
#   What impro does besides polygons (see test_impro_pixels.tcl for those),
#   written anew for impro 2.0, which no longer uses the CImg library.
#
#   1. Resizing, turning, mirroring, blurring and filling.
#   2. PNG and targa files, from and to files and byte arrays.
#   3. Alpha channels.
#   4. The stimCompose package, with elements and a texture made here.
#   5. Arguments that make no sense give an error.
#
#   SKIPs if this dlsh.zip has no libimpro (target impro not built).
#
#   Usage:  dlsh test_impro_ops.tcl        (exits non-zero on failure)

# --- dlsh bootstrap ---
if {[catch {package require dlsh}]} {
    foreach path {/usr/local/dlsh/dlsh.zip /usr/local/lib/dlsh.zip} {
        if {[file exists $path]} {
            catch {zipfs mount $path /dlsh}
            foreach base {//zipfs:/dlsh /dlsh} {
                if {[file isdirectory $base/lib]} {
                    set auto_path [linsert $auto_path 0 $base/lib]
                }
            }
            break
        }
    }
    package require dlsh
}
if {[catch {package require impro} msg]} {
    puts "SKIP: impro not loadable: $msg"
    exit 0
}

set failures 0
proc check {what got want} {
    if {$got eq $want} {
        puts "OK   $what"
    } else {
        puts "FAIL $what -> got {$got} want {$want}"
        incr ::failures
    }
}

# an image from rows of gray values, and back
proc gray {args} {
    img_imgfromlist [dl_uchar [dl_ilist {*}[concat {*}$args]]] \
        [llength [lindex $args 0]] [llength $args]
}
proc vals {img} { dl_tcllist [dl_int [img_img2list $img]] }
proc rows {img} {
    set w [img_width $img]; set v [vals $img]; set out {}
    for {set i 0} {$i < [llength $v]} {incr i $w} {
        lappend out [lrange $v $i [expr {$i + $w - 1}]]
    }
    return $out
}
proc fails {args} { catch {uplevel 1 $args} }

###########################################################################
# 1. size, direction, blur, fill
###########################################################################

set im [gray {1 2 3} {4 5 6}]
check "img_mirrorx" [rows [img_mirrorx $im]] {{3 2 1} {6 5 4}}
check "img_mirrory" [rows [img_mirrory $im]] {{4 5 6} {1 2 3}}
check "img_rotate 90 is clockwise" [rows [img_rotate $im 90]] {{4 1} {5 2} {6 3}}
check "img_rotate 180" [rows [img_rotate $im 180]] {{6 5 4} {3 2 1}}
check "img_rotate -90 = 270, also linear" \
    [list [rows [img_rotate $im -90 1]] [rows [img_rotate $im 270]]] \
    {{{3 6} {2 5} {1 4}} {{3 6} {2 5} {1 4}}}
check "img_rotate 45 makes room for the corners" \
    [img_dims [img_rotate [img_create -width 100 -height 100] 45]] {141 141 1}
check "the source is as it was" [rows $im] {{1 2 3} {4 5 6}}

check "img_resize, nearest, larger" [rows [img_resize $im 6 2 1]] \
    {{1 1 2 2 3 3} {4 4 5 5 6 6}}
check "img_resize, nearest, smaller" \
    [rows [img_resize [gray {1 2 3 4} {5 6 7 8}] 2 1 1]] {{1 3}}
check "img_resize, linear, larger" \
    [rows [img_resize [gray {0 100 200}] 6 1]] {{0 50 100 150 200 200}}
check "img_resize, linear, smaller: the mean" \
    [rows [img_resize [gray {0 100 200 100} {100 200 0 100}] 2 1]] {{100 100}}
check "img_resize to the same size changes nothing" \
    [vals [img_resize $im 3 2]] {1 2 3 4 5 6}
check "img_resize keeps channels apart" \
    [vals [img_resize [img_imgfromlist [dl_uchar [dl_ilist 0 100 7 200 0 7]] 2 1] 1 1]] \
    {100 50 7}

# a 10x10 square in 20x20, 5 pixels off center
set sq [img_create -width 20 -height 20]
img_rectangles $sq [dl_ilist 10] [dl_ilist 5] [dl_ilist 10] [dl_ilist 10] [dl_ilist 255]
check "img_rescale .5 keeps the size of the image" \
    [img_dims [set half [img_rescale $sq .5]]] {20 20 1}
check "  ...and scales what is in it" [lrange [img_alphaBB $half] 0 3] {10 7 14 12}
check "img_rescale -1 centers it" \
    [lrange [img_alphaBB [img_rescale $sq -1]] 0 3] {5 5 14 14}
check "img_rescale 1.5: larger than the image, centered" \
    [lrange [img_alphaBB [img_rescale $sq 1.5]] 0 3] {9 2 19 17}

# one white pixel becomes a gaussian
set dot [img_create -width 21 -height 21]
img_rectangles $dot [dl_ilist 10] [dl_ilist 10] [dl_ilist 1] [dl_ilist 1] [dl_ilist 255]
set want {}
foreach dx {0 1 2 3} {
    lappend want [expr {round(255 * exp(-$dx*$dx/2.0) / 6.2832)}]
}
check "img_blur of a pixel is a gaussian" \
    [lrange [lindex [rows [img_blur $dot 1]] 10] 10 13] $want
set flat [img_create -width 9 -height 9]; img_bkgfill $flat 200
check "img_blur of a flat image is flat" \
    [lsort -unique [vals [img_blur $flat 2]]] 200
check "  ...unless the outside counts as 0" \
    [expr {[lindex [vals [img_blur $flat 2 0]] 0] < 100}] 1

set im [gray {1 1 0 1} {0 1 0 1} {1 0 0 1}]
check "img_drawFill: not across corners, only the one color" \
    [rows [img_drawFill $im 0 0 9 9 9]] {{9 9 0 1} {0 9 0 1} {1 0 0 1}}
check "img_drawFill outside of the image fills nothing" \
    [rows [img_drawFill $im 7 7 9 9 9]] [rows $im]
check "img_fillDoubleDetect counts white regions" \
    [lmap i [list [gray {0 254 0}] [gray {0 255 255}] [gray {255 0 255} {0 255 0}]] {
        img_fillDoubleDetect $i }] {0 1 3}

###########################################################################
# 2. files
###########################################################################

set dir [file join [expr {[info exists env(TMPDIR)] ? $env(TMPDIR) : "/tmp"}] \
             impro_ops_[pid]_[clock microseconds]]
file mkdir $dir

foreach d {1 2 3 4} {
    set n [expr {37*23*$d}]
    # runs of equal pixels, and none
    set pix [dl_uchar [dl_mod [dl_mult [dl_div [dl_fromto 0 $n] [expr {5*$d}]] 17] 251]]
    foreach ext {png tga} write {img_writePNG img_writeTarga} {
        set f $dir/d$d.$ext
        $write $pix 37 23 $f
        set same [expr {[dl_tcllist [img_read $f]] eq [dl_tcllist $pix]}]
        check "$ext with $d channels: as written, and img_info" \
            [list $same [img_info $f]] [list 1 [list 37 23 $d 0]]
    }
}
set rgb [img_loadPNG $dir/d3.png]
check "img_loadPNG" [img_dims $rgb] {37 23 3}
check "img_loadTarga gives the same image" \
    [expr {[vals [img_loadTarga $dir/d3.tga]] eq [vals $rgb]}] 1
check "img_load finds out the format" \
    [list [img_dims [img_load $dir/d4.png]] [img_dims [img_load $dir/d1.tga]]] \
    {{37 23 4} {37 23 1}}
img_writePNG $rgb $dir/image.png
check "img_writePNG of an image" \
    [expr {[vals [img_loadPNG $dir/image.png]] eq [vals $rgb]}] 1

set png [img_toPNG $rgb]
check "img_toPNG" [string range $png 1 3] PNG
check "img_imgfromPNG" [expr {[vals [img_imgfromPNG $png]] eq [vals $rgb]}] 1
check "img_imgfromPNG64" \
    [expr {[vals [img_imgfromPNG64 [binary encode base64 $png]]] eq [vals $rgb]}] 1
set l [img_listfromPNG $png]
check "img_listfromPNG" [list [dl_tcllist $l:0] \
    [expr {[dl_tcllist [dl_int $l:1]] eq [vals $rgb]}]] {{37 23} 1}

# a targa file made here: 2x2, from the bottom up, blue first
proc targa {name w h bits topdown bytes} {
    set f [open $name wb]
    puts -nonewline $f [binary format cccsscssssccc* 0 0 2 0 0 0 0 0 $w $h $bits \
        [expr {($topdown ? 0x20 : 0) | ($bits == 32 ? 8 : 0)}] $bytes]
    close $f
}
targa $dir/up.tga 2 2 24 0 {7 8 9 10 11 12  1 2 3 4 5 6}
check "targa from the bottom up, blue first" \
    [dl_tcllist [dl_int [img_readTarga $dir/up.tga]]] {3 2 1 6 5 4 9 8 7 12 11 10}

# a real file with palette entries, packed 4 to a byte: 5x1, colors 0 1 2 3 0
proc chunk {type data} {
    binary format Ia*I [string length $data] $type$data [zlib crc32 $type$data]
}
set f [open $dir/palette.png wb]
puts -nonewline $f "\x89PNG\r\n\x1a\n[chunk IHDR [binary format IIccccc 5 1 2 3 0 0 0]][
    chunk PLTE [binary format c* {0 0 0 255 0 0 0 255 0 0 0 255}]][
    chunk IDAT [zlib compress [binary format B* 000000000001101100000000]]][
    chunk IEND {}]"
close $f
check "a PNG with a palette becomes RGB" \
    [list [img_info $dir/palette.png] [dl_tcllist [dl_int [img_read $dir/palette.png]]]] \
    {{5 1 3 0} {0 0 0 255 0 0 0 255 0 0 0 255 0 0 0}}

set f [open $dir/broken.png wb]; puts -nonewline $f [string range $png 0 60]; close $f
check "a broken file, or none, is an error" \
    [list [fails img_loadPNG $dir/broken.png] [fails img_read $dir/none.png] \
         [fails img_info $dir/none.tga] [fails img_imgfromPNG abc] \
         [fails img_writePNG $rgb $dir/none/x.png]] {1 1 1 1 1}

###########################################################################
# 3. alpha
###########################################################################

set rgba [img_imgfromlist [dl_uchar [dl_ilist 200 100 0 255  200 100 0 0  200 100 0 51]] 3 1]
check "img_premultiplyAlpha mixes in the background" \
    [vals [img_premultiplyAlpha [img_copy $rgba] 100 100 100]] \
    {200 100 0 255 100 100 100 0 120 100 80 51}
set a4 [img_imgfromlist [dl_uchar [dl_ilist 0 0 0 1 0 0 0 2 0 0 0 3]] 3 1]
check "img_addAlpha takes the alpha of an RGBA image" \
    [vals [img_addAlpha $rgba $a4]] {200 100 0 1 200 100 0 2 200 100 0 3}
check "  ...and leaves the source alone" [lindex [vals $rgba] 3] 255
check "img_addAlpha takes a gray image as alpha" \
    [vals [img_addAlpha $rgba [gray {7 8 9}]]] {200 100 0 7 200 100 0 8 200 100 0 9}

###########################################################################
# 4. stimCompose
###########################################################################

# It looks for its files in l:/stimuli, which is a relative path here
if {$tcl_platform(platform) eq "windows"} {
    puts "SKIP stimCompose: its files would go to drive l:"
} elseif {[catch {package require stimCompose} msg]} {
    puts "FAIL stimCompose does not load: $msg"; incr failures
} else {
    set back [pwd]
    cd $dir
    file mkdir l:/stimuli/composition/elements l:/stimuli/composition/textures
    # elements 1 and 2: opaque, 40x20 and 20x40; texture 1: one color
    foreach i {1 2} w {40 20} h {20 40} {
        targa l:/stimuli/composition/elements/element_000$i.tga $w $h 32 1 \
            [lrepeat [expr {$w*$h*4}] 255]
    }
    targa l:/stimuli/composition/textures/texture_0001.tga 256 256 24 1 \
        [concat {*}[lrepeat 65536 {30 20 10}]]

    # a cross: 40x20 and 20x40, which share 20x20
    set pix [stimCompose::make_object {1 2} {0 0} {0 0} 1]
    set alpha [dl_int [dl_select $pix "0 0 0 1"]]
    check "stimCompose: a cross has the area of its two bars" \
        [list [dl_length $pix] [dl_sum [dl_eq $alpha 255]]] [list 262144 1200]
    set at [expr {(128*256 + 128)*4}]
    check "stimCompose: texture inside, background outside" \
        [list [dl_tcllist [dl_int [dl_choose $pix [dl_fromto $at [expr {$at+4}]]]]] \
             [dl_tcllist [dl_int [dl_choose $pix [dl_fromto 0 4]]]]] \
        {{10 20 30 255} {128 128 128 0}}
    check "stimCompose: one object, or two apart" \
        [lmap x {{0 0} {-60 60}} {
            img_fillDoubleDetect [stimCompose::make_silhouette {1 2} $x {0 0} 1 1.0]
        }] {1 2}
    check "stimCompose: twice the scale, 4 times the area" \
        [format %.3f [img_alphaArea [stimCompose::make_silhouette {1 2} {0 0} {0 0} 1 2.0]]] \
        [format %.3f [expr {4*1200/65536.}]]
    cd $back
}
file delete -force $dir

###########################################################################
# 5. arguments
###########################################################################

set im [img_create -width 4 -height 4]
check "sizes that make no sense are refused" \
    [list [fails img_create -width 0] [fails img_create -height -3] \
         [fails img_create -depth 9] [fails img_create -width 100000 -height 100000] \
         [fails img_resize $im 0 5] [fails img_resize $im 5 -5]] {1 1 1 1 1 1}
check "so are unknown interpolations and a negative blur" \
    [list [fails img_resize $im 5 5 6] [fails img_rotate $im 5 2] \
         [fails img_blur $im -1]] {1 1 1}
check "retired commands say so" \
    [lmap c {img_filter img_edgeDetect} {
        catch {$c $im 1 2} msg; string match "*removed in impro 2.0*" $msg }] {1 1}

###########################################################################

if {$::failures} {
    puts "FAILED: $::failures"
    exit 1
}
puts "ALL PASSED"
exit 0
