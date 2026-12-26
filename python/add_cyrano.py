#!/usr/bin/env python3
"""시라노를 dice.pak에 커스텀 체스맨으로 추가한다.

원작 주사위의 잔영에는 없는 캐릭터다. 사용자가 추출해 준
스프라이트 zip(공격 301~313, 맵 이동 072~087,
전투 패배 192), 앞 기본 자세 반복 012~015(pose.zip),
전투 기본 자세 반복 024~027과 초상화
원본 56x69·2배본 112x138만 쓴다. 새로 그린 그림은 없다.

사용자 지정(2026-12-25): 이름 시라노, 속성 소드,
이동 네모 주사위 2개, 공격 4, 방어 2, 지력 3, 소환 190,
어빌리티는 전투에서 상대 주사위 합 -6(신규 ABL 902,
엔진 구현은 GameEngine AbilityKind.opponentMinus).
공격 효과음은 찌르기 301~303에 흑태자 공격 효과음
1타, 돌진 베기 304~308에 1타로 총 2타를 넣는다.
흑태자(CHR 0170, OBS3/1267) 공격 슬롯 12는 총
72틱 3타로, 효과 OBS3/1273이 15·39·60틱에
스폰하고 소리 2179가 그 다음 틱인 16·40·61틱에
난다. 시라노는 흑태자 앞 2타 속도까지만 맞춰,
301~308을 기존 33틱에서 2타 효과 종료 시점인
51틱으로 늦춘다. 흑태자 효과 OBS3/1273이 쓰는
원본 소리 2179(SND2/2179.snd)를 찌르기 끝 303
시작 16틱과 돌진 타격 자세 307 시작 다음 틱인
40틱에 각각 한 번 재생해, 흑태자 앞 2타 소리
시점·간격(24틱)과 같게 한다. 마법 동작 309~313은 공격 슬롯 12 뒤쪽에도
이어지므로, 슬롯 12의 309 시작(51틱)에도 같은
효과음·이펙트를 넣는다. 어빌리티 슬롯 14~16
효과음은 사용자가 준 1878.wav와 바이트 단위로 같은
원본 소리 1878(SND/1878.snd, MS ADPCM이라 앱이 PCM으로
변환해 재생)을 슬롯 시작 틱에 한 번 재생한다. 마법
이펙트는 사용자가 준 보라 소용돌이 PNG 8장
(O1SUL-S.zip, 000~007)을 효과 OBS 513으로 변환해,
손을 뻗는 310 시작 틱(4틱)부터 16틱 동안 손 앞
(-75,-40)에 스폰한다. 뻗은 손은 원점 기준 약
(-24,-38)이라 이펙트 중심이 손에서 약 51px 떨어져
손에 딱 붙지 않고 앞에 떨어져 나온다(2026-12-25
사용자 지정). 기존 커스텀 어빌리티 이펙트(별빛
1118, 살라딘2(C) 분홍 이펙트 OBS 511)와 같은
효과 OBS 스폰 방식이다.

이동 네모 주사위 2개는 원본 인코딩(능력치[7]=2는 삼각
2개)과 달라, CHR에는 이동 2를 적고 앱 엔진이 CHR 512만
6면체로 판정한다(Chessman.moveDiceSides).

앵커: 공격 프레임은 zip의 attack_timed.gif가 원본
앵커로 정렬된 4배 확대본이라, GIF 프레임에 원본 PNG를
템플릿 매칭해 상대 위치를 역추적한다(전 프레임 오차 0
확인). 기준점은 서 있는 자세(301) 몸 중심 x=62,
발밑이 원점 +9가 되는 y=84로 잡아 기존 커스텀
(나야트레이 발밑 +9, 살라딘2(C) +7~+10)과 맞춘다.
이동·대기·패배는 발밑 +9, 가로 중심 정렬이다.

방향: 공격 301~313과 전투 기본 024~027은 오른쪽을
본다. 주사위 OBS 옆모습 규약은 왼쪽이고 앱이 왼쪽
진영만 거울상으로 뒤집으므로, 공격·전투 대기·선행
프레임은 pak 변환 때 거울상으로 넣어 왼쪽을 보게
한다. 앞 기본 012~015와 맵 이동 옆 080~083은 원본
그대로 넣는다. 뒤 대기만 전용 반복 프레임이 없어
이동 뒤 첫 자세 084 한 장을 유지한다.

슬롯 구성:
  0 대기 뒤 084, 1 대기 옆(전투 기본) 024~027
    반복(거울상, 각 6틱 총 24틱),
    2 대기 앞(기본 자세) 012~015 반복(각 6틱 총 24틱)
  3 이동 뒤 084~087, 4 이동 옆 080~083, 5 이동 앞 076~079
  6~8 패배 뒤/옆/앞 전부 192 + 패배 구체 1112 변이 1
  9~11 상태이상 뒤 084/옆 024~027/앞 012~015
        + 저주 코어 1114(총 36틱 유지)
  12 공격 301~313(거울상, 301~308은 흑태자 앞
     2타 속도인 51틱, 309~313은 기존 GIF 간격)
  13 선행 024~027 반복(거울상) + 작은 빛 1099 변이 1
  14~16 어빌리티/승리 망토 펼치기 309~313(거울상)
        + 손 앞 보라 소용돌이 이펙트 513 스폰

추가 항목:
  CHR/0512.chr          시라노 능력치
  OBS/512.obs           스프라이트 변환본
  OBS/513.obs           마법 이펙트 변환본
  ABL/0902.abl          상대 주사위 합 -6
  CardData/chm_512.gif  초상 원본 변환본
  CHM2X/chm_512.png     초상 2배본
"""
import argparse
import hashlib
import io
import struct
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from add_veramod_awakened import (assert_frame_pixels_equal,
                                   encode_obs, put_cstring)  # noqa: E402
from pack_dice import (assert_out_path_available,
                       assert_preview_path_available,  # noqa: E402
                       check_zip_limits, is_same_file,
                       pack, read_4lpk, read_zip_entry,
                       validate_required_items)
from sprite_decode import decode_frame, parse_animations, parse_sprites  # noqa: E402

try:
    from PIL import Image
except ImportError as exc:  # pragma: no cover
    raise SystemExit("Pillow가 필요하다: pip install Pillow") from exc

CHAR_ID = 512
EFFECT_ID = 513
ABILITY_ID = 902
NAME = "시라노"
ABILITY_NAME = "상대 주사위-6"
SUMMON_POINT = 190
GAUGE_CAP = 50
# 흑태자 효과 OBS3/1273이 쓰는 원본 공격 소리.
ATTACK_SOUND = 2179
# 마법 동작 309~313 효과음. 준 1878.wav와 같은 원본.
MAGIC_SOUND = 1878
# 마법 이펙트 스폰: 손 뻗는 310 시작(4틱)부터
# 8프레임 x 2틱 = 16틱, 슬롯 끝(20틱)에 맞춘다.
# 중심 (-75,-40)은 뻗은 손(약 -24,-38)에서 약
# 51px 앞이라 손에 붙지 않고 떨어져 나온다.
MAGIC_EFFECT = (4, 16, EFFECT_ID, 0, -75, -40)
# 공격 GIF 프레임 유지 시간(ms). attack_timed.py의
# hand-tuned hold times와 같다.
ATTACK_HOLD_MS = [120, 200, 120, 140, 160, 60, 50, 200,
                  120, 80, 80, 80, 300]
# 30틱/초로 환산한 기존 공격 단계 틱. 301~308은
# 합계 33틱으로 빨라, 아래에서 흑태자 속도로 늦춘다.
_GIF_TICKS = [max(1, round(ms * 30 / 1000))
              for ms in ATTACK_HOLD_MS]
# 흑태자 앞 2타 속도: 흑태자 공격 슬롯 12는 72틱
# 3타이고 효과 스폰은 15·39·60틱, 소리는
# 16·40·61틱, 2타 효과는 51틱에 끝난다. 시라노
# 찌르기·돌진 베기 301~308을 기존 비율 그대로
# 33틱에서 51틱으로 늦춘다(찌르기 22틱, 돌진
# 29틱). 반올림 합계 50틱에 찌르기 자세 302를
# 1틱 더해 51틱을 맞추면 303 시작이 16틱, 돌진
# 타격 자세 307 시작이 39틱이 된다. 뒤 309~313은
# 기존 GIF 간격을 유지한다.
ATTACK_TICKS = [6, 10, 6, 6, 8, 3, 3, 9] + _GIF_TICKS[8:]
# 마법 이펙트(51+4틱 시작, 16틱)와 효과음(51틱
# 시작, 20틱)이 71틱에 끝나게 마지막 자세를 1틱
# 늘린다. 안 늘리면 슬롯 총 70틱에서 이펙트
# 마지막 프레임이 잘린다.
ATTACK_TICKS[-1] += 1
assert sum(ATTACK_TICKS[:8]) == 51
assert sum(ATTACK_TICKS) == 71
# 공격 슬롯 12 안 마법 동작 시작 틱(309 시작)과
# 손 뻗는 310 시작 틱이다.
MAGIC_START_TICK = sum(ATTACK_TICKS[:8])
MAGIC_EFFECT_TICK = MAGIC_START_TICK + ATTACK_TICKS[8]
assert (MAGIC_START_TICK, MAGIC_EFFECT_TICK) == (51, 55)
# 공격 효과음 2타 시작 틱. 찌르기 끝 303 시작
# 16틱과 돌진 타격 자세 307 시작(39틱) 다음 틱인
# 40틱으로, 흑태자 앞 2타 소리 시점과 같다.
ATTACK_SOUND_TICKS = (sum(ATTACK_TICKS[:2]),
                      sum(ATTACK_TICKS[:6]) + 1)
assert ATTACK_SOUND_TICKS == (16, 40)
# 공격 GIF 캔버스(136x103) 안 기준점. 서 있는 301의
# 몸 중심 x, 발밑 +9가 되는 y다.
ATTACK_ORIGIN = (62, 84)
# 이동·대기·패배 발밑 오프셋. 기존 커스텀 기준이다.
BOTTOM = 9

# 슬롯 단계: (프레임 번호, 틱). 거울상 여부는
# MIRRORED_SLOTS로 정한다.
# 앞 기본 자세 012~015, 전투 기본 자세 024~027.
FRONT_POSE = list(range(12, 16))
BATTLE_POSE = list(range(24, 28))

SLOTS = [
    ([(84, 24)], [], []),
    ([(frame, 6) for frame in BATTLE_POSE], [], []),
    ([(frame, 6) for frame in FRONT_POSE], [], []),
    ([(frame, 6) for frame in range(84, 88)], [], []),
    ([(frame, 6) for frame in range(80, 84)], [], []),
    ([(frame, 6) for frame in range(76, 80)], [], []),
    ([(192, 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(192, 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(192, 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(84, 36)], [(0, 35, 1114, 0, -20, -48)], []),
    ([(frame, 9) for frame in BATTLE_POSE],
     [(0, 35, 1114, 0, -20, -48)], []),
    ([(frame, 9) for frame in FRONT_POSE],
     [(0, 35, 1114, 0, -2, -42)], []),
    # 공격 슬롯 12 뒤쪽 309~313도 마법 동작이라
    # 어빌리티 슬롯과 같은 효과음 1878·이펙트 513을
    # 넣는다. 슬롯 14~16에만 넣으면 전투 공격에서
    # 마법 동작만 취하고 소리·이펙트가 안 나온다
    # (2026-12-25 실기기 영상·로그 지적).
    ([(301 + i, ATTACK_TICKS[i]) for i in range(13)],
     [(MAGIC_EFFECT_TICK, MAGIC_EFFECT[1], EFFECT_ID,
       MAGIC_EFFECT[3], MAGIC_EFFECT[4], MAGIC_EFFECT[5])],
     [(tick, 30, ATTACK_SOUND)
      for tick in ATTACK_SOUND_TICKS]
     + [(MAGIC_START_TICK, 20, MAGIC_SOUND)]),
    ([(frame, 6) for frame in BATTLE_POSE],
     [(3, 10, 1099, 1, -18, -54)], []),
    ([(frame, 4) for frame in range(309, 314)],
     [(3, 17, 1118, 0, -1, -90), MAGIC_EFFECT],
     [(0, 20, MAGIC_SOUND)]),
    ([(frame, 4) for frame in range(309, 314)],
     [MAGIC_EFFECT], [(0, 20, MAGIC_SOUND)]),
    ([(frame, 4) for frame in range(309, 314)],
     [MAGIC_EFFECT], [(0, 20, MAGIC_SOUND)]),
]

# 오른쪽을 보는 원본을 왼쪽 규약으로 뒤집는 슬롯.
# 공격(12)·어빌리티(14~16)와 전투 대기(1)·상태이상
# 옆(10)·선행(13)의 024~027이 대상이다. 앞 기본
# 012~015와 맵 이동 옆(4) 080~083은 뒤집지 않는다.
MIRRORED_SLOTS = {1, 10, 12, 13, 14, 15, 16}


def load_numbered_frames(zip_path, expected, sizes):
    """번호 PNG만 든 zip(기본 자세 반복 등)을 읽는다."""
    frames = {}
    with zipfile.ZipFile(zip_path) as archive:
        check_zip_limits(archive)
        for info in archive.infolist():
            name = Path(info.filename).name
            assert name.endswith(".png") and name[:-4].isdigit(), name
            frame_id = int(name[:-4])
            assert frame_id not in frames, frame_id
            with Image.open(io.BytesIO(
                    read_zip_entry(archive,
                                   info.filename))) as opened:
                assert opened.format == "PNG", \
                    (frame_id, opened.format)
                assert getattr(opened, "n_frames", 1) == 1
                assert opened.size == sizes[frame_id], \
                    (frame_id, opened.size)
                frames[frame_id] = opened.convert("RGBA")
    assert set(frames) == set(expected), \
        sorted(set(frames) ^ set(expected))
    for frame_id, image in frames.items():
        assert image.getchannel("A").getbbox() == \
            (0, 0, image.width, image.height), frame_id
    return frames


def load_frames(zip_path):
    """zip에서 PNG 프레임과 공격 GIF를 읽는다.

    파일명은 폴더와 무관하게 002.png처럼 번호로 찾는다.
    반환값은 프레임 번호 -> RGBA 이미지, 공격 GIF 바이트다.
    """
    frames = {}
    gif_data = None
    with zipfile.ZipFile(zip_path) as archive:
        check_zip_limits(archive)
        for info in archive.infolist():
            # 보관 zip의 폴더 항목(공격 모션/)은 건너뛴다
            # (194-12).
            if info.is_dir():
                continue
            # 보관 zip의 보조 스크립트·미리보기 GIF도
            # 프레임 입력이 아니다(194-12).
            if Path(info.filename).name.endswith(".py") \
                    or Path(info.filename).name in (
                        "cyrano_even.gif", "cyrano_300.gif"):
                continue
            name = Path(info.filename).name
            if name.endswith(".png") and name[:-4].isdigit():
                frame_id = int(name[:-4])
                assert frame_id not in frames, frame_id
                with Image.open(io.BytesIO(
                        read_zip_entry(archive,
                                       info.filename))) as opened:
                    assert opened.format == "PNG", \
                        (frame_id, opened.format)
                    assert getattr(opened, "n_frames", 1) == 1
                    frames[frame_id] = opened.convert("RGBA")
            elif name == "attack_timed.gif":
                # 폴더만 다른 attack_timed.gif 중복은
                # 마지막 항목이 조용히 채택되던 것을
                # 막는다(176회차 10번).
                assert gif_data is None, \
                    "attack_timed.gif 중복"
                gif_data = read_zip_entry(archive, info.filename)
            else:
                raise AssertionError(
                    f"시라노 zip 알 수 없는 항목: {info.filename}")
    expected = {2, 192, 300} | set(range(72, 88)) \
        | set(range(301, 314))
    assert set(frames) == expected, sorted(set(frames) ^ expected)
    assert gif_data is not None
    # 전 프레임 투명 배경·딱 잘린 상태여야 한다.
    for frame_id, image in frames.items():
        assert image.getchannel("A").getbbox() == \
            (0, 0, image.width, image.height), frame_id
    return frames, gif_data


def attack_offsets(frames, gif_data):
    """공격 GIF에서 프레임별 상대 위치를 역추적한다.

    GIF는 원본 앵커로 정렬한 캔버스를 4배 확대한
    것이라, 4x4 블록 중심 픽셀만 뽑으면 원본 캔버스가
    복원된다. 각 PNG를 템플릿 매칭해 오차 0인 위치를
    찾는다.
    """
    offsets = {}
    with Image.open(io.BytesIO(gif_data)) as gif:
        assert gif.size == (544, 412), gif.size
        assert getattr(gif, "n_frames", 1) == 13
        for index in range(13):
            gif.seek(index)
            big = gif.convert("RGB")
            canvas = Image.new("RGB", (136, 103))
            big_px = big.load()
            canvas_px = canvas.load()
            for y in range(103):
                for x in range(136):
                    canvas_px[x, y] = big_px[4 * x + 2, 4 * y + 2]
            frame_id = 301 + index
            template = frames[frame_id]
            template_px = template.load()
            canvas_data = canvas.load()
            coords = [(x, y, template_px[x, y][:3])
                      for y in range(template.height)
                      for x in range(template.width)
                      if template_px[x, y][3] > 0]
            # 표본(coords[::7])은 후보를 거르는 데만
            # 쓰고, 확정은 전 픽셀 오차 0으로 한다.
            # 표본만으로 확정하면 비교하지 않은 픽셀이
            # 달라도 통과한다(176회차 11번). 전 픽셀
            # 오차 0인 위치가 정확히 하나여야 한다.
            candidates = []
            for oy in range(103 - template.height + 1):
                for ox in range(136 - template.width + 1):
                    if all(canvas_data[ox + x, oy + y] == color
                           for x, y, color in coords[::7]):
                        candidates.append((ox, oy))
            exact = []
            for ox, oy in candidates:
                if all(canvas_data[ox + x, oy + y] == color
                       for x, y, color in coords):
                    exact.append((ox, oy))
                    if len(exact) > 1:
                        break
            assert len(exact) == 1, \
                (frame_id, "전 픽셀 일치 위치", exact,
                 "표본 후보", len(candidates))
            offsets[frame_id] = exact[0]
    return offsets


def converted_frame(frames, offsets, frame_id, mirrored):
    image = frames[frame_id].copy()
    if frame_id in offsets:
        offset_x, offset_y = offsets[frame_id]
        anchor_x = offset_x - ATTACK_ORIGIN[0]
        anchor_y = offset_y - ATTACK_ORIGIN[1]
    else:
        # 이동·대기·패배는 가로 중심, 발밑 +9로 맞춘다.
        anchor_x = -(image.width // 2)
        anchor_y = BOTTOM - image.height
    if mirrored:
        image = image.transpose(Image.FLIP_LEFT_RIGHT)
        anchor_x = -anchor_x - image.width
    return image, anchor_x, anchor_y


def build_obs(frames, offsets):
    selected = []
    index_of = {}
    for slot, (steps, _, _) in enumerate(SLOTS):
        for frame_id, _ in steps:
            entry = (frame_id, slot in MIRRORED_SLOTS)
            if entry not in index_of:
                index_of[entry] = len(selected)
                selected.append(entry)
    converted = [converted_frame(frames, offsets, frame_id,
                                 mirrored)
                 for frame_id, mirrored in selected]
    slot_steps = []
    slots = []
    for slot, (steps, effects, sounds) in enumerate(SLOTS):
        converted_steps = []
        tick = 0
        for frame_id, duration in steps:
            converted_steps.append(
                (tick, duration,
                 index_of[(frame_id, slot in MIRRORED_SLOTS)]))
            tick += duration
        slot_steps.append(converted_steps)
        slots.append((None, None, tick, None, effects, sounds))
    obs, color_count = encode_obs(converted, slot_steps, slots)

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
    # 공격 순서와 효과음 2타(303 시작 16틱·307 시작
    # 다음 틱 40틱, 흑태자 2179)를 고정한다.
    attack_ids = [selected[s[2]][0] for s in slot_steps[12]]
    assert attack_ids == list(range(301, 314)), attack_ids
    attack_sounds = [(r[0], r[1], r[3])
                     for r in animations[12].records if r[2] == 1]
    assert attack_sounds == [(tick, 30, ATTACK_SOUND)
                             for tick in
                             ATTACK_SOUND_TICKS] \
        + [(MAGIC_START_TICK, 20, MAGIC_SOUND)], \
        attack_sounds
    attack_effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
                      for r in animations[12].records
                      if r[2] == 2]
    assert attack_effects == [
        (MAGIC_EFFECT_TICK, MAGIC_EFFECT[1], EFFECT_ID,
         MAGIC_EFFECT[3], MAGIC_EFFECT[4],
         MAGIC_EFFECT[5])], attack_effects
    # 301~308은 흑태자 앞 2타 속도인 51틱이고,
    # 효과음은 303 시작과 307 시작 다음 틱이다.
    assert [step[1] for step in slot_steps[12][:8]] == \
        ATTACK_TICKS[:8]
    assert slot_steps[12][7][0] + slot_steps[12][7][1] == 51
    assert slot_steps[12][2][0] == ATTACK_SOUND_TICKS[0]
    assert slot_steps[12][6][0] + 1 == ATTACK_SOUND_TICKS[1]
    # 마법 동작 슬롯 14~16은 309~313 순서이고
    # 효과음 1878이 시작 틱에 1타만 있어야 한다.
    for slot in (14, 15, 16):
        magic_ids = [selected[s[2]][0]
                     for s in slot_steps[slot]]
        assert magic_ids == list(range(309, 314)), magic_ids
        magic_sounds = [(r[0], r[1], r[3])
                        for r in animations[slot].records
                        if r[2] == 1]
        assert magic_sounds == [(0, 20, MAGIC_SOUND)], \
            (slot, magic_sounds)
        # 마법 이펙트 513은 손 앞 (-75,-40)에
        # 4틱부터 16틱 스폰한다. 슬롯 14는 기존
        # 별빛 1118도 함께 있다.
        magic_effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
                         for r in animations[slot].records
                         if r[2] == 2]
        expected_effects = [MAGIC_EFFECT] if slot > 14 \
            else [(3, 17, 1118, 0, -1, -90), MAGIC_EFFECT]
        assert magic_effects == expected_effects, \
            (slot, magic_effects)
    # 앞 기본 012~015·전투 기본 024~027(각 6틱)
    # 반복이고, 상태이상·선행도 같은 자세를
    # 쓴다. 뒤 대기는 전용 반복이 없어 084 한 장이다.
    idle_ids = {slot: [selected[s[2]][0]
                       for s in slot_steps[slot]]
                for slot in (0, 1, 2, 10, 11, 13)}
    assert idle_ids[0] == [84], idle_ids
    assert idle_ids[1] == BATTLE_POSE, idle_ids
    assert idle_ids[2] == FRONT_POSE, idle_ids
    assert idle_ids[10] == BATTLE_POSE, idle_ids
    assert idle_ids[11] == FRONT_POSE, idle_ids
    assert idle_ids[13] == BATTLE_POSE, idle_ids
    assert [s[1] for s in slot_steps[1]] == [6, 6, 6, 6]
    assert [s[1] for s in slot_steps[2]] == [6, 6, 6, 6]
    assert [s[1] for s in slot_steps[10]] == [9, 9, 9, 9]
    assert [s[1] for s in slot_steps[11]] == [9, 9, 9, 9]
    assert [s[1] for s in slot_steps[13]] == [6, 6, 6, 6]
    # 패배 슬롯 6·7·8은 전부 192다.
    defeat_ids = [selected[slot_steps[slot][0][2]][0]
                  for slot in (6, 7, 8)]
    assert defeat_ids == [192, 192, 192], defeat_ids
    for index, (frame_id, mirrored) in enumerate(selected):
        image, anchor_x, anchor_y = converted_frame(
            frames, offsets, frame_id, mirrored)
        frame = sprites[0].frames[index]
        assert (frame.width, frame.height) == image.size
        assert (frame.anchor_x, frame.anchor_y) == \
            (anchor_x, anchor_y)
        rgba = decode_frame(frame, sprites[0].palette)
        assert_frame_pixels_equal(rgba, image, frame_id)
    return obs, len(selected), color_count


# 마법 이펙트 원본 프레임 크기(000~007 순서).
EFFECT_SIZES = [(119, 120), (132, 100), (127, 111),
                (104, 125), (116, 122), (132, 99),
                (128, 111), (103, 124)]


def build_effect_obs(effect_zip_path):
    """보라 소용돌이 PNG 8장을 효과 OBS 513으로 바꾼다.

    밝은 중심이 프레임마다 이미지 가운데라 앵커를
    가로·세로 절반으로 잡아 스폰 위치 (-75,-40)가
    이펙트 중심이 되게 한다. 살라딘2(C) 분홍
    이펙트 OBS 511과 같은 효과 OBS 방식이며 그림은
    원본 그대로다. 8프레임을 각 2틱씩 16틱 재생한다.
    """
    frames = []
    with zipfile.ZipFile(effect_zip_path) as archive:
        check_zip_limits(archive)
        names = {}
        for info in archive.infolist():
            base = Path(info.filename).name
            # 폴더만 다른 같은 basename 중복은 마지막
            # 항목이 조용히 채택되던 것을 막는다
            # (175회차 14번).
            assert base not in names, \
                f"이펙트 zip basename 중복: {base}"
            names[base] = info.filename
        assert set(names) == {f"{i:03d}.png"
                              for i in range(8)}, names
        for index in range(8):
            with Image.open(io.BytesIO(read_zip_entry(
                    archive, names[f"{index:03d}.png"]))) \
                    as opened:
                assert opened.format == "PNG", \
                    (index, opened.format)
                assert opened.size == EFFECT_SIZES[index], \
                    (index, opened.size)
                assert getattr(opened, "n_frames", 1) == 1
                image = opened.convert("RGBA")
            assert image.getchannel("A").getbbox() == \
                (0, 0, image.width, image.height), index
            frames.append((image, -(image.width // 2),
                           -(image.height // 2)))
    slot_steps = [[(i * 2, 2, i) for i in range(8)]]
    slots = [(None, None, 16, None, [], [])]
    obs, color_count = encode_obs(frames, slot_steps, slots)
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(sprites[0].frames) == 8
    assert [a.total_ticks for a in animations] == [16]
    assert animations[0].frame_steps == slot_steps[0]
    for index, (image, anchor_x, anchor_y) in \
            enumerate(frames):
        frame = sprites[0].frames[index]
        assert (frame.width, frame.height) == image.size
        assert (frame.anchor_x, frame.anchor_y) == \
            (anchor_x, anchor_y)
        rgba = decode_frame(frame, sprites[0].palette)
        assert_frame_pixels_equal(rgba, image, index)
    return obs, len(frames), color_count


def build_chr(items):
    """기존 베라모드 CHR을 복제해 이름/능력치만 바꾼다."""
    data = bytearray(items["CHR/0136.chr"])
    assert len(data) == 472
    from dice_parse import parse_chr
    source = parse_chr(bytes(data))
    assert source["name"] == "베라모드" \
        and source["obs_id"] == "1210", source
    assert source["stats"] == \
        [0, 0, 2, 0, 24, 3, 3, 1, 167, 3, 0, 0], source
    put_cstring(data, 196, 64, NAME)
    put_cstring(data, 260, 64, str(CHAR_ID))
    struct.pack_into("<I", data, 388, 1)  # 분류
    # 능력치: [2]방어2 [3]소드(1) [4]상대 주사위-6(902)
    # [5]복제 잔존 제거 [6]공격4 [7]이동2(네모 주사위
    # 2개, 면수는 엔진이 CHR 512만 6면체로 판정)
    # [8]소환190 [9]지력3.
    stats = {2: 2, 3: 1, 4: ABILITY_ID, 5: 0, 6: 4, 7: 2,
             8: SUMMON_POINT, 9: 3}
    for index, value in stats.items():
        struct.pack_into("<H", data, 448 + index * 2, value)
    # 어빌리티 타일 성공 눈: 지력3 원본에서 가장 흔한
    # 2·3·4눈 마스크를 쓴다(지정값이 없어 기본값).
    for eye in range(6):
        struct.pack_into("<I", data, 392 + eye * 4,
                         1 if eye in (1, 2, 3) else 0)
    return bytes(data)


def build_abl(items):
    """GS ABL을 복제해 상대 주사위-6으로 바꾼다."""
    assert len(items["ABL/0056.abl"]) == 344
    from dice_parse import parse_abl
    source_abl = parse_abl(items["ABL/0056.abl"])
    assert source_abl["name"] == "GS" \
        and source_abl["id"] == 56 \
        and source_abl["gauge_cap"] == 74, source_abl
    data = bytearray(items["ABL/0056.abl"])
    struct.pack_into("<I", data, 252, GAUGE_CAP)
    struct.pack_into("<I", data, 256, ABILITY_ID)
    put_cstring(data, 260, 64, ABILITY_NAME)
    # 지속 2턴. GS 꼬리 필드 잔존은 제거한다.
    struct.pack_into("<H", data, 324, 2)
    struct.pack_into("<H", data, 326, 0)
    struct.pack_into("<H", data, 328, 0)
    struct.pack_into("<H", data, 330, 0)
    struct.pack_into("<I", data, 332, 0)
    return bytes(data)


def build_portrait(original_path, portrait2x_path):
    """준 초상 원본 56x69를 GIF로, 2배본은 PNG 그대로 쓴다.

    치수만으로 채택하지 않는다(173회차 11번): 둘 다
    PNG·단일 프레임·완전 불투명이어야 하고(176회차
    12번, 1배 GIF와 2배 PNG 투명도 불일치 방지),
    2배본 내용이 원본을 키운 것이어야 한다.
    """
    with Image.open(original_path) as opened:
        assert opened.format == "PNG", opened.format
        assert opened.size == (56, 69), opened.size
        assert getattr(opened, "n_frames", 1) == 1
        image_rgba = opened.convert("RGBA")
    assert image_rgba.getchannel("A").getextrema()[0] == 255, \
        "시라노 초상 원본에 투명 픽셀이 있음"
    image = image_rgba.convert("RGB")
    out = io.BytesIO()
    image.convert("P", palette=Image.ADAPTIVE, colors=256) \
        .save(out, format="GIF")
    portrait = out.getvalue()
    with Image.open(portrait2x_path) as opened:
        assert opened.size == (112, 138), opened.size
        assert opened.format == "PNG", opened.format
        assert getattr(opened, "n_frames", 1) == 1
        # CHM2X 규격은 알파 있는 PNG다. 준 2배본은 RGB라
        # 픽셀 그대로 RGBA로 다시 쓴다.
        image2x = opened.convert("RGBA")
    assert image2x.getchannel("A").getextrema()[0] == 255, \
        "시라노 초상 2배본에 투명 픽셀이 있음"
    out2x = io.BytesIO()
    image2x.save(out2x, format="PNG")
    portrait2x = out2x.getvalue()
    from pack_dice import assert_2x_matches_original
    assert_2x_matches_original(
        portrait2x, image_rgba, "CHM2X/chm_512.png")
    return portrait, portrait2x


def find_custom_file(*relative_paths):
    here = Path(__file__).resolve().parent
    candidates = []
    for relative in relative_paths:
        candidates += [
            here / relative,
            here / ".." / ".." / "ios-port" / relative,
            here / ".." / relative,
            Path.home() / "workspace" / relative,
        ]
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    raise SystemExit(f"파일을 찾지 못했다: {candidates}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--zip", help="스프라이트 zip 경로")
    parser.add_argument("--pose-zip",
                        help="앞 기본 자세 012~015 zip 경로")
    parser.add_argument("--battle-pose-zip",
                        help="전투 기본 자세 024~027 zip 경로")
    parser.add_argument("--portrait", help="초상 원본 경로")
    parser.add_argument("--portrait2x", help="초상 2배본 경로")
    parser.add_argument("--effect-zip",
                        help="마법 이펙트 PNG zip 경로")
    parser.add_argument("--pak", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--force", action="store_true",
                        help="기존 출력 파일을 교체한다")
    parser.add_argument("--preview",
                        help="변환 미리보기 PNG를 쓸 경로")
    args = parser.parse_args()
    # --out이 입력 pak 아닌 기존 파일을 덮지 않게
    # 한다(174회차 14번). 제자리 갱신은 허용한다.
    assert_out_path_available(
        args.out, [args.pak], args.force)

    zip_path = Path(args.zip) if args.zip else find_custom_file(
        "custom/cyrano/cyrano-sprites.zip",
        "games/4leaf/ios-port/custom/cyrano/cyrano-sprites.zip",
        "user/files/upload-a1e6e357.zip")
    pose_path = Path(args.pose_zip) if args.pose_zip \
        else find_custom_file(
            "custom/cyrano/cyrano-pose.zip",
            "games/4leaf/ios-port/custom/cyrano/cyrano-pose.zip",
            "user/files/pose.zip")
    battle_pose_path = Path(args.battle_pose_zip) \
        if args.battle_pose_zip else find_custom_file(
            "custom/cyrano/cyrano-battle-pose.zip",
            "games/4leaf/ios-port/custom/cyrano/"
            "cyrano-battle-pose.zip")
    # 초상 기본 입력은 전용 파일만 쓴다. 일반 이름
    # original.png/2x.png로 떨어지면 같은 치수의 다른
    # 이미지가 출처 확인 없이 들어간다(173회차 11번).
    portrait_path = Path(args.portrait) if args.portrait \
        else find_custom_file(
            "custom/cyrano/portrait-original.png",
            "games/4leaf/ios-port/custom/cyrano/"
            "portrait-original.png")
    portrait2x_path = Path(args.portrait2x) \
        if args.portrait2x else find_custom_file(
            "custom/cyrano/portrait-2x.png",
            "games/4leaf/ios-port/custom/cyrano/portrait-2x.png")
    effect_path = Path(args.effect_zip) if args.effect_zip \
        else find_custom_file(
            "custom/cyrano/cyrano-magic-effect.zip",
            "games/4leaf/ios-port/custom/cyrano/"
            "cyrano-magic-effect.zip",
            "user/files/O1SUL-S.zip")
    for output in (args.out, args.preview):
        if not output:
            continue
        resolved = Path(output).resolve()
        for input_path in (zip_path, pose_path,
                           battle_pose_path, portrait_path,
                           portrait2x_path, effect_path):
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
        assert_preview_path_available(args.preview)
    frames, gif_data = load_frames(zip_path)
    # 앞 기본 012~015와 전투 기본 024~027을 합친다.
    # 기존 한 장 기본 자세 002·300은 슬롯에서 빠진다.
    pose_frames = load_numbered_frames(
        pose_path, FRONT_POSE,
        {frame: (47, 68) for frame in FRONT_POSE})
    battle_frames = load_numbered_frames(
        battle_pose_path, BATTLE_POSE,
        {24: (57, 67), 25: (55, 67), 26: (53, 65),
         27: (55, 67)})
    assert not (set(frames) & set(pose_frames))
    assert not (set(frames) & set(battle_frames))
    frames.update(pose_frames)
    frames.update(battle_frames)
    offsets = attack_offsets(frames, gif_data)
    obs, frame_count, color_count = build_obs(frames, offsets)
    items = read_4lpk(Path(args.pak))
    # 흑태자 공격 소리와 마법 효과음 원본이 pak에
    # 있어야 한다.
    assert f"SND2/{ATTACK_SOUND}.snd" in items
    assert f"SND/{MAGIC_SOUND}.snd" in items
    items[f"CHR/{CHAR_ID:04d}.chr"] = build_chr(items)
    items[f"OBS/{CHAR_ID}.obs"] = obs
    effect_obs, effect_frames, effect_colors = \
        build_effect_obs(effect_path)
    items[f"OBS/{EFFECT_ID}.obs"] = effect_obs
    items[f"ABL/{ABILITY_ID:04d}.abl"] = build_abl(items)
    portrait, portrait2x = build_portrait(
        portrait_path, portrait2x_path)
    items[f"CardData/chm_{CHAR_ID}.gif"] = portrait
    items[f"CHM2X/chm_{CHAR_ID}.png"] = portrait2x
    items = dict(sorted(items.items()))
    # 무효 입력 pak을 성공으로 출력하지 않는다(179-15).
    # 시라노 항목을 넣은 뒤라 커스텀 필수 집합도 본다.
    validate_required_items(items)
    total = pack(items, Path(args.out))
    assert read_4lpk(Path(args.out)) == items
    if args.preview:
        picks = [(84, False), (24, True), (25, True),
                 (26, True), (27, True), (12, False),
                 (15, False),
                 (82, False), (301, True), (304, True),
                 (307, True), (313, True), (192, False)]
        sheet = Image.new(
            "RGBA", (150 * len(picks), 130), (105, 112, 120, 255))
        for i, (frame_id, mirrored) in enumerate(picks):
            image, anchor_x, anchor_y = converted_frame(
                frames, offsets, frame_id, mirrored)
            sheet.alpha_composite(
                image, (i * 150 + 75 + anchor_x, 115 + anchor_y))
        sheet.convert("RGB").save(args.preview)
    digest = hashlib.md5(Path(args.out).read_bytes()).hexdigest()
    print(f"{args.out}: {len(items)} entries, {total} bytes, "
          f"md5 {digest}")
    print(f"OBS/{CHAR_ID}.obs: {len(obs)} bytes, "
          f"{frame_count} frames, {color_count} colors")
    print(f"OBS/{EFFECT_ID}.obs: {len(effect_obs)} bytes, "
          f"{effect_frames} frames, {effect_colors} colors")
    print(f"attack offsets: {offsets}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
