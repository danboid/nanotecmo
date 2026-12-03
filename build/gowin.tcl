# Gowin EDA build for NanoTecmo on the Tang Nano 20K  (UNTESTED - see README)
#   cd nanotecmo && JTCORES=/path/to/jtcores gw_sh build/gowin.tcl
# Uses the same file list, macros and patches as build/build_oss.sh.
set proj [file normalize [file dirname [info script]]/..]
set jtcores $::env(JTCORES)

set_device GW2AR-LV18QN88C8/I7 -device_version C
set_option -synthesis_tool gowinsynthesis
set_option -top_module nanotecmo
set_option -verilog_std sysv2017
set_option -output_base_name nanotecmo
set_option -use_mspi_as_gpio 1
set_option -use_sspi_as_gpio 1
set_option -rw_check_on_ram 1
set_option -place_option 2
set_option -include_path "$proj/gen;$jtcores/modules/jtframe/hdl/inc;$jtcores/modules/jtopl/hdl"

# JTFRAME macros (build/defines.txt) as a header compiled ahead of everything
set fh [open "$proj/build/work_gowin_defines.vh" w]
set df [open "$proj/build/defines.txt" r]
while {[gets $df line] >= 0} {
    set line [string trim $line]
    if {$line eq ""} continue
    set kv [split $line "="]
    if {[llength $kv] == 1} { puts $fh "`define [lindex $kv 0]" } else { puts $fh "`define [lindex $kv 0] [join [lrange $kv 1 end] =]" }
}
close $df
close $fh
add_file -type verilog "$proj/build/work_gowin_defines.vh"

set fl [open "$proj/build/files.txt" r]
while {[gets $fl line] >= 0} {
    if {[string index $line 0] eq "#" || [string trim $line] eq ""} continue
    set kind [lindex $line 0]
    if {$kind ne "v"} continue
    set path [lindex $line 1]
    set path [string map [list {$JTCORES} $jtcores] $path]
    if {[string index $path 0] ne "/"} { set path "$proj/$path" }
    add_file -type verilog $path
}
close $fl
add_file -type cst "$proj/src/tangnano20k.cst"
run all
