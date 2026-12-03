#!/bin/sh
# Full-system simulation (Verilator 5, --timing):
# power-up SDRAM calibration -> menu -> START -> flash loader copies the
# flash image into the SDRAM model -> the game runs. HDMI frames are
# written as vframe_NNNN.ppm (every 20 game frames, 60 game frames in all;
# change EVERY/GAMEFRAMES in defs.vh).
#   JTCORES=/path/to/jtcores sim/vtop/run.sh nanotecmo_roms.bin [+slot=N]   (from the project root)
# +slot=N picks the game (0 Rygar, 1 Silk Worm, 2 Gemini Wing, 3 Back Fire).
# +coin=F / +start=F press pad 1's SELECT (coin) / START at game frame F.
# EVERY=N GAMEFRAMES=N: dump every N game frames, stop after N.
set -e
: "${JTCORES:?set JTCORES}"
ROMS=$(realpath "${1:?give the nanotecmo_roms.bin made by tools/mkflash.py}"); shift
P=$(pwd); W=$P/sim/vtop/work; mkdir -p "$W"; cd "$W"
grep -E "^v " "$P/build/files.txt" | sed 's/^[a-z0-9]* *//; /src\/tang_pll.v/d' |
    sed "s#^\$JTCORES#$JTCORES#; s#^\([a-z]\)#$P/\1#" > files.f

cp "$P"/src/menu_text.hex "$P"/src/font0.hex .
python3 -c "import sys; d=open(sys.argv[1],'rb').read(); open('flash.hex','w').write('\n'.join('%02x'%b for b in d)+'\n')" "$ROMS"
verilator --binary --timing -j 2 -O2 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint -Wno-style \
  -Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-PINMISSING --top-module tb -I"$P/gen" -I"$JTCORES/modules/jtframe/hdl/inc" -I"$JTCORES/modules/jtopl/hdl" \
  "$P/sim/vtop/defs.vh" "$P/sim/vtop/tb_vtop.v" "$P/sim/vtop/vsdram_model.v" "$P/sim/gowin/gowin_stubs.v" \
  "$P/sim/vtop/tang_pll_sim.v" ${EVERY:+-DEVERY=$EVERY} ${GAMEFRAMES:+-DGAMEFRAMES=$GAMEFRAMES} -CFLAGS "-O2" -f files.f -o vtb > build.log
./obj_dir/vtb "$@" | grep --line-buffered -v "^INFO"
