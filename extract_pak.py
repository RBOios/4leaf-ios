#!/usr/bin/env python3
"""4LEAF PAK 추출 도구.

포맷: 헤더(u32 개수 + 엔트리당 name[20], start u32, end u32)만 바이트 NOT로
난독화되어 있고, 데이터 본문은 평문이다. start/end는 헤더 끝 기준 오프셋이며
end는 포함(inclusive)이다.
"""
import argparse
import json
import struct
import sys
from pathlib import Path


def read_pak(path: Path):
    raw = path.read_bytes()
    if len(raw) < 4:
        raise ValueError(f"{path}: too small")
    count = struct.unpack("<I", bytes(b ^ 0xFF for b in raw[:4]))[0]
    header_end = 4 + count * 28
    if header_end > len(raw):
        raise ValueError(f"{path}: header overruns file")
    header = bytes(b ^ 0xFF for b in raw[:header_end])
    entries = []
    for i in range(count):
        off = 4 + i * 28
        name = header[off:off + 20].split(b"\0")[0].decode("cp949", "replace")
        start, end = struct.unpack_from("<II", header, off + 20)
        data = raw[header_end + start:header_end + end + 1]
        if len(data) != end - start + 1:
            raise ValueError(f"{path}:{name}: truncated entry")
        entries.append((name, data))
    return entries


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pak", nargs="+", help="PAK 파일 또는 폴더")
    ap.add_argument("--out", help="추출 폴더 (없으면 목록만 출력)")
    ap.add_argument("--catalog", help="목록 JSON 저장 경로")
    args = ap.parse_args()

    paks = []
    for item in args.pak:
        p = Path(item)
        paks.extend(sorted(p.rglob("*.pak")) if p.is_dir() else [p])

    catalog = {}
    total = 0
    for pak in paks:
        entries = read_pak(pak)
        catalog[str(pak)] = [{"name": n, "size": len(d)} for n, d in entries]
        total += len(entries)
        if args.out:
            dest_dir = Path(args.out) / pak.stem
            dest_dir.mkdir(parents=True, exist_ok=True)
            for name, data in entries:
                (dest_dir / Path(name).name).write_bytes(data)
        print(f"{pak}: {len(entries)} entries")
    print(f"total: {len(paks)} pak, {total} entries")
    if args.catalog:
        Path(args.catalog).write_text(
            json.dumps(catalog, ensure_ascii=False, indent=1), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
