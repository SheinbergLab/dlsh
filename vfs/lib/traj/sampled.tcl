# sampled.tcl -- traj motion plugin: a trajectory stored as SAMPLES rather
# than computed from a formula. This is what makes traj a storage + playback
# format and not only a set of analytic models: anything that can produce
# (t, x, y) -- an analytic model via from_traj, an offline Box2D run, an ODE
# integrator, a recorded path -- becomes one dict that every traj consumer
# already knows how to play (traj::pos / vel / landmarks / duration / extent).
#
# STORAGE (plain Tcl lists, so traj stays dlsh-free; a caller holding
# dynlists passes [dl_tcllist ...])
#   t           sample times (s), starting at 0, NON-DECREASING. A repeated
#               time is a JUMP: the path is right-continuous, so at that t
#               pos returns the LATER sample (step targets, teleports,
#               injected displacements).
#   x y         positions, one per sample
#   vx vy       optional velocities, one per sample. When present, playback
#               defaults to cubic Hermite (C1, error O(dt^4)); without them it
#               is piecewise linear (error O(dt^2)).
#   landmarks   optional dict name -> list of times, carried through as-is
#               (from_traj copies the source model's; a Box2D export would put
#               contact times here, e.g. impact {0.82 1.37}). `start` and
#               `end` are always set from the samples.
#
# PLAYBACK
#   interp linear   pos = linear between bracketing samples; vel = that
#                   segment's slope (piecewise constant).
#   interp hermite  pos/vel from the cubic Hermite through both endpoints'
#                   positions AND velocities (needs vx/vy).
#   Outside [0, end] there is no data: pos HOLDS the nearest endpoint and vel
#   is 0. This is the one place a sampled model differs from the analytic
#   ones (whose pos/vel are pure and unclamped); a player that time-warps
#   past the end must give the trajectory enough tail to cover the warp.
#
# Lookup is a binary search, O(log n) per call, so a few thousand samples at
# frame rate is cheap even in Tcl.
#
# Dicts MUST come from traj::sampled::make or traj::sampled::from_traj (they
# validate the samples and cache n and the interpolation mode).

namespace eval traj::sampled {}

# ------------------------------------------------------------------
# Constructor from sample lists.
#   t x y       equal-length lists, >= 2 samples, t[0] == 0, non-decreasing
#   opts: -vx list -vy list   velocities (both or neither)
#         -interp linear|hermite   default: hermite if velocities given
#         -landmarks dict          extra landmarks (name -> list of times)
#         -source string           free-text provenance (e.g. "box2d dt=0.001")
# ------------------------------------------------------------------
proc traj::sampled::make { t x y args } {
    set vx {} ; set vy {} ; set interp "" ; set lm {} ; set source ""
    foreach { o v } $args {
        switch -- $o {
            -vx        { set vx $v }
            -vy        { set vy $v }
            -interp    { set interp $v }
            -landmarks { set lm $v }
            -source    { set source $v }
            default    { error "traj::sampled::make: unknown option '$o'" }
        }
    }
    set n [llength $t]
    if { $n < 2 } { error "sampled: need at least 2 samples, got $n" }
    if { [llength $x] != $n || [llength $y] != $n } {
        error "sampled: t, x and y must be the same length ([llength $t], [llength $x], [llength $y])"
    }
    set has_vel [expr {[llength $vx] || [llength $vy]}]
    if { $has_vel && ([llength $vx] != $n || [llength $vy] != $n) } {
        error "sampled: vx and vy must both be given, each with $n samples ([llength $vx], [llength $vy])"
    }
    if { $interp eq "" } { set interp [expr {$has_vel ? "hermite" : "linear"}] }
    if { $interp ni {linear hermite} } {
        error "sampled: interp must be linear or hermite, got '$interp'"
    }
    if { $interp eq "hermite" && !$has_vel } {
        error "sampled: interp hermite needs -vx and -vy"
    }
    if { [lindex $t 0] != 0.0 } {
        error "sampled: t must start at 0, got [lindex $t 0]"
    }
    set prev 0.0
    for { set i 1 } { $i < $n } { incr i } {
        set ti [lindex $t $i]
        if { $ti < $prev } { error "sampled: t decreases at sample $i ($prev -> $ti)" }
        set prev $ti
    }
    set T [lindex $t end]
    if { $T <= 0.0 } { error "sampled: samples span no time (t end = $T)" }

    # force doubles once, so the hot path does no string->number conversion
    set dbl { l { set o {} ; foreach v $l { lappend o [expr {double($v)}] } ; return $o } }
    set t [apply $dbl $t] ; set x [apply $dbl $x] ; set y [apply $dbl $y]
    if { $has_vel } { set vx [apply $dbl $vx] ; set vy [apply $dbl $vy] }
    set T [lindex $t end]

    set mx 0.0
    foreach xi $x yi $y {
        set m [expr {max(abs($xi), abs($yi))}]
        if { $m > $mx } { set mx $m }
    }

    set marks [dict create]
    dict for { k v } $lm { dict set marks $k $v }
    dict set marks start [list 0.0]
    dict set marks end   [list $T]

    return [dict create \
        motion_type sampled interp $interp n $n \
        t $t x $x y $y vx $vx vy $vy \
        marks $marks source $source \
        land_time $T land_x [lindex $x end] land_y [lindex $y end] \
        maxext $mx]
}

# ------------------------------------------------------------------
# Constructor from any registered model: sample it every dt over [0, end]
# (the endpoint is always included exactly), keep its velocities (so the
# result plays back as hermite) and its landmarks.
#   opts: -t1 end_time   sample past the model's own end (tail for warps;
#                        analytic pos/vel are unclamped, so this is real data)
#         -interp ...    override the default (hermite)
# ------------------------------------------------------------------
proc traj::sampled::from_traj { params dt args } {
    set t1 "" ; set interp hermite
    foreach { o v } $args {
        switch -- $o {
            -t1     { set t1 $v }
            -interp { set interp $v }
            default { error "traj::sampled::from_traj: unknown option '$o'" }
        }
    }
    if { $dt <= 0.0 } { error "sampled::from_traj: dt must be > 0" }
    if { $t1 eq "" } { set t1 [traj::duration $params] }
    set ts {} ; set xs {} ; set ys {} ; set vxs {} ; set vys {}
    # index-based times: no accumulated float drift over long samples
    set nsteps [expr {int(floor($t1/$dt + 1e-9))}]
    for { set i 0 } { $i <= $nsteps } { incr i } {
        lappend ts [expr {$i*$dt}]
    }
    if { [lindex $ts end] < $t1 - 1e-12 } { lappend ts [expr {double($t1)}] }
    foreach tt $ts {
        lassign [traj::pos $params $tt] px py
        lassign [traj::vel $params $tt] pvx pvy
        lappend xs $px ; lappend ys $py ; lappend vxs $pvx ; lappend vys $pvy
    }
    set lm [traj::landmarks $params]
    set lm [dict remove $lm start end]
    # keep only landmarks inside the sampled span
    set kept [dict create]
    dict for { k times } $lm {
        set in {}
        foreach tt $times { if { $tt >= 0.0 && $tt <= $t1 } { lappend in $tt } }
        if { [llength $in] } { dict set kept $k $in }
    }
    return [traj::sampled::make $ts $xs $ys -vx $vxs -vy $vys \
                -interp $interp -landmarks $kept \
                -source "from_traj [traj::type_of $params] dt=$dt"]
}

# index i of the last sample with t[i] <= tq (so t[i] <= tq < t[i+1] for an
# interior tq). For a run of repeated times this returns the LAST of the run,
# which is what makes playback right-continuous at a jump.
proc traj::sampled::_index { ts n tq } {
    set lo 0 ; set hi [expr {$n - 1}]
    while { $lo < $hi } {
        set mid [expr {($lo + $hi + 1) / 2}]
        if { [lindex $ts $mid] <= $tq } { set lo $mid } else { set hi [expr {$mid - 1}] }
    }
    return $lo
}

# shared core: {x y vx vy} at time tq
proc traj::sampled::_state { p tq } {
    set ts [dict get $p t]
    set n  [dict get $p n]
    set xs [dict get $p x] ; set ys [dict get $p y]
    if { $tq <= 0.0 } {
        # at t=0 a jump (t[0]==t[1]) resolves to the later sample
        set i [traj::sampled::_index $ts $n 0.0]
        return [list [lindex $xs $i] [lindex $ys $i] 0.0 0.0]
    }
    if { $tq >= [lindex $ts end] } {
        return [list [lindex $xs end] [lindex $ys end] 0.0 0.0]
    }
    set i  [traj::sampled::_index $ts $n $tq]
    set j  [expr {$i + 1}]
    set t0 [lindex $ts $i] ; set t1 [lindex $ts $j]
    set h  [expr {$t1 - $t0}]        ;# > 0: _index skips zero-length segments
    set s  [expr {($tq - $t0) / $h}]
    set x0 [lindex $xs $i] ; set x1 [lindex $xs $j]
    set y0 [lindex $ys $i] ; set y1 [lindex $ys $j]
    if { [dict get $p interp] eq "linear" } {
        return [list [expr {$x0 + $s*($x1 - $x0)}] [expr {$y0 + $s*($y1 - $y0)}] \
                     [expr {($x1 - $x0)/$h}]       [expr {($y1 - $y0)/$h}]]
    }
    set vxs [dict get $p vx] ; set vys [dict get $p vy]
    set u0 [lindex $vxs $i] ; set u1 [lindex $vxs $j]
    set w0 [lindex $vys $i] ; set w1 [lindex $vys $j]
    set s2 [expr {$s*$s}] ; set s3 [expr {$s2*$s}]
    # cubic Hermite basis and its derivative (d/ds)
    set h00 [expr {2.0*$s3 - 3.0*$s2 + 1.0}] ; set d00 [expr {6.0*$s2 - 6.0*$s}]
    set h10 [expr {$s3 - 2.0*$s2 + $s}]      ; set d10 [expr {3.0*$s2 - 4.0*$s + 1.0}]
    set h01 [expr {-2.0*$s3 + 3.0*$s2}]      ; set d01 [expr {-6.0*$s2 + 6.0*$s}]
    set h11 [expr {$s3 - $s2}]               ; set d11 [expr {3.0*$s2 - 2.0*$s}]
    return [list \
        [expr {$h00*$x0 + $h10*$h*$u0 + $h01*$x1 + $h11*$h*$u1}] \
        [expr {$h00*$y0 + $h10*$h*$w0 + $h01*$y1 + $h11*$h*$w1}] \
        [expr {($d00*$x0 + $d01*$x1)/$h + $d10*$u0 + $d11*$u1}] \
        [expr {($d00*$y0 + $d01*$y1)/$h + $d10*$w0 + $d11*$w1}]]
}

proc traj::sampled::pos { p t } { return [lrange [traj::sampled::_state $p $t] 0 1] }
proc traj::sampled::vel { p t } { return [lrange [traj::sampled::_state $p $t] 2 3] }
proc traj::sampled::landmarks { p } { return [dict get $p marks] }

# max |x|,|y| over the SAMPLES (exact for linear playback; hermite can bulge
# between samples by O(dt^4), negligible at any sensible dt)
proc traj::sampled::extent { p } { return [dict get $p maxext] }

traj::register sampled \
    -pos       traj::sampled::pos \
    -vel       traj::sampled::vel \
    -landmarks traj::sampled::landmarks \
    -extent    traj::sampled::extent
