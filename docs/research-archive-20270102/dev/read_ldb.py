"""Read keys/values from a LevelDB .ldb SSTable (read-only forensics helper)."""
import sys
from pathlib import Path


def read_varint(data: bytes, pos: int):
    result = 0
    shift = 0
    while True:
        b = data[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        if not (b & 0x80):
            return result, pos
        shift += 7


def snappy_decompress(data: bytes) -> bytes:
    length, pos = read_varint(data, 0)
    out = bytearray()
    n = len(data)
    while pos < n:
        tag = data[pos]
        pos += 1
        typ = tag & 3
        if typ == 0:
            size = tag >> 2
            if size < 60:
                size += 1
            else:
                extra = size - 59
                size = int.from_bytes(data[pos:pos + extra], "little") + 1
                pos += extra
            out += data[pos:pos + size]
            pos += size
        else:
            if typ == 1:
                size = 4 + ((tag >> 2) & 7)
                offset = ((tag & 0xE0) << 3) | data[pos]
                pos += 1
            elif typ == 2:
                size = (tag >> 2) + 1
                offset = int.from_bytes(data[pos:pos + 2], "little")
                pos += 2
            else:
                size = (tag >> 2) + 1
                offset = int.from_bytes(data[pos:pos + 4], "little")
                pos += 4
            for _ in range(size):
                out.append(out[-offset])
    if len(out) != length:
        raise ValueError(f"snappy length mismatch: {len(out)} != {length}")
    return bytes(out)


def read_block(path: Path, offset: int, size: int) -> bytes:
    with path.open("rb") as f:
        f.seek(offset)
        raw = f.read(size + 5)
    body, trailer = raw[:size], raw[size:size + 5]
    ctype = trailer[0]
    if ctype == 0:
        return body
    if ctype == 1:
        return snappy_decompress(body)
    raise ValueError(f"unsupported compression type {ctype}")


def iter_block(block: bytes):
    num_restarts = int.from_bytes(block[-4:], "little")
    limit = len(block) - 4 - 4 * num_restarts
    pos = 0
    last_key = b""
    while pos < limit:
        shared, pos = read_varint(block, pos)
        non_shared, pos = read_varint(block, pos)
        vlen, pos = read_varint(block, pos)
        last_key = last_key[:shared] + block[pos:pos + non_shared]
        pos += non_shared
        value = block[pos:pos + vlen]
        pos += vlen
        yield last_key, value


def main() -> int:
    path = Path(sys.argv[1])
    needle = sys.argv[2] if len(sys.argv) > 2 else ""
    data = path.read_bytes()
    footer = data[-48:]
    if footer[-8:] != bytes.fromhex("57fb808b247547db"):
        raise ValueError("bad LevelDB table magic")
    pos = 0
    _, pos = read_varint(footer, pos)  # metaindex offset
    _, pos = read_varint(footer, pos)  # metaindex size
    index_off, pos = read_varint(footer, pos)
    index_size, pos = read_varint(footer, pos)
    index = read_block(path, index_off, index_size)
    rows = []
    for _, handle in iter_block(index):
        hpos = 0
        off, hpos = read_varint(handle, hpos)
        size, hpos = read_varint(handle, hpos)
        block = read_block(path, off, size)
        for key, value in iter_block(block):
            rows.append((key, value))
    for key, value in rows:
        text_key = key.decode("utf-8", "replace")
        text_val = value.decode("utf-8", "replace")
        if not needle or needle in text_key or needle in text_val:
            print(f"{text_key!r}\t{text_val!r}")
    print(f"TOTAL={len(rows)}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
