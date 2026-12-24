"""A Game Boy test cartridge built in code, so no ROM is committed."""

SRAM_MARK = 0x42


def game_boy_rom(title: bytes = b"OFFLINE DEMO") -> bytes:
    """A 32 KiB MBC1+RAM+battery cartridge that draws a pattern and writes SRAM_MARK to its save RAM.

    Built here so no ROM is committed: tile data and the map are filled with the
    low byte of each address (every tile different), then the LCD is turned on.
    """
    rom = bytearray(0x8000)
    rom[0x100:0x104] = bytes([0x00, 0xC3, 0x50, 0x01])  # nop; jp $0150
    rom[0x134:0x144] = title.ljust(16, b"\0")
    rom[0x147], rom[0x148], rom[0x149] = 0x03, 0x00, 0x02  # MBC1+RAM+BATTERY, 32 KiB, 8 KiB RAM
    code = bytes([
        0xF3,                    # di
        0x31, 0xFE, 0xFF,        # ld sp,$FFFE
        0xF0, 0x44,              # .wait: ldh a,[$44] (LY)
        0xFE, 0x90,              # cp 144
        0x38, 0xFA,              # jr c,.wait
        0xAF,                    # xor a
        0xE0, 0x40,              # ldh [$40],a: LCD off
        0x21, 0x00, 0x80,        # ld hl,$8000
        0x7D,                    # .fill: ld a,l
        0x22,                    # ld [hl+],a
        0x7C,                    # ld a,h
        0xFE, 0x9C,              # cp $9C: tiles and the map
        0x20, 0xF9,              # jr nz,.fill
        0x3E, 0x0A, 0xEA, 0x00, 0x00,  # ld a,$0A; ld [$0000],a: save RAM on
        0x3E, SRAM_MARK, 0xEA, 0x00, 0xA0,  # ld a,MARK; ld [$A000],a
        0x3E, 0xE4, 0xE0, 0x47,  # ld a,$E4; ldh [$47],a: palette
        0x3E, 0x91, 0xE0, 0x40,  # ld a,$91; ldh [$40],a: LCD on, BG on, tiles at $8000
        0x18, 0xFE,              # jr @
    ])  # fmt: skip
    rom[0x150 : 0x150 + len(code)] = code
    check = 0
    for b in rom[0x134:0x14D]:
        check = (check - b - 1) & 0xFF
    rom[0x14D] = check
    return bytes(rom)
