#!/usr/bin/env python3
"""살라딘(3) 커스텀 체스맨과 칼 나오는 공격 검증.

공격 슬롯 12는 39/40/41 뒤 GIF 마스크 칼 나오는
5단계, 그 뒤 43~51 휘두르기 순서여야 하고, 칼
나오는 단계는 불투명 픽셀이 단계마다 늘어야 한다.
옆모습은 pak에서 거울상이라 저장본 칼은 왼쪽으로
나오고 앱이 왼쪽 진영을 뒤집으면 GIF와 같은
좌->우가 된다.
"""
import hashlib
import io
import struct
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import read_4lpk  # noqa: E402
from sprite_decode import decode_frame, parse_animations, parse_sprites  # noqa: E402

from PIL import Image  # noqa: E402


def read_doc(name):
    for candidate in (HERE / name, HERE.parent / name,
                      HERE.parents[1] / name,
                      HERE.parents[1] / "repo" / name):
        if candidate.exists():
            return candidate.read_text(errors="replace")
    raise AssertionError(f"문서 없음: {name}")


def main():
    pak_candidates = [HERE.parent / "dice.pak",
                      HERE.parents[1] / "dice.pak"]
    pak_path = next((c for c in pak_candidates if c.exists()),
                    None)
    assert pak_path is not None, pak_candidates
    items = read_4lpk(pak_path)
    assert len(items) == 1034, len(items)
    digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
    assert digest == "71cc93cae2fd7dc67bbac4e399e37946", digest

    # CHR 510: 살라딘(3), OBS 510, 살라딘2 복제 능력치.
    chr_data = items["CHR/0510.chr"]
    assert len(chr_data) == 472
    assert chr_data[196:260].split(b"\0")[0].decode("cp949") \
        == "살라딘(3)"
    assert chr_data[260:324].split(b"\0")[0] == b"510"
    stats = [struct.unpack_from("<H", chr_data, 448 + i * 2)[0]
             for i in range(11)]
    assert stats[2:10] == [3, 1, 30, 1, 4, 2, 185, 1], stats

    # OBS 510 공격 슬롯: 총 58틱, 단계 순서와 소리.
    obs = items["OBS/510.obs"]
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(animations) == 17
    attack = animations[12]
    assert attack.total_ticks == 58, attack.total_ticks
    starts = [step[0] for step in attack.frame_steps]
    durations = [step[1] for step in attack.frame_steps]
    assert starts == [0, 3, 6, 9, 15, 18, 21, 24, 30, 32,
                      34, 36, 38, 40, 42, 44, 46], starts
    assert durations == [3, 3, 3, 6, 3, 3, 3, 6] + [2] * 8 \
        + [12], durations
    sounds = [(r[0], r[1], r[3]) for r in attack.records
              if r[2] == 1]
    assert sounds == [(24, 30, 2175), (46, 30, 2176)], sounds

    # 칼 나오는 5단계(공격 단계 3~7)는 같은 87x72
    # 캔버스에서 불투명 픽셀이 단계마다 늘고, 마지막
    # 단계가 가장 많다. 저장본은 거울상이라 칼이
    # 왼쪽으로 나오므로 왼쪽 절반 픽셀이 늘어난다.
    frames = sprites[0].frames
    palette = sprites[0].palette
    counts = []
    left_counts = []
    for step in attack.frame_steps[3:8]:
        frame = frames[step[2]]
        assert (frame.width, frame.height) == (87, 72)
        rgba = decode_frame(frame, palette)
        counts.append(sum(1 for i in range(3, len(rgba), 4)
                          if rgba[i]))
        left = 0
        for y in range(frame.height):
            for x in range(frame.width // 2):
                if rgba[(y * frame.width + x) * 4 + 3]:
                    left += 1
        left_counts.append(left)
    assert counts == sorted(counts) and counts[0] < counts[-1], \
        counts
    assert left_counts[0] < left_counts[-1], left_counts

    # 초상 규격.
    portrait = Image.open(
        io.BytesIO(items["CardData/chm_510.gif"]))
    assert portrait.size == (56, 69), portrait.size
    portrait2x = Image.open(
        io.BytesIO(items["CHM2X/chm_510.png"]))
    assert portrait2x.size == (112, 138), portrait2x.size

    # 앱 등록 지점과 문서 지문.
    app = read_doc("FourLeafApp.swift")
    assert "[507, 509, 510]" in app
    assert "510: 510," in app
    for doc in ("APP_SKELETON.md", "SPRITE_DATA.md"):
        text = read_doc(doc)
        assert "살라딘(3)" in text and "칼 나오는" in text, doc
        assert "71cc93cae2fd7dc67bbac4e399e37946" in text, doc
    print("test_saladin3: 전부 통과")


if __name__ == "__main__":
    main()
