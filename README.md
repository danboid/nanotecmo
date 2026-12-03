# NanoTecmo

NanoTecmo plays Tecmo's 1986-88 two-Z80 arcade games on the Sipeed Tang
Nano 20K:

* **Rygar** (1986)
* **Silk Worm** (1988)
* **Gemini Wing** (1987), shown sideways: it is a vertical game, see below
* **Back Fire** (1988)

<img src="rygar-cab.jpg" alt="Rygar arcade cabinet" />

<img src="rygar-pcb.jpg" alt="Rygar PCB" />

<img src="rygart.jpg" alt="Japanese Rygar artwork" />

It uses the board layer of Dan MacDonald's
[NanoTrojan](https://github.com/danboid/nanotrojan) /
[NanoDeco](https://github.com/danboid/nanodeco): the same SNES controller
pins, the same on-screen menu, ROMs loaded from the board's SPI flash (no SD
card needed), and HDMI output with sound plus the on-board speaker amplifier.

The game logic is new Verilog, written from MAME's `tecmo.cpp` and
`tecmo_spr.cpp` and from Josh Bassett's
[MiSTer core](https://github.com/MiSTer-devel/Arcade-Tecmo_MiSTer) (see
"How it works"). The MiSTer core can't be used as it is: it draws the
sprites into two 256x256 frame buffers, 1.3 Mbit of block RAM, and the
GW2AR-18 has 828 kbit in all.

## Features

* All four games in one bitstream, picked from a menu;
* ROMs loaded from the board's SPI flash into the embedded SDRAM;
* **SNES controllers on the same pins as NanoTrojan / NanoDeco / SNESTang /
  UzeTang**, two players;
* HDMI at standard **640x480, 60 Hz** with 48 kHz audio;
* The same sound on the board's MAX98357A speaker amplifier;
* Status LEDs to help find problems on the board.

## Quick start

You need:

* **Python 3** (nothing else to install for the ROM step);
* **openFPGALoader** (to write to the Tang Nano 20K);
* your own MAME ROM sets: any of **`rygar.zip`**, **`silkworm.zip`**,
  **`gemini.zip`**, **`backfirt.zip`**.

1. **Make the ROM image** from your zips:

   ```sh
   python3 tools/mkflash.py --romdir /path/to/folder/with/the/zips
   ```

   It writes `nanotecmo_roms.bin`. The files are found by their CRC, so the
   file names in your zips don't matter (they differ between MAME
   versions). Any game whose files aren't all there is left out, and the
   menu only lists the games in the flash. Supported sets:

   | Game | MAME set | Notes |
   |---|---|---|
   | Rygar | `rygar` | US set 1 |
   | Silk Worm | `silkworm` | World |
   | Gemini Wing | `gemini` or `geminij` | the World or the Japanese program ROMs (`4-5s`/`5-6s` or `gw04-5s`/`gw05-6s`); a merged `gemini.zip` works |
   | Back Fire | `backfirt` | the original Tecmo set (MAME 0.27x on), or the bootleg without ADPCM sample ROM (`backfirt` in MAME 0.264, `backfirtb` later). The bootleg has no drum samples, as on the real board. |

   DIP switches are MAME's defaults. `--list-dips` shows them; change them
   with `--dip`, e.g. `--dip "rygar:Lives=5" --dip "gemini:Difficulty=Hard"`.

2. **Write the ROM image** to the board's flash at **0x100000**:

   ```sh
   openFPGALoader -b tangnano20k --external-flash -o 0x100000 nanotecmo_roms.bin
   ```

   The `-b tangnano20k` parameter isn't needed under older versions of openFPGALoader.

3. **Write the bitstream** (`prebuilt/nanotecmo.fs`, or your own build):

   ```sh
   openFPGALoader -b tangnano20k -f prebuilt/nanotecmo.fs
   ```

Flash layout: bitstream at 0 (under 1 MB), then one 1 MB slot per game:
Rygar 0x100000, Silk Worm 0x200000, Gemini Wing 0x300000, Back Fire
0x400000 (each image is 0xF8030 bytes). This overlaps the NanoTrojan
(0x100000) and NanoDeco (0x300000-0x780000) images, so after switching
from one of those, write the ROM image again.

## Controls

| SNES | Rygar | Silk Worm | Gemini Wing | Back Fire |
|---|---|---|---|---|
| D-pad | move | move | move | move |
| B or Y | attack | fire | fire | fire |
| A | jump | button 2 | gunball | button 2 |
| X | - | button 3 | - | - |
| SELECT | coin | coin | coin | coin |
| START | start | start | start | start |

Pad 1's SELECT and START are coin slot A and player 1 start; pad 2's are
coin slot B and player 2 start. In Silk Worm, player 1 flies the
helicopter and player 2 drives the jeep.

In the menu, UP/DOWN chooses the game and A or START loads it.
In a game, hold **SELECT+START for 2 seconds** on pad 1 to go back to the menu.

**Gemini Wing** is a vertical game (MAME's ROT90). There is no room for a
frame buffer to turn the picture (see "Why no frame buffer"), so it is shown
as the board sends it: lying on its side, with the top of the playfield on
the left. Turn the screen 90 degrees clockwise to play it as in the arcade;
the controls are the game's own, so they are right when the screen is
turned.

## Hardware

As NanoTrojan / NanoDeco:

| Function | Tang Nano 20K pins | Notes |
|---|---|---|
| SNES pad 1 | strobe 28, clock 27, data 25 | same as SNESTang/NESTang |
| SNES pad 2 | strobe 29, clock 26, data 30 | same as SNESTang/NESTang |
| HDMI | on-board connector (33-40) | |
| Speaker | PA_EN 51, DIN 54, WS 55, BCK 56 | on-board MAX98357A |
| SPI flash | on-board (59-63) | MSPI pins used as GPIO after configuration |
| LEDs | 15-20 | see "Status LEDs" |

It is meant to run on the [UzeTang PCB](https://github.com/danboid/UzeTang/tree/main/PCB)
or a Nano on a breadboard with
[SNES controller connectors](https://github.com/nand2mario/snestang/blob/main/doc/installation.md).

## Status LEDs

The six LEDs next to the USB connector, numbered from pin 15:

| LED | Pin | On means |
|---|---|---|
| 0 | 15 | loading the game from flash |
| 1 | 16 | the game is running |
| 2 | 17 | blinks (about 0.5 s on, 0.5 s off) while the game's video timing runs |
| 3 | 18 | the main Z80 read its program from the SDRAM in the last frame |
| 4 | 19 | the game drew something that isn't black in the last frame |
| 5 | 20 | always on (fixed SDRAM timing, as NanoDeco) |

If the screen is black, LEDs 2 and 4 say whether the game's video runs and
draws.

## How it works

`src/nanotecmo.v` is the top level (NanoTrojan's, with four games in the
menu). The game is in `src/tecmo/`:

* **`tecmo_game.v`**: the main board. Z80 (6 MHz for Rygar, 8 MHz for the
  others, as MAME), 4 kB work RAM, the three memory maps (Rygar, Silk Worm,
  Gemini Wing / Back Fire), the 2 kB ROM bank window at f000, scroll, flip
  and bank registers, the sound latch, the vertical blank interrupt, and the
  inputs, placed as each game reads them.
* **`tecmo_video.v`**: the video, drawn one line ahead (see below).
* **`tecmo_sound.v`**: the sound board. Z80 at 4 MHz, Jotego's YM3812
  (`jtopl2`) at 4 MHz, Jotego's MSM5205 (`jt5205`) with MAME's ADPCM address
  counter (400 kHz for Rygar, 384 kHz for the others). Rygar's board has a
  YM3526: the YM3812 core plays its music the same, since the YM3812 only
  adds waveform selection, which a YM3526 program never turns on.
* **`tecmo_cen.v`**: CPU clock enables that wait for ROM data from the SDRAM
  and pay back the lost cycles afterwards, as JTFRAME's gated clock enable.
* `gen/tecmo_game_sdram.v` connects it to JTFRAME's download logic and ROM
  slots on the four SDRAM banks: main CPU / sound CPU, ADPCM and text tiles
  / foreground tiles and sprites / background tiles. Graphics are read as
  32-bit words, one row of 8 pixels.

### Video

The screen is 384x264 pixels at 6 MHz, 256x224 shown (MAME's lines 16-239).
Every layer is drawn into small line buffers during the line before it is
shown, so each engine has a whole line (about 3000 clocks at 48 MHz) for its
SDRAM reads rather than a fixed slot:

* text layer: 32x32 tiles of 8x8, 32 words a line;
* foreground and background: 32x16 tiles of 16x16, scrolled; the 33 words
  that cover the screen are drawn at their place in a 512-pixel line;
* sprites: a scanner tests one of the 256 sprite entries a clock, from a
  small shadow copy of each entry's y, size and enable bits written along
  with the sprite RAM, and reads the entries on the line in full into a
  4-entry queue. A drawer takes them from the queue and requests each
  8-pixel row from the SDRAM; a row that arrives goes to a holding register,
  so the next request goes out at once, and a writer puts it into the
  256-pixel line buffer two pixels a clock (the buffer is split in even and
  odd pixels; 2-bit priority, 4-bit palette, 4-bit colour). Sizes 8x8 to
  64x64.

  This is sized for the busiest lines in the four games: Silk Worm's title
  zoom has up to 56 sprites and 217 8-pixel rows (about 1,700 pixels) on
  one line. A simpler engine (one entry every 6 clocks, one pixel a clock)
  ran out of time on those lines and dropped the top sprites.

  Where sprites overlap, the highest entry is on top, and its priority alone
  decides whether it shows over the tiles. That is what MAME does: it draws
  entry 255 first, and its priority drawing (`prio_transpen`) gives each
  pixel to the first sprite drawn there, shown or hidden, and blocks later
  ones. Here the entries are drawn from 0 to 255, each overwriting the last.

The mixer then reads the four buffers and applies MAME's priorities (sprite
priority 0 above everything, 1 below text, 2 below text and foreground, 3
below everything) and the palette (1024 entries, xBRG 4:4:4). Flip screen
(cocktail mode) mirrors every layer, with MAME's flipped tilemap offsets.

### Why no frame buffer

A 256x224 frame in 12-bit colour is 688 kbit; the game already uses 34 of
the 46 block RAMs (about 600 kbit). So there is no picture rotation for
Gemini Wing, and the output timing is NanoDeco's: the game's pixel clock
is raised to 6.083 MHz (48 MHz x 396/3125) so that its frame lasts exactly
as long as a 60 Hz HDMI frame, and a 16-line buffer covers the difference.
The games run **1.4% faster** than the arcade (59.19 Hz), less than
NanoDeco (4.4%) or NanoTrojan (7.1%). The CPUs and sound chips keep their
clocks, so the music pitch is right. The picture is scaled 2.5x across and
2x down (448 lines, with 16 black lines above and below).

## Testing

Two simulations, both Verilator:

* `sim/game/run.sh` runs `tecmo_game` alone with a ROM model that answers
  after a random 2-20 clocks, fast enough for thousands of frames. It writes
  the frames as PPM files, and presses coin, start and fire at given frames.
* `sim/vtop/run.sh` runs the whole board: power-up, menu, the flash loader
  copying the game from the ROM image into an SDRAM model, then the game,
  with the HDMI frames written as PPM files.

`sim/game/cmp_mame.py` compares the game-level frames with MAME 0.264. It
runs MAME (`-video none`) with a Lua script that takes snapshots and presses
the same inputs at the same frames as the simulation, and runs the
simulation with `+exact=1`: a 6 MHz pixel clock as on the arcade board
(59.19 Hz), so that both give the CPUs the same number of cycles per frame.
Each game: coin at frame 500, start at 560, then fire and right from 700,
snapshots every 100 frames up to 1800:

| Game | Frames 100-1800 |
|---|---|
| Rygar | identical from 200 on, apart from 6 frames during play (4-40 pixels) where the round timer's hundredths read 49 against 51 |
| Silk Worm | identical, all 18 |
| Gemini Wing | identical from 400 on |
| Back Fire (bootleg) | identical to 1300; from 1400 the power counter (e.g. 2969 against 2968) and the clouds that move with it are a tick or two apart (58-1,786 pixels) |

Frames 100-300 differ where the games show their video RAM before clearing
it (Rygar's and Gemini Wing's boot screens): MAME's RAM starts with
different contents. During play the game state can drift a frame or two
from MAME's (Rygar's timer, Back Fire's power counter): the Z80 core's
timing isn't exactly MAME's. The drawing itself matches. (Silk Worm runs
its own test screens for its first ~690 frames; MAME shows the same.)

The busiest lines are in Silk Worm's title zoom (frames ~690-700): up to 56
sprites and 217 8-pixel rows on one line. The full-board simulation, with
JTFRAME's SDRAM controller and an SDRAM model, went through it with no line
late (sprite ROM reads: 8.2 clocks on average, 19 at most), and the
game-level simulation's frames there match MAME's.

`sim/vtop/run.sh` takes `+slot=N` (the game), `+coin=F` and `+start=F`
(press pad 1's SELECT or START at game frame F), and `EVERY=` /
`GAMEFRAMES=` (dump every N game frames, stop after N).

`sim/run_sims.sh` runs the board-layer tests from NanoTrojan (SDRAM timing,
tv80 against JTFRAME's T80 in lockstep, HDMI encoder, I2S).

## Resource use and timing

Open-source flow (Yosys 0.55, nextpnr built from 5e2718b6, Apicula 0.35),
`prebuilt/nanotecmo.fs`, seed 1:

| Resource | Used | Available | Use |
|---|---|---|---|
| LUT4 | 11,975 | 20,736 | 57% |
| ALU | 1,864 | 15,552 | 11% |
| Flip-flops | 6,398 | 15,552 | 41% |
| Block RAM | 36 | 46 | 78% |
| LUT RAM (RAM16SDP4) | 104 | 648 | 16% |
| PLLs | 2 | 2 | |

nextpnr reports the 48 MHz clock at about 40 MHz. As in NanoTrojan, that
path is the reset: it goes from the game's reset through the Z80 registers'
asynchronous clear and on through the CPU's logic, which only happens while
the reset is held. A timing-only build with the Z80 resets tied off
(`STA_ONLY`, see NanoTrojan's README) passes at **52.6 MHz**; the HDMI
pixel clock passes at 61 MHz.

## Building the bitstream yourself (optional)

The build needs Jotego's **jtcores** repository (JTFRAME's SDRAM and
download logic, the YM3812 and MSM5205 cores) at the commit NanoTrojan
uses:

```sh
git init jtcores && cd jtcores
git remote add origin https://github.com/jotego/jtcores.git
git fetch --depth 1 origin 3d9e0db6ea7dfbd69b46976a2321387ba4b2cda7
git checkout FETCH_HEAD
git submodule update --init --depth 1 modules/jtopl modules/jt5205
cd ..
```

**Open-source flow** (Yosys, nextpnr-himbaechel, Apicula 0.35):

```sh
JTCORES=$PWD/jtcores ELAB_ONLY=1 nanotecmo/build/build_oss.sh   # quick check that all files are found
JTCORES=$PWD/jtcores nanotecmo/build/build_oss.sh               # -> nanotecmo/build/work/nanotecmo.fs
```

`SEED=n` picks another placer seed; seed 1 worked. NanoTrojan's notes on the
tools apply: a native Yosys (the YoWASP one's ABC step can quit), and a
nextpnr built against Apicula 0.35 for the pack wrapper.

ABC9 note: Yosys's default ABC9 script failed on this design now and then
with "Boxes are not in a topological order". The same input gave a
different network after its `&dch` step from run to run, and some of those
broke ABC's box ordering. `build_oss.sh` therefore runs ABC9 without `&dch`
(`ABC9_DCH=1` restores the default script).

**Gowin EDA:** `cd nanotecmo && JTCORES=/path/to/jtcores gw_sh build/gowin.tcl`.
Untested, as for NanoTrojan and NanoDeco.

**Simulation:**

```sh
python3 tools/mkflash.py --romdir roms --rom-dir-out work/roms   # also writes each game's .rom
JTCORES=$PWD/../jtcores sim/game/run.sh work/roms/rygar.rom 0 +frames=1800 +every=100 +coin=700 +start=760 +but=900
JTCORES=$PWD/../jtcores sim/vtop/run.sh nanotecmo_roms.bin +slot=0
# compare with MAME (MAME on the PATH, Pillow):
JTCORES=$PWD/../jtcores sim/game/cmp_mame.py rygar roms work/roms/rygar.rom
```

Game numbers for `sim/game/run.sh`: 0 Rygar, 1 Silk Worm, 2 Gemini Wing,
3 Back Fire bootleg, 4 Back Fire.

## Credits and licences

* Tang Nano board layer (menu, flash loader, SDRAM, HDMI, I2S, LEDs) from
  [NanoTrojan](https://github.com/danboid/nanotrojan) /
  [NanoDeco](https://github.com/danboid/nanodeco): Dan MacDonald, GPL-3.0;
  with parts from [UzeTang](https://github.com/danboid/UzeTang) (HDMI
  encoder, SNES pad scanner, pack wrapper).
* JTFRAME (SDRAM controller, download, ROM slots, font), jtopl, jt5205:
  Jose Tejada (Jotego), GPL-3.0.
* tv80 (patched in NanoTrojan): Guy Hutchison, MIT licence.
* The hardware description follows MAME's `tecmo.cpp` (Nicola Salmoria) and
  `tecmo_spr.cpp`, BSD-3-Clause, and Josh Bassett's MiSTer core (MIT).
* `src/tecmo/`, `gen/tecmo_game_sdram.v`, `tools/mkflash.py` and the
  simulations in `sim/game`: written for this port, GPL-3.0.
