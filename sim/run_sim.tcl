#!/usr/bin/env tclsh
# =============================================================================
# run_sim.tcl — orquestador de una simulacion con Vivado Simulator (xsim)
#
# Uso (lo invoca scripts/run.sh):
#   tclsh run_sim.tcl <root> <test> <top> <topfile> <wave> <gui> <plusargs>
#
# Pasos: xvlog -> xelab -> xsim (-tclbatch) -> parseo PASS/FAIL -> results/.
#
# Criterio PASS/FAIL:
#   PASS  <=> aparece "RESULTADO: PASS" en el log de xsim
#             Y no aparece ninguna linea con ERROR:/FATAL
#             Y xsim (y xvlog/xelab) terminaron con codigo 0
# =============================================================================

proc die {msg} {
    puts stderr "ERROR: $msg"
    exit 2
}

proc read_filelist {path root} {
    set out {}
    if {![file exists $path]} { return $out }
    set fh [open $path r]
    foreach line [split [read $fh] "\n"] {
        set line [string trim $line]
        if {$line eq ""} { continue }
        if {[string index $line 0] eq "#"} { continue }
        if {[file pathtype $line] eq "absolute"} {
            lappend out $line
        } else {
            lappend out [file normalize [file join $root $line]]
        }
    }
    close $fh
    return $out
}

# Ejecuta un comando, redirige stdout+stderr al log y devuelve {exitcode segs}.
proc run_logged {log cmd} {
    set t0 [clock milliseconds]
    set rc [catch {exec {*}$cmd > $log 2>@1} err]
    set dt [expr {([clock milliseconds] - $t0) / 1000.0}]
    if {$rc} {
        set ec $::errorCode
        if {[lindex $ec 0] eq "CHILDSTATUS"} {
            set code [lindex $ec 2]
        } else {
            set code 1
        }
    } else {
        set code 0
    }
    return [list $code $dt]
}

# ---------------------------------------------------------------------------
lassign $argv ROOT TEST TOP TOPFILE WAVE GUI PLUSARGS RTLFLIST
if {![info exists TOP] || $TOP eq ""} {
    die "argumentos: <root> <test> <top> <topfile> <wave> <gui> <plusargs> [rtlfilelist]"
}
foreach v {ROOT TEST TOP TOPFILE WAVE GUI} {
    if {![info exists $v]} { die "falta el argumento $v" }
}
if {![info exists PLUSARGS]} { set PLUSARGS "" }
if {![info exists RTLFLIST] || $RTLFLIST eq ""} {
    set RTLFLIST [file join $ROOT sim filelist_rtl.f]
}

set ROOT  [file normalize $ROOT]
set BUILD [file join $ROOT sim build $TEST]
set RES   [file join $ROOT sim results]
file mkdir $BUILD
file mkdir $RES

set LOG_XVLOG [file join $RES "$TEST.xvlog.log"]
set LOG_XELAB [file join $RES "$TEST.xelab.log"]
set LOG_XSIM  [file join $RES "$TEST.log"]
set LOG_CMD   [file join $BUILD sim_cmd.tcl]
set SNAP      "${TEST}_snap"

# Limpieza de artefactos viejos del test
foreach f [list $LOG_XVLOG $LOG_XELAB $LOG_XSIM] {
    if {[file exists $f]} { file delete -force $f }
}

set why {}

proc finish {test res why time log resdir} {
    set status [file join $resdir "$test.status"]
    set fh [open $status w]
    puts $fh "$test|$res|[join $why {; }]|$time|$log"
    close $fh
    set msg [join $why {; }]
    if {$msg eq ""} { set msg "ok" }
    puts [format "\[run_sim\] %-16s %s  (%.1fs)  %s" $test $res $time $msg]
    exit [expr {($res eq "PASS" || $res eq "GUI") ? 0 : 1}]
}

# ---------------------------------------------------------------------------
# 1) xvlog
# ---------------------------------------------------------------------------
set srcs [concat \
    [read_filelist $RTLFLIST $ROOT] \
    [read_filelist [file join $ROOT sim filelist_tb.f]  $ROOT] \
    [list [file normalize [file join $ROOT $TOPFILE]]]]

cd $BUILD
set cmd [concat [list xvlog -sv] [list -i $ROOT/tb/common -i $ROOT/tb/agents/xgmii -i $ROOT/tb/agents/pcs -i $ROOT/tb/channel -i $ROOT/tb/env -i $ROOT/tb/tests] $srcs]
lassign [run_logged $LOG_XVLOG $cmd] rc dt
if {$rc != 0} {
    lappend why "xvlog fallo (exit=$rc, ver $LOG_XVLOG)"
    finish $TEST FAIL $why $dt $LOG_XVLOG $RES
}

# ---------------------------------------------------------------------------
# 2) xelab
# ---------------------------------------------------------------------------
set cmd [list xelab --debug typical -s $SNAP work.$TOP]
lassign [run_logged $LOG_XELAB $cmd] rc dt
if {$rc != 0} {
    lappend why "xelab fallo (exit=$rc, ver $LOG_XELAB)"
    finish $TEST FAIL $why $dt $LOG_XELAB $RES
}

# ---------------------------------------------------------------------------
# 3) GUI (opcional): abre la waveform y termina sin correr en batch
# ---------------------------------------------------------------------------
if {$GUI} {
    puts "\[run_sim\] abriendo xsim -gui $SNAP ..."
    if {[catch {exec xsim -gui $SNAP &} err]} {
        lappend why "no se pudo abrir la GUI: $err"
        finish $TEST FAIL $why 0 $LOG_XELAB $RES
    }
    finish $TEST GUI "ventana xsim -gui abierta" 0 $LOG_XELAB $RES
}

# ---------------------------------------------------------------------------
# 4) xsim
# ---------------------------------------------------------------------------
set fh [open $LOG_CMD w]
if {$WAVE} { puts $fh "log_wave -r /*" }
puts $fh "run all"
puts $fh "quit"
close $fh

set cmd [list xsim $SNAP -tclbatch $LOG_CMD]
foreach p [split $PLUSARGS " "] {
    if {$p eq ""} { continue }
    if {[string index $p 0] eq "+"} { set p [string range $p 1 end] }
    lappend cmd -testplusarg $p
}
if {[auto_execok timeout] ne ""} {
    set cmd [concat [list timeout 600] $cmd]
}
lassign [run_logged $LOG_XSIM $cmd] rc dt

# ---------------------------------------------------------------------------
# 5) Parseo
# ---------------------------------------------------------------------------
set txt ""
if {[file exists $LOG_XSIM]} {
    set fh [open $LOG_XSIM r]
    set txt [read $fh]
    close $fh
}

if {[string first "RESULTADO: PASS" $txt] < 0} {
    lappend why "falta 'RESULTADO: PASS'"
}
if {[regexp -nocase {(^|\n)[^\n]*(ERROR:|FATAL)} $txt]} {
    lappend why "hay ERROR:/FATAL en el log"
}
if {$rc != 0} {
    if {$rc == 124} {
        lappend why "timeout de xsim"
    } else {
        lappend why "xsim exit=$rc"
    }
}

if {[llength $why] == 0} {
    set res PASS
} else {
    set res FAIL
}
finish $TEST $res $why $dt $LOG_XSIM $RES
