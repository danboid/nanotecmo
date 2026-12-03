#!/usr/bin/env python3
"""Compare the game-level simulation's frames with MAME's, frame by frame.

    sim/game/cmp_mame.py GAME ROMDIR ROMFILE [--frames N] [--every N]
                         [--coin F] [--start F] [--but F]

GAME is rygar, silkworm, gemini or backfirt. MAME (0.264 was used) is run
with sim/game/mame_snap.lua, which takes snapshots and presses the same
inputs at the same frames as sim/game/tb_game.v (+exact=1: 6 MHz pixel
clock, so both run the same number of CPU cycles per frame). Needs MAME on
the PATH (or MAME=...), Pillow, and JTCORES for sim/game/run.sh.
"""
import argparse, glob, os, shutil, subprocess, sys, tempfile
from PIL import Image, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))
# mame set, sim game number, coin, start, button 1, right (port:mask)
GAMES = {
    "rygar":    ("rygar",   0, "SYS_0:8", "SYS_0:2", "BUTTONS1:1", "JOY1:2"),
    "silkworm": ("silkworm", 1, "SYS_2:4", "SYS_2:1", "BUTTONS1:2", "JOY1:2"),
    "gemini":   ("geminij", 2, "SYS_1:4", "SYS_1:1", "BUTTONS1:2", "JOY1:2"),
    "backfirt": ("backfirt", 3, "SYS_1:4", "SYS_1:2", "BUTTONS1:2", "JOY1:2"),
}

def q(im):      # both use 4-bit colour components
    return im.convert("RGB").point(lambda v: v >> 4)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("game", choices=GAMES); ap.add_argument("romdir"); ap.add_argument("rom")
    ap.add_argument("--frames", type=int, default=1800); ap.add_argument("--every", type=int, default=100)
    ap.add_argument("--coin", type=int, default=500); ap.add_argument("--start", type=int, default=560)
    ap.add_argument("--but", type=int, default=700); ap.add_argument("--out", default="cmp_out")
    ap.add_argument("--skip-sim", action="store_true")
    a = ap.parse_args()
    mset, num, coin, start, but, right = GAMES[a.game]
    out = os.path.abspath(a.out); os.makedirs(out, exist_ok=True)
    snaps = list(range(a.every, a.frames + 1, a.every))

    # MAME
    home = tempfile.mkdtemp()
    acts = f"{coin}:{a.coin}:{a.coin+6}:hold {start}:{a.start}:{a.start+6}:hold " \
           f"{but}:{a.but}:{a.frames+1}:blink {right}:{a.but}:{a.frames+1}:hold"
    env = dict(os.environ, SNAPS=" ".join(map(str, snaps)), ACTS=acts, HOME=home)
    mame = os.environ.get("MAME", shutil.which("mame") or "/usr/games/mame")
    subprocess.run([mame, mset, "-rompath", os.path.abspath(a.romdir), "-video", "none", "-sound", "none",
                    "-nothrottle", "-skip_gameinfo", "-snapshot_directory", os.path.join(home, "snap"),
                    "-autoboot_script", os.path.join(HERE, "mame_snap.lua")],
                   env=env, cwd=home, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    mame_png = sorted(glob.glob(os.path.join(home, "snap", mset, "*.png")))
    if len(mame_png) != len(snaps):
        sys.exit(f"MAME wrote {len(mame_png)} snapshots, expected {len(snaps)}")

    # simulation
    if not a.skip_sim:
        env = dict(os.environ, WORK=out)
        subprocess.run([os.path.join(HERE, "run.sh"), os.path.abspath(a.rom), str(num), "+exact=1",
                        f"+frames={a.frames}", f"+every={a.every}", f"+coin={a.coin}",
                        f"+start={a.start}", f"+but={a.but}"], env=env, cwd=out, check=True)
    worst = 0
    for f, mp in zip(snaps, mame_png):
        m = q(Image.open(mp))
        if m.size == (224, 256):    # vertical game (Gemini Wing, ROT90): MAME's
            m = m.transpose(Image.ROTATE_90)    # snapshot is turned; turn it back
        s = q(Image.open(os.path.join(out, f"frame_{f:04d}.ppm")))
        diff = ImageChops.difference(m, s).convert("L").point(lambda v: 255 if v else 0)
        n0 = sum(1 for v in diff.getdata() if v)
        if n0:
            diff.save(os.path.join(out, f"diff_{f:04d}.png"))
        shutil.copy(mp, os.path.join(out, f"mame_{f:04d}.png"))
        worst = max(worst, n0)
        print(f"{a.game} frame {f:5d}: {n0:6d} pixels differ" + ("" if n0 == 0 else "  (*)"))
    shutil.rmtree(home, ignore_errors=True)
    print(f"{a.game}: worst {worst} differing pixels of {256*224}")

if __name__ == "__main__":
    main()
