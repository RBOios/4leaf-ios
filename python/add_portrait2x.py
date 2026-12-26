#!/usr/bin/env python3
"""사용자가 2x 업스케일링한 체스맨 초상 PNG를 dice.pak에 넣는다.

원본 체스맨 초상은 메인 클라이언트 CardData.pak의
chm_*.gif 97종(56x69)이고, 현재 dice.pak에만 있는
베라모드(각성) 507과 나야트레이 509를 더해 zip은
99종이고, 살라딘2(C) 510·시라노 512까지 현재 pak 초상은 101종이다.
사용자가 Waifu2x 2x로 키운 PNG 99장(112x138)을
CHM2X/chm_<번호>.png 항목으로 추가한다. 앱은
chessmanPortrait에서 이 PNG를 먼저 읽고 scale=2로 열어
표시 크기를 원본 56x69 그대로 유지한다. 원본
CardData/chm_*.gif 항목은 폴백으로 그대로 남는다.
"""
import re
import struct
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from pack_dice import (assert_2x_matches_original,
                       assert_out_path_available,
                       split_force_flag,  # noqa: E402
                       check_zip_limits, pack, prune_prefix,
                       read_4lpk, read_zip_entry,
                       normalize_png_bytes,
                       replacement_summary, validate_gif,
                       validate_png)

EXPECTED = (set(range(1, 64)) | set(range(101, 124))
            | set(range(125, 136)) | {507, 509})




def parse_portrait2x_name(name):
    """초상 2x 파일명에서 체스맨 번호를 뽑는다.

    치수 토큰이 여럿이면 모호한 이름으로 거부한다(93회차).
    """
    base = name.replace("\\", "/").rsplit("/", 1)[-1]
    dims = re.findall(r"_([0-9]+)x([0-9]+)_", base)
    assert len(dims) == 1, f"치수 토큰 {len(dims)}개: {name}"
    m = re.fullmatch(
        r"chm_([0-9]+)_[^/]*_56x69_.+\.png",
        base, re.IGNORECASE)
    assert m, name
    return int(m.group(1))


def custom_keep_entries(items):
    """zip에 없는 커스텀 초상 510·512 보존 집합.

    재실행 prune이 시라노 CHM2X/chm_512.png를 지우지
    않게 한다(174회차 9번). 보존본 치수·내용도 본다.
    """
    keep = set()
    for custom in (510, 512):
        entry = f"CHM2X/chm_{custom}.png"
        if entry in items:
            gif_entry = f"CardData/chm_{custom}.gif"
            assert gif_entry in items, \
                f"커스텀 초상 원본 누락: {gif_entry} " \
                f"({entry}만 있음, 182-12)"
            validate_png(items[entry], (112, 138),
                         allow_opaque=True)
            from PIL import Image
            import io as _io
            assert_2x_matches_original(
                items[entry],
                Image.open(_io.BytesIO(
                    items[f"CardData/chm_{custom}.gif"]
                )).convert("RGBA"),
                entry)
            keep.add(entry)
    return keep


def main():
    # 인자 개수를 검사한다. 없으면 IndexError, 여분은
    # 조용히 무시되던 것을 막는다(70회차).
    # --out을 주면 입력 pak을 덮지 않고 따로 쓴다
    # (100회차). 기본은 기존 제자리 갱신이다.
    argv, force = split_force_flag(sys.argv[1:])
    out_path = None
    if len(argv) == 4 and argv[2] == "--out":
        out_path = Path(argv[3])
        argv = argv[:2]
    if len(argv) != 2:
        print(f"사용법: {sys.argv[0]} <dice.pak> <zip> "
              "[--out <출력 pak>] [--force]",
              file=sys.stderr)
        return 2
    pak_path = Path(argv[0])
    zip_path = Path(argv[1])
    if out_path is None:
        out_path = pak_path
    # --out이 입력 pak 아닌 기존 파일을 덮지 않게 한다
    # (174회차 14번). 제자리 갱신은 허용한다.
    assert_out_path_available(out_path, [pak_path], force)
    assert out_path.resolve() != zip_path.resolve(), \
        "출력 pak과 zip 경로가 같음"
    assert pak_path.resolve() != zip_path.resolve(), \
        "pak과 zip 경로가 같음"
    items = read_4lpk(pak_path)
    before_items = dict(items)
    before = len(items)
    added = 0
    seen = set()
    with zipfile.ZipFile(zip_path) as z:
        check_zip_limits(z)
        for name in z.namelist():
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            number = parse_portrait2x_name(name)
            assert number in EXPECTED, f"초상풀 밖 번호: {name}"
            assert number not in seen, name
            data = read_zip_entry(z, name)
            # 기대 치수는 pak 안 원본 초상 gif의 2배다.
            gif = items[f"CardData/chm_{number}.gif"]
            # 논리 화면 크기만이 아니라 이미지 디스크립터가
            # 전체 화면인지 본다(90회차).
            gw, gh = validate_gif(
                gif, expected_size=(56, 69), full_frame=True)
            # 원본 초상은 전부 56x69다. GIF 헤더가 바뀐
            # pak의 엉뚱한 치수를 기대값으로 삼지 않는다
            # (74회차).
            assert (gw, gh) == (56, 69), (number, gw, gh)
            validate_png(data, (gw * 2, gh * 2),
                         allow_opaque=True)
            from PIL import Image
            import io as _io
            assert_2x_matches_original(
                data,
                Image.open(_io.BytesIO(gif)).convert("RGBA"),
                f"CHM2X/chm_{number}.png")
            seen.add(number)
            # 불투명 초상은 RGB로, sRGB 청크는 떼어
            # 정규화한다(187-14, 188-9).
            items[f"CHM2X/chm_{number}.png"] = \
                normalize_png_bytes(data, opaque_to_rgb=True)
            added += 1
    assert added == 99 and seen == EXPECTED, (added, seen)
    # 접두사 잔류 항목을 지우고 보고한다(72회차).
    # 살라딘2(C) chm_510과 시라노 chm_512는 이 도구
    # zip에 없지만 pak에 이미 있으면 지우지 않는다
    # (97회차, 174회차 9번).
    keep = {f"CHM2X/chm_{n}.png" for n in EXPECTED}
    keep |= custom_keep_entries(items)
    removed = prune_prefix(items, "CHM2X/", keep)
    if removed:
        print(f"잔류 {len(removed)}개 제거: {removed}")
    items = dict(sorted(items.items()))
    total = pack(items, out_path)
    assert read_4lpk(out_path) == items, "round-trip mismatch"
    print(f"{out_path}: {before} -> {len(items)} entries "
          f"(+{added} CHM2X, " + replacement_summary(
              before_items, items, "CHM2X/") +
          f"), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
