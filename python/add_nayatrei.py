#!/usr/bin/env python3
"""나야트레이를 dice.pak에 커스텀 체스맨으로 추가한다.

원작 주사위의 잔영에는 없는 캐릭터다. 사용자가 준 PC게임
SpriteCode 1277 OBS(1277.obs) 원본 프레임만 주사위 OBS
형식으로 변환한다. 새로 그린 그림은 없다.

사용자 지정(2026-12-21):
  공격 모션 frame_031~035
  대기 정면 036, 037, 038, 037, 036 반복(숨쉬듯이)
  전투 옆모습 대기 018, 019, 020, 019, 018 반복
  효과음은 마지막 갈퀴를 내밀 때 흑태자 효과음 한 번
  속성 소드, 이동 3, 공격 3, 방어 2, 지력 1, 삼각 주사위
  어빌리티: 상대보다 숫자가 낮게 나오면 한 번 더 굴림

대기 반복은 루프에서 끝 프레임이 겹치지 않게
[036, 037, 038, 037] 단계로 저장한다. 재생하면
036, 037, 038, 037, 036, 037... 순서가 된다.
걷기는 프레임 그림으로 판단했다. 뒤 003~008,
옆 021~026, 앞 039~044다.
옆 027은 고개를 푹 숙이는 자세라 걷기 반복에 넣으면
걷다가 고개를 숙였다 올리는 것처럼 보여 뺐다
(2026-12-21 사용자 실기기 보고). 패배는 뒤·앞을
삭제하고 옆 frame_027만 쓴다. 027 원본은 오른쪽
전투용이고 왼쪽 전투에서는 앱이 거울상으로 뒤집는다.
패배 슬롯 7에는 원본 패배 구체 효과 OBS 1112 변이 1을
붙여 체스맨에도 몬스터와 같은 구체 번쩍임이 나온다.
어빌리티/승리는 앞 특수 동작 046~051이다.

방향(2026-12-22 실기기 재정정): 옆 대기 018~020과 공격
시작 031은 같은 후공(오른쪽 진영) 자세이고, 공격
032~035는 왼쪽으로 찌른다. 앱은 선공(왼쪽 진영)만
거울상으로 뒤집으므로 pak에는 원본 그대로 넣어야 선공은
거울상, 후공은 원본 자세가 된다. 41회차에 대기 018~020만
pak에서 미리 뒤집었더니 선공에서 앱이 또 뒤집어 후공
자세가 됐고, 공격 시작 031과 몸 위치도 어긋났다. 걷기
021~026과 공격·패배도 원본 그대로다. 선행 연출은 손톱이
위로 솟는 017 대신 옆 대기 018을 쓴다.

흑태자(CHR 170/OBS3 1267) 공격 슬롯 12는 효과
OBS3 1273 변이 0/1/2를 15/39/60틱에 스폰하고,
각 변이 내부 1틱에서 소리 2179가 한 번씩 난다.
사용자 지정(2026-12-22)으로 나야트레이는 원본 2179를
2배속으로 줄인 SND/312.snd를 마지막 갈퀴 frame_035가
시작되는 공격 슬롯 12틱에 한 번만 낸다. frame_035는
92x61, 앵커 (-90,-55)로 공격 프레임 중 왼쪽으로 가장
길게 뻗는다. 새 소리는 원본 샘플만 시간축으로 압축한
것이고 다른 소리를 가져오지 않는다.

추가 항목:
  CHR/0509.chr          나야트레이 능력치
  OBS/509.obs           1277 원본 프레임 변환본
  ABL/0901.abl          재굴림
  CardData/chm_509.gif  사용자가 준 얼굴 사진 변환본
  SND/312.snd           흑태자 2179 원본 2배속본

CHR/OBS 번호 509는 기존 dice.pak에 없는 번호다.
SpriteCode 1277을 그대로 쓰면 기존 OBS3/1277.obs
효과와 겹치므로 쓰지 않는다.
소환 수치는 사용자가 정하지 않아 테스트용 160으로 둔다.
이동 3/공격 3/방어 2/지력 1에 재굴림까지 감안해
아슈레이(150)보다 조금 높고 강화병(169)보다 낮게 잡았다.
"""
import argparse
import hashlib
import io
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from add_veramod_awakened import (assert_frame_pixels_equal,
                                   encode_obs, put_cstring,
                                   validate_pcm_wav,
                                   load_pc_frames as _load_pc_frames)  # noqa: E402
from pack_dice import (assert_2x_matches_original,
                       assert_out_path_available,
                       assert_preview_path_available,  # noqa: E402
                       is_same_file, pack, read_4lpk,
                       validate_png)
from sprite_decode import decode_frame, parse_animations, parse_sprites  # noqa: E402

try:
    from PIL import Image, ImageOps
except ImportError as exc:  # pragma: no cover
    raise SystemExit("Pillow가 필요하다: pip install Pillow") from exc

CHAR_ID = 509
ABILITY_ID = 901
NAME = "나야트레이"
SUMMON_POINT = 160
GAUGE_CAP = 50
# 흑태자 효과 OBS3 1273 변이 내부 소리 원본과,
# 그 샘플을 2배속으로 압축한 나야트레이 전용 소리.
SOURCE_ATTACK_SOUND = 2179
ATTACK_SOUND = 312
ATTACK_SOUND_SPEED = 2.0
ATTACK_SOUND_TICKS = (12,)

# 슬롯: (프레임 단계 [(원본 프레임, 틱)], 효과, 소리).
# 효과는 (시작, 길이, OBS ID, 변이, dx, dy),
# 소리는 (시작, 길이, ID)다.
# 0~2 대기 뒤/옆/앞, 3~5 이동 뒤/옆/앞,
# 6~8 패배 뒤/옆/앞, 9~11 상태이상 뒤/옆/앞,
# 12 공격, 13 선행 연출, 14~16 어빌리티/승리다.
SLOTS = [
    # 0 대기 뒤: 000, 001, 002, 001 반복.
    ([(0, 6), (1, 6), (2, 6), (1, 6)], [], []),
    # 1 대기 옆: 사용자 지정 018, 019, 020, 019, 018 반복.
    ([(18, 6), (19, 6), (20, 6), (19, 6)], [], []),
    # 2 대기 앞: 사용자 지정 036, 037, 038, 037, 036 반복.
    ([(36, 6), (37, 6), (38, 6), (37, 6)], [], []),
    # 3 이동 뒤.
    ([(frame, 5) for frame in range(3, 9)], [], []),
    # 4 이동 옆. 027은 고개를 푹 숙이는 자세라 빼고
    # 021~026만 반복한다.
    ([(frame, 5) for frame in range(21, 27)], [], []),
    # 5 이동 앞.
    ([(frame, 5) for frame in range(39, 45)], [], []),
    # 6 패배 뒤·8 패배 앞은 사용자 지시로 삭제(빈 슬롯).
    ([], [], []),
    # 7 패배 옆만 frame_027. 원본은 오른쪽 전투용이고
    # 왼쪽 전투에서는 앱이 거울상으로 뒤집는다. 원본
    # 패배 구체 OBS 1112 변이 1(15틱, 소리 2124 포함)을
    # 체스맨에도 그대로 붙인다. dx/dy는 원본 체스맨
    # 슬롯 7에서 가장 흔한 값(-4,-30)이다.
    ([(27, 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([], [], []),
    # 9~11 상태이상. 저주 코어 1114를 함께 둔다.
    ([(0, 36)], [(0, 35, 1114, 0, -27, -55)], []),
    ([(18, 36)], [(0, 35, 1114, 0, -27, -55)], []),
    ([(36, 36)], [(0, 35, 1114, 0, -2, -45)], []),
    # 12 공격: 사용자 지정 frame_031~035 한 번만.
    # 찌르기 035를 길게 유지하고, 마지막 갈퀴를
    # 내미는 035 시작 12틱에만 흑태자 소리 2배속본을
    # 한 번 낸다.
    ([(31, 3), (32, 4), (33, 2), (34, 3), (35, 15)],
     [], [(tick, 14, ATTACK_SOUND)
          for tick in ATTACK_SOUND_TICKS]),
    # 13 선행 연출: 옆 대기 018 + 작은 빛 1099 변이 1.
    # 017은 손톱이 위로 솟아 찌르기가 위로 나가는
    # 것처럼 보여 쓰지 않는다.
    ([(18, 24)], [(3, 10, 1099, 1, -20, -60)], []),
    # 14 어빌리티: 앞 특수 동작 + 별빛 1118(원본 슬롯 14만
    # 1118이 있고 15·16에는 없다. 41회차).
    # 15·16 복합/승리: 별빛 없이 앞 특수 동작만.
    ([(frame, 3) for frame in
      (46, 47, 48, 49, 50, 51, 50, 49, 48, 47)],
     [(3, 27, 1118, 0, -1, -110)], []),
    ([(frame, 3) for frame in
      (46, 47, 48, 49, 50, 51, 50, 49, 48, 47)],
     [], []),
    ([(frame, 3) for frame in
      (46, 47, 48, 49, 50, 51, 50, 49, 48, 47)],
     [], []),
]


def load_pc_frames(path):
    """PC게임 OBS 1277 메인 스프라이트 프레임(57개)을 읽는다.

    컨테이너 구조와 범위 검증은 add_veramod_awakened의
    공용 로더와 같다(64회차). 반환값은 프레임 ID ->
    (이미지, 앵커X, 앵커Y)다.
    """
    return _load_pc_frames(path, 57, 56)


# 거울상 변환하는 프레임은 없다. 원본 018~020은 후공
# 자세이고 앱이 선공만 뒤집으므로, pak에서 미리 뒤집으면
# 선공이 후공 자세로 나온다(2026-12-22 실기기 사진).
MIRRORED_FRAMES = set()


# 어빌리티/승리(046~051)는 원본 프레임 바닥 오프셋이
# 옆 대기(+9)보다 아래라 발이 가라앉는다. 앵커 Y만
# 조정해 바닥을 +9에 맞춘다(그림 자체는 원본).
BOTTOM_NORMALIZED_FRAMES = {46, 47, 48, 49, 50, 51}


def converted_frame(source_frames, frame_id):
    image, anchor_x, anchor_y = source_frames[frame_id]
    if frame_id in MIRRORED_FRAMES:
        image = image.transpose(Image.FLIP_LEFT_RIGHT)
        anchor_x = -anchor_x - image.width
    if frame_id in BOTTOM_NORMALIZED_FRAMES:
        anchor_y = 9 - image.height
    return image, anchor_x, anchor_y


def build_obs(source_frames):
    """선택한 원본 프레임만 주사위 OBS 형식으로 바꾼다."""
    selected = []
    index_of = {}
    for steps, _, _ in SLOTS:
        for frame_id, _ in steps:
            if frame_id not in index_of:
                index_of[frame_id] = len(selected)
                selected.append(frame_id)
    frames = [converted_frame(source_frames, frame_id)
              for frame_id in selected]
    slot_steps = []
    slots = []
    for steps, effects, sounds in SLOTS:
        converted = []
        tick = 0
        for frame_id, duration in steps:
            converted.append((tick, duration, index_of[frame_id]))
            tick += duration
        slot_steps.append(converted)
        # 빈 슬롯은 원본 규격대로 총 틱 -1로 적는다.
        slots.append((None, None, tick if steps else -1,
                      None, effects, sounds))
    # 현재 pak OBS/509는 슬롯 14 이펙트 레코드가
    # 맨 뒤에 있다. 재현 지문이 같도록 그 순서를
    # 고정한다(197-11).
    obs, color_count = encode_obs(
        frames, slot_steps, slots, effect_last_slots={14})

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
    # 사용자 지정 대기 반복과 공격 구간을 고정한다.
    assert [selected[s[2]] for s in slot_steps[1]] == [18, 19, 20, 19]
    assert [selected[s[2]] for s in slot_steps[2]] == [36, 37, 38, 37]
    # 옆 걷기에 고개 숙이는 027이 섞이면 안 된다.
    assert [selected[s[2]] for s in slot_steps[4]] == \
        list(range(21, 27))
    assert [selected[s[2]] for s in slot_steps[12]] == \
        list(range(31, 36))
    # 패배는 옆 frame_027만 남기고 뒤(6)·앞(8)은
    # 빈 슬롯이다. 구체 번쩍임은 원본 OBS 1112 변이 1.
    assert slot_steps[6] == [] and slot_steps[8] == []
    assert animations[6].total_ticks == -1
    assert animations[8].total_ticks == -1
    assert [selected[s[2]] for s in slot_steps[7]] == [27]
    defeat_effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
                      for r in animations[7].records
                      if r[2] == 2]
    assert defeat_effects == [(0, 15, 1112, 1, -4, -30)], \
        defeat_effects
    attack_sounds = [(r[0], r[1], r[3])
                     for r in animations[12].records if r[2] == 1]
    assert attack_sounds == [
        (tick, 14, ATTACK_SOUND)
        for tick in ATTACK_SOUND_TICKS], attack_sounds
    for index, frame_id in enumerate(selected):
        image, anchor_x, anchor_y = converted_frame(
            source_frames, frame_id)
        frame = sprites[0].frames[index]
        assert (frame.width, frame.height) == image.size
        assert (frame.anchor_x, frame.anchor_y) == \
            (anchor_x, anchor_y)
        rgba = decode_frame(frame, sprites[0].palette)
        # 알파 위치만이 아니라 색상까지 대조한다(93회차).
        assert_frame_pixels_equal(rgba, image, frame_id)
    return obs, len(selected), color_count


def build_fast_attack_sound(items):
    """흑태자 원본 2179 샘플을 2배속 WAV로 압축한다.

    입력 WAV는 베라모드 validate_pcm_wav와 같은 기준으로
    검증한다(66회차). 청크 길이·RIFF 크기·중복 fmt/data·
    샘플레이트·홀수 PCM을 통과시키지 않는다.
    """
    source = validate_pcm_wav(
        items[f"SND2/{SOURCE_ATTACK_SOUND}.snd"],
        f"SND2/{SOURCE_ATTACK_SOUND}.snd")
    fmt = None
    pcm = None
    pos = 12
    while pos + 8 <= len(source):
        chunk = source[pos:pos + 4]
        size = struct.unpack_from("<I", source, pos + 4)[0]
        body = source[pos + 8:pos + 8 + size]
        assert len(body) == size, chunk
        if chunk == b"fmt ":
            assert fmt is None and size >= 16, chunk
            fmt = struct.unpack_from("<HHIIHH", body, 0)
        elif chunk == b"data":
            assert fmt is not None and pcm is None, chunk
            pcm = body
        pos += 8 + size + (size & 1)
    assert pos == len(source), pos
    assert fmt is not None and pcm
    audio_format, channels, rate, _, _, bits = fmt
    assert (audio_format, channels, bits) == (1, 1, 16), fmt
    # 저역 차단 5kHz는 원본 22050Hz 전제다(127회차).
    assert rate == 22050, fmt
    assert len(pcm) % 2 == 0, len(pcm)
    samples = struct.unpack(f"<{len(pcm) // 2}h", pcm)
    # 2배속 데시메이션 전에 저역 통과를 건다(88회차).
    # 원본 22050Hz의 5512.5Hz 초과 성분이 접혀 앨리어싱이
    # 되던 것을 막는다. 창함수 sinc FIR(63탭, 차단
    # 5000Hz)이며 원본 샘플만 필터링한다.
    import math
    taps = 63
    cutoff = 5000.0 / rate  # cycles/sample
    kernel = []
    for i in range(taps):
        x = i - (taps - 1) / 2
        sinc = 1.0 if x == 0 else (
            math.sin(2 * math.pi * cutoff * x)
            / (math.pi * x))
        window = 0.54 - 0.46 * math.cos(
            2 * math.pi * i / (taps - 1))
        kernel.append(2 * cutoff * sinc * window)
    gain = sum(kernel)
    kernel = [value / gain for value in kernel]
    filtered = []
    half = taps // 2
    for index in range(len(samples)):
        total = 0.0
        for tap, coef in enumerate(kernel):
            source_index = index + tap - half
            if 0 <= source_index < len(samples):
                total += samples[source_index] * coef
        filtered.append(total)
    out_count = round(len(samples) / ATTACK_SOUND_SPEED)
    out = []
    for index in range(out_count):
        at = index * ATTACK_SOUND_SPEED
        low = int(at)
        high = min(low + 1, len(filtered) - 1)
        frac = at - low
        value = round(filtered[low] * (1 - frac)
                      + filtered[high] * frac)
        out.append(max(-32768, min(32767, value)))
    data = struct.pack(f"<{len(out)}h", *out)
    header = struct.pack(
        "<4sI4s4sIHHIIHH4sI",
        b"RIFF", 36 + len(data), b"WAVE", b"fmt ", 16,
        1, channels, rate, rate * channels * 2,
        channels * 2, bits, b"data", len(data))
    return validate_pcm_wav(header + data, "SND/312.snd")


def build_chr(items):
    """기존 베라모드 CHR을 복제해 이름/능력치만 바꾼다."""
    data = bytearray(items["CHR/0136.chr"])
    assert len(data) == 472
    # 복제 원본이 베라모드인지 본다(98회차).
    from dice_parse import parse_chr
    source = parse_chr(bytes(data))
    assert source["name"] == "베라모드" \
        and source["obs_id"] == "1210", source
    assert source["stats"] == \
        [0, 0, 2, 0, 24, 3, 3, 1, 167, 3, 0, 0], source
    put_cstring(data, 196, 64, NAME)
    put_cstring(data, 260, 64, str(CHAR_ID))
    struct.pack_into("<I", data, 388, 1)  # 분류
    # 능력치: [2]방어2 [3]소드(1) [4]재굴림(901)
    # [5]복제 잔존 제거 [6]공격3 [7]이동3(삼각 주사위 3개)
    # [8]소환160(테스트용) [9]지력1.
    stats = {2: 2, 3: 1, 4: ABILITY_ID, 5: 0, 6: 3, 7: 3,
             8: SUMMON_POINT, 9: 1}
    for index, value in stats.items():
        struct.pack_into("<H", data, 448 + index * 2, value)
    # 어빌리티 타일 성공 눈: 지력1 원본은 전부 1개뿐이라
    # 베라모드 복제 마스크(1·5·6눈)를 1눈만 남긴다.
    for eye in range(6):
        struct.pack_into("<I", data, 392 + eye * 4,
                         1 if eye == 0 else 0)
    return bytes(data)


def build_abl(items):
    """GS ABL을 복제해 재굴림으로 바꾼다."""
    # 짧은 ABL에서 struct.error가 아니라 assert로 멈추고
    # 복제 원본이 GS인지 본다(98회차).
    assert len(items["ABL/0056.abl"]) == 344
    from dice_parse import parse_abl
    source_abl = parse_abl(items["ABL/0056.abl"])
    assert source_abl["name"] == "GS" \
        and source_abl["id"] == 56 \
        and source_abl["gauge_cap"] == 74, source_abl
    data = bytearray(items["ABL/0056.abl"])
    struct.pack_into("<I", data, 252, GAUGE_CAP)
    struct.pack_into("<I", data, 256, ABILITY_ID)
    put_cstring(data, 260, 64, "재굴림")
    # GS 꼬리 필드 잔존 제거. 지속값과 미확인 필드도
    # 명시한다(133회차): 재굴림 지속 2, @328은 0.
    struct.pack_into("<H", data, 324, 2)
    struct.pack_into("<H", data, 326, 0)
    struct.pack_into("<H", data, 328, 0)
    struct.pack_into("<H", data, 330, 0)
    struct.pack_into("<I", data, 332, 0)
    return bytes(data)


def build_portrait(face_path):
    """준 얼굴 사진을 기존 초상 크기 56x69 GIF로 바꾼다."""
    # EXIF 회전을 먼저 반영해야 사진이 옆으로 잘리지 않는다
    # (62회차).
    with Image.open(face_path) as opened:
        # 애니메이션 입력은 첫 프레임만 조용히 쓰지 않고
        # 거부한다(94회차).
        assert getattr(opened, "n_frames", 1) == 1, \
            "얼굴 사진은 단일 프레임이어야 함"
        # 거대 사진이 수 GB를 할당하지 않게 픽셀 상한을
        # 둔다(127회차).
        assert opened.width * opened.height \
            <= 64_000_000, opened.size
        transposed = ImageOps.exif_transpose(opened)
        # 알파를 버리고 RGB로 바꾸면 투명 픽셀 색이 그대로
        # 나온다. 흰 배경에 합성한다(94회차).
        rgba = transposed.convert("RGBA")
        background = Image.new(
            "RGBA", rgba.size, (255, 255, 255, 255))
        background.alpha_composite(rgba)
        image = background.convert("RGB")
    # 56:69 비율로 가운데를 잘라 얼굴이 찌그러지지 않게 한다.
    target_ratio = 56 / 69
    width, height = image.size
    if width / height > target_ratio:
        crop_width = round(height * target_ratio)
        left = (width - crop_width) // 2
        image = image.crop((left, 0, left + crop_width, height))
    else:
        crop_height = round(width / target_ratio)
        top = (height - crop_height) // 2
        image = image.crop((0, top, width, top + crop_height))
    image = image.resize((56, 69), Image.LANCZOS)
    out = io.BytesIO()
    image.convert("P", palette=Image.ADAPTIVE, colors=256) \
        .save(out, format="GIF")
    return out.getvalue()


def drop_stale_portrait2x(items, portrait_gif):
    """새 1배 초상과 어긋난 옛 CHM2X 2배본을 지운다.

    앱은 CHM2X PNG를 먼저 읽으므로 얼굴을 바꿔
    재실행해도 옛 2배본이 남으면 화면에 옛 얼굴이
    나온다(177회차 15번). 내용이 새 초상과 맞으면
    (Waifu2x본) 그대로 두고, 어긋나면 지워 GIF
    폴백으로 새 얼굴이 나오게 한다.
    """
    entry = f"CHM2X/chm_{CHAR_ID}.png"
    if entry not in items:
        return False
    try:
        validate_png(items[entry], (112, 138))
        assert_2x_matches_original(
            items[entry],
            Image.open(io.BytesIO(portrait_gif)).convert("RGBA"),
            entry)
    except AssertionError:
        del items[entry]
        return True
    return False


def find_custom_file(*relative_paths):
    here = Path(__file__).resolve().parent
    candidates = []
    for relative in relative_paths:
        candidates += [
            here / relative,
            Path.home() / "workspace" / relative,
        ]
    for candidate in candidates:
        # 디렉터리를 파일로 채택하지 않는다(127회차).
        if candidate.is_file():
            return candidate
    raise SystemExit(f"파일을 찾지 못했다: {candidates}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--obs", help="1277.obs 원본 경로")
    parser.add_argument("--face", help="얼굴 사진 경로")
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

    obs_path = Path(args.obs) if args.obs else find_custom_file(
        "../ios-port/custom/nayatrei/1277.obs",
        "games/4leaf/ios-port/custom/nayatrei/1277.obs")
    # 얼굴도 커스텀 보관 폴더를 먼저 찾는다(189-11).
    # 보관 사본이 생기면 미디어 라이브러리 정리와
    # 무관하게 재현된다.
    face_path = Path(args.face) if args.face else find_custom_file(
        "../ios-port/custom/nayatrei/face.png",
        "games/4leaf/ios-port/custom/nayatrei/face.png",
        "user/media_library/image/image-dfe48b53.png")
    # 출력(out·preview)이 입력 원본(obs·얼굴·pak)을
    # 덮지 않게 검사하고, pak까지 읽어 전부 만든 뒤에야
    # 미리보기를 쓴다(68회차). --pak과 --out 제자리
    # 갱신은 허용한다.
    for output in (args.out, args.preview):
        if not output:
            continue
        resolved = Path(output).resolve()
        for input_path in (obs_path, face_path):
            # 하드링크 미리보기도 원본을 덮는다(94회차).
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
        # 기존 파일 미리보기는 덮지 않는다(134회차 14번).
        assert_preview_path_available(args.preview)
    source_frames = load_pc_frames(obs_path)
    obs, frame_count, color_count = build_obs(source_frames)
    items = read_4lpk(Path(args.pak))
    items[f"CHR/{CHAR_ID:04d}.chr"] = build_chr(items)
    items[f"OBS/{CHAR_ID}.obs"] = obs
    items[f"ABL/{ABILITY_ID:04d}.abl"] = build_abl(items)
    portrait = build_portrait(face_path)
    items[f"CardData/chm_{CHAR_ID}.gif"] = portrait
    if drop_stale_portrait2x(items, portrait):
        print(f"CHM2X/chm_{CHAR_ID}.png: 새 초상과 어긋난 "
              "옛 2배본 제거 (GIF 폴백 사용)")
    items[f"SND/{ATTACK_SOUND}.snd"] = \
        build_fast_attack_sound(items)
    items = dict(sorted(items.items()))
    total = pack(items, Path(args.out))
    assert read_4lpk(Path(args.out)) == items
    if args.preview:
        # pak 포장 성공 뒤에만 미리보기를 쓴다(105회차).
        picks = [36, 18, 0, 24, 32, 35, 27, 50]
        sheet = Image.new("RGBA", (130 * len(picks), 150),
                          (105, 112, 120, 255))
        for i, frame_id in enumerate(picks):
            image, anchor_x, anchor_y = converted_frame(
                source_frames, frame_id)
            sheet.alpha_composite(
                image, (i * 130 + 65 + anchor_x, 140 + anchor_y))
        sheet.convert("RGB").save(args.preview)
    digest = hashlib.md5(Path(args.out).read_bytes()).hexdigest()
    print(f"{args.out}: {len(items)} entries, {total} bytes, "
          f"md5 {digest}")
    print(f"OBS/{CHAR_ID}.obs: {len(obs)} bytes, "
          f"{frame_count} frames, {color_count} colors")
    return 0


if __name__ == "__main__":
    sys.exit(main())
