#!/usr/bin/env python3
"""사용자가 2x 업스케일링한 아이템 카드 PNG를 dice.pak에 넣는다.

원본 CRD 카드(정면 72x103, 손패 57x70)를 추출해 사용자가
Waifu2x 2x로 키운 PNG 44장(카드 22종 x frame0/frame1)을
CRD2X/<번호>_frame<프레임>.png 항목으로 추가한다. 앱은
cardFrame에서 이 PNG를 먼저 읽고 scale=2로 열어 표시 크기를
원본 57x70/72x103 그대로 유지한다. 원본 CRD 항목은 폴백으로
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

EXPECTED = {0: (144, 206), 1: (114, 140)}


def png_size(data: bytes):
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "PNG 아님"
    return struct.unpack(">II", data[16:24])


def main():
    pak_path = Path(sys.argv[1])
    zip_path = Path(sys.argv[2])
    items = read_4lpk(pak_path)
    before = len(items)
    # 기대 집합은 pak 안 원본 CRD 카드 전종 x frame0/1이다.
    # 중복 1건+누락 1건이 함께 있어도 개수만으로는
    # 통과하던 구멍을 막는다(46회차).
    card_ids = sorted(
        k[4:8] for k in items
        if k.startswith("CRD/") and k.endswith(".crd"))
    assert card_ids, "pak에 CRD 카드가 없음"
    expected = {(cid, frame) for cid in card_ids
                for frame in (0, 1)}
    seen = set()
    added = 0
    with zipfile.ZipFile(zip_path) as z:
        for name in z.namelist():
            # 디렉터리·__MACOSX 등 비PNG는 건너뛴다
            # (49회차). 폴더 접두도 허용한다(50회차).
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            m = re.match(
                r"(?:.*/)?(\d{4})_.*_frame([01])_", name)
            assert m, name
            card_id, frame = m.group(1), int(m.group(2))
            assert (card_id, frame) not in seen, (
                f"중복 항목: {name}")
            seen.add((card_id, frame))
            data = z.read(name)
            # 기대 치수는 pak 안 원본 CRD 프레임의 2배다.
            sprites, _ = parse_sprites(
                items[f"CRD/{card_id}.crd"])
            original = sprites[0].frames[frame]
            assert (original.width * 2,
                    original.height * 2) == EXPECTED[frame]
            validate_png(data, EXPECTED[frame])
            items[f"CRD2X/{card_id}_frame{frame}.png"] = data
            added += 1
    assert seen == expected, (
        f"누락 {sorted(expected - seen)} "
        f"카드풀 밖 {sorted(seen - expected)}")
    assert added == len(expected), added
    items = dict(sorted(items.items()))
    total = pack(items, pak_path)
    assert read_4lpk(pak_path) == items, "round-trip mismatch"
    print(f"{pak_path}: {before} -> {len(items)} entries "
          f"(+{added} CRD2X), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
