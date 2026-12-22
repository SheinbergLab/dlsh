#!/usr/bin/env dlsh
#
# test_rand_threads.tcl
#   The random generators (src/lablib/randvars.c) keep their state per
#   thread.  It used to be shared by the whole process, so a seeded script
#   gave different numbers whenever another thread was drawing, seeding, or
#   just loading dlsh.
#
#   1. Fixed seeds still give the sequences they gave before the state
#      became per thread: saved seeds depend on them.
#   2. Equal seeds give equal streams in concurrent threads, for every
#      command that draws, and the same stream as the main thread.
#   3. Threads that do not seed differ from each other.
#   4. Other threads do not disturb a stream the main thread has begun.
#
#   Threads come from the tpool package, so its target must be built.
#
#   Usage:  dlsh test_rand_threads.tcl        (exits non-zero on failure)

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
    if {$got eq $want} { puts "OK   $label" } \
    else { puts "FAIL $label -> got {$got} want {$want}"; incr ::failures }
}

###########################################################################
# 1. sequences for fixed seeds, recorded before the change
###########################################################################

proc rnd {dl} { lmap v [dl_tcllist $dl] { format %.5f $v } }

# seed {urand irand zrand shuffle randfill randchoose pickone}, drawn in that
# order after one dl_srand
set golden {
    1 {
        {0.04163 0.45449 0.83482 0.33599}
        {247 415 420 991}
        {-1.04829 -1.69350 0.92518 -0.55447}
        {1 0 2 6 3 5 4 7}
        {6 2 0 7 5 1 3 4}
        {37 6 55 41 23}
        {873}
    }
    5 {
        {0.52484 0.27285 0.78860 0.19807}
        {873 433 894 873}
        {-0.31697 -1.79160 -0.28778 -1.16626}
        {4 7 1 0 2 6 3 5}
        {3 4 6 2 0 7 5 1}
        {15 45 89 56 65}
        {883}
    }
    12345 {
        {0.22533 0.91918 0.20684 0.72478}
        {691 43 120 275}
        {0.70189 1.08643 -1.22540 0.68997}
        {3 5 4 7 1 0 2 6}
        {5 1 3 4 6 2 0 7}
        {17 68 89 45 3}
        {917}
    }
    2147483647 {
        {0.80003 0.54531 0.85793 0.90494}
        {610 230 7 902}
        {-1.04829 -1.69350 0.92518 -0.55447}
        {6 5 7 3 0 2 4 1}
        {6 3 5 0 4 1 7 2}
        {71 1 32 98 67}
        {538}
    }
}

# Windows draws everything but dl_zrand from a different generator
set windows [expr {$tcl_platform(platform) eq "windows"}]

foreach {seed want} $golden {
    dl_srand $seed
    set got [list \
        [rnd [dl_urand 4]] \
        [dl_tcllist [dl_irand 4 1000]] \
        [rnd [dl_zrand 4]] \
        [dl_tcllist [dl_shuffle [dl_fromto 0 8]]] \
        [dl_tcllist [dl_randfill 8]] \
        [dl_tcllist [dl_randchoose 100 5]] \
        [dl_pickone [dl_fromto 0 1000]]]
    foreach cmd {urand irand zrand shuffle randfill randchoose pickone} \
        g $got w $want {
        if {$windows && $cmd ne "zrand"} continue
        check "seed $seed: dl_$cmd sequence unchanged" $g $w
    }
}

###########################################################################
# threads
###########################################################################

if {[catch {package require tpool} err]} {
    puts "FAIL tpool is needed for the thread tests (build target tpool): $err"
    exit 1
}

# run $script in $nthreads threads at once; list of the threads' results
set nthreads 8
proc in_threads {script} {
    set r [tpool_map $::nthreads {package require dlsh} $script \
               -threads $::nthreads -seed 0]
    if {[dict get $r errors] ne ""} { error [dict get $r errors] }
    return [dict get $r results]
}

# Each draws in many small calls, so that threads sharing a generator would
# be sure to interleave.
set draws {
    dl_urand      {dl_tcllist [dl_urand 100]}
    dl_irand      {dl_tcllist [dl_irand 100 1000000]}
    dl_zrand      {dl_tcllist [dl_zrand 101]}
    dl_shuffle    {dl_tcllist [dl_shuffle [dl_fromto 0 50]]}
    dl_randfill   {dl_tcllist [dl_randfill 50]}
    dl_randchoose {dl_tcllist [dl_randchoose 1000 50]}
    dl_pickone    {dl_pickone [dl_fromto 0 100000]}
}

proc repeat_draw {draw} {
    return "set out {}
        for {set i 0} {\$i < 300} {incr i} { lappend out \[$draw\] }
        set out"
}

###########################################################################
# 2. equal seeds, equal streams
###########################################################################

foreach {cmd draw} $draws {
    set work [repeat_draw $draw]
    dl_srand 5
    set alone [eval $work]
    set streams [in_threads "after 20; dl_srand 5; $work"]
    check "$cmd: $nthreads threads returned a stream" \
        [llength $streams] $nthreads
    check "$cmd: threads seeded alike agree" \
        [llength [lsort -unique $streams]] 1
    check "$cmd: ...and match the same seed in the main thread" \
        [expr {[lindex $streams 0] eq $alone}] 1
}

check "each thread reports its own seed" \
    [lsort -integer [in_threads {
        dl_srand [expr {$worker_id + 100}]; after 50; dl_urand 10; dl_srand
    }]] {100 101 102 103 104 105 106 107}

###########################################################################
# 3. unseeded threads differ
###########################################################################

foreach {cmd draw} $draws {
    set streams [in_threads [repeat_draw $draw]]
    check "$cmd: unseeded threads all differ" \
        [llength [lsort -unique $streams]] $nthreads
}
check "unseeded threads chose different, replayable seeds" \
    [llength [lsort -unique [lmap s [in_threads {dl_srand}] {
        expr {$s > 0 ? $s : "bad"}
    }]]] $nthreads

###########################################################################
# 4. the main thread's stream survives other threads loading, seeding and
#    drawing.  The odd dl_zrand count leaves a cached deviate behind.
###########################################################################

proc some_draws {} {
    list [dl_tcllist [dl_zrand 3]] [dl_tcllist [dl_urand 3]] \
        [dl_tcllist [dl_irand 3 1000]]
}
dl_srand 7
set want [list [some_draws] [some_draws]]
dl_srand 7
set got [list [some_draws]]
in_threads {dl_srand 99; dl_urand 10; dl_zrand 3; dl_irand 5 10}
lappend got [some_draws]
check "a stream is undisturbed by other threads" $got $want
check "  ...and so is its seed" [dl_srand] 7

###########################################################################

if {$::failures} {
    puts "FAILED: $::failures"
    exit 1
}
puts "ALL PASSED"
exit 0
