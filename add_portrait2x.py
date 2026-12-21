#!/usr/bin/env python3
"""사용자가 2x 업스케일링한 체스맨 초상 PNG를 dice.pak에 넣는다.

원본 체스맨 초상은 메인 클라이언트 CardData.pak의
chm_*.gif 97종(56x69)이고, 현재 dice.pak에만 있는
베라모드(각성) 507과 나야트레이 509를 더해 총 99종이다.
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
from pack_dice import pack, read_4lpk, validate_png  # noqa: E402

EXPECTED = (set(range(1, 64)) | set(range(101, 124))
            | set(range(125, 136)) | {507, 509})


def png_size(data: bytes):
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "PNG 아님"
    return struct.unpack(">II", data[16:24])


def main():
    pak_path = Path(sys.argv[1])
    zip_path = Path(sys.argv[2])
    items = read_4lpk(pak_path)
    before = len(items)
    added = 0
    seen = set()
    with zipfile.ZipFile(zip_path) as z:
        for name in z.namelist():
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            m = re.match(
                r"(?:.*/)?chm_(\d+)_[^/]*_56x69_", name)
            assert m, name
            number = int(m.group(1))
            data = z.read(name)
            # 기대 치수는 pak 안 원본 초상 gif의 2배다.
            gif = items[f"CardData/chm_{number}.gif"]
            assert gif[:6] in (b"GIF87a", b"GIF89a"), number
            gw, gh = struct.unpack("<HH", gif[6:10])
            validate_png(data, (gw * 2, gh * 2))
            assert number not in seen, name
            seen.add(number)
            items[f"CHM2X/chm_{number}.png"] = data
            added += 1
    assert added == 99 and seen == EXPECTED, (added, seen)
    items = dict(sorted(items.items()))
    total = pack(items, pak_path)
    assert read_4lpk(pak_path) == items, "round-trip mismatch"
    print(f"{pak_path}: {before} -> {len(items)} entries "
          f"(+{added} CHM2X), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
