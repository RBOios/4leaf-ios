#!/usr/bin/env python3
"""살라딘2(C)를 dice.pak에 커스텀 체스맨으로 추가한다.

표시 이름 살라딘2(C)는 2026-12-23 사용자 지정이다.
PC 원본 chrbody.txt의 이름은 살라딘(3)이다.

원작 주사위의 잔영에는 없는 캐릭터다. PC 원본
1111/Obs/Obs03.pak 안 SpriteCode 1185(1185.obs,
chrbody.txt의 살라딘(3)) 원본 프레임만 주사위 OBS
형식으로 변환한다. 새로 그린 그림은 없다.

사용자 지정(2026-12-23, 확정): 공격 모션은 사용자가
확인한 GIF(saladin3-1185-blade-out-stab-retract-
pink-side.gif) 방식이다. 칼이 스르륵 나온 뒤 분홍
이펙트(PC 원본 SpriteCode 1186)와 함께 휘두르고
찌른 뒤, 휘두르는 동작은 되돌리지 않고 칼 나오는
장면을 역재생해 칼만 도로 들어간다.
옆 공격 39(손 올림) -> 40(팔 뻗음) -> 41(팔 거둠)
뒤에, 42번 자세 그대로 가로 칼날은 몸 뒤쪽에서
좌->우로 평평한 단면이 밀려 나오고 대각선 칼날도
장치에서 같은 방식으로 나오며, 두꺼운 칼날이 닿기
전에 얇은 검은 선이 먼저 뻗는다. 중간 단계는 GIF
프레임의 알파 마스크를 원본 42번 픽셀에 적용해
만들므로 색은 원본 그대로이고, 마지막 단계는 원본
42번과 픽셀 단위로 일치한다. 그 뒤 43~51 휘두르기·
찌르기 원본 프레임으로 이어지고, 분홍 이펙트
1186의 옆모습 구간(첫 휘두르기 13~16, 두 번째
찌르기 19~21, 세 번째 찌르기 23~25)을 각 궤적에
맞춰 스폰한다. 찌른 뒤에는 휘두르기 프레임을
역재생하지 않고 칼 나오는 5단계만 역순으로 재생해
칼이 도로 들어간다.

방향: 1185 옆모습 원본(026~051)은 왼쪽을 본다.
얼굴이 왼쪽에 있고 옆 대기 팔과 공격 045/051의
찌르기도 왼쪽으로 뻗는다. 주사위 OBS 옆모습 규약도
왼쪽을 보고 앱이 왼쪽 진영/오른쪽 이동만 거울상으로
뒤집으므로, 옆 슬롯(대기·걷기·패배·상태이상·공격·
선행) 프레임은 pak 변환 때 거울상 변환하지 않고
원본 그대로 넣는다. 그래야 보드에서 이동 방향을
보고 걷고, 전투에서 선공(왼쪽 진영)은 오른쪽,
후공은 왼쪽을 본다. 거울상으로 넣으면 거꾸로
걷는다(2026-12-23 실기기 지적).

프레임 구성(그림으로 판단):
  대기 뒤 000~005, 걷기 뒤 006~011
  대기 옆 026~031, 걷기 옆 032~037, 패배 038
  공격 옆 039~051(042가 쌍칼 완성 자세)
  대기 앞 052~057, 걷기 앞 058~063
  어빌리티 앞 065~075
전투 패배 스프라이트는 사용자 지정(2026-12-23)대로
038 파일로 한다. 패배 슬롯 6·7·8(뒤/옆/앞)을 전부
원본 038(44x63, 앵커 -21,-52)로 통일해, 앱이 어느
패배 슬롯을 골라도 같은 038 자세가 나온다. 기존
패배 뒤 012·앞 064는 쓰지 않는다.
  076~123(다른 방향 특수·칼 꺼내기 전용 구간)은
  주사위 슬롯에 쓰지 않는다.

추가 항목:
  CHR/0510.chr          살라딘2(C) 능력치
  OBS/510.obs           1185 원본 프레임 변환본
  OBS/511.obs           1186 분홍 이펙트 변환본
  CardData/chm_510.gif  앞모습 원본 프레임 초상
  CHM2X/chm_510.png     초상 2배본
  SND/313.snd           PC 원본 Snd/0057.snd 칼 꺼내는 소리
  SND/314.snd           0057 샘플 역재생 칼 들어가는 소리

CHR/OBS 번호 510은 기존 dice.pak에 없는 번호다.
속성은 사용자 지정(2026-12-23)대로 살라딘2(CHR 137:
소드·순간이동)와 동일하고, 능력치는 이동 2·공격 5·
방어 3·지력 1이다. 소환 수치는 살라딘2와 같은
185를 쓴다.
"""
import argparse
import hashlib
import io
import re
import struct
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from add_veramod_awakened import (assert_frame_pixels_equal,
                                   encode_obs, put_cstring,
                                   load_pc_frames as _load_pc_frames)  # noqa: E402
from pack_dice import is_same_file, pack, read_4lpk  # noqa: E402
from sprite_decode import decode_frame, parse_animations, parse_sprites  # noqa: E402

try:
    from PIL import Image
except ImportError as exc:  # pragma: no cover
    raise SystemExit("Pillow가 필요하다: pip install Pillow") from exc

CHAR_ID = 510
EFFECT_ID = 511
DRAW_SOUND_ID = 313
RETRACT_SOUND_ID = 314
NAME = "살라딘2(C)"
# 칼 나오는 GIF 단계 수(완성 42번 포함 5단계).
EMERGE_STEPS = 5

# 슬롯 단계 표기: 원본 프레임 번호는 int, 칼 나오는
# 중간 단계는 ("emerge", 단계) 튜플이다.
# 0~2 대기 뒤/옆/앞, 3~5 이동 뒤/옆/앞,
# 6~8 패배 뒤/옆/앞, 9~11 상태이상 뒤/옆/앞,
# 12 공격, 13 선행 연출, 14~16 어빌리티/승리다.
SLOTS = [
    ([(0, 12), (1, 12)], [], []),
    ([(26, 12), (27, 12)], [], []),
    ([(52, 12), (53, 12)], [], []),
    ([(frame, 5) for frame in range(6, 12)], [], []),
    ([(frame, 5) for frame in range(32, 38)], [], []),
    ([(frame, 5) for frame in range(58, 64)], [], []),
    # 6~8 패배 뒤/옆/앞: 사용자 지정대로 전부 원본
    # 038 파일로 통일한다(패배 섬광 1112 변이 1 유지).
    ([(38, 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(38, 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(38, 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(0, 36)], [(0, 35, 1114, 0, -27, -55)], []),
    ([(26, 36)], [(0, 35, 1114, 0, -25, -55)], []),
    ([(52, 36)], [(0, 35, 1114, 0, -2, -45)], []),
    # 12 공격: 39 손 올림 -> 40 팔 뻗음 -> 41 팔 거둠
    # -> 칼 나오는 5단계(GIF 110ms 간격 = 3틱, 첫
    # 단계는 칼이 숨은 자세 유지 6틱, 완성 42번 6틱)
    # -> 43~51 휘두르기·찌르기 3타.
    # 3타 속도는 사용자 지정(2026-12-23)대로 살라딘2에
    # 맞춘다. 원본 살라딘2 OBS2/1211.obs 공격 슬롯은
    # 총 63틱이고 효과 1225를 18/33/48틱에 스폰해
    # 타격 간격이 15틱씩이며, 세 번째 타격 뒤에도
    # 15틱 유지한다. 그래서 살라딘2(C)도 첫 타격
    # 30틱부터 15틱씩 나눈다: 43~46(4/4/4/3틱),
    # 47~49(각 5틱), 50(3틱)+51 찌르기 유지(12틱).
    # 소리: 칼이 실제로 길어지기 시작하는 단계
    # (15틱)에 PC 원본 0057을 SND/313으로, 칼 도로
    # 들어가는 역재생 시작 75틱에 0057 역재생본을
    # SND/314로 재생한다(약 0.75초라 길이 23틱).
    # 휘두르기 3타 소리는 살라딘2 공격 소리를 쓴다.
    # 살라딘2 OBS 1211은 효과 1225 변이 1/1/2를
    # 스폰해 2175/2175/2176이 각 스폰 1틱 뒤에 나므로,
    # 분홍 이펙트 스폰 30/45/60틱에 맞춰 31/46틱에
    # 2175, 61틱에 2176을 넣는다.
    ([(39, 3), (40, 3), (41, 3),
      (("emerge", 0), 6), (("emerge", 1), 3),
      (("emerge", 2), 3), (("emerge", 3), 3),
      (("emerge", 4), 6),
      (43, 4), (44, 4), (45, 4), (46, 3),
      (47, 5), (48, 5), (49, 5),
      (50, 3), (51, 12)] +
     # 찌른 뒤 휘두르기는 되돌리지 않고, 칼 나오는
     # 장면만 역재생해 칼이 도로 들어간다.
     [(("emerge", i), 3)
      for i in reversed(range(EMERGE_STEPS))],
     # 분홍 이펙트 1186: 첫 휘두르기 변이 0(13~16),
     # 두 번째 찌르기 변이 1(19~21), 세 번째 찌르기
     # 변이 2(23~25). dx/dy=0이면 원본 앵커가 상대
     # 쪽으로 뻗는 GIF 배치와 맞는다.
     [(30, 12, EFFECT_ID, 0, 0, 0),
      (45, 9, EFFECT_ID, 1, 0, 0),
      (60, 9, EFFECT_ID, 2, 0, 0)],
     [(15, 23, DRAW_SOUND_ID), (31, 30, 2175),
      (46, 30, 2175), (61, 30, 2176),
      (75, 23, RETRACT_SOUND_ID)]),
    # 13 선행 연출: 옆 대기 26 + 작은 빛 1099 변이 1.
    ([(26, 24)], [(3, 10, 1099, 1, -25, -58)], []),
    # 14 어빌리티: 앞 특수 65~75 + 별빛 1118.
    ([(frame, 3) for frame in range(65, 76)],
     [(3, 27, 1118, 0, -1, -110)], []),
    ([(frame, 3) for frame in range(65, 76)], [], []),
    ([(frame, 3) for frame in range(65, 76)], [], []),
]

# 옆모습 원본이 이미 왼쪽을 보므로 거울상 변환할
# 슬롯은 없다. 주사위 규약(왼쪽)과 같아 원본 그대로
# 넣어야 이동 방향을 보고 걷는다.
SIDE_SLOTS = set()


def load_pc_frames(path):
    """PC게임 OBS 1185 메인 스프라이트 프레임(124개)."""
    return _load_pc_frames(path, 124, 123)


def emerge_frames(source_frames, gif_path):
    """GIF 마스크로 42번 칼 나오는 중간 단계를 만든다.

    GIF는 261x216(원본 87x72의 3배) 10프레임이고
    0~4가 칼 나오는 단계, 5가 완성, 6~9가 루프용
    역순이다. 단계마다 GIF 알파를 원본 42번에 적용해
    원본 픽셀만 남기고, GIF에만 있는 얇은 검은 선
    픽셀은 GIF 색 그대로 둔다.
    """
    base, anchor_x, anchor_y = source_frames[42]
    assert base.size == (87, 72), base.size
    steps = []
    with Image.open(gif_path) as gif:
        assert gif.size == (261, 216), gif.size
        assert getattr(gif, "n_frames", 1) >= EMERGE_STEPS + 1
        for index in range(EMERGE_STEPS):
            gif.seek(index)
            mask = gif.convert("RGBA").resize(
                base.size, Image.NEAREST)
            image = Image.new("RGBA", base.size, (0, 0, 0, 0))
            base_px = base.load()
            mask_px = mask.load()
            out_px = image.load()
            for y in range(base.height):
                for x in range(base.width):
                    if mask_px[x, y][3] == 0:
                        continue
                    out_px[x, y] = (base_px[x, y]
                                    if base_px[x, y][3]
                                    else mask_px[x, y])
            steps.append((image, anchor_x, anchor_y))
        # 완성 프레임(GIF 5번) 알파가 원본 42번과
        # 정확히 같은지 확인한다.
        gif.seek(EMERGE_STEPS)
        full = gif.convert("RGBA").resize(
            base.size, Image.NEAREST)
        full_px = full.load()
        base_px = base.load()
        for y in range(base.height):
            for x in range(base.width):
                assert (full_px[x, y][3] > 0) == \
                    (base_px[x, y][3] > 0), (x, y)
    # 단계가 진행될수록 불투명 픽셀이 늘어야 한다.
    counts = [sum(1 for px in image.getdata() if px[3])
              for image, _, _ in steps]
    assert counts == sorted(counts) and counts[0] < counts[-1], \
        counts
    return steps


def converted_frame(source_frames, emerges, key, side):
    if isinstance(key, tuple):
        image, anchor_x, anchor_y = emerges[key[1]]
        image = image.copy()
    else:
        image, anchor_x, anchor_y = source_frames[key]
        image = image.copy()
    if side:
        image = image.transpose(Image.FLIP_LEFT_RIGHT)
        anchor_x = -anchor_x - image.width
    return image, anchor_x, anchor_y


def build_obs(source_frames, emerges):
    """선택한 원본 프레임만 주사위 OBS 형식으로 바꾼다."""
    selected = []          # (key, side) 순서 목록
    index_of = {}
    for slot, (steps, _, _) in enumerate(SLOTS):
        for key, _ in steps:
            entry = (key, slot in SIDE_SLOTS)
            if entry not in index_of:
                index_of[entry] = len(selected)
                selected.append(entry)
    frames = [converted_frame(source_frames, emerges, key, side)
              for key, side in selected]
    slot_steps = []
    slots = []
    for slot, (steps, effects, sounds) in enumerate(SLOTS):
        converted = []
        tick = 0
        for key, duration in steps:
            converted.append(
                (tick, duration,
                 index_of[(key, slot in SIDE_SLOTS)]))
            tick += duration
        slot_steps.append(converted)
        slots.append((None, None, tick if steps else -1,
                      None, effects, sounds))
    obs, color_count = encode_obs(frames, slot_steps, slots)

    # 변환본을 다시 읽어 슬롯·타이밍·픽셀·앵커를 확인한다.
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(sprites) == 1
    assert len(sprites[0].frames) == len(selected)
    assert len(animations) == 17
    assert [a.total_ticks for a in animations] == \
        [slot[2] for slot in slots]
    for slot, steps in enumerate(slot_steps):
        assert animations[slot].frame_steps == steps, slot
    # 전투 패배 슬롯 6·7·8은 전부 원본 038이다.
    defeat_keys = [selected[slot_steps[slot][0][2]][0]
                   for slot in (6, 7, 8)]
    assert defeat_keys == [38, 38, 38], defeat_keys
    # 공격 순서: 39, 40, 41, 칼 나오는 5단계, 43~51,
    # 칼 나오는 단계 역순(칼 도로 들어감).
    attack_keys = [selected[s[2]][0] for s in slot_steps[12]]
    assert attack_keys == [39, 40, 41] + \
        [("emerge", i) for i in range(EMERGE_STEPS)] + \
        list(range(43, 52)) + \
        [("emerge", i)
         for i in reversed(range(EMERGE_STEPS))], attack_keys
    attack_effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
                      for r in animations[12].records
                      if r[2] == 2]
    # 3타 간격은 살라딘2 원본(효과 스폰 18/33/48틱)과
    # 같은 15틱씩이어야 한다.
    assert animations[12].total_ticks == 90
    assert [step[0] for step in slot_steps[12]] == \
        [0, 3, 6, 9, 15, 18, 21, 24, 30, 34, 38, 42,
         45, 50, 55, 60, 63, 75, 78, 81, 84, 87]
    assert attack_effects == \
        [(30, 12, EFFECT_ID, 0, 0, 0),
         (45, 9, EFFECT_ID, 1, 0, 0),
         (60, 9, EFFECT_ID, 2, 0, 0)], attack_effects
    attack_sounds = [(r[0], r[1], r[3])
                     for r in animations[12].records if r[2] == 1]
    assert attack_sounds == [(15, 23, DRAW_SOUND_ID),
                             (31, 30, 2175),
                             (46, 30, 2175),
                             (61, 30, 2176),
                             (75, 23, RETRACT_SOUND_ID)], \
        attack_sounds
    for index, (key, side) in enumerate(selected):
        image, anchor_x, anchor_y = converted_frame(
            source_frames, emerges, key, side)
        frame = sprites[0].frames[index]
        assert (frame.width, frame.height) == image.size
        assert (frame.anchor_x, frame.anchor_y) == \
            (anchor_x, anchor_y)
        rgba = decode_frame(frame, sprites[0].palette)
        assert_frame_pixels_equal(rgba, image, key)
    return obs, len(selected), color_count


# 분홍 이펙트 1186 옆모습 구간. 변이별 프레임 순서다.
EFFECT_VARIANTS = [[13, 14, 15, 16], [19, 20, 21],
                   [23, 24, 25]]


def build_effect_obs(zip_path):
    """1186 원본 프레임 PNG 묶음을 효과 OBS로 바꾼다.

    zip 안 README의 프레임별 크기·앵커가 원본 값이다.
    쓰는 프레임만 넣고 변이 0/1/2 슬롯에 각 3틱씩
    재생한다. 그림은 원본 그대로이며 앱이 가산
    합성으로 밝은 부분만 빛나게 그린다.
    """
    with zipfile.ZipFile(zip_path) as archive:
        readme = archive.read("README.txt").decode("utf-8")
        anchors = {}
        for match in re.finditer(
                r"^(\d{3}): (\d+)x(\d+), 앵커 "
                r"\((-?\d+),(-?\d+)\)", readme, re.M):
            anchors[int(match.group(1))] = (
                (int(match.group(2)), int(match.group(3))),
                int(match.group(4)), int(match.group(5)))
        assert len(anchors) == 60, len(anchors)
        selected = sorted({frame for variant in EFFECT_VARIANTS
                           for frame in variant})
        frames = []
        for frame_id in selected:
            image = Image.open(io.BytesIO(archive.read(
                f"frame_{frame_id:03d}.png"))).convert("RGBA")
            size, anchor_x, anchor_y = anchors[frame_id]
            assert image.size == size, (frame_id, image.size)
            frames.append((image, anchor_x, anchor_y))
    index_of = {frame_id: i for i, frame_id in enumerate(selected)}
    slot_steps = []
    slots = []
    for variant in EFFECT_VARIANTS:
        steps = [(i * 3, 3, index_of[frame_id])
                 for i, frame_id in enumerate(variant)]
        slot_steps.append(steps)
        slots.append((None, None, len(variant) * 3, None, [], []))
    obs, color_count = encode_obs(frames, slot_steps, slots)
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(sprites[0].frames) == len(selected)
    assert [a.total_ticks for a in animations] == [12, 9, 9]
    for slot, steps in enumerate(slot_steps):
        assert animations[slot].frame_steps == steps, slot
    for index, frame_id in enumerate(selected):
        image, anchor_x, anchor_y = frames[index]
        frame = sprites[0].frames[index]
        assert (frame.width, frame.height) == image.size
        assert (frame.anchor_x, frame.anchor_y) == \
            (anchor_x, anchor_y)
        rgba = decode_frame(frame, sprites[0].palette)
        assert_frame_pixels_equal(rgba, image, frame_id)
    return obs, len(selected), color_count


def build_sounds(draw_path, retract_path):
    """0057 원본과 그 샘플 역재생본을 검증해 돌려준다.

    둘 다 RIFF/WAVE PCM 22050Hz 모노 16비트 canonical
    형식(fmt 16바이트 + data)이며, 역재생본은 원본
    data 샘플을 정확히 뒤집은 것이어야 한다.
    """
    draw = Path(draw_path).read_bytes()
    retract = Path(retract_path).read_bytes()
    for label, data in (("0057", draw),
                        ("0057-reverse", retract)):
        assert len(data) == 33296, (label, len(data))
        assert data[:4] == b"RIFF" and data[8:12] == b"WAVE"
        assert struct.unpack_from("<I", data, 4)[0] == \
            len(data) - 8
        assert data[12:16] == b"fmt "
        assert struct.unpack_from("<I", data, 16)[0] == 16
        fmt = struct.unpack_from("<HHIIHH", data, 20)
        assert fmt == (1, 1, 22050, 44100, 2, 16), (label, fmt)
        assert data[36:40] == b"data"
        assert struct.unpack_from("<I", data, 40)[0] == \
            len(data) - 44
    assert draw[:44] == retract[:44]
    samples = [draw[i:i + 2]
               for i in range(44, len(draw), 2)]
    assert retract[44:] == b"".join(reversed(samples))
    return draw, retract


def build_chr(items):
    """살라딘2 CHR을 복제해 이름/OBS/공격만 바꾼다.

    속성은 사용자 지정대로 살라딘2와 동일하고,
    능력치는 이동 2·공격 5·방어 3·지력 1이다.
    복제본에서 공격 주사위([6], 오프셋 460)만
    살라딘2의 4에서 5로 바꾼다.
    """
    data = bytearray(items["CHR/0137.chr"])
    assert len(data) == 472
    struct.pack_into("<H", data, 460, 5)
    put_cstring(data, 196, 64, NAME)
    put_cstring(data, 260, 64, str(CHAR_ID))
    return bytes(data)


def build_portrait(source_frames):
    """앞모습 원본 프레임 상반신을 56x69 초상으로 만든다."""
    image, _, _ = source_frames[52]
    crop = image.crop((0, 0, image.width, 49))
    canvas = Image.new("RGBA", (56, 69), (255, 255, 255, 255))
    scaled = crop.resize((56, 69), Image.NEAREST)
    canvas.alpha_composite(scaled)
    out = io.BytesIO()
    canvas.convert("RGB").convert(
        "P", palette=Image.ADAPTIVE, colors=256) \
        .save(out, format="GIF")
    portrait2x = canvas.resize((112, 138), Image.NEAREST)
    out2x = io.BytesIO()
    portrait2x.save(out2x, format="PNG")
    return out.getvalue(), out2x.getvalue()


def find_custom_file(*relative_paths):
    here = Path(__file__).resolve().parent
    candidates = []
    for relative in relative_paths:
        candidates += [
            here / relative,
            Path.home() / "workspace" / relative,
        ]
    for candidate in candidates:
        if candidate.exists():
            return candidate
    raise SystemExit(f"파일을 찾지 못했다: {candidates}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--obs", help="1185.obs 원본 경로")
    parser.add_argument("--gif", help="칼 나오는 GIF 경로")
    parser.add_argument("--effect-zip",
                        help="1186 분홍 이펙트 PNG zip 경로")
    parser.add_argument("--draw-sound",
                        help="PC 원본 0057.snd 경로")
    parser.add_argument("--retract-sound",
                        help="0057 역재생 소리 경로")
    parser.add_argument("--pak", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--preview",
                        help="변환 미리보기 PNG를 쓸 경로")
    args = parser.parse_args()

    obs_path = Path(args.obs) if args.obs else find_custom_file(
        "../ios-port/custom/saladin3/1185.obs",
        "games/4leaf/ios-port/custom/saladin3/1185.obs")
    gif_path = Path(args.gif) if args.gif else find_custom_file(
        "../ios-port/custom/saladin3/"
        "saladin3-1185-blade-slide-out-side.gif",
        "games/4leaf/ios-port/custom/saladin3/"
        "saladin3-1185-blade-slide-out-side.gif",
        "your_files/saladin3-1185-blade-slide-out-side.gif")
    effect_path = Path(args.effect_zip) if args.effect_zip \
        else find_custom_file(
            "../ios-port/custom/saladin3/"
            "saladin3-pink-effect-1186-png.zip",
            "games/4leaf/ios-port/custom/saladin3/"
            "saladin3-pink-effect-1186-png.zip",
            "your_files/saladin3-pink-effect-1186-png.zip")
    draw_path = Path(args.draw_sound) if args.draw_sound \
        else find_custom_file(
            "../ios-port/custom/saladin3/0057.snd",
            "games/4leaf/ios-port/custom/saladin3/0057.snd",
            "your_files/saladin2c-blade-draw-0057.snd")
    retract_path = Path(args.retract_sound) \
        if args.retract_sound else find_custom_file(
            "../ios-port/custom/saladin3/0057-reverse.snd",
            "games/4leaf/ios-port/custom/saladin3/"
            "0057-reverse.snd",
            "your_files/"
            "saladin2c-blade-retract-0057-reverse.wav")
    for output in (args.out, args.preview):
        if not output:
            continue
        resolved = Path(output).resolve()
        for input_path in (obs_path, gif_path, effect_path,
                               draw_path, retract_path):
            assert resolved != Path(input_path).resolve() \
                and not is_same_file(output, input_path), \
                f"출력 경로가 입력 원본과 같음: {output}"
    if args.preview:
        assert Path(args.preview).resolve() != \
            Path(args.pak).resolve() \
            and not is_same_file(args.preview, args.pak), \
            "미리보기 경로가 pak과 같음"
        assert Path(args.preview).resolve() != \
            Path(args.out).resolve() \
            and not is_same_file(args.preview, args.out), \
            "미리보기 경로가 출력 pak과 같음"
    source_frames = load_pc_frames(obs_path)
    emerges = emerge_frames(source_frames, gif_path)
    obs, frame_count, color_count = build_obs(
        source_frames, emerges)
    items = read_4lpk(Path(args.pak))
    items[f"CHR/{CHAR_ID:04d}.chr"] = build_chr(items)
    items[f"OBS/{CHAR_ID}.obs"] = obs
    effect_obs, effect_frames, effect_colors = \
        build_effect_obs(effect_path)
    items[f"OBS/{EFFECT_ID}.obs"] = effect_obs
    draw_sound, retract_sound = build_sounds(
        draw_path, retract_path)
    items[f"SND/{DRAW_SOUND_ID}.snd"] = draw_sound
    items[f"SND/{RETRACT_SOUND_ID}.snd"] = retract_sound
    portrait, portrait2x = build_portrait(source_frames)
    items[f"CardData/chm_{CHAR_ID}.gif"] = portrait
    items[f"CHM2X/chm_{CHAR_ID}.png"] = portrait2x
    if args.preview:
        # 공격 순서 미리보기: 39, 40, 41, 칼 나오는
        # 단계, 43, 45, 51을 저장본(원본 방향) 그대로 둔다.
        picks = [39, 40, 41] + \
            [("emerge", i) for i in range(EMERGE_STEPS)] + \
            [43, 45, 51]
        sheet = Image.new(
            "RGBA", (150 * len(picks), 130), (105, 112, 120, 255))
        for i, key in enumerate(picks):
            image, anchor_x, anchor_y = converted_frame(
                source_frames, emerges, key, False)
            sheet.alpha_composite(
                image, (i * 150 + 75 + anchor_x, 115 + anchor_y))
        sheet.convert("RGB").save(args.preview)
    items = dict(sorted(items.items()))
    total = pack(items, Path(args.out))
    assert read_4lpk(Path(args.out)) == items
    digest = hashlib.md5(Path(args.out).read_bytes()).hexdigest()
    print(f"{args.out}: {len(items)} entries, {total} bytes, "
          f"md5 {digest}")
    print(f"OBS/{CHAR_ID}.obs: {len(obs)} bytes, "
          f"{frame_count} frames, {color_count} colors")
    print(f"OBS/{EFFECT_ID}.obs: {len(effect_obs)} bytes, "
          f"{effect_frames} frames, {effect_colors} colors")
    print(f"SND/{DRAW_SOUND_ID}.snd: {len(draw_sound)} bytes")
    print(f"SND/{RETRACT_SOUND_ID}.snd: "
          f"{len(retract_sound)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
