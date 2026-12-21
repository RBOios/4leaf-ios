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
        if any(existing == name for existing, _ in entries):
            raise ValueError(f"{path}:{name}: duplicate entry")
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
        if p.is_dir():
            # 대문자 .PAK도 찾는다(50회차).
            paks.extend(sorted(
                q for q in p.rglob("*")
                if q.is_file() and q.suffix.lower() == ".pak"))
        else:
            paks.append(p)

    catalog = {}
    used_dest_dirs = set()
    total = 0
    for pak in paks:
        entries = read_pak(pak)
        catalog[str(pak)] = [{"name": n, "size": len(d)} for n, d in entries]
        total += len(entries)
        if args.out:
            # 같은 stem PAK이 다른 폴더에 있어도 섞이지
            # 않게 부모 폴더명을 붙인다(50회차). 첫 번째는
            # 기존 stem 폴더를 유지한다.
            dest_dir = Path(args.out) / pak.stem
            if dest_dir in used_dest_dirs:
                dest_dir = Path(args.out) / (
                    f"{pak.parent.name}-{pak.stem}")
            suffix = 2
            base_dest = dest_dir
            while dest_dir in used_dest_dirs:
                dest_dir = Path(
                    f"{base_dest}-{suffix}")
                suffix += 1
            used_dest_dirs.add(dest_dir)
            dest_dir.mkdir(parents=True, exist_ok=True)
            seen_names = set()
            for name, data in entries:
                base_name = Path(name).name
                assert base_name not in seen_names, (
                    f"중복 항목: {name}")
                seen_names.add(base_name)
                (dest_dir / base_name).write_bytes(data)
        print(f"{pak}: {len(entries)} entries")
    print(f"total: {len(paks)} pak, {total} entries")
    if args.catalog:
        Path(args.catalog).write_text(
            json.dumps(catalog, ensure_ascii=False, indent=1), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
