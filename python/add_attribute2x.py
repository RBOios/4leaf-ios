#!/usr/bin/env python3
"""사용자가 2x 업스케일링한 속성 PNG를 dice.pak에 넣는다.

원본 속성 자원은 세 묶음이다.
- Dice/Gif.pak의 Attribute.gif(20x110)를 20x22 행 5개로
  자른 게임 속성 아이콘(맵 상단·체스맨 선택 목록)
- Dice/Room.pak의 attribute1.gif(23x110)를 23x22 행 5개로
  자른 방 속성 아이콘(현재 iOS 화면에서는 쓰지 않음)
- Dice/OBS.pak의 OBS 1194 프레임 4장(전투 속성 보정 연출)

사용자가 Waifu2x 2x로 키운 PNG 14장을 ATTR2X/ 항목으로
추가한다. 앱은 이 PNG를 먼저 읽고 scale=2로 열어 표시
크기를 원본 그대로 유지한다. 원본 항목은 앵커와 폴백으로
그대로 남는다.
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
from sprite_decode import decode_frame, parse_sprites  # noqa: E402

PATTERNS = [
    (re.compile(
        r"Attribute_row([0-9])_[^/]*?_([0-9]+)x([0-9]+)_.+(?i:\.png)"),
     "ATTR2X/Attribute_row{}.png", set(range(5))),
    (re.compile(
        r"attribute1_row([0-9])_[^/]*?_([0-9]+)x([0-9]+)_.+(?i:\.png)"),
     "ATTR2X/attribute1_row{}.png", set(range(5))),
    (re.compile(
        r"OBS1194_frame([0-9])_[^/]*?_([0-9]+)x([0-9]+)_.+(?i:\.png)"),
     "ATTR2X/OBS1194_frame{}.png", set(range(4))),
]




def parse_attribute2x_name(name):
    """속성 2x 파일명에서 (묶음, 프레임, 너비, 높이).

    치수 토큰이 여럿이면 탐욕 매칭으로 뒤 토큰을 잡지
    않고 모호한 이름으로 거부한다(93회차).
    """
    base = name.replace("\\", "/").rsplit("/", 1)[-1]
    dims = re.findall(r"_([0-9]+)x([0-9]+)_", base)
    assert len(dims) == 1, f"치수 토큰 {len(dims)}개: {name}"
    for index, (pattern, _entry, _frames) in enumerate(PATTERNS):
        m = pattern.fullmatch(base)
        if m:
            return (index, int(m.group(1)),
                    int(m.group(2)), int(m.group(3)))
    raise AssertionError(name)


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
    # 기대 치수는 파일명이 아니라 원본 자원에서
    # 가져온다(48회차). Attribute.gif 20x110 행 20x22,
    # attribute1.gif 23x110 행 23x22, OBS 1194 프레임.
    def gif_size(entry):
        # 논리 화면만이 아니라 디스크립터 전체 화면인지
        # 본다(90회차).
        return validate_gif(items[entry], full_frame=True)
    attr_w, attr_h = gif_size("Gif/Attribute.gif")
    assert (attr_w, attr_h) == (20, 110), (attr_w, attr_h)
    room_w, room_h = gif_size("Room/attribute1.gif")
    assert (room_w, room_h) == (23, 110), (room_w, room_h)
    obs, _ = parse_sprites(items["OBS/1194.obs"])
    obs_sizes = [(f.width, f.height) for f in obs[0].frames]
    assert len(obs_sizes) == 4, obs_sizes
    original_sizes = [
        [(attr_w, attr_h // 5)] * 5,
        [(room_w, room_h // 5)] * 5,
        obs_sizes,
    ]
    added = 0
    seen = [set() for _ in PATTERNS]
    with zipfile.ZipFile(zip_path) as z:
        check_zip_limits(z)
        for name in z.namelist():
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            index, frame, name_w, name_h = \
                parse_attribute2x_name(name)
            entry_format = PATTERNS[index][1]
            assert frame in PATTERNS[index][2], \
                f"속성풀 밖 프레임: {name}"
            assert frame not in seen[index], name
            ow, oh = original_sizes[index][frame]
            assert (name_w, name_h) == (ow, oh), name
            expected = (ow * 2, oh * 2)
            data = read_zip_entry(z, name)
            validate_png(data, expected)
            # 내용 대조(135회차 13번). GIF 행은 배경색을
            # 투명으로 바꿔 PNG와 같은 기준으로 본다.
            from PIL import Image
            import io as _io
            if index < 2:
                source = Image.open(_io.BytesIO(items[
                    "Gif/Attribute.gif" if index == 0
                    else "Room/attribute1.gif"])).convert("RGBA")
                row = source.crop(
                    (0, frame * oh, ow, (frame + 1) * oh))
                pixels = row.load()
                background = max(
                    row.getcolors(row.width * row.height),
                    key=lambda item: item[0])[1]
                for y in range(row.height):
                    for x in range(row.width):
                        if pixels[x, y] == background:
                            pixels[x, y] = (0, 0, 0, 0)
                original_image = row
            else:
                original_image = Image.frombytes(
                    "RGBA", (ow, oh),
                    decode_frame(obs[0].frames[frame],
                                 obs[0].palette))
            assert_2x_matches_original(
                data, original_image,
                entry_format.format(frame))
            seen[index].add(frame)
            # 다른 2배 도구와 같은 PNG 정규화(197-14).
            items[entry_format.format(frame)] = \
                normalize_png_bytes(data)
            added += 1
    expected_seen = [pattern[2] for pattern in PATTERNS]
    assert added == 14 and seen == expected_seen, (added, seen)
    # 접두사 잔류 항목을 지우고 보고한다(72회차).
    removed = prune_prefix(items, "ATTR2X/", {pattern[1].format(i) for pattern in PATTERNS for i in pattern[2]})
    if removed:
        print(f"잔류 {len(removed)}개 제거: {removed}")
    items = dict(sorted(items.items()))
    total = pack(items, out_path)
    assert read_4lpk(out_path) == items, "round-trip mismatch"
    print(f"{out_path}: {before} -> {len(items)} entries "
          f"(+{added} ATTR2X, " + replacement_summary(
              before_items, items, "ATTR2X/") +
          f"), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
