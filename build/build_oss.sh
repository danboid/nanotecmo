#!/bin/sh
# Open-source build for NanoTecmo on the Tang Nano 20K:
#   Yosys (synth_gowin) + nextpnr-himbaechel (Gowin) + Apicula gowin_pack
# Usage:  JTCORES=/path/to/jtcores build/build_oss.sh
# Works with native tools or the YoWASP Python packages
# (pip install yowasp-yosys yowasp-nextpnr-himbaechel-gowin apycula).
set -e
: "${JTCORES:?set JTCORES to a jtcores checkout (see README for the commit)}"
PROJ=$(cd "$(dirname "$0")/.." && pwd)
WORK=${WORK:-$PROJ/build/work}
mkdir -p "$WORK"
YOSYS=${YOSYS:-$(command -v yosys || command -v yowasp-yosys)}
NEXTPNR=${NEXTPNR:-$(command -v nextpnr-himbaechel || command -v yowasp-nextpnr-himbaechel-gowin || true)}

# memory initialisation files are read relative to the working directory
cp "$PROJ"/src/font0.hex "$PROJ"/src/menu_text.hex "$WORK"/

DEFS="$(sed 's/^/-D/' "${DEFINES:-$PROJ/build/defines.txt}" | tr '\n' ' ') -DTANG_TLVDS"   # Apicula: HDMI pins are true LVDS
INC="-I$PROJ/gen -I$JTCORES/modules/jtframe/hdl/inc -I$JTCORES/modules/jtopl/hdl"
{
  echo "read_verilog -lib -specify +/gowin/cells_sim.v +/gowin/cells_xtra_gw2a.v"
  grep -E "^v " "$PROJ/build/files.txt" | while read -r k f; do
      case $f in \$JTCORES/*) p="$JTCORES/${f#\$JTCORES/}";; *) p="$PROJ/$f";; esac
      echo "read_verilog -sv $DEFS $INC $p"
  done
  echo "hierarchy -check -top nanotecmo"
  # ABC9's default script (&scorr; &sweep; &dc2; &dch -f; &ps; &if; &mfs) fails
  # on this design now and then with "Boxes are not in a topological order":
  # the same input gives a different network after &dch from run to run, and
  # some of them break ABC's box ordering. Without &dch it maps every time
  # (ABC9_DCH=1 restores the default script).
  [ -n "$ABC9_DCH" ] || echo "scratchpad -set abc9.script +&scorr;&sweep;&dc2;&ps;&if,-W,500,-v;&mfs"
  echo "synth_gowin -family gw2a -nowidelut -top nanotecmo -json nanotecmo.json"   # -nowidelut: needed for nextpnr to find a legal placement
  echo "tee -o utilisation.txt stat"
} > "$WORK/synth.ys"

cd "$WORK"
if [ -n "$ELAB_ONLY" ]; then     # quick check of the file list and macros
    sed -n '/^hierarchy/q;p' synth.ys > elab.ys; echo "hierarchy -check -top nanotecmo" >> elab.ys
    "$YOSYS" -q -l elab.log elab.ys && echo "elaboration OK"; exit
fi
"$YOSYS" -q -l synth.log synth.ys
"$NEXTPNR" --json nanotecmo.json --write pnr.json \
    --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C \
    --vopt cst="$PROJ/src/tangnano20k_oss.cst" --freq 48 \
    --placer-heap-beta 0.99 --placer-heap-cell-placement-timeout ${PLACE_TIMEOUT:-32} --seed "${SEED:-1}" -l pnr.log || true
# nextpnr exits non-zero because it reports hold-time warnings; continue if it routed
# The design is close to what nextpnr can place: if it fails, try another seed
# (SEED=1 ...).
grep -q "Program finished normally" pnr.log || { echo "place and route failed, see $WORK/pnr.log (try another SEED=)"; exit 1; }
# Pack through UzeTang's wrapper: it keeps I/O bank 5 (HDMI + SNES pads) at
# 3.3 V and sets the pad data inputs as the Gowin IDE does. Without it the
# SNES pads misread in open-source builds (see tools/gowin_pack_bank33.py).
python3 "$PROJ/tools/gowin_pack_bank33.py" -d GW2A-18C --mspi_as_gpio --sspi_as_gpio -o nanotecmo.fs pnr.json
echo "bitstream: $WORK/nanotecmo.fs"
