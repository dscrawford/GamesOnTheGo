"""Print NuWorld's nw_preview_files table as `name size sha256` lines."""

import struct
import sys

from elftools.elf.elffile import ELFFile


def main():
    with open(sys.argv[1], "rb") as f:
        elf = ELFFile(f)
        symtab = elf.get_section_by_name(".symtab")

        def read(name, length):
            (sym,) = symtab.get_symbol_by_name(name)
            return at(sym["st_value"], length or sym["st_size"])

        def at(addr, length):
            (off,) = elf.address_offsets(addr, length)
            f.seek(off)
            return f.read(length)

        def cstr(addr):
            return at(addr, 128).split(b"\0", 1)[0].decode()

        (count,) = struct.unpack("<Q", read("nw_preview_files_count", 8))
        table = read("nw_preview_files", 24 * count)
        for i in range(count):
            name, size, sha = struct.unpack_from("<QQQ", table, 24 * i)
            print(cstr(name), size, cstr(sha))


if __name__ == "__main__":
    main()
