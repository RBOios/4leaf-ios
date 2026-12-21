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
from pack_dice import pack, read_4lpk, validate_png  # noqa: E402
from sprite_decode import parse_sprites  # noqa: E402

PATTERNS = [
    (re.compile(
        r"(?:.*/)?Attribute_row(\d)_[^/]*_(\d+)x(\d+)_"),
     "ATTR2X/Attribute_row{}.png", set(range(5))),
    (re.compile(
        r"(?:.*/)?attribute1_row(\d)_[^/]*_(\d+)x(\d+)_"),
     "ATTR2X/attribute1_row{}.png", set(range(5))),
    (re.compile(
        r"(?:.*/)?OBS1194_frame(\d)_[^/]*_(\d+)x(\d+)_"),
     "ATTR2X/OBS1194_frame{}.png", set(range(4))),
]


def png_size(data: bytes):
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "PNG 아님"
    return struct.unpack(">II", data[16:24])


def main():
    pak_path = Path(sys.argv[1])
    zip_path = Path(sys.argv[2])
    items = read_4lpk(pak_path)
    before = len(items)
    # 기대 치수는 파일명이 아니라 원본 자원에서
    # 가져온다(48회차). Attribute.gif 20x110 행 20x22,
    # attribute1.gif 23x110 행 23x22, OBS 1194 프레임.
    def gif_size(entry):
        data = items[entry]
        assert data[:6] in (b"GIF87a", b"GIF89a"), entry
        return struct.unpack("<HH", data[6:10])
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
        for name in z.namelist():
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            for index, (pattern, entry_format, _) in enumerate(
                    PATTERNS):
                m = pattern.match(name)
                if not m:
                    continue
                frame = int(m.group(1))
                ow, oh = original_sizes[index][frame]
                assert (int(m.group(2)),
                        int(m.group(3))) == (ow, oh), name
                expected = (ow * 2, oh * 2)
                data = z.read(name)
                validate_png(data, expected)
                assert frame not in seen[index], name
                seen[index].add(frame)
                items[entry_format.format(frame)] = data
                added += 1
                break
            else:
                raise AssertionError(name)
    expected_seen = [pattern[2] for pattern in PATTERNS]
    assert added == 14 and seen == expected_seen, (added, seen)
    items = dict(sorted(items.items()))
    total = pack(items, pak_path)
    assert read_4lpk(pak_path) == items, "round-trip mismatch"
    print(f"{pak_path}: {before} -> {len(items)} entries "
          f"(+{added} ATTR2X), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
