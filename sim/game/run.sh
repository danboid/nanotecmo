#!/bin/sh
# Game-level simulation (Verilator): sim/game/run.sh <game.rom> <game number> [plusargs...]
set -e
: "${JTCORES:?set JTCORES}"
P=$(cd "$(dirname "$0")/../.." && pwd)
ROM=$(realpath "$1"); G=$2; shift 2
W=${WORK:-$P/sim/game/work}; mkdir -p "$W"; cd "$W"
J=$JTCORES/modules
if [ ! -x obj_dir/vgame ] || [ -n "$REBUILD" ]; then
verilator --binary --timing -j 2 -O3 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint -Wno-style \
  -Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-PINMISSING -DSIMULATION -DTV80_REFRESH $VDEFS --top-module tb \
  -I$J/jtopl/hdl "$P/sim/game/tb_game.v" "$P"/src/tecmo/*.v "$P/src/t80s_tv80.v" "$P"/src/tv80/*.v \
  $J/jtopl/hdl/*.v $J/jt5205/hdl/jt5205.v $J/jt5205/hdl/jt5205_adpcm.v $J/jt5205/hdl/jt5205_timing.v \
  $J/jt5205/hdl/jt5205_interpol2x.v -CFLAGS "-O2" -o vgame > build.log 2>&1 || { tail -30 build.log; exit 1; }
fi
./obj_dir/vgame +rom="$ROM" +game=$G "$@"
