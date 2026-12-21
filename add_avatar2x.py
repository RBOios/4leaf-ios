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
import struct
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from pack_dice import pack, read_4lpk, validate_png  # noqa: E402
from sprite_decode import parse_sprites  # noqa: E402


def png_size(data: bytes):
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "PNG 아님"
    return struct.unpack(">II", data[16:24])


def main():
    pak_path = Path(sys.argv[1])
    zip_path = Path(sys.argv[2])
    items = read_4lpk(pak_path)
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
        for name in z.namelist():
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            m = re.match(
                r"(?:.*/)?OBS1187_frame(\d{2})_(\d+)x(\d+)_", name)
            assert m, name
            frame = int(m.group(1))
            ow, oh = original_sizes[frame]
            # 파일명 치수도 원본과 맞아야 한다.
            assert (int(m.group(2)), int(m.group(3))) == (ow, oh), name
            expected = (ow * 2, oh * 2)
            data = z.read(name)
            validate_png(data, expected)
            assert frame not in seen, name
            seen.add(frame)
            items[f"AVA2X/{frame:02d}.png"] = data
            added += 1
    assert added == 14 and seen == set(range(14)), (added, seen)
    items = dict(sorted(items.items()))
    total = pack(items, pak_path)
    assert read_4lpk(pak_path) == items, "round-trip mismatch"
    print(f"{pak_path}: {before} -> {len(items)} entries "
          f"(+{added} AVA2X), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
