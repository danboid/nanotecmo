#!/bin/sh
# Simulations for the Tang port (Icarus Verilog 12, Verilator 5). Run from the project root:
#   JTCORES=/path/to/jtcores sim/run_sims.sh
set -e
: "${JTCORES:?set JTCORES}"
P=$(pwd); W=$P/sim/work; mkdir -p "$W"; cd "$W"
DEFS="$(sed 's/^/-D/' $P/build/defines.txt | tr '\n' ' ') -DSIMULATION"
INC="-I$P/gen -I$JTCORES/modules/jtframe/hdl/inc -I$P/sim"
expand() { sed "s#\$JTCORES#$JTCORES#; s#^\([a-z]\)#$P/\1#" "$1"; }
cp $P/src/menu_text.hex $P/src/font0.hex .
J=$JTCORES/modules/jtframe/hdl
echo "== SDRAM timing calibration (board delays in ns: clock, outputs min..max, data in)"
for d in "0 0.5 1 0" "2 2 5 2" "3 2 6 3" "4 3 8 4" "3 4 9 6"; do
  set -- $d
  iverilog -g2012 -o cal $DEFS -DWL2=8 -DDCLK=$1 -DDOMIN=$2 -DDOMAX=$3 -DDIN=$4 -I$J/inc $(expand $P/sim/cal/files.txt) && vvp -n cal | grep DCLK
done
echo "== tv80 (the Z80 used here) against JTFRAME's T80, lockstep (Verilator)"
sed 's/^module T80s\r\?$/module T80s_ref/' $JTCORES/modules/jtframe/hdl/cpu/t80/T80s.v > t80s_ref.v
for seed in 1 2 3; do
  verilator --binary --timing -O2 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN \
    -Wno-UNOPTFLAT --top-module tb -DTV80_REFRESH -DCYCLES=2000000 -DSEED=$seed --Mdir z80_$seed \
    $P/sim/tb_z80.v t80s_ref.v $P/src/t80s_tv80.v $P/src/tv80/*.v -o vz80 > z80_$seed.log 2>&1 && ./z80_$seed/vz80 | grep lockstep
done
echo "== HDMI encoder (UzeTang checker, 768x544 mode)"
iverilog -DHDMI_NO_SERIALIZER -o hdmi $P/sim/hdmi/tb_hdmi.v $P/src/hdmi_lite.v && vvp -n hdmi > /dev/null && python3 $P/sim/hdmi/check_hdmi.py | tail -3
echo "== I2S"; iverilog -g2012 -o i2s $P/sim/tb_i2s.v $P/src/tang_i2s.v && vvp -n i2s | tail -2 | head -1
