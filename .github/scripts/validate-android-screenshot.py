"""Reject absent, incomplete or corrupt emulator screenshot PNG evidence."""

import struct
import sys
import zlib
from pathlib import Path


def valid_png(path: Path) -> None:
    # The runner has a 1080x2400 display; bound the evidence read well above its
    # uncompressed RGBA size and avoid accepting an empty or truncated capture.
    size = path.stat().st_size
    if not 45 <= size <= 32 * 1024 * 1024:
        raise ValueError("unexpected screenshot size")
    with path.open("rb") as file:
        if file.read(8) != b"\x89PNG\r\n\x1a\n":
            raise ValueError("missing PNG signature")
        first = True
        image_data = bytearray()
        row_bytes = expected_size = channels = 0
        seen_idat = False
        metadata = set()
        # The Android encoder emits a modest number of chunks. Bound the work
        # even if an otherwise small file contains thousands of tiny chunks.
        for _ in range(4096):
            header = file.read(8)
            if len(header) != 8:
                raise ValueError("missing complete chunk header or IEND")
            length, kind = struct.unpack(">I4s", header)
            if not all(65 <= byte <= 90 or 97 <= byte <= 122 for byte in kind) or not 65 <= kind[2] <= 90:
                raise ValueError("invalid PNG chunk name or reserved bit")
            if length > size - file.tell() - 4:
                raise ValueError("truncated chunk")
            data = file.read(length)
            crc = file.read(4)
            if len(data) != length or len(crc) != 4 or struct.unpack(">I", crc)[0] != zlib.crc32(kind + data):
                raise ValueError("invalid chunk CRC")
            if first:
                if kind != b"IHDR" or length != 13:
                    raise ValueError("missing initial IHDR")
                width, height, depth, color, compression, filtering, interlace = struct.unpack(">IIBBBBB", data)
                if not 0 < width < 2**31 or not 0 < height < 2**31:
                    raise ValueError("invalid screenshot dimensions")
                # Android screencap produces non-interlaced RGB/RGBA 8-bit PNG.
                # Reject an unexpected encoding instead of treating arbitrary
                # chunks or an invalid compressed stream as screenshot evidence.
                if depth != 8 or color not in (2, 6) or (compression, filtering, interlace) != (0, 0, 0):
                    raise ValueError("unexpected Android screenshot encoding")
                channels = 3 if color == 2 else 4
                row_bytes = 1 + width * channels
                expected_size = row_bytes * height
                if expected_size > 32 * 1024 * 1024:
                    raise ValueError("excessive decoded screenshot size")
                first = False
                continue
            if kind == b"IHDR":
                raise ValueError("duplicate IHDR")
            if kind == b"IDAT":
                seen_idat = True
                image_data.extend(data)
                continue
            if kind == b"IEND":
                if length != 0 or not image_data or file.read(1):
                    raise ValueError("invalid image data/end of PNG")
                decoder = zlib.decompressobj()
                rows = decoder.decompress(image_data, expected_size + 1)
                if (len(rows) != expected_size or not decoder.eof or decoder.unused_data or decoder.unconsumed_tail
                        or any(rows[i] > 4 for i in range(0, expected_size, row_bytes))):
                    raise ValueError("incomplete or invalid decoded PNG rows")
                return
            # The observed Android screencap encoding is truecolor with only
            # optional sRGB/sBIT metadata before a single consecutive IDAT run.
            # Never accept unknown critical chunks, unverified ancillary chunks
            # or any metadata interrupting/following IDAT; a different encoder
            # needs explicit validation rather than optimistic acceptance.
            if 65 <= kind[0] <= 90:
                raise ValueError("unexpected critical screenshot chunk")
            if seen_idat:
                raise ValueError("nonconsecutive IDAT or trailing screenshot metadata")
            if kind not in (b"sRGB", b"sBIT") or kind in metadata:
                raise ValueError("unexpected or duplicate screenshot metadata")
            if kind == b"sRGB" and (length != 1 or data[0] > 3):
                raise ValueError("invalid sRGB rendering intent")
            if kind == b"sBIT" and (length != channels or any(not 1 <= bit <= 8 for bit in data)):
                raise ValueError("invalid sBIT channel metadata")
            metadata.add(kind)
        raise ValueError("too many screenshot chunks")


if __name__ == "__main__":
    try:
        valid_png(Path(sys.argv[1]))
    except (OSError, ValueError, struct.error, zlib.error) as error:
        print(f"Invalid PNG screenshot: {error}", file=sys.stderr)
        sys.exit(1)
