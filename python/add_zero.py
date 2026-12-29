#!/usr/bin/env python3
"""제로를 dice.pak에 커스텀 체스맨으로 추가한다.

원작 주사위의 잔영에는 없는 캐릭터다. 사용자가 준
zero.zip(normal 기본 5장, move r05/r06 이동 14장,
attack 00~31 3타+frames.csv ms+시트 json, win 왼쪽
기준 승리 7장, dash 5장+frames.csv, lose 1장),
attack_effect.wav, dash.wav, 초상 normal.png
56x69·2배본 112x138만 쓴다. 새로 그린 그림은 없다.
zip 안 attack effect.wav·dash.wav는 따로 준
attack_effect.wav·dash.wav와 바이트 단위로 같아야 한다.

사용자 지정: 이름 제로, CHR 514, OBS 514, ABL 903,
속성 소드, 이동 세모 주사위 2개, 공격 4, 방어 3,
지력 1, 소환 185, 어빌리티 주사위 합 +6.
지속·게이지는 살라딘2와 동일하게 둔다. 원본
살라딘2(CHR 137)의 어빌리티는 ABL 0030 순간이동으로
게이지 최대치 55라 그 값을 쓰고, 지속은 순간이동이
0턴이라 상대 주사위-6과 같은 2턴으로 둔다
(build_abl이 입력 pak 원본과 대조한다). 엔진 구현은
이 도구 범위 밖이다.

방향: 이미지를 직접 확인했다. normal은 정면 3/4,
move·attack·dash는 머리카락이 왼쪽으로 trailing하고
얼굴·칼이 오른쪽을 보는 오른쪽 옆모습, lose는 정면,
win은 머리카락이 오른쪽에 있고 몸이 왼쪽/뒤를 향해
도는 왼쪽 기준이다. 주사위 OBS 옆모습 규약은 왼쪽이고
앱이 왼쪽 진영만 거울상으로 뒤집으므로, 옆 슬롯인
대기 옆(1)·이동 옆(4)·패배 옆(7)·상태이상 옆(10)·
공격(12)·선행(13)만 거울상으로 넣어 왼쪽을 보게 한다.
대기 뒤/앞(0·2), 이동 뒤/앞(3·5, 위아래도 move
그대로), 패배 뒤/앞(6·8), 상태이상 뒤/앞(9·11),
어빌리티/승리(14~16, win은 왼쪽 기준이라 뒤집지
않음)는 원본 그대로 넣는다.

크기: 원본 프레임 높이 44~55px로 일반 체스맨
65~85px보다 작아(2026-12-27 실기기 스크린샷에서
상대보다 확연히 작았다) 전 슬롯을 1.5배로 키운다.
기본 자세 47px -> 71px로 일반 체스맨 비율이다.
픽셀 아트라 최근접 이웃으로 확대한다.

앵커: attack은 시트 json cell 129x72, anchor [49,40]
의 x만 1.5배로 쓰고, y는 발밑(셀 y=64)이 나머지
슬롯과 같은 +9에 오게 잡는다(앵커 -74,-87,
거울상 -120,-87). dash도 anchor (32,22)의 x만
1.5배로 쓰고 발밑(셀 y=47)을 +9에 맞춘다
(앵커 -48,-62, 거울상 -41,-62). 나머지는 가로
중심, 발밑 +9다.

슬롯 구성:
  0~2 대기 뒤/옆/앞 normal 5장 반복(총 24틱)
  3~5 이동 뒤/옆/앞 move 14장(각 2틱, 총 28틱)
  6~8 패배 뒤/옆/앞 lose 1장(36틱)
        + 패배 구체 1112 변이 1
  9~11 상태이상 뒤/옆/앞 normal 5장(총 36틱)
        + 저주 코어 1114
  12 공격 attack 00~31, frames.csv ms를 누적
     환산하되 GIF 속도보다 1.5배 빠르게(1타 0~6,
     2타 7~12, 3타 13~25, sheathe 26~31, 총 34틱)
  13 선행 normal 5장 + 작은 빛 1099 변이 1
  14~16 어빌리티/승리 win 7장(각 4틱, 총 28틱)
      슬롯 14·16은 r22_06 시작(20틱)에 승리 소리 319
      (어빌리티 슬롯 15에는 넣지 않는다)
  17 dash 5장(각 2틱, 총 10틱) + 소리 318

소리:
  SND/315.snd  1&2 attack.wav(1타·2타 보이스)
  SND/316.snd  3 attack.wav(3타 보이스)
  SND/317.snd  attack_effect.wav(1·2·3타 칼)
  SND/318.snd  dash.wav
  SND/319.snd  KIME.WAV(승리 포즈 r22_06~07, 엄지척)
공격 슬롯 배치는 보이스를 각 타 시작 프레임
(0·7·13번, 틱 0·7·13)에 둔다. 칼 소리는
1·2타 보이스와 같은 틱(0·7)에, 3타는 큰
초승달 궤적이 실제로 뻗는 16번 프레임 시작
(틱 16)에 둔다(2026-12-27 사용자 지시). 소리 레코드 길이는 실제 WAV
길이를 30fps 틱으로 올림한 값이다.

dash: 표준 슬롯 0~16 뒤 슬롯 17에 dash 5장
(각 50ms=2틱, 총 10틱, 거울상)과 소리 318을 넣는다.
앱은 끊긴 발판 페이드 때 제로만 슬롯 17을 쓴다.

추가 항목:
  CHR/0514.chr          제로 능력치
  OBS/514.obs           스프라이트 변환본
  ABL/0903.abl          주사위+6
  CardData/chm_514.gif  초상 원본 변환본
  CHM2X/chm_514.png     초상 2배본
  SND/315.snd           1타·2타 보이스
  SND/316.snd           3타 보이스
  SND/317.snd           1·2·3타 칼 효과음
  SND/318.snd           dash 효과음
  SND/319.snd           승리 포즈 효과음(KIME.WAV 변환본)
"""
import argparse
import csv
import hashlib
import io
import json
import math
import struct
import sys
import wave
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

CHAR_ID = 514
ABILITY_ID = 903
NAME = "제로"
ABILITY_NAME = "주사위+6"
SUMMON_POINT = 185
# 게이지는 살라딘2 원본 ABL 0030(순간이동)과 같은
# 55다. 지속은 순간이동이 0턴이라 가져올 값이 없어
# 상대 주사위-6과 같은 2턴으로 둔다(엔진과 동일).
GAUGE_CAP = 55
DURATION_TURNS = 2
# 이동·대기·패배·승리 발밑 오프셋. 기존 커스텀 기준이다.
BOTTOM = 9
# 일반 체스맨 비율로 키우는 배율(위 크기 설명 참고).
SCALE = 1.5


def scaled(value):
    # 0.5는 올린다(round의 은행가 반올림 방지).
    return int(value * SCALE + 0.5)

# 소리 ID와 원본 WAV 정체성(크기, 샘플레이트).
# 전부 PCM 모노 16비트이며 레이트는 파일마다 다르다.
VOICE_12_SOUND = 315
VOICE_3_SOUND = 316
ATTACK_EFFECT_SOUND = 317
DASH_SOUND_ID = 318
WIN_SOUND_ID = 319
SOUND_SPECS = {
    VOICE_12_SOUND: (4820, 11025),
    VOICE_3_SOUND: (9972, 11025),
    ATTACK_EFFECT_SOUND: (25330, 22050),
    DASH_SOUND_ID: (37090, 16000),
    # KIME.WAV(스테레오 8비트 22050Hz 29668샘플)를
    # 모노 16비트로 변환한 크기다. 헤더 44바이트 +
    # 29668*2바이트.
    WIN_SOUND_ID: (59380, 22050),
}
# WAV 실제 길이를 30fps 틱으로 올림한 레코드 길이.
SOUND_TICKS = {
    VOICE_12_SOUND: 6,    # 2128/11025초 = 0.193초
    VOICE_3_SOUND: 13,    # 4704/11025초 = 0.427초
    ATTACK_EFFECT_SOUND: 18,  # 12628/22050초 = 0.573초
    DASH_SOUND_ID: 35,    # 18508/16000초 = 1.157초
    WIN_SOUND_ID: 41,     # 29668/22050초 = 1.345초
}
# 승리 포즈 r22_06은 win 7장 각 4틱 중 여섯째라
# 시작 틱이 20이다. 소리는 그때 한 번만 낸다.
WIN_SOUND_TICK = 20
WIN_SOUNDS = [(WIN_SOUND_TICK, SOUND_TICKS[WIN_SOUND_ID],
               WIN_SOUND_ID)]

NORMAL_KEYS = [f"normal/r02_0{i}" for i in range(5, 10)]
MOVE_KEYS = ([f"move/r05_0{i}" for i in range(3, 9)]
             + [f"move/r06_0{i}" for i in range(1, 9)])
ATTACK_KEYS = [f"attack/{i:02d}" for i in range(32)]
WIN_KEYS = [f"win/r22_0{i}" for i in range(1, 8)]
DASH_KEYS = [f"dash/dash_{i}" for i in range(44, 49)]
LOSE_KEYS = ["lose/r20_01"]
ALL_KEYS = (NORMAL_KEYS + MOVE_KEYS + ATTACK_KEYS
            + WIN_KEYS + DASH_KEYS + LOSE_KEYS)

# 프레임 원본 크기. 치수가 바뀌면 앵커 가정이 깨진다.
FRAME_SIZES = {
    "normal/r02_05": (43, 47), "normal/r02_06": (43, 47),
    "normal/r02_07": (42, 48), "normal/r02_08": (43, 47),
    "normal/r02_09": (43, 47),
    "move/r05_03": (51, 44), "move/r05_04": (50, 45),
    "move/r05_05": (48, 46), "move/r05_06": (46, 47),
    "move/r05_07": (44, 48), "move/r05_08": (40, 48),
    "move/r06_01": (45, 47), "move/r06_02": (49, 45),
    "move/r06_03": (45, 46), "move/r06_04": (50, 47),
    "move/r06_05": (46, 48), "move/r06_06": (43, 49),
    "move/r06_07": (42, 49), "move/r06_08": (45, 48),
    "win/r22_01": (41, 49), "win/r22_02": (33, 52),
    "win/r22_03": (34, 55), "win/r22_04": (37, 53),
    "win/r22_05": (37, 54), "win/r22_06": (41, 54),
    "win/r22_07": (40, 54),
    "lose/r20_01": (44, 50),
}
FRAME_SIZES.update({key: (129, 72) for key in ATTACK_KEYS})
FRAME_SIZES.update({key: (59, 47) for key in DASH_KEYS})
assert set(FRAME_SIZES) == set(ALL_KEYS)

# attack 시트 json 규격과 frames.csv 유지 시간(ms).
ATTACK_CELL = (129, 72)
ATTACK_ANCHOR = (49, 40)
ATTACK_MS = [30, 30, 20, 20, 30, 30, 40,
             30, 30, 30, 40, 30, 40,
             60, 60, 50, 40, 40, 50, 60, 60, 60, 60,
             70, 70, 70,
             60, 50, 50, 50, 50, 300]
# GIF 속도(총 1710ms)의 1.5배로 빠르게 한다
# (2026-12-27 사용자 지시). 누적 ms를 1.5로 나눠
# 30fps 틱으로 환산하면 총 34틱(1133ms)이다.
# 최소 1틱은 유지하므로 앞 구간 프레임은 각
# 1틱씩 그대로이고 유지 구간만 짧아진다.
ATTACK_START_TICKS = [0]
_cum_ms = 0
for _ms in ATTACK_MS[:-1]:
    _cum_ms += _ms
    ATTACK_START_TICKS.append(max(
        ATTACK_START_TICKS[-1] + 1,
        round(_cum_ms * 30 / 1000 / 1.5)))
_total_ticks = max(ATTACK_START_TICKS[-1] + 1,
                   round(sum(ATTACK_MS) * 30 / 1000 / 1.5))
ATTACK_TICKS = [
    (ATTACK_START_TICKS[i + 1]
     if i + 1 < len(ATTACK_START_TICKS) else _total_ticks)
    - ATTACK_START_TICKS[i]
    for i in range(len(ATTACK_MS))]
assert ATTACK_TICKS == [1] * 31 + [3]
assert _total_ticks == 34
# 타 구간 시작 프레임과 틱: 1타 0번, 2타 7번, 3타 13번.
ATTACK_SEGMENT_STARTS = (0, 7, 13, 26)
assert [ATTACK_START_TICKS[i]
        for i in ATTACK_SEGMENT_STARTS] == [0, 7, 13, 26]
# 3타 칼 소리는 큰 궤적이 뻗는 16번 프레임 시작이다.
ATTACK_EFFECT_TICK = ATTACK_START_TICKS[16]
assert ATTACK_EFFECT_TICK == 16
# 칼 소리는 1·2타 보이스와 같은 틱에, 3타는
# ATTACK_EFFECT_TICK(16틱)에 둔다.
ATTACK_SOUNDS = [
    (ATTACK_START_TICKS[0], SOUND_TICKS[VOICE_12_SOUND],
     VOICE_12_SOUND),
    (ATTACK_START_TICKS[0],
     SOUND_TICKS[ATTACK_EFFECT_SOUND],
     ATTACK_EFFECT_SOUND),
    (ATTACK_START_TICKS[7], SOUND_TICKS[VOICE_12_SOUND],
     VOICE_12_SOUND),
    (ATTACK_START_TICKS[7],
     SOUND_TICKS[ATTACK_EFFECT_SOUND],
     ATTACK_EFFECT_SOUND),
    (ATTACK_START_TICKS[13], SOUND_TICKS[VOICE_3_SOUND],
     VOICE_3_SOUND),
    (ATTACK_EFFECT_TICK, SOUND_TICKS[ATTACK_EFFECT_SOUND],
     ATTACK_EFFECT_SOUND),
]
assert ATTACK_SOUNDS == [(0, 6, 315), (0, 18, 317),
                         (7, 6, 315), (7, 18, 317),
                         (13, 13, 316), (16, 18, 317)]

# dash frames.csv 규격. OBS 슬롯 17에 넣는다.
DASH_ANCHOR = (32, 22)
DASH_MS = [50, 50, 50, 50, 50]
DASH_TICKS = [max(1, round(ms * 30 / 1000)) for ms in DASH_MS]
assert DASH_TICKS == [2, 2, 2, 2, 2]
DASH_TOTAL_TICKS = sum(DASH_TICKS)
# dash는 표준 0~16 뒤 슬롯 17이다. 앱이 끊긴 발판
# 페이드 때 제로만 이 슬롯을 쓴다.
DASH_SLOT = 17

NORMAL_TICKS = [5, 5, 5, 5, 4]
STATUS_TICKS = [8, 7, 7, 7, 7]
assert sum(NORMAL_TICKS) == 24
assert sum(STATUS_TICKS) == 36

# 슬롯 단계: (프레임 키, 틱). 거울상 여부는
# MIRRORED_SLOTS로 정한다.
SLOTS = [
    ([(key, tick) for key, tick in zip(NORMAL_KEYS, NORMAL_TICKS)],
     [], []),
    ([(key, tick) for key, tick in zip(NORMAL_KEYS, NORMAL_TICKS)],
     [], []),
    ([(key, tick) for key, tick in zip(NORMAL_KEYS, NORMAL_TICKS)],
     [], []),
    ([(key, 2) for key in MOVE_KEYS], [], []),
    ([(key, 2) for key in MOVE_KEYS], [], []),
    ([(key, 2) for key in MOVE_KEYS], [], []),
    ([(LOSE_KEYS[0], 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(LOSE_KEYS[0], 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(LOSE_KEYS[0], 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(key, tick) for key, tick in zip(NORMAL_KEYS, STATUS_TICKS)],
     [(0, 35, 1114, 0, -20, -48)], []),
    ([(key, tick) for key, tick in zip(NORMAL_KEYS, STATUS_TICKS)],
     [(0, 35, 1114, 0, -20, -48)], []),
    ([(key, tick) for key, tick in zip(NORMAL_KEYS, STATUS_TICKS)],
     [(0, 35, 1114, 0, -2, -42)], []),
    ([(key, tick) for key, tick in zip(ATTACK_KEYS, ATTACK_TICKS)],
     [], ATTACK_SOUNDS),
    ([(key, tick) for key, tick in zip(NORMAL_KEYS, NORMAL_TICKS)],
     [(3, 10, 1099, 1, -18, -54)], []),
    ([(key, 4) for key in WIN_KEYS], [], WIN_SOUNDS),
    ([(key, 4) for key in WIN_KEYS], [], []),
    ([(key, 4) for key in WIN_KEYS], [], WIN_SOUNDS),
    ([(key, tick) for key, tick in zip(DASH_KEYS, DASH_TICKS)],
     [], [(0, SOUND_TICKS[DASH_SOUND_ID], DASH_SOUND_ID)]),
]
SLOT_TOTALS = [24, 24, 24, 28, 28, 28, 36, 36, 36,
               36, 36, 36, 34, 24, 28, 28, 28, 10]
assert [sum(tick for _, tick in steps)
        for steps, _, _ in SLOTS] == SLOT_TOTALS

# 오른쪽을 보는 원본을 왼쪽 규약으로 뒤집는 옆 슬롯.
# win(14~16)은 왼쪽 기준이라 뒤집지 않는다.
MIRRORED_SLOTS = {1, 4, 7, 10, 12, 13, 17}


def validate_wav(data, label, sound_id):
    """PCM 모노 16비트 WAV인지와 정체성을 검증한다."""
    expected_size, expected_rate = SOUND_SPECS[sound_id]
    assert len(data) == expected_size, \
        (label, len(data), expected_size)
    assert data[:4] == b"RIFF" and data[8:12] == b"WAVE", label
    assert struct.unpack_from("<I", data, 4)[0] + 8 \
        in (len(data), len(data) + 1), label
    fmt = None
    pcm = None
    pos = 12
    while pos + 8 <= len(data):
        chunk = data[pos:pos + 4]
        size = struct.unpack_from("<I", data, pos + 4)[0]
        body = data[pos + 8:pos + 8 + size]
        assert len(body) == size, (label, chunk)
        if chunk == b"fmt ":
            assert fmt is None and pcm is None, label
            assert size >= 16, label
            if size > 16:
                assert size >= 18, label
                assert struct.unpack_from(
                    "<H", body, 16)[0] == size - 18, label
            fmt = struct.unpack_from("<HHIIHH", body, 0)
        elif chunk == b"data":
            assert fmt is not None and pcm is None, label
            pcm = body
        pos += 8 + size + (size & 1)
    assert pos in (len(data), len(data) + 1), label
    assert fmt is not None and pcm, label
    audio_format, channels, rate, byte_rate, align, bits = fmt
    assert (audio_format, channels, bits) == (1, 1, 16), \
        (label, fmt)
    assert rate == expected_rate, (label, rate)
    assert align == 2 and byte_rate == rate * 2, (label, fmt)
    assert len(pcm) % align == 0, label
    # 레코드 길이 상수와 실제 샘플 수가 맞아야 한다.
    samples = len(pcm) // align
    assert math.ceil(samples * 30 / rate) \
        == SOUND_TICKS[sound_id], (label, samples, rate)
    return data


def build_win_sound(data, attack_data):
    """KIME.WAV를 모노 16비트로 바꾸고 칼 소리 크기에 맞춘다.

    원본은 스테레오 8비트 22050Hz다. 두 채널을 평균해
    모노로 만들고, RMS가 제로 칼 효과음(SND/317)과
    같아지게 게인을 건다(2026-12-29 사용자 지시:
    사운드가 너무 클지 모르니 칼 효과음 크기에 맞춤).
    피크가 0.97을 넘으면 그만큼만 더 줄인다.
    """
    with wave.open(io.BytesIO(data)) as source:
        assert (source.getnchannels(), source.getsampwidth(),
                source.getframerate()) == (2, 1, 22050), \
            source.getparams()
        frames = source.readframes(source.getnframes())
        assert source.getnframes() == 29668
    mono = [((frames[i] - 128) + (frames[i + 1] - 128))
            / 256.0 for i in range(0, len(frames), 2)]
    with wave.open(io.BytesIO(attack_data)) as attack:
        assert (attack.getnchannels(),
                attack.getsampwidth()) == (1, 2)
        attack_frames = attack.readframes(
            attack.getnframes())
    attack_samples = struct.unpack(
        f"<{len(attack_frames) // 2}h", attack_frames)
    def rms(values):
        return math.sqrt(
            sum(v * v for v in values) / len(values))
    gain = (rms(attack_samples) / 32768.0) / rms(mono)
    peak = max(abs(v) for v in mono) * gain
    if peak > 0.97:
        gain *= 0.97 / peak
    pcm = struct.pack(
        f"<{len(mono)}h",
        *[max(-32768, min(32767, round(v * gain * 32768)))
          for v in mono])
    out = io.BytesIO()
    with wave.open(out, "wb") as target:
        target.setnchannels(1)
        target.setsampwidth(2)
        target.setframerate(22050)
        target.writeframes(pcm)
    converted = out.getvalue()
    # 변환본 규격(크기·레이트·틱)을 고정한다.
    validate_wav(converted, "SND/319.snd", WIN_SOUND_ID)
    return converted


def load_zip(zip_path):
    """zero.zip에서 프레임·소리를 읽고 규격을 검증한다.

    반환값은 프레임 키 -> RGBA 이미지,
    소리 ID -> WAV 바이트다. 알 수 없는 항목,
    중복, 크기·앵커·ms 규격 이탈은 assert로 멈춘다.
    """
    frames = {}
    sounds = {}
    attack_csv = attack_json = dash_csv = None
    expected_entries = (
        {f"{key}.png" for key in ALL_KEYS}
        | {"attack/frames.csv",
           "attack/zero_triple_slash_sheet.json",
           "dash/frames.csv",
           "1&2 attack.wav", "3 attack.wav",
           "attack effect.wav", "dash.wav",
           "zero_triple_slash_end.gif"})
    sound_entries = {
        "1&2 attack.wav": VOICE_12_SOUND,
        "3 attack.wav": VOICE_3_SOUND,
        "attack effect.wav": ATTACK_EFFECT_SOUND,
        "dash.wav": DASH_SOUND_ID,
    }
    with zipfile.ZipFile(zip_path) as archive:
        check_zip_limits(archive)
        seen = set()
        for info in archive.infolist():
            if info.is_dir():
                continue
            assert info.filename not in seen, info.filename
            seen.add(info.filename)
            assert info.filename in expected_entries, \
                f"zero.zip 알 수 없는 항목: {info.filename}"
            data = read_zip_entry(archive, info.filename)
            if info.filename.endswith(".png"):
                key = info.filename[:-4]
                with Image.open(io.BytesIO(data)) as opened:
                    assert opened.format == "PNG", \
                        (key, opened.format)
                    assert getattr(opened, "n_frames", 1) == 1
                    assert opened.size == FRAME_SIZES[key], \
                        (key, opened.size)
                    frames[key] = opened.convert("RGBA")
            elif info.filename in sound_entries:
                sound_id = sound_entries[info.filename]
                sounds[sound_id] = validate_wav(
                    data, info.filename, sound_id)
            elif info.filename == "attack/frames.csv":
                attack_csv = data.decode("utf-8")
            elif info.filename == \
                    "attack/zero_triple_slash_sheet.json":
                attack_json = json.loads(data.decode("utf-8"))
            elif info.filename == "dash/frames.csv":
                dash_csv = data.decode("utf-8")
            # zero_triple_slash_end.gif는 미리보기라 쓰지 않는다.
        assert seen == expected_entries, \
            sorted(seen ^ expected_entries)
    assert set(frames) == set(ALL_KEYS)
    assert set(sounds) == set(SOUND_SPECS) - {WIN_SOUND_ID}
    for key, image in frames.items():
        bbox = image.getchannel("A").getbbox()
        assert bbox is not None, key
        if key in ATTACK_KEYS or key in DASH_KEYS:
            # 셀 안에 투명 여백이 있는 규격이다.
            assert 0 <= bbox[0] < bbox[2] <= image.width, key
            assert 0 <= bbox[1] < bbox[3] <= image.height, key
        else:
            # 딱 잘린 프레임이어야 가로 중심·발밑이 맞는다.
            assert bbox == (0, 0, image.width, image.height), \
                (key, bbox)
    # attack csv/json의 ms·cell·anchor가 상수와 같아야 한다.
    rows = list(csv.DictReader(io.StringIO(attack_csv)))
    assert len(rows) == 32, len(rows)
    assert [int(row["ms"]) for row in rows] == ATTACK_MS
    assert attack_json["cell"] == list(ATTACK_CELL), attack_json
    assert attack_json["anchor"] == list(ATTACK_ANCHOR), \
        attack_json
    assert [frame["ms"] for frame in attack_json["frames"]] \
        == ATTACK_MS
    assert [(frame["w"], frame["h"])
            for frame in attack_json["frames"]] \
        == [ATTACK_CELL] * 32
    # dash csv의 ms_temp·anchor가 상수와 같아야 한다.
    rows = list(csv.DictReader(io.StringIO(dash_csv)))
    assert len(rows) == 5, len(rows)
    assert [row["file"] for row in rows] == \
        [f"dash_{i}.png" for i in range(44, 49)]
    assert [int(row["ms_temp"]) for row in rows] == DASH_MS
    assert [(int(row["anchor_x"]), int(row["anchor_y"]))
            for row in rows] == [DASH_ANCHOR] * 5
    return frames, sounds


def converted_frame(frames, key, mirrored):
    """프레임을 슬롯 규약 앵커·방향으로 변환한다.

    전 슬롯 SCALE배로 키운다. attack·dash는 준
    anchor의 x만 배율로 쓰고, y는 발밑이 BOTTOM에
    오게 맞춘다(attack 발밑 셀 y=64, dash y=47).
    """
    image = frames[key].copy()
    assert image.size == FRAME_SIZES[key], (key, image.size)
    image = image.resize(
        (scaled(image.width), scaled(image.height)),
        Image.NEAREST)
    if key in ATTACK_KEYS:
        anchor_x = -scaled(ATTACK_ANCHOR[0])
        anchor_y = BOTTOM - scaled(64)
    elif key in DASH_KEYS:
        anchor_x = -scaled(DASH_ANCHOR[0])
        anchor_y = BOTTOM - scaled(47)
    else:
        # 가로 중심, 발밑 +9로 맞춘다.
        anchor_x = -(image.width // 2)
        anchor_y = BOTTOM - image.height
    if mirrored:
        image = image.transpose(Image.FLIP_LEFT_RIGHT)
        anchor_x = -anchor_x - image.width
    return image, anchor_x, anchor_y


def build_dash_frames(frames):
    """dash 변환본을 돌려준다(슬롯 17 검증용).

    원본은 오른쪽
    옆모습이라 왼쪽 규약으로 거울상 변환하고, 앵커는
    1.5배 기준 (-41,-62)다. 각 프레임
    길이는 DASH_TICKS(각 2틱, 총 10틱), 소리는
    DASH_SOUND_ID(318, 35틱)다.
    """
    converted = []
    for key in DASH_KEYS:
        image, anchor_x, anchor_y = converted_frame(
            frames, key, mirrored=True)
        assert image.size == (89, 71), (key, image.size)
        assert (anchor_x, anchor_y) == (-41, -62), \
            (key, anchor_x, anchor_y)
        converted.append((key, image, anchor_x, anchor_y))
    return converted


def build_obs(frames):
    selected = []
    index_of = {}
    for slot, (steps, _, _) in enumerate(SLOTS):
        for key, _ in steps:
            entry = (key, slot in MIRRORED_SLOTS)
            if entry not in index_of:
                index_of[entry] = len(selected)
                selected.append(entry)
    converted = [converted_frame(frames, key, mirrored)
                 for key, mirrored in selected]
    slot_steps = []
    slots = []
    for slot, (steps, effects, sounds) in enumerate(SLOTS):
        converted_steps = []
        tick = 0
        for key, duration in steps:
            converted_steps.append(
                (tick, duration,
                 index_of[(key, slot in MIRRORED_SLOTS)]))
            tick += duration
        assert tick == SLOT_TOTALS[slot], (slot, tick)
        slot_steps.append(converted_steps)
        slots.append((None, None, tick, None, effects, sounds))
    obs, color_count = encode_obs(converted, slot_steps, slots)

    # 변환본을 다시 읽어 슬롯·타이밍·픽셀·앵커를 확인한다.
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(sprites) == 1
    assert len(sprites[0].frames) == len(selected)
    assert len(animations) == 18
    assert [a.total_ticks for a in animations] == SLOT_TOTALS
    for slot, steps in enumerate(slot_steps):
        assert animations[slot].frame_steps == steps, slot
        keys = [selected[s[2]][0] for s in steps]
        assert keys == [key for key, _ in SLOTS[slot][0]], \
            (slot, keys)
        mirrored = {selected[s[2]][1] for s in steps}
        assert mirrored == {slot in MIRRORED_SLOTS}, \
            (slot, mirrored)
        effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
                   for r in animations[slot].records
                   if r[2] == 2]
        assert effects == SLOTS[slot][1], (slot, effects)
        sounds = [(r[0], r[1], r[3])
                  for r in animations[slot].records
                  if r[2] == 1]
        assert sounds == SLOTS[slot][2], (slot, sounds)
    # 공격 순서·틱·소리 배치를 고정한다.
    assert [selected[s[2]][0] for s in slot_steps[12]] \
        == ATTACK_KEYS
    assert [s[1] for s in slot_steps[12]] == ATTACK_TICKS
    assert [s[0] for s in slot_steps[12]] == ATTACK_START_TICKS
    # win은 왼쪽 기준이라 거울상 프레임이 없어야 한다.
    for slot in (14, 15, 16):
        assert [selected[s[2]][0] for s in slot_steps[slot]] \
            == WIN_KEYS
        assert not any(selected[s[2]][1]
                       for s in slot_steps[slot])
    for index, (key, mirrored) in enumerate(selected):
        image, anchor_x, anchor_y = converted_frame(
            frames, key, mirrored)
        frame = sprites[0].frames[index]
        assert (frame.width, frame.height) == image.size, key
        assert (frame.anchor_x, frame.anchor_y) == \
            (anchor_x, anchor_y), (key, mirrored)
        if key in ATTACK_KEYS:
            # 거울상 앵커는 74-194=-120, 발밑 +9다.
            assert (anchor_x, anchor_y) == (-120, -87), key
            assert image.size == (194, 108), key
        elif key in DASH_KEYS:
            assert (anchor_x, anchor_y) == (-41, -62), key
            assert image.size == (89, 71), key
        else:
            assert anchor_y + image.height == BOTTOM, key
            # 기본 자세 높이가 일반 체스맨 비율이다.
            if key in NORMAL_KEYS:
                assert image.height in (71, 72), key
        rgba = decode_frame(frame, sprites[0].palette)
        assert_frame_pixels_equal(rgba, image, key)
    return obs, len(selected), color_count


def build_chr(items):
    """살라딘2 CHR을 복제해 이름/OBS/어빌리티만 바꾼다.

    제로 능력치(방어 3·소드·공격 4·이동 세모 2·
    소환 185·지력 1)는 살라딘2와 같고 어빌리티만
    순간이동(30)에서 주사위+6(903)으로 바뀐다.
    능력치[5]는 복제 잔존이라 0으로 지운다
    (시라노·나야트레이와 같은 처리).
    """
    data = bytearray(items["CHR/0137.chr"])
    assert len(data) == 472
    from dice_parse import parse_chr
    source = parse_chr(bytes(data))
    assert source["name"] == "살라딘2" \
        and source["obs_id"] == "1211", source
    assert source["stats"] == \
        [0, 0, 3, 1, 30, 1, 4, 2, 185, 1, 0, 0], source
    put_cstring(data, 196, 64, NAME)
    put_cstring(data, 260, 64, str(CHAR_ID))
    stats = {2: 3, 3: 1, 4: ABILITY_ID, 5: 0, 6: 4, 7: 2,
             8: SUMMON_POINT, 9: 1}
    for index, value in stats.items():
        struct.pack_into("<H", data, 448 + index * 2, value)
    return bytes(data)


def build_abl(items):
    """GS ABL을 복제해 주사위+6으로 바꾼다.

    게이지는 살라딘2 원본 ABL 0030(순간이동, 게이지
    55·지속 0)과 같은지 입력 pak으로 확인한다. 지속은
    2턴이다.
    """
    from dice_parse import parse_abl
    saladin_abl = parse_abl(items["ABL/0030.abl"])
    assert saladin_abl["name"] == "순간이동" \
        and saladin_abl["id"] == 30 \
        and saladin_abl["gauge_cap"] == GAUGE_CAP \
        and saladin_abl["duration_u16"] == 0, \
        saladin_abl
    assert len(items["ABL/0056.abl"]) == 344
    source_abl = parse_abl(items["ABL/0056.abl"])
    assert source_abl["name"] == "GS" \
        and source_abl["id"] == 56 \
        and source_abl["gauge_cap"] == 74, source_abl
    data = bytearray(items["ABL/0056.abl"])
    struct.pack_into("<I", data, 252, GAUGE_CAP)
    struct.pack_into("<I", data, 256, ABILITY_ID)
    put_cstring(data, 260, 64, ABILITY_NAME)
    # GS 꼬리 필드 잔존은 제거한다. 지속은 2턴이다.
    struct.pack_into("<H", data, 324, DURATION_TURNS)
    struct.pack_into("<H", data, 326, 0)
    struct.pack_into("<H", data, 328, 0)
    struct.pack_into("<H", data, 330, 0)
    struct.pack_into("<I", data, 332, 0)
    return bytes(data)


def build_portrait(original_path, portrait2x_path):
    """준 초상 원본 56x69를 GIF로, 2배본은 PNG 그대로 쓴다.

    둘 다 PNG·단일 프레임이어야 하고, 2배본 내용이
    원본을 키운 것이어야 한다. 준 초상은 배경이
    투명하므로 GIF도 원본 chm처럼 투명 인덱스 255를
    쓴다(알파 128 미만은 투명, 색상은 255색).
    """
    with Image.open(original_path) as opened:
        assert opened.format == "PNG", opened.format
        assert opened.size == (56, 69), opened.size
        assert getattr(opened, "n_frames", 1) == 1
        image_rgba = opened.convert("RGBA")
    assert image_rgba.getchannel("A").getextrema() == (0, 255), \
        "제로 초상 원본 알파 규격이 다름"
    image = image_rgba.convert("RGB") \
        .convert("P", palette=Image.ADAPTIVE, colors=255)
    palette = image.getpalette()
    assert palette is not None
    image.putpalette(palette + [0] * (768 - len(palette)))
    pixels = image.load()
    alpha = image_rgba.getchannel("A").load()
    for y in range(image.height):
        for x in range(image.width):
            if alpha[x, y] < 128:
                pixels[x, y] = 255
    out = io.BytesIO()
    # optimize하면 투명 인덱스가 255에서 재배열된다.
    image.save(out, format="GIF", transparency=255,
               optimize=False)
    portrait = out.getvalue()
    with Image.open(io.BytesIO(portrait)) as reopened:
        assert reopened.size == (56, 69), reopened.size
        assert reopened.info.get("transparency") == 255
    with Image.open(portrait2x_path) as opened:
        assert opened.size == (112, 138), opened.size
        assert opened.format == "PNG", opened.format
        assert getattr(opened, "n_frames", 1) == 1
        # CHM2X 규격은 알파 있는 PNG다. 준 2배본 픽셀
        # 그대로 RGBA로 다시 쓴다.
        image2x = opened.convert("RGBA")
    assert image2x.getchannel("A").getextrema() == (0, 255), \
        "제로 초상 2배본 알파 규격이 다름"
    out2x = io.BytesIO()
    image2x.save(out2x, format="PNG")
    portrait2x = out2x.getvalue()
    from pack_dice import assert_2x_matches_original
    assert_2x_matches_original(
        portrait2x, image_rgba, "CHM2X/chm_514.png")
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


def find_optional_file(*relative_paths):
    try:
        return find_custom_file(*relative_paths)
    except SystemExit:
        return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--zip", help="zero.zip 경로")
    parser.add_argument("--attack-effect",
                        help="attack_effect.wav 경로")
    parser.add_argument("--dash-sound", help="dash.wav 경로")
    parser.add_argument("--win-sound",
                        help="KIME.WAV 경로(승리 포즈 소리)")
    parser.add_argument("--portrait", help="초상 원본 경로")
    parser.add_argument("--portrait2x", help="초상 2배본 경로")
    parser.add_argument("--pak", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--force", action="store_true",
                        help="기존 출력 파일을 교체한다")
    parser.add_argument("--preview",
                        help="변환 미리보기 PNG를 쓸 경로")
    args = parser.parse_args()
    # --out이 입력 pak 아닌 기존 파일을 덮지 않게 한다.
    # 제자리 갱신은 허용한다.
    assert_out_path_available(args.out, [args.pak], args.force)

    zip_path = Path(args.zip) if args.zip else find_custom_file(
        "custom/zero/zero.zip",
        "games/4leaf/ios-port/custom/zero/zero.zip",
        "user/files/zero.zip")
    # 따로 준 wav가 있으면 zip 안 복사본과 같은지 본다.
    # 없으면 zip 안 복사본을 쓴다.
    attack_effect_path = Path(args.attack_effect) \
        if args.attack_effect else find_optional_file(
            "custom/zero/attack_effect.wav",
            "games/4leaf/ios-port/custom/zero/attack_effect.wav",
            "user/files/attack_effect.wav")
    dash_sound_path = Path(args.dash_sound) \
        if args.dash_sound else find_optional_file(
            "custom/zero/dash.wav",
            "games/4leaf/ios-port/custom/zero/dash.wav",
            "user/files/dash.wav")
    win_sound_path = Path(args.win_sound) \
        if args.win_sound else find_custom_file(
            "custom/zero/KIME.WAV",
            "games/4leaf/ios-port/custom/zero/KIME.WAV",
            "user/files/KIME.WAV")
    # 초상 기본 입력은 전용 파일만 쓴다. 일반 이름
    # normal.png는 media_library의 준 파일로 한정한다.
    portrait_path = Path(args.portrait) if args.portrait \
        else find_custom_file(
            "custom/zero/portrait-original.png",
            "games/4leaf/ios-port/custom/zero/"
            "portrait-original.png",
            "user/media_library/image/normal.png")
    portrait2x_path = Path(args.portrait2x) \
        if args.portrait2x else find_custom_file(
            "custom/zero/portrait-2x.png",
            "games/4leaf/ios-port/custom/zero/portrait-2x.png",
            "user/media_library/image/2x-c68ceca9.png")
    input_paths = [zip_path, portrait_path, portrait2x_path,
                   win_sound_path]
    input_paths += [path for path in
                    (attack_effect_path, dash_sound_path)
                    if path is not None]
    for output in (args.out, args.preview):
        if not output:
            continue
        resolved = Path(output).resolve()
        for input_path in input_paths:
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

    frames, sounds = load_zip(zip_path)
    # dash 변환본 규격도 여기서 검증한다(OBS 미포함).
    dash_frames = build_dash_frames(frames)
    assert len(dash_frames) == 5
    for path, sound_id in (
            (attack_effect_path, ATTACK_EFFECT_SOUND),
            (dash_sound_path, DASH_SOUND_ID)):
        if path is None:
            continue
        data = validate_wav(Path(path).read_bytes(),
                            str(path), sound_id)
        assert data == sounds[sound_id], \
            f"{path}가 zero.zip 안 복사본과 다름"
        sounds[sound_id] = data
    # 승리 소리는 칼 효과음 크기에 맞춰 변환해 넣는다.
    sounds[WIN_SOUND_ID] = build_win_sound(
        Path(win_sound_path).read_bytes(),
        sounds[ATTACK_EFFECT_SOUND])
    obs, frame_count, color_count = build_obs(frames)
    items = read_4lpk(Path(args.pak))
    items[f"CHR/{CHAR_ID:04d}.chr"] = build_chr(items)
    items[f"OBS/{CHAR_ID}.obs"] = obs
    items[f"ABL/{ABILITY_ID:04d}.abl"] = build_abl(items)
    portrait, portrait2x = build_portrait(
        portrait_path, portrait2x_path)
    items[f"CardData/chm_{CHAR_ID}.gif"] = portrait
    items[f"CHM2X/chm_{CHAR_ID}.png"] = portrait2x
    for sound_id in sorted(sounds):
        items[f"SND/{sound_id}.snd"] = sounds[sound_id]
    items = dict(sorted(items.items()))
    # 무효 입력 pak을 성공으로 출력하지 않는다.
    # 제로 항목을 넣은 뒤라 커스텀 필수 집합도 본다.
    validate_required_items(items)
    total = pack(items, Path(args.out))
    assert read_4lpk(Path(args.out)) == items
    if args.preview:
        picks = [(NORMAL_KEYS[0], False), (NORMAL_KEYS[0], True),
                 (MOVE_KEYS[0], False), (MOVE_KEYS[0], True),
                 (ATTACK_KEYS[0], True), (ATTACK_KEYS[4], True),
                 (ATTACK_KEYS[10], True), (ATTACK_KEYS[17], True),
                 (ATTACK_KEYS[31], True), (WIN_KEYS[0], False),
                 (WIN_KEYS[6], False), (LOSE_KEYS[0], False),
                 (DASH_KEYS[2], True)]
        sheet = Image.new(
            "RGBA", (150 * len(picks), 170), (105, 112, 120, 255))
        for i, (key, mirrored) in enumerate(picks):
            image, anchor_x, anchor_y = converted_frame(
                frames, key, mirrored)
            sheet.alpha_composite(
                image, (i * 150 + 75 + anchor_x, 125 + anchor_y))
        sheet.convert("RGB").save(args.preview)
    digest = hashlib.md5(Path(args.out).read_bytes()).hexdigest()
    print(f"{args.out}: {len(items)} entries, {total} bytes, "
          f"md5 {digest}")
    print(f"OBS/{CHAR_ID}.obs: {len(obs)} bytes, "
          f"{frame_count} frames, {color_count} colors")
    print(f"slots: {SLOT_TOTALS}")
    print(f"attack sounds: {ATTACK_SOUNDS}")
    print(f"dash: slot {DASH_SLOT}, frames {len(dash_frames)} "
          f"x {DASH_TICKS} ticks, sound {DASH_SOUND_ID} "
          f"({SOUND_TICKS[DASH_SOUND_ID]} ticks, SND only)")
    print(f"win sound: {WIN_SOUND_ID} at tick "
          f"{WIN_SOUND_TICK} (slots 14/16, "
          f"{SOUND_TICKS[WIN_SOUND_ID]} ticks)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
