#!/usr/bin/env python3
"""사용자가 2x 업스케일링한 게임 패널 아바타 PNG를 dice.pak에 넣는다.

원본 Dice/OBS.pak의 OBS 1187 치비 머리 14종(높이 70px,
너비 53~75px)을 추출해 사용자가 Waifu2x 2x로 키운 PNG
14장을 AVA2X/<프레임>.png 항목으로 추가한다. 앱은
avatarPanelFrame에서 이 PNG를 먼저 읽고 scale=2로 열어
표시 크기를 원본 그대로 유지한다. 원본 OBS 1187 항목은
앵커와 폴백으로 그대로 남는다.
"""
import re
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
                       replacement_summary, validate_png)
from sprite_decode import decode_frame, parse_sprites  # noqa: E402




def parse_avatar2x_name(name):
    """아바타 2x 파일명에서 (프레임, 너비, 높이)를 뽑는다.

    치수 토큰이 여럿이면 첫 토큰만 잡지 않고 모호한
    이름으로 거부한다(93회차).
    """
    # 역슬래시 폴더 경로도 받는다(122회차). 숫자는
    # ASCII만 허용한다(123회차).
    base = name.replace("\\", "/").rsplit("/", 1)[-1]
    dims = re.findall(r"_([0-9]+)x([0-9]+)_", base)
    assert len(dims) == 1, f"치수 토큰 {len(dims)}개: {name}"
    # 파일명 끝까지 앵커한다(126회차). 접미사는 Waifu2x
    # 출력 표기 등 임의 문자열을 허용하되 .png로 끝나야 한다.
    m = re.fullmatch(
        r"OBS1187_frame([0-9]{2})_([0-9]+)x([0-9]+)_.+\.png",
        base, re.IGNORECASE)
    assert m, name
    return int(m.group(1)), int(m.group(2)), int(m.group(3))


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
    # 기대 치수는 파일명이 아니라 pak 안 원본 OBS 1187
    # 프레임에서 가져온다(48회차).
    originals, _ = parse_sprites(items["OBS/1187.obs"])
    original_sizes = [(f.width, f.height)
                      for f in originals[0].frames]
    assert len(original_sizes) == 14, original_sizes
    added = 0
    seen = set()
    with zipfile.ZipFile(zip_path) as z:
        check_zip_limits(z)
        for name in z.namelist():
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            frame, name_w, name_h = parse_avatar2x_name(name)
            assert 0 <= frame < len(original_sizes), \
                f"아바타풀 밖 프레임: {name}"
            assert frame not in seen, name
            ow, oh = original_sizes[frame]
            # 파일명 치수도 원본과 맞아야 한다.
            assert (name_w, name_h) == (ow, oh), name
            expected = (ow * 2, oh * 2)
            data = read_zip_entry(z, name)
            validate_png(data, expected)
            from PIL import Image
            original_frame = originals[0].frames[frame]
            assert_2x_matches_original(
                data,
                Image.frombytes(
                    "RGBA", (ow, oh),
                    decode_frame(original_frame,
                                 originals[0].palette)),
                f"AVA2X/{frame:02d}.png")
            seen.add(frame)
            # 다른 2배 도구와 같은 PNG 정규화(197-14).
            items[f"AVA2X/{frame:02d}.png"] = \
                normalize_png_bytes(data)
            added += 1
    assert added == 14 and seen == set(range(14)), (added, seen)
    # 접두사 잔류 항목을 지우고 보고한다(72회차).
    removed = prune_prefix(items, "AVA2X/", {f"AVA2X/{i:02d}.png" for i in range(14)})
    if removed:
        print(f"잔류 {len(removed)}개 제거: {removed}")
    items = dict(sorted(items.items()))
    total = pack(items, out_path)
    assert read_4lpk(out_path) == items, "round-trip mismatch"
    print(f"{out_path}: {before} -> {len(items)} entries "
          f"(+{added} AVA2X, " + replacement_summary(
              before_items, items, "AVA2X/") +
          f"), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
