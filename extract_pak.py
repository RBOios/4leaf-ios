#!/usr/bin/env python3
"""4LEAF PAK 추출 도구.

포맷: 헤더(u32 개수 + 엔트리당 name[20], start u32, end u32)만 바이트 NOT로
난독화되어 있고, 데이터 본문은 평문이다. start/end는 헤더 끝 기준 오프셋이며
end는 포함(inclusive)이다.

검증(52~64회차): end<start·잘린 엔트리·구간 겹침/간격·파일 끝
쓰레기·중복 이름을 전부 거부한다. 원본 PAK 56개·1,306엔트리는
전부 구간이 빈틈없이 이어져 이 검사를 통과한다. 추출은 이름을
전부 먼저 검증한 뒤에만 쓰고, 기존 출력 폴더에 잔류 파일이
있으면 섞지 않고 멈춘다.
65~75회차: 엔트리 0개·깨진 CP949 이름·대소문자만 다른 이름·
숨김/끝 공백/제어문자 이름을 거부하고, PAK 없는 폴더·입력이나
추출물을 덮는 catalog·심링크 출력 폴더를 쓰기 전에 거부한다.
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
    if count == 0:
        raise ValueError(f"{path}: 엔트리 0개 PAK")
    header_end = 4 + count * 28
    if header_end > len(raw):
        raise ValueError(f"{path}: header overruns file")
    header = bytes(b ^ 0xFF for b in raw[:header_end])
    entries = []
    ranges = []
    for i in range(count):
        off = 4 + i * 28
        raw_name = header[off:off + 20].split(b"\0")[0]
        try:
            name = raw_name.decode("cp949")
        except UnicodeDecodeError as exc:
            raise ValueError(
                f"{path}: 깨진 CP949 엔트리 이름 {raw_name!r}") from exc
        start, end = struct.unpack_from("<II", header, off + 20)
        if not name or name in (".", "..") \
                or "/" in name or "\\" in name \
                or name.startswith(".") or name != name.strip() \
                or any(ord(ch) < 32 or ord(ch) == 127
                       for ch in name):
            raise ValueError(f"{path}:{name!r}: unsafe entry name")
        if end < start:
            raise ValueError(f"{path}:{name}: end<start ({start}>{end})")
        data = raw[header_end + start:header_end + end + 1]
        if len(data) != end - start + 1:
            raise ValueError(f"{path}:{name}: truncated entry")
        if any(existing.casefold() == name.casefold()
               for existing, _ in entries):
            raise ValueError(f"{path}:{name}: duplicate entry")
        entries.append((name, data))
        ranges.append((start, end, name))
    # 구간은 0부터 파일 끝까지 겹침·간격 없이 이어져야 한다.
    # 겹친·별칭 엔트리와 뒤 쓰레기를 거부한다(53·57회차).
    cursor = 0
    for start, end, name in sorted(ranges):
        if start != cursor:
            raise ValueError(
                f"{path}:{name}: entry range gap/overlap "
                f"(start {start}, expected {cursor})")
        cursor = end + 1
    if header_end + cursor != len(raw):
        raise ValueError(f"{path}: trailing bytes after entries")
    return entries


def _validate_extract_names(path, entries):
    """추출 전에 이름을 전부 검증한다(56회차).

    빈 이름·..·경로 구분자가 있으면 부분 추출 상태로 죽지
    않고 아무것도 쓰기 전에 멈춘다.
    """
    seen = set()
    for name, _ in entries:
        base_name = Path(name).name
        if not base_name or base_name in (".", "..") \
                or base_name != name:
            raise ValueError(f"{path}:{name}: unsafe entry name")
        if base_name.casefold() in seen:
            raise ValueError(f"{path}:{name}: duplicate entry")
        seen.add(base_name.casefold())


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
    # 같은 PAK를 두 번 주면 catalog가 덮어써지지 않게
    # 중복 입력은 한 번만 처리한다(55회차).
    unique_paks = []
    seen_paks = set()
    for pak in paks:
        key = str(pak.resolve()) if pak.exists() else str(pak)
        if key in seen_paks:
            print(f"경고: 중복 입력 건너뜀 {pak}")
            continue
        seen_paks.add(key)
        unique_paks.append(pak)
    paks = unique_paks
    if not paks:
        raise ValueError("PAK를 찾지 못함 (빈 폴더/경로 오타)")

    # 전부 읽고 이름을 검증한 뒤에만 쓴다. 중간에 죽어
    # 부분 추출이 남지 않게 한다(56회차).
    loaded = []
    for pak in paks:
        entries = read_pak(pak)
        _validate_extract_names(pak, entries)
        loaded.append((pak, entries))

    # 출력 폴더 계획과 잔류 파일 검사를 쓰기 전에 전부 한다.
    dest_dirs = {}
    if args.out:
        # --out 자체가 파일이면 추출 도중 죽지 않게 먼저 본다.
        if Path(args.out).exists() \
                and not Path(args.out).is_dir():
            raise ValueError(f"{args.out}: 출력 폴더가 파일임")
        used = set()
        for pak, _entries in loaded:
            # ..pak/...pak의 stem '.'/'..'를 출력 폴더로
            # 쓰면 의도 밖 위치에 추출된다(78회차).
            if pak.stem in ("", ".", "..") \
                    or pak.stem != pak.stem.strip():
                raise ValueError(
                    f"{pak}: 출력 폴더명으로 쓸 수 없는 stem")
            dest_dir = Path(args.out) / pak.stem
            if dest_dir in used:
                dest_dir = Path(args.out) / (
                    f"{pak.parent.name}-{pak.stem}")
            suffix = 2
            base_dest = dest_dir
            while dest_dir in used:
                dest_dir = Path(f"{base_dest}-{suffix}")
                suffix += 1
            used.add(dest_dir)
            # 출력 폴더 안 심링크를 따라가 --out 밖으로
            # 쓰지 않는다(70회차). --out 자체를 사용자가
            # 심링크로 지정한 경우는 그 경로가 의도다.
            if dest_dir.is_symlink():
                raise ValueError(
                    f"{dest_dir}: 심링크 출력 폴더는 지원하지 않음")
            if dest_dir.exists() and not dest_dir.is_dir():
                raise ValueError(
                    f"{dest_dir}: 출력 폴더 자리에 파일이 있음")
            if dest_dir.exists() and any(dest_dir.iterdir()):
                raise ValueError(
                    f"{dest_dir}: 기존 파일이 있어 추출 중단 "
                    "(빈 폴더를 지정할 것)")
            dest_dirs[pak] = dest_dir

    # catalog는 쓰기 전에 전부 검증한다. 입력 PAK나 추출될
    # 파일을 덮거나, 부모 폴더가 없어 추출 뒤에야 실패해
    # 부분 성공이 남지 않게 한다(66·69회차).
    if args.catalog:
        catalog_path = Path(args.catalog)
        # 기존 디렉터리면 추출 뒤에야 실패해 부분 추출이
        # 남는다(76회차).
        if catalog_path.is_dir():
            raise ValueError(
                f"{catalog_path}: catalog가 디렉터리임")
        resolved_catalog = catalog_path.resolve()
        # 부모가 아직 없어도 --out 폴더 자체는 추출 때
        # 만들어지므로 그 안 catalog는 허용한다(81회차).
        parent_ok = catalog_path.parent.is_dir() or (
            args.out and catalog_path.parent.resolve()
            == Path(args.out).resolve())
        if not parent_ok:
            raise ValueError(
                f"{catalog_path}: catalog 부모 폴더 없음")
        for pak in paks:
            if resolved_catalog == pak.resolve():
                raise ValueError(
                    f"{catalog_path}: 입력 PAK를 덮을 수 없음")
        if args.out:
            for pak, entries in loaded:
                # 추출 폴더 안에 catalog가 남으면 다음 실행이
                # 잔류 파일로 중단된다(81회차).
                dest_resolved = dest_dirs[pak].resolve()
                if resolved_catalog == dest_resolved \
                        or dest_resolved \
                        in resolved_catalog.parents:
                    raise ValueError(
                        f"{catalog_path}: 추출 폴더 안 catalog")
                for name, _ in entries:
                    dest = dest_dirs[pak] / name
                    if resolved_catalog == dest.resolve():
                        raise ValueError(
                            f"{catalog_path}: 추출물을 덮을 수 없음")

    catalog = {}
    total = 0
    for pak, entries in loaded:
        catalog[str(pak)] = [{"name": n, "size": len(d)} for n, d in entries]
        total += len(entries)
        if args.out:
            dest_dir = dest_dirs[pak]
            dest_dir.mkdir(parents=True, exist_ok=True)
            for name, data in entries:
                (dest_dir / name).write_bytes(data)
        print(f"{pak}: {len(entries)} entries")
    print(f"total: {len(paks)} pak, {total} entries")
    if args.catalog:
        Path(args.catalog).write_text(
            json.dumps(catalog, ensure_ascii=False, indent=1), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
