#!/usr/bin/env python3
"""Build the SPI-flash ROM image for NanoTecmo on the Tang Nano 20K.

Point it at the folder with your MAME zips; it finds the ROM files by CRC
(the file names differ between MAME versions), assembles each game it finds
and writes nanotecmo_roms.bin:

    python3 tools/mkflash.py --romdir ~/mame/roms
    openFPGALoader -b tangnano20k --external-flash -o 0x100000 nanotecmo_roms.bin

Games (MAME set names), one flash slot each:
    slot 0  rygar      Rygar (US set 1)
    slot 1  silkworm   Silk Worm (World)
    slot 2  gemini     Gemini Wing (World, or the Japanese program ROMs
                       gw04-5s/gw05-6s, MAME's geminij)
    slot 3  backfirt   Back Fire (Tecmo): either MAME's original set, or the
                       bootleg (no ADPCM samples; called backfirt in MAME
                       0.264 and backfirtb from 0.27x)
A game whose files aren't all found is left out; the menu only lists the
games that are in the flash.

DIP switches: MAME's defaults. Change them with --dip GAME:NAME=VALUE (see
--list-dips), e.g.  --dip "rygar:Lives=5"

Flash layout: slot n at 0x100000 + n * 0x100000 (the bitstream is under
1 MB). Each slot starts with a 16-byte header (must match flash_loader.v):
    0-3   "JTKN"
    4-7   length of what follows in bytes, big endian
    8-9   DIP switches, little endian (DSWA in bits 7-0, DSWB in 15-8)
    10    sound volume (unused)
    11-15 zero
then a 16-byte JTFRAME header (byte 0 = game number) and the game's ROMs
as the FPGA's SDRAM holds them (see ROM layout below).
"""
import argparse
import glob
import os
import struct
import sys
import zipfile

FLASH_BASE = 0x100000
SLOT_SIZE = 0x100000
NSLOTS = 4

# ROM layout (offsets in the .rom data after the JTFRAME header); must match
# gen/tecmo_game_sdram.v
L_MAIN, L_SND, L_PCM, L_CHAR, L_FG, L_OBJ, L_BG, L_END = \
    0x00000, 0x20000, 0x28000, 0x30000, 0x38000, 0x78000, 0xB8000, 0xF8000
REGIONS = {  # name: (offset, size)
    "main": (L_MAIN, 0x20000), "snd": (L_SND, 0x8000), "pcm": (L_PCM, 0x8000),
    "char": (L_CHAR, 0x8000), "fg": (L_FG, 0x40000), "obj": (L_OBJ, 0x40000),
    "bg": (L_BG, 0x40000),
}

# Each game: name, slot, game number, regions. A region lists
# (crc, offset, size) parts; a list of such lists gives alternatives.
# "mirror" repeats the region's data to fill it (MAME takes tile numbers
# modulo the ROM size, and the ADPCM address modulo the ROM size).
GAMES = [
    dict(set="rygar", slot=0, num=0, name="Rygar", dips=(0x40, 0x80), regions={
        "main": [(0x062cd55d, 0x00000, 0x8000), (0x7ac5191b, 0x08000, 0x4000), (0xed76d606, 0x10000, 0x8000)],
        "snd":  [(0xe4a2fa87, 0, 0x2000)],
        "pcm":  [(0x3cc98c5a, 0, 0x4000)],
        "char": [(0x4d482fb6, 0, 0x8000)],
        "obj":  [(0xaba6db9e, 0x00000, 0x8000), (0xae1f2ed6, 0x08000, 0x8000),
                 (0x46d9e7df, 0x10000, 0x8000), (0x45839c9a, 0x18000, 0x8000)],
        "fg":   [(0x9eae5f8e, 0x00000, 0x8000), (0x5a10a396, 0x08000, 0x8000),
                 (0x7b12cf3f, 0x10000, 0x8000), (0x3cea7eaa, 0x18000, 0x8000)],
        "bg":   [(0x9840edd8, 0x00000, 0x8000), (0xff65e074, 0x08000, 0x8000),
                 (0x89868c85, 0x10000, 0x8000), (0x35389a7b, 0x18000, 0x8000)],
    }, mirror={"pcm", "obj", "fg", "bg"}),
    dict(set="silkworm", slot=1, num=1, name="Silk Worm", dips=(0x80, 0x30), regions={
        "main": [(0xa5277cce, 0x00000, 0x10000), (0xa6c7bb51, 0x10000, 0x10000)],
        "snd":  [(0xb589f587, 0, 0x8000)],
        "pcm":  [(0x5b553644, 0, 0x8000)],
        "char": [(0xe80a1cd9, 0, 0x8000)],
        "obj":  [(0x1138d159, 0x00000, 0x10000), (0xd96214f7, 0x10000, 0x10000),
                 (0x0494b38e, 0x20000, 0x10000), (0x8ce3cdf5, 0x30000, 0x10000)],
        "fg":   [(0x8c7138bb, 0x00000, 0x10000), (0x6c03c476, 0x10000, 0x10000),
                 (0xbb0f568f, 0x20000, 0x10000), (0x773ad0a4, 0x30000, 0x10000)],
        "bg":   [(0x409df64b, 0x00000, 0x10000), (0x6e4052c9, 0x10000, 0x10000),
                 (0x9292ed63, 0x20000, 0x10000), (0x3fa4563d, 0x30000, 0x10000)],
    }),
    dict(set="gemini", slot=2, num=2, name="Gemini Wing", dips=(0x00, 0x00), regions={
        "main": [[(0xce71e27a, 0x00000, 0x10000), (0x216784a9, 0x10000, 0x10000)],    # World
                 [(0xff9de855, 0x00000, 0x10000), (0x5a6947a9, 0x10000, 0x10000)]],   # Japan
        "snd":  [(0x9bc79596, 0, 0x8000)],
        "pcm":  [(0xd78afa05, 0, 0x8000)],
        "char": [(0x7acc8d35, 0, 0x8000)],
        "obj":  [(0x4ea51631, 0x00000, 0x10000), (0xda42637e, 0x10000, 0x10000),
                 (0x0b4e8d70, 0x20000, 0x10000), (0xb65c5e4c, 0x30000, 0x10000)],
        "fg":   [(0x5e84cd4f, 0x00000, 0x10000), (0x08b458e1, 0x10000, 0x10000),
                 (0x229c9714, 0x20000, 0x10000), (0xc5dfaf47, 0x30000, 0x10000)],
        "bg":   [(0x9c10e5b5, 0x00000, 0x10000), (0x4cd18cfa, 0x10000, 0x10000),
                 (0xf911c7be, 0x20000, 0x10000), (0x79a9ce25, 0x30000, 0x10000)],
    }),
    # Back Fire: MAME's original Tecmo set (with ADPCM) first, then the bootleg
    dict(set="backfirt", slot=3, num=4, name="Back Fire", dips=(0x00, 0x40), regions={
        "main": [(0x0ab3bd4d, 0x00000, 0x10000), (0x150b6949, 0x10000, 0x10000)],
        "snd":  [(0xeb932b62, 0, 0x8000)],
        "pcm":  [(0x7d25ad01, 0, 0x8000)],
        "char": [(0x08ce729f, 0, 0x8000)],
        "obj":  [(0xc8c25e45, 0x00000, 0x10000), (0x25fb6a57, 0x10000, 0x10000),
                 (0x6bccac4e, 0x20000, 0x10000), (0x566a99b8, 0x30000, 0x10000)],
        "fg":   [(0x8c7138bb, 0x00000, 0x10000), (0x6c03c476, 0x10000, 0x10000),
                 (0x0bc84b4b, 0x20000, 0x10000), (0xec149ec3, 0x30000, 0x10000)],
        "bg":   [(0x409df64b, 0x00000, 0x10000), (0x6e4052c9, 0x10000, 0x10000),
                 (0x2b6cc20e, 0x20000, 0x10000), (0xafea5323, 0x30000, 0x10000)],
    }),
    dict(set="backfirtb", slot=3, num=3, name="Back Fire (bootleg)", dips=(0x00, 0x40), regions={
        "main": [(0x0ab3bd4d, 0x00000, 0x10000), (0x150b6949, 0x10000, 0x10000)],
        "snd":  [(0x9b2ac54f, 0, 0x8000)],
        "char": [(0x08ce729f, 0, 0x8000)],
        "obj":  [(0xc8c25e45, 0x00000, 0x10000), (0x25fb6a57, 0x10000, 0x10000),
                 (0x6bccac4e, 0x20000, 0x10000), (0x566a99b8, 0x30000, 0x10000)],
        "fg":   [(0x8c7138bb, 0x00000, 0x10000), (0x6c03c476, 0x10000, 0x10000),
                 (0x0bc84b4b, 0x20000, 0x10000), (0xec149ec3, 0x30000, 0x10000)],
        "bg":   [(0x409df64b, 0x00000, 0x10000), (0x6e4052c9, 0x10000, 0x10000),
                 (0x2b6cc20e, 0x20000, 0x10000), (0x4d29637a, 0x30000, 0x08000)],
    }),
]

# DIP switches (MAME tecmo.cpp): name -> (switch bank 0=A/1=B, mask, {value name: bits})
DIPS = {
    "rygar": {
        "Coin A": (0, 0x03, {"2C_1C": 0x01, "1C_1C": 0x00, "1C_2C": 0x02, "1C_3C": 0x03}),
        "Coin B": (0, 0x0c, {"2C_1C": 0x04, "1C_1C": 0x00, "1C_2C": 0x08, "1C_3C": 0x0c}),
        "Lives": (0, 0x30, {"2": 0x30, "3": 0x00, "4": 0x10, "5": 0x20}),
        "Cabinet": (0, 0x40, {"Upright": 0x40, "Cocktail": 0x00}),
        "Bonus Life": (1, 0x03, {"50k 200k 500k": 0x00, "100k 300k 600k": 0x01, "200k 500k": 0x02, "100k": 0x03}),
        "Difficulty": (1, 0x30, {"Normal": 0x00, "Hard": 0x10, "Harder": 0x20, "Hardest": 0x30}),
        "2P Can Start Anytime": (1, 0x40, {"No": 0x00, "Yes": 0x40}),
        "Allow Continue": (1, 0x80, {"No": 0x00, "Yes": 0x80}),
    },
    "silkworm": {
        "Coin A": (0, 0x03, {"2C_1C": 0x01, "1C_1C": 0x00, "1C_2C": 0x02, "1C_3C": 0x03}),
        "Coin B": (0, 0x0c, {"2C_1C": 0x04, "1C_1C": 0x00, "1C_2C": 0x08, "1C_3C": 0x0c}),
        "Lives": (0, 0x30, {"2": 0x30, "3": 0x00, "4": 0x10, "5": 0x20}),
        "Demo Sounds": (0, 0x80, {"Off": 0x00, "On": 0x80}),
        "Bonus Life": (1, 0x07, {"50k 200k 500k": 0, "100k 300k 800k": 1, "50k 200k": 2, "100k 300k": 3,
                                 "50k": 4, "100k": 5, "200k": 6, "None": 7}),
        "Difficulty": (1, 0x70, {"0": 0x00, "1": 0x10, "2": 0x20, "3": 0x30, "4": 0x40, "5": 0x50}),
        "Allow Continue": (1, 0x80, {"No": 0x80, "Yes": 0x00}),
    },
    "gemini": {
        "Coin A": (0, 0x07, {"2C_1C": 6, "1C_1C": 0, "2C_3C": 7, "1C_2C": 1, "1C_3C": 2, "1C_4C": 3, "1C_5C": 4, "1C_6C": 5}),
        "Final Round Continuation": (0, 0x08, {"Round 6": 0x00, "Round 7": 0x08}),
        "Coin B": (0, 0x70, {"2C_1C": 0x60, "1C_1C": 0, "2C_3C": 0x70, "1C_2C": 0x10, "1C_3C": 0x20,
                             "1C_4C": 0x30, "1C_5C": 0x40, "1C_6C": 0x50}),
        "Buy in During Final Round": (0, 0x80, {"No": 0x00, "Yes": 0x80}),
        "Lives": (1, 0x03, {"2": 0x03, "3": 0x00, "4": 0x01, "5": 0x02}),
        "Difficulty": (1, 0x0c, {"Normal": 0x00, "Hard": 0x04, "Harder": 0x08, "Hardest": 0x0c}),
        "Bonus Life": (1, 0x70, {"50k 200k": 0x00, "50k 300k": 0x10, "100k 500k": 0x20, "50k": 0x30,
                                 "100k": 0x40, "200k": 0x50, "300k": 0x60, "None": 0x70}),
        "Demo Sounds": (1, 0x80, {"Off": 0x80, "On": 0x00}),
    },
    "backfirt": {
        "Coin A": (0, 0x03, {"1C_1C": 0, "1C_2C": 1, "1C_3C": 2, "1C_6C": 3}),
        "Coin B": (0, 0x0c, {"2C_1C": 0x04, "1C_1C": 0x00, "1C_2C": 0x08, "1C_3C": 0x0c}),
        "Bonus Life": (1, 0x07, {"50k 200k 500k": 0, "100k 300k 800k": 1, "50k 200k": 2, "100k 300k": 3,
                                 "50k": 4, "100k": 5, "200k": 6, "None": 7}),
        "Difficulty": (1, 0x38, {str(i): i << 3 for i in range(8)}),
        "Continue": (1, 0x40, {"Off": 0x40, "On": 0x00}),
        "Invulnerability": (1, 0x80, {"Off": 0x00, "On": 0x80}),
    },
}
DIPS["backfirtb"] = DIPS["backfirt"]


class Roms:
    """Every file in every zip in romdir, by CRC"""

    def __init__(self, romdir):
        self.by_crc = {}
        for path in sorted(glob.glob(os.path.join(romdir, "*.zip"))):
            try:
                zf = zipfile.ZipFile(path)
            except zipfile.BadZipFile:
                continue
            for info in zf.infolist():
                if not info.is_dir():
                    self.by_crc.setdefault(info.CRC, (zf, info))

    def get(self, crc, size):
        hit = self.by_crc.get(crc)
        if hit is None:
            return None
        data = hit[0].read(hit[1])
        return data[:size]


def build_region(roms, parts, size, mirror):
    alts = parts if isinstance(parts[0], list) else [parts]
    for alt in alts:
        buf = bytearray(size)
        used = 0
        ok = True
        for crc, off, ln in alt:
            d = roms.get(crc, ln)
            if d is None or len(d) < ln:
                ok = False
                break
            buf[off:off + ln] = d
            used = max(used, off + ln)
        if ok:
            if mirror and used < size:
                for o in range(used, size, used):
                    n = min(used, size - o)
                    buf[o:o + n] = buf[:n]
            return bytes(buf)
    return None


def build_game(roms, g):
    rom = bytearray(L_END)
    for name, (off, size) in REGIONS.items():
        parts = g["regions"].get(name)
        if parts is None:           # no ADPCM ROM on the bootleg
            continue
        data = build_region(roms, parts, size, name in g.get("mirror", ()))
        if data is None:
            return None
        rom[off:off + size] = data
    jthdr = bytes([g["num"]]) + bytes(15)
    return jthdr + bytes(rom)


def slot_header(length, dips, vol=0x80):
    return b"JTKN" + struct.pack(">I", length) + struct.pack("<H", dips) + bytes([vol]) + bytes(5)


def apply_dips(g, settings):
    a, b = g["dips"]
    table = DIPS[g["set"]]
    for s in settings:
        if ":" not in s or "=" not in s:
            sys.exit(f'--dip needs GAME:NAME=VALUE, got "{s}"')
        gname, rest = s.split(":", 1)
        if gname.strip().lower() not in (g["set"], g["set"].rstrip("b")):
            continue
        key, val = (x.strip() for x in rest.split("=", 1))
        match = [k for k in table if k.lower() == key.lower()]
        if not match:
            sys.exit(f'{g["set"]}: unknown DIP switch "{key}" (--list-dips shows them)')
        bank, mask, values = table[match[0]]
        vm = [v for k, v in values.items() if k.lower() == val.lower()]
        if not vm:
            sys.exit(f'{g["set"]}: "{val}" is not a value of "{match[0]}": {", ".join(values)}')
        if bank == 0:
            a = (a & ~mask) | vm[0]
        else:
            b = (b & ~mask) | vm[0]
    return a | (b << 8)


def describe_dips(g, dips):
    a, b = dips & 0xff, dips >> 8
    for name, (bank, mask, values) in DIPS[g["set"]].items():
        v = (a if bank == 0 else b) & mask
        cur = [k for k, x in values.items() if x == v]
        print(f"    {name:26s} = {cur[0] if cur else hex(v):14s} ({', '.join(values)})")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--romdir", required=True, help="folder with the MAME zips")
    ap.add_argument("--dip", action="append", default=[], metavar="GAME:NAME=VALUE",
                    help='set a DIP switch, e.g. "rygar:Lives=5" (repeatable)')
    ap.add_argument("--list-dips", action="store_true", help="show the DIP switches and exit")
    ap.add_argument("-o", "--output", default="nanotecmo_roms.bin")
    ap.add_argument("--rom-dir-out", help="also write each game's .rom here (for simulation)")
    args = ap.parse_args()

    if args.list_dips:
        for g in GAMES:
            print(f'{g["set"]} ({g["name"]}):')
            describe_dips(g, g["dips"][0] | (g["dips"][1] << 8))
        return

    roms = Roms(args.romdir)
    image = bytearray(b"\xff" * (SLOT_SIZE * NSLOTS))
    found = {}
    for g in GAMES:
        if g["slot"] in found:
            continue
        data = build_game(roms, g)
        if data is None:
            continue
        dips = apply_dips(g, args.dip)
        blob = slot_header(len(data), dips) + data
        base = g["slot"] * SLOT_SIZE
        image[base:base + len(blob)] = blob
        found[g["slot"]] = g
        print(f'slot {g["slot"]}: {g["name"]} ({g["set"]}), dips A={dips & 0xff:02X} B={dips >> 8:02X}')
        describe_dips(g, dips)
        if args.rom_dir_out:
            os.makedirs(args.rom_dir_out, exist_ok=True)
            open(os.path.join(args.rom_dir_out, g["set"] + ".rom"), "wb").write(data)
    if not found:
        sys.exit(f"no complete game found in {args.romdir}")
    for s, title in enumerate(["Rygar", "Silk Worm", "Gemini Wing", "Back Fire"]):
        if s not in found:
            print(f"slot {s}: {title} not found (left empty)")
    last = max(found) + 1
    open(args.output, "wb").write(image[:last * SLOT_SIZE])
    print(f"wrote {args.output}; flash it with:")
    print(f"  openFPGALoader -b tangnano20k --external-flash -o {FLASH_BASE:#x} {args.output}")


if __name__ == "__main__":
    main()
