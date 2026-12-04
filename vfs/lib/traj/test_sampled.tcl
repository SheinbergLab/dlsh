# test_sampled.tcl --
#   The `sampled` motion type: a trajectory stored as samples must play back
#   as the model it was sampled from. Checks:
#     1. exact at the sample points (both interpolations)
#     2. pendulum round trip: hermite error is O(dt^4), linear O(dt^2), with
#        bounds at frame-rate sampling; also for uneven (Box2D-like) steps
#     3. ballistic is a quadratic, so hermite reproduces it to rounding
#     4. landmarks carried through; start/end from the samples; a -t1 tail
#        is real model data (what a time warp past the end plays)
#     5. jumps (repeated times) are right-continuous
#     6. outside [0, end]: position holds, velocity 0
#     7. dispatch through traj::pos/vel/duration/extent
#     8. constructor errors
#
#   Pure Tcl -- runs under plain tclsh or dlsh:
#       tclsh9.0 /Users/sheinb/src/dlsh/vfs/lib/traj/test_sampled.tcl
#
#   Bootstrap: source the ON-DISK traj.tcl (a dlsh.zip copy would not have
#   this plugin yet, and auto_path does not reliably shadow it).

source [file join [file dirname [info script]] traj.tcl]

set ::fail 0 ; set ::checks 0
proc check { cond what } {
    incr ::checks
    if { ![uplevel 1 [list expr $cond]] } { incr ::fail ; puts "  FAIL $what" }
}
proc near { a b tol what } {
    incr ::checks
    if { abs($a - $b) > $tol } {
        incr ::fail
        puts "  FAIL $what: got $a want $b (|d| [expr {abs($a-$b)}] > $tol)"
    }
}
proc expect_error { script pattern what } {
    incr ::checks
    if { ![catch { uplevel 1 $script } msg] } {
        incr ::fail ; puts "  FAIL $what: no error raised"
    } elseif { ![string match $pattern $msg] } {
        incr ::fail ; puts "  FAIL $what: error '$msg' does not match '$pattern'"
    }
}

# max |pos error| and |vel error| of a sampled dict against its source model,
# probed between samples (offset so no probe lands on a sample time)
proc max_err { src smp T { nprobe 2000 } } {
    set ep 0.0 ; set ev 0.0
    for { set i 0 } { $i < $nprobe } { incr i } {
        set t [expr {$T * ($i + 0.37) / $nprobe}]
        lassign [traj::pos $src $t] ax ay ; lassign [traj::pos $smp $t] sx sy
        lassign [traj::vel $src $t] avx avy ; lassign [traj::vel $smp $t] svx svy
        set ep [expr {max($ep, hypot($sx-$ax, $sy-$ay))}]
        set ev [expr {max($ev, hypot($svx-$avx, $svy-$avy))}]
    }
    return [list $ep $ev]
}

set dt [expr {1.0/120.0}]
set pi 3.141592653589793

# ------------------------------------------------------------------
puts "1. exact at sample points"
set pend [traj::pendulum::make_by_duration [expr {60*$pi/180}] 1.2 9.8 \
              -pivot_y 8.0 -phase_frac 0.0]
set ph [traj::sampled::from_traj $pend $dt]
set pl [traj::sampled::from_traj $pend $dt -interp linear]
check { [dict get $ph interp] eq "hermite" } "from_traj defaults to hermite"
foreach i [list 0 1 17 60 [expr {[dict get $ph n]-1}]] {
    set t [lindex [dict get $ph t] $i]
    foreach p [list $ph $pl] {
        lassign [traj::pos $p $t] x y
        check { $x == [lindex [dict get $p x] $i] && $y == [lindex [dict get $p y] $i] } \
            "[dict get $p interp] pos at sample $i (t=$t) is the stored sample"
    }
}

# ------------------------------------------------------------------
puts "2. pendulum round trip at dt=1/120 (several amplitudes and phases)"
# Bounds: the bob moves at up to ~2*L*w0*sin(theta0/2) dva/s; at 120 Hz the
# per-frame step is a few tenths of a dva. Linear chord error ~ |a| dt^2 / 8,
# hermite ~ |x''''| dt^4 / 384 -- set from those with headroom.
foreach th0deg { 15 60 120 170 } phase { 0.0 0.25 0.1 0.6 } {
    set p [traj::pendulum::make_by_duration [expr {$th0deg*$pi/180}] 1.2 9.8 \
               -pivot_y 8.0 -phase_frac $phase]
    set T [traj::duration $p]
    lassign [max_err $p [traj::sampled::from_traj $p $dt] $T] eph evh
    lassign [max_err $p [traj::sampled::from_traj $p $dt -interp linear] $T] epl evl
    puts [format "   theta0=%3d deg  hermite pos %.2e vel %.2e | linear pos %.2e vel %.2e" \
              $th0deg $eph $evh $epl $evl]
    check { $eph < 1e-5 } "hermite pos error theta0=$th0deg ($eph)"
    check { $evh < 1e-3 } "hermite vel error theta0=$th0deg ($evh)"
    check { $epl < 2e-2 } "linear pos error theta0=$th0deg ($epl)"
    check { $eph < $epl } "hermite beats linear theta0=$th0deg"
}
# convergence order: halving dt cuts hermite error ~16x, linear ~4x
set p [traj::pendulum::make_by_duration [expr {90*$pi/180}] 1.2 9.8 -pivot_y 8.0]
set T [traj::duration $p]
set eh1 [lindex [max_err $p [traj::sampled::from_traj $p 0.02] $T] 0]
set eh2 [lindex [max_err $p [traj::sampled::from_traj $p 0.01] $T] 0]
set el1 [lindex [max_err $p [traj::sampled::from_traj $p 0.02 -interp linear] $T] 0]
set el2 [lindex [max_err $p [traj::sampled::from_traj $p 0.01 -interp linear] $T] 0]
puts [format "   order: hermite x%.1f  linear x%.1f per halving" \
          [expr {$eh1/$eh2}] [expr {$el1/$el2}]]
check { $eh1/$eh2 > 12 && $eh1/$eh2 < 20 } "hermite converges at ~dt^4 ([expr {$eh1/$eh2}])"
check { $el1/$el2 > 3  && $el1/$el2 < 5 }  "linear converges at ~dt^2 ([expr {$el1/$el2}])"

# uneven steps (a variable-step integrator or a jittered recording)
expr {srand(7)}
set ts {0.0} ; set t 0.0
while { $t < $T } {
    set t [expr {min($T, $t + $dt*(0.5 + rand()))}]
    lappend ts $t
}
set xs {} ; set ys {} ; set vxs {} ; set vys {}
foreach t $ts {
    lassign [traj::pos $p $t] x y ; lassign [traj::vel $p $t] vx vy
    lappend xs $x ; lappend ys $y ; lappend vxs $vx ; lappend vys $vy
}
lassign [max_err $p [traj::sampled::make $ts $xs $ys -vx $vxs -vy $vys] $T] eu evu
puts [format "   uneven steps (0.5..1.5 frames): hermite pos %.2e vel %.2e" $eu $evu]
check { $eu < 1e-4 } "hermite pos error, uneven steps ($eu)"

# ------------------------------------------------------------------
puts "3. ballistic (quadratic) is reproduced by hermite to rounding"
set b [traj::ballistic::symmetric 9 1.5 9.8 0 0.0]
lassign [max_err $b [traj::sampled::from_traj $b 0.05] 1.5] eb evb
check { $eb < 1e-12 && $evb < 1e-11 } "hermite on a quadratic: pos $eb vel $evb"
set line [traj::ballistic::symmetric 9 1.5 0.0 0 0.0]
lassign [max_err $line [traj::sampled::from_traj $line 0.05 -interp linear] 1.5] el evl
check { $el < 1e-12 && $evl < 1e-11 } "linear on a straight line: pos $el vel $evl"

# ------------------------------------------------------------------
puts "4. landmarks and tails"
set src_m [traj::landmarks $pend]
set smp_m [traj::landmarks $ph]
foreach k { turn bottom } {
    if { [dict exists $src_m $k] } {
        check { [dict get $smp_m $k] eq [dict get $src_m $k] } "landmark $k carried through"
    }
}
near [lindex [dict get $smp_m start] 0] 0.0 0 "start landmark = 0"
near [traj::duration $ph] [traj::duration $pend] 1e-12 "duration = source duration"
# tail: sample 0.5 s past the model's end; a warp into the tail is real data
set Tp [traj::duration $pend]
set pt [traj::sampled::from_traj $pend $dt -t1 [expr {$Tp + 0.5}]]
near [traj::duration $pt] [expr {$Tp + 0.5}] 1e-12 "-t1 extends the duration"
set tq [expr {$Tp + 0.3}]
lassign [traj::pos $pend $tq] ax ay ; lassign [traj::pos $pt $tq] sx sy
near [expr {hypot($sx-$ax, $sy-$ay)}] 0.0 1e-5 "tail position matches the model at end+0.3"
# landmarks past the original end appear in the tail; those past -t1 do not
set short [traj::sampled::from_traj $pend $dt -t1 [expr {$Tp/2}]]
foreach k { turn bottom } {
    if { [dict exists [traj::landmarks $short] $k] } {
        foreach tt [dict get [traj::landmarks $short] $k] {
            check { $tt <= $Tp/2 } "landmark $k=$tt inside a shortened span"
        }
    }
}
# caller-supplied landmarks (e.g. Box2D contacts)
set c [traj::sampled::make {0 1 2} {0 1 2} {0 0 0} -landmarks {impact {0.5 1.5}}]
check { [dict get [traj::landmarks $c] impact] eq {0.5 1.5} } "custom landmark kept"
check { [dict get [traj::landmarks $c] end] eq {2.0} } "end landmark from samples"

# ------------------------------------------------------------------
puts "5. jumps are right-continuous"
set j [traj::sampled::make {0 1 1 2} {0 1 5 6} {0 0 0 0}]
near [lindex [traj::pos $j 0.5] 0] 0.5 1e-12 "before the jump"
near [lindex [traj::pos $j 0.999999] 0] 0.999999 1e-9 "just before the jump"
near [lindex [traj::pos $j 1.0] 0] 5.0 0 "at the jump: the later sample"
near [lindex [traj::pos $j 1.5] 0] 5.5 1e-12 "after the jump"
near [lindex [traj::vel $j 1.5] 0] 1.0 1e-12 "slope after the jump"
set j0 [traj::sampled::make {0 0 1} {0 3 4} {0 0 0}]
near [lindex [traj::pos $j0 0.0] 0] 3.0 0 "jump at t=0 resolves to the later sample"

# ------------------------------------------------------------------
puts "6. outside \[0, end\]: hold position, zero velocity"
lassign [traj::pos $ph -0.2] x y
check { $x == [lindex [dict get $ph x] 0] && $y == [lindex [dict get $ph y] 0] } "t<0 holds the start"
lassign [traj::pos $ph [expr {$Tp + 1.0}]] x y
check { $x == [dict get $ph land_x] && $y == [dict get $ph land_y] } "t>end holds the end"
check { [traj::vel $ph -0.2] eq {0.0 0.0} } "vel is 0 before the start"
check { [traj::vel $ph [expr {$Tp + 1.0}]] eq {0.0 0.0} } "vel is 0 after the end"

# ------------------------------------------------------------------
puts "7. dispatch"
check { "sampled" in [traj::types] } "sampled is registered"
check { [traj::type_of $ph] eq "sampled" } "type_of"
check { [traj::extent $ph] == [dict get $ph maxext] } "extent uses the exact sample max"
near [traj::extent $ph] [traj::extent $pend] 1e-3 "extent close to the source model's"
check { [traj::speed $ph 0.6] > 0.0 } "speed via the generic helper"

# ------------------------------------------------------------------
puts "8. constructor errors"
expect_error { traj::sampled::make {0} {0} {0} } "*at least 2*" "one sample"
expect_error { traj::sampled::make {0 1} {0} {0 0} } "*same length*" "x length"
expect_error { traj::sampled::make {0.1 1} {0 1} {0 1} } "*start at 0*" "t0 != 0"
expect_error { traj::sampled::make {0 2 1} {0 1 2} {0 1 2} } "*decreases*" "decreasing t"
expect_error { traj::sampled::make {0 0} {0 1} {0 1} } "*no time*" "zero span"
expect_error { traj::sampled::make {0 1} {0 1} {0 1} -vx {0 1} } "*both*" "vx without vy"
expect_error { traj::sampled::make {0 1} {0 1} {0 1} -interp hermite } "*needs -vx*" "hermite without velocities"
expect_error { traj::sampled::make {0 1} {0 1} {0 1} -interp cubic } "*linear or hermite*" "bad interp"
expect_error { traj::sampled::make {0 1} {0 1} {0 1} -bogus 1 } "*unknown option*" "unknown option"
expect_error { traj::sampled::from_traj $pend 0 } "*dt must be*" "dt = 0"

puts ""
if { $::fail } {
    puts "FAILED: $::fail / $::checks checks"
    exit 1
}
puts "PASS: all $::checks checks"
