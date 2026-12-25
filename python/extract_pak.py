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
import os
import stat
import struct
import sys
import tempfile
import unicodedata
from pathlib import Path


def is_same_file(a, b):
    """두 경로가 같은 파일인지 본다(하드링크 포함, 87회차).

    resolve() 문자열 비교는 하드링크를 못 잡아 출력이
    입력 원본을 덮었다. 둘 다 존재할 때만 samefile로 본다.
    """
    try:
        return os.path.samefile(a, b)
    except OSError:
        return False


# Windows 예약 이름·금지 문자·양방향 제어 문자는 추출
# 파일명으로 쓸 수 없다(85·89·92회차). 원본 PAK 56개
# 엔트리 1,306개는 전부 ASCII라 무영향이다.
_WINDOWS_RESERVED = (
    {"CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"}
    | {f"COM{i}" for i in range(1, 10)}
    | {f"LPT{i}" for i in range(1, 10)}
    # 위첨자 숫자 예약 이름도 Windows가 막는다(103회차).
    | {f"COM{c}" for c in "¹²³"}
    | {f"LPT{c}" for c in "¹²³"})
_BIDI_OR_ZERO_WIDTH = (
    set(range(0x200B, 0x2010)) | set(range(0x202A, 0x202F))
    | set(range(0x2060, 0x2065)) | set(range(0x2066, 0x2070))
    | {0xFEFF, 0x00AD, 0x034F, 0x180E, 0x2028, 0x2029,
       0x0085}
    | set(range(0xFFF9, 0xFFFC))
    | set(range(0xFE00, 0xFE10))
    | set(range(0xE0100, 0xE01F0)))


def _validate_entry_name(path, name):
    if not name or name in (".", "..") \
            or "/" in name or "\\" in name \
            or name.startswith(".") or name != name.strip() \
            or name.endswith(".") \
            or any(ord(ch) < 32 or ord(ch) == 127
                   or ord(ch) in _BIDI_OR_ZERO_WIDTH
                   or ch in '<>:"|?*'
                   for ch in name) \
            or name.split(".")[0].upper() in _WINDOWS_RESERVED:
        raise ValueError(f"{path}:{name!r}: unsafe entry name")


def _folded_name(name):
    # NFC 정규화로 같아지는 이름 쌍도 중복이다(93회차).
    return unicodedata.normalize("NFC", name).casefold()


def read_pak(path: Path):
    # FIFO를 직접 주면 read_bytes가 무기한 멈춘다
    # (124회차). 정규 파일만 읽는다.
    info = path.stat()
    assert stat.S_ISREG(info.st_mode), \
        f"{path}: 정규 파일이 아님"
    # 원본 PAK 최대 BGM.pak 29,195,556바이트다. 읽기 전에
    # 상한을 봐 거대 오지정 파일을 통째로 올리지 않는다
    # (140회차 14번). 앱 pak 상한과 같은 200MB다.
    assert info.st_size <= 200_000_000, \
        f"{path}: PAK 과대 {info.st_size}바이트"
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
    seen_folded = set()
    for i in range(count):
        off = 4 + i * 28
        name_field = header[off:off + 20]
        # 이름은 NUL로 끝나고 뒤 패딩은 전부 0이어야 한다.
        # 무종단 20바이트 이름과 NUL 뒤 쓰레기를 수용하지
        # 않는다(86회차). 원본 이름 최대 19바이트다.
        if b"\0" not in name_field:
            raise ValueError(
                f"{path}: 무종단 20바이트 엔트리 이름")
        raw_name, _, padding = name_field.partition(b"\0")
        if any(padding):
            raise ValueError(
                f"{path}: 엔트리 이름 패딩이 0이 아님 {raw_name!r}")
        try:
            name = raw_name.decode("cp949")
        except UnicodeDecodeError as exc:
            raise ValueError(
                f"{path}: 깨진 CP949 엔트리 이름 {raw_name!r}") from exc
        start, end = struct.unpack_from("<II", header, off + 20)
        _validate_entry_name(path, name)
        if end < start:
            raise ValueError(f"{path}:{name}: end<start ({start}>{end})")
        data = raw[header_end + start:header_end + end + 1]
        if len(data) != end - start + 1:
            raise ValueError(f"{path}:{name}: truncated entry")
        # 중복 검사는 접은 이름 집합으로 O(n)이다
        # (132회차).
        if _folded_name(name) in seen_folded:
            raise ValueError(f"{path}:{name}: duplicate entry")
        seen_folded.add(_folded_name(name))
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
        _validate_entry_name(path, base_name)
        if _folded_name(base_name) in seen:
            raise ValueError(f"{path}:{name}: duplicate entry")
        seen.add(_folded_name(base_name))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pak", nargs="+", help="PAK 파일 또는 폴더")
    ap.add_argument("--out", help="추출 폴더 (없으면 목록만 출력)")
    ap.add_argument("--catalog", help="목록 JSON 저장 경로")
    args = ap.parse_args()

    paks = []
    input_dirs = []
    for item in args.pak:
        p = Path(item)
        if p.is_dir():
            input_dirs.append(p)
            # 대문자 .PAK도 찾는다(50회차). 숨김·심링크
            # PAK은 폴더 수집에서 조용히 넣지 않는다
            # (91회차). 직접 파일로 지정하면 허용한다.
            # 심링크 하위 폴더는 rglob가 내려가지 않아 그 안
            # PAK이 조용히 빠진다(107회차).
            for q in p.rglob("*"):
                if q.is_symlink() and q.is_dir():
                    raise ValueError(
                        f"{q}: 심링크 하위 폴더는 폴더에서 "
                        "수집하지 않음")
                # .pak 이름 폴더 안으로 내려가 중첩 PAK을
                # 수집하지 않는다(137회차 14번).
                # pack_dice.collect와 같은 기준이다.
                if q.is_dir() and q.suffix.lower() == ".pak":
                    raise ValueError(
                        f"{q}: .pak 이름 폴더는 폴더에서 "
                        "수집하지 않음")
            # FIFO인 .pak도 수집해 read_pak 정규 파일
            # 검사에서 알린다. 조용히 건너뛰지 않는다
            # (133회차).
            found = sorted(
                q for q in p.rglob("*")
                if q.suffix.lower() == ".pak"
                and not q.is_dir())
            for q in found:
                rel_parts = q.relative_to(p).parts
                if q.is_symlink() or any(
                        part.startswith(".")
                        for part in rel_parts):
                    raise ValueError(
                        f"{q}: 숨김/심링크 PAK은 폴더에서 "
                        "수집하지 않음")
            paks.extend(found)
        else:
            paks.append(p)
    # 같은 PAK를 두 번 주면 catalog가 덮어써지지 않게
    # 중복 입력은 한 번만 처리한다(55회차).
    unique_paks = []
    seen_paks = set()
    for pak in paks:
        key = str(pak.resolve()) if pak.exists() else str(pak)
        # 하드링크 중복 입력도 한 번만 처리한다(102회차).
        if key in seen_paks or any(
                is_same_file(pak, seen) for seen in unique_paks):
            print(f"경고: 중복 입력 건너뜀 {pak}")
            continue
        seen_paks.add(key)
        unique_paks.append(pak)
    paks = unique_paks
    if not paks:
        raise ValueError("PAK를 찾지 못함 (빈 폴더/경로 오타)")
    # --out이 입력 폴더 안이면 추출물이 다음 수집에 다시
    # 들어간다(127회차).
    if args.out:
        out_resolved = Path(args.out).resolve()
        for input_dir in input_dirs:
            input_resolved = input_dir.resolve()
            assert out_resolved != input_resolved \
                and input_resolved not in out_resolved.parents, \
                f"{args.out}: 출력 폴더가 입력 폴더 안임"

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
                    or pak.stem != pak.stem.strip() \
                    or pak.stem.startswith(".") \
                    or pak.stem.endswith(".") \
                    or pak.stem.split(".")[0].upper() \
                    in _WINDOWS_RESERVED:
                raise ValueError(
                    f"{pak}: 출력 폴더명으로 쓸 수 없는 stem")
            # 금지 문자·양방향 문자도 엔트리 이름과 같은
            # 규칙으로 본다(131회차).
            _validate_entry_name(pak, pak.stem)
            # 대소문자·NFC만 다른 stem도 같은 출력 폴더로
            # 섞이지 않게 접은 이름으로 충돌을 본다(88회차).
            dest_dir = Path(args.out) / pak.stem
            if _folded_name(dest_dir.name) in used:
                dest_dir = Path(args.out) / (
                    f"{pak.parent.name}-{pak.stem}")
                _validate_entry_name(pak, dest_dir.name)
            suffix = 2
            base_dest = dest_dir
            while _folded_name(dest_dir.name) in used:
                dest_dir = Path(f"{base_dest}-{suffix}")
                suffix += 1
            used.add(_folded_name(dest_dir.name))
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
        # 기존 파일·심링크·FIFO catalog를 경고 없이 덮지
        # 않는다(123·126회차).
        if catalog_path.exists() or catalog_path.is_symlink():
            raise ValueError(
                f"{catalog_path}: 기존 catalog가 있어 덮지 않음")
        resolved_catalog = catalog_path.resolve()
        # catalog가 아직 없는 --out 자체와 같으면 추출 뒤
        # 디렉터리와 겹쳐 부분 추출이 남는다(135회차 9번).
        if args.out and resolved_catalog == \
                Path(args.out).resolve():
            raise ValueError(
                f"{catalog_path}: catalog가 출력 폴더 자체임")
        # 부모가 아직 없어도 기록부가 만들 수 있고,
        # --out 하위 폴더 catalog도 추출 폴더(dest_dir)
        # 안이 아니면 허용한다(134회차 13번). 아래
        # dest_dir 검사가 잔류 경계를 지킨다.
        parent_ok = catalog_path.parent.is_dir() or (
            args.out and (
                catalog_path.parent.resolve()
                == Path(args.out).resolve()
                or Path(args.out).resolve() in
                catalog_path.parent.resolve().parents))
        if not parent_ok:
            # --out 밖 새 부모도 기록부가 mkdir로 만들 수
            # 있어 허용한다. 단 부모 체인에 파일이 있으면
            # 추출 전에 알린다.
            ancestor = catalog_path.parent.resolve()
            while not ancestor.exists() \
                    and ancestor != ancestor.parent:
                ancestor = ancestor.parent
            parent_ok = ancestor.is_dir()
        if not parent_ok:
            raise ValueError(
                f"{catalog_path}: catalog 부모 폴더 없음")
        for pak in paks:
            if resolved_catalog == pak.resolve() \
                    or is_same_file(catalog_path, pak):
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
                    if resolved_catalog == dest.resolve() \
                            or is_same_file(catalog_path, dest):
                        raise ValueError(
                            f"{catalog_path}: 추출물을 덮을 수 없음")

    catalog = {}
    total = 0
    for pak, entries in loaded:
        catalog[str(pak)] = [{"name": n, "size": len(d)}
                             for n, d in entries]
        total += len(entries)

    # 다중 PAK 추출은 전부 임시 폴더에 쓴 뒤 한 번에
    # 확정한다(178회차 14번). 중간 실패 시 이미 확정된
    # 앞 PAK 추출물이 남아 재실행을 막던 것을, 실패한
    # 묶음 전체를 되돌려 막는다.
    staged = []       # (tmp_dir, dest_dir, dest_existed)
    committed = []    # (dest_dir, dest_existed)
    catalog_tmp = None
    try:
        if args.out:
            for pak, entries in loaded:
                dest_dir = dest_dirs[pak]
                dest_dir.parent.mkdir(
                    parents=True, exist_ok=True)
                tmp_dir = Path(tempfile.mkdtemp(
                    dir=dest_dir.parent,
                    prefix=f".{dest_dir.name}.tmp-"))
                staged.append(
                    (tmp_dir, dest_dir, dest_dir.exists()))
                for name, data in entries:
                    (tmp_dir / name).write_bytes(data)
        if args.catalog:
            # catalog도 임시 파일에 먼저 써서 확정 단계
            # 실패가 부분 추출을 남기지 않게 한다.
            catalog_path = Path(args.catalog)
            catalog_path.parent.mkdir(
                parents=True, exist_ok=True)
            fd, catalog_tmp = tempfile.mkstemp(
                dir=catalog_path.parent,
                prefix=catalog_path.name + ".", suffix=".tmp")
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(json.dumps(
                    catalog, ensure_ascii=False, indent=1))
                f.flush()
                os.fsync(f.fileno())
        # 확정: 임시 폴더를 목적지로 옮긴다. 실패하면
        # 이미 옮긴 폴더를 되돌린다.
        for tmp_dir, dest_dir, dest_existed in staged:
            if dest_dir.exists():
                dest_dir.rmdir()  # 빈 폴더만 허용됨
            os.rename(tmp_dir, dest_dir)
            committed.append((dest_dir, dest_existed))
        staged = []
        if args.catalog:
            os.replace(catalog_tmp, Path(args.catalog))
            catalog_tmp = None
    except BaseException:
        for tmp_dir, _dest, _existed in staged:
            if tmp_dir.exists():
                for leftover in tmp_dir.iterdir():
                    leftover.unlink()
                tmp_dir.rmdir()
        for dest_dir, dest_existed in committed:
            if dest_dir.exists():
                for leftover in dest_dir.iterdir():
                    leftover.unlink()
                dest_dir.rmdir()
            if dest_existed:
                dest_dir.mkdir(parents=True, exist_ok=True)
        if catalog_tmp:
            try:
                os.unlink(catalog_tmp)
            except OSError:
                pass
        raise
    for pak, entries in loaded:
        print(f"{pak}: {len(entries)} entries")
    print(f"total: {len(paks)} pak, {total} entries")
    return 0

if __name__ == "__main__":
    sys.exit(main())
