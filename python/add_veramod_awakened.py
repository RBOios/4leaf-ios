#!/usr/bin/env python3
"""베라모드(각성)를 dice.pak에 추가한다.

사용자가 준 0507 캐릭터 프레임과 0575 오라 프레임을 앵커
기준으로 합성해 기존 4LEAF OBS 형식으로 변환한다. 캐릭터
크기는 기존 베라모드(CHR 136/OBS 1210)와 같은 1배다.

0507 원본 애니메이션 표를 확인한 결과 대기 슬롯 0~2는
팔 벌린 포즈 frame_006/042/078 한 장이고, 이동 슬롯 3~5는
방향별 6프레임이며, 각 슬롯이 0575 오라 변이
0/2/4(대기 뒤/옆/앞)와 1/3/5(이동 뒤/옆/앞)를
30틱 동안 스폰한다. 0575 오라 슬롯도 방향·대기/이동별로
6프레임씩 나뉘어 프레임당 5틱이다. 대기 포즈가 팔 벌린
자세라 대기 중에도 방향 오라가 나오는 게 맞다
(2026-12-20 사용자 확인). 대기 포즈 한 장만으로는 움직임이
없으므로, 오라 6프레임이 5틱마다 넘어갈 때 캐릭터와
오라를 함께 1~2px씩 위아래로 움직여 숨 쉬는 대기
동작을 만든다(2026-12-21 사용자 지시).
이동 슬롯 3~5는 걷는 방향 오라를 5틱마다 넘긴다.
패배 슬롯 6~8은 무릎 꿇은 자세가 대기 자세보다
낮고 옆모습 frame_049는 중심도 왼쪽으로 치우쳐,
대기 오라를 그대로 붙이면 오라만 서 있는 높이로
솟아 자세와 맞지 않는다(2026-12-21 실기기 사진).
그래서 패배 오라는 방향별 패배/대기 캐릭터 높이
비율(뒤 62/81, 옆 63/77, 앞 64/77)로 세로만
줄이고, 밑변은 그대로 둔 채 중심을 패배 자세
중심에 맞춘다. 옆모습은 캐릭터 너비 56px보다
오라 너비 52~53px가 좁아 너비도 56px에 맞춘다.
새로 그린 그림은 없고 0575 원본 픽셀을
최근접으로 줄인 것뿐이다.
공격 슬롯 12만 오라를 끈다(2026-12-21 사용자 지시).
선행 연출 슬롯 13과 그 밖의 슬롯은 오라를 그대로
두른다. 공격 연출은 사용자가 준 동영상 기준으로
옆모습 한 번 휘두르기다(2026-12-21 사용자 지시).
손을 똑바로 치켜든 frame_068에서 검이 손 위로
일직선으로 솟아 스르륵 나타나게 하고(처음 준 검
등장 영상 기준), 수직으로 쥐고 유지한 뒤 이전
영상(기본 베라모드와 동일했던 빌드)의 휘두르기
frame_058~063으로 한 번 휘두르고, 다시 손을
똑바로 치켜들어 수직 검을 위부터 단계적으로 지워
스르륵 사라지게 한다.
검 등장 영상 프레임 대조(10fps): 0.3초 손을 수직으로
치켜들고, 0.4~0.7초 불 검이 손잡이부터 위로 자라며,
0.8~1.1초 손과 검이 일직선 수직으로 유지되고,
1.2초부터 검만 조금씩 기울어 1.4초 대각선이 된 뒤
휘두르기로 넘어간다. frame_068 원본 검은 이미
왼쪽으로 약 30도 기울어 있어 그대로 드러내면
소환 구간부터 틀어져 보인다. 그래서 손·팔은
수직으로 둔 채 검날(y<44)만 손잡이 (34, 46)를
축으로 -30도 돌려 중심선을 손 위 x≈32에 일직선으로
세운 뒤 단계적으로 드러내고, 휘두르기 직전에만
-20도 -> -10도 -> frame_068(0도) -> +12도 ->
frame_067 순서로 기울인다. 귀환은 역순이다.
등장·소멸 중간 프레임은 새로 그린 그림이 아니라
frame_068 원본 검 픽셀을 돌리고 위쪽부터 잘라낸
것이며, 앵커를 옮겨 손·발밑 위치를 유지한다.
원래 75틱에서 사용자 지시로 속도를 약 10% 늦춰
총 82틱(약 2.73초) 한 번만 재생한다. 불 효과는
PC게임 OBS 0508 원본 프레임만 쓴다(2026-12-21
사용자 지시). 검 소환 구간은 손 똑바로 들고 검이
일직선 위로 서므로, 옆모습 25~26의 비스듬한 작은
불꽃이 아니라 정면 50 수직 불기둥이 검 각도와
맞는다. 정면 51은 대각선으로 기울고 52는 대각선
쐐기 모양이라 소환 구간에 미리 나오면 검보다 먼저
대각선 불꽃이 보인다(2026-12-21 실기기 사진).
그래서 소환·소멸은 수직인 50만 밝기 단계로 쓰고,
중심을 수직 검 중심선 x≈38에, 윗변을 검 끝
y=-142에 맞춘 (dx,dy)=(48,-46)으로 스폰한다.
검 스르륵 나오는 것처럼 불도 밝기
25% -> 50% -> 65% -> 85% -> 100%로 스르륵
나오고, 검 사라질 때도 85% -> 65% -> 50% ->
25%로 역순으로 줄어 82틱에 꺼져 검 소멸과
함께 스르륵 사라지게 한다(2026-12-21 사용자 지시).
밝기는 원본 픽셀 색을 같은 비율로 낮춘 것이며
가산 합성에서 그대로 페이드로 보인다.
휘두르기 궤적은 옆모습 슬롯 3 프레임 25~36이다.
원본 PC 0507 슬롯 43에서 첫 휘두르기
frame_058~063에 0508 슬롯 3을, 두 번째
frame_064~068에 슬롯 4(37~44)를, 세 번째
frame_069~071에 슬롯 5(45~49)를 스폰하므로,
37~49는 지금의 한 번 휘두르기에는 맞지 않는다.
슬롯 3은 검 휘두르는 속도와 똑같이 맞춘다
(2026-12-21 사용자 지시). 33틱에 시작하면
frame_060에서 불꽃 궤적이 검보다 앞서 나가므로
(2026-12-21 실기기 사진), 휘두르기 첫 자세
frame_058이 시작되는 30틱에 시작해 자세별로
25=58, 26=59, 27=60, 28=61, 29=62,
30~36=63 마무리 유지에 맞춘 23틱 동안 재생하고,
검 귀환이 시작되는 53틱에 끝난다(dx=0, dy=0).
소환 불기둥은 30틱까지 이어진다.
0508 슬롯 3~8 레코드에는 소리 이벤트가 없다.
소리는 사용자가 정확히 찾아준 PC게임 원본으로,
검 소환 시작 0틱에 309(SND/309.snd)를 한 번,
휘두르기 구간 33틱에 311(SND/311.snd)을 한 번,
검 소멸 시작 66틱에 310(SND/310.snd)을 한 번만
직접 둔다(2026-12-21 사용자 정정). 이전 소환
85와 기본 베라모드 휘두르기 2178은 쓰지 않는다. 잔상 OBS 0512/0513은 캐릭터 복제본이라
주사위 앱의 가산 합성에서는 밝은 복제본으로
보일 수 있어 테스트 범위에서 제외한다.
오라 색상은 사용자가 준 사진처럼 검은 외곽선 없는 연한
분홍 네온으로 바꾼다(2026-12-21 사용자 지시). 처음 준
진한 마젠타는 사진보다 많이 진하다고 해 채도를 낮췄다.
0575 원본 프레임의 모양·투명도·앵커는 그대로 두고
17색 팔레트만 사진 정도의 연한 분홍 단계로 교체한다.

추가 항목:
  CHR/0507.chr          베라모드(각성) 능력치
  OBS/507.obs           오라 합성 스프라이트/애니메이션
  OBS/508.obs           PC게임 0508 소환·휘두르기 불꽃
  SND/309.snd           PC게임 검 소환 소리 원본
  SND/311.snd           PC게임 검 휘두르기 소리 원본
  SND/310.snd           PC게임 검 사라지는 소리 원본
  ABL/0900.abl          Destroy+Block
  CardData/chm_507.gif  기존 베라모드 초상 재사용

사용 예:
  add_veramod_awakened.py --char-zip 0507_frames.zip \
      --aura-zip 0575_aura_frames.zip \
      --pak dice.pak --out dice.pak
"""
import argparse
import hashlib
import io
import json
import re
import struct
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from pack_dice import (check_zip_limits, is_same_file, pack,
                       read_4lpk, read_zip_entry)  # noqa: E402
from sprite_decode import decode_frame, parse_animations, parse_sprites  # noqa: E402

try:
    from PIL import Image
except ImportError as exc:  # pragma: no cover
    raise SystemExit("Pillow가 필요하다: pip install Pillow") from exc

CHAR_ID = 507
ABILITY_ID = 900
NAME = "베라모드(각성)"

# 0575 오라 원본 17색 -> 사진 정도의 연한 분홍 네온 17색.
# 원본의 어두운 외곽선부터 밝은 중심선까지 명암 순서는
# 유지하되, 진한 마젠타가 되지 않게 녹색·파랑을 올려
# 채도를 낮춘다. 모양·투명도·앵커는 바꾸지 않는다.
AURA_COLOR_MAP = {
    (8, 0, 0): (222, 126, 178),
    (28, 4, 4): (229, 134, 186),
    (36, 8, 4): (235, 142, 193),
    (60, 12, 8): (241, 151, 200),
    (72, 16, 12): (246, 160, 207),
    (112, 20, 44): (250, 170, 214),
    (124, 24, 52): (252, 179, 220),
    (164, 28, 84): (254, 189, 226),
    (176, 28, 92): (255, 198, 231),
    (188, 32, 104): (255, 206, 235),
    (204, 52, 124): (255, 214, 239),
    (208, 68, 132): (255, 221, 242),
    (212, 88, 140): (255, 228, 245),
    (212, 104, 148): (255, 234, 248),
    (216, 124, 160): (255, 240, 250),
    (220, 144, 168): (255, 245, 252),
    (224, 160, 176): (255, 250, 254),
}

# 슬롯: (캐릭터 프레임, 프레임당 틱, 총 틱, 오라 시작 프레임,
# 효과, 소리). 효과는 (시작, 길이, OBS ID, 변이, dx, dy),
# 소리는 (시작, 길이, ID)다.
# 오라 시작 프레임은 0575 슬롯 그룹의 첫 프레임이다.
# 대기 뒤/옆/앞 = 0/12/24, 이동 뒤/옆/앞 = 6/18/30이며
# 각 그룹 6프레임을 프레임당 5틱으로 재생한다(0575 원본).
# 패배/상태/선행/어빌리티는 0507 원본에 오라 스폰이
# 없지만, 사용자가 그 외에도 오라를 두르라고 해 방향이
# 같은 대기 그룹을 쓴다. 공격 슬롯 12만 오라 시작 프레임을
# None으로 둬 칼 휘두를 때 오라를 끈다.
AURA_TICKS = 5
# 대기 숨쉬기: 오라 프레임이 넘어갈 때마다 캐릭터와 오라를
# 함께 이만큼 위아래로 움직인다(합성 앵커 기준 dy). 한 바퀴
# 30틱(1초)이며 이웃 프레임 차이는 최대 1px다.
IDLE_BOB = [-1, -2, -1, 0, 1, 0]
# 공격은 옆모습 한 번 휘두르기다. 검 등장은 처음 준
# 영상 기준, 휘두르기는 이전 영상(기본 베라모드와
# 동일했던 frame_058~063) 기준이다.
# 손 똑바로 치켜든 frame_068에서 검을 일직선 수직으로
# 드러내는 등장 단계 -> 수직 유지 -> 검만 단계적으로
# 기울이기 -> frame_067 대각선 -> frame_058~062
# 휘두르기(각 3틱) -> frame_063 마무리 유지 ->
# 역순으로 다시 수직 -> 검날을 위부터 지우는 소멸
# 단계 순서다. frame_068 원본 검은 왼쪽으로 약 30도
# 기울어 있어, ('tilt', -30)이 손·팔은 수직으로 둔 채
# 검날만 손잡이 축으로 돌려 일직선으로 세운 포즈다.
# 등장·소멸 포즈 ('reveal', 임계값)은 그 수직 검을
# 임계값 위쪽만 잘라낸 것이다. 임계값은 수직 검
# 끝(y≈-7)까지 10px씩 드러나는 값이다.
# 원래 총 75틱을 사용자 지시로 약 10% 늦춘다.
# 각 단계 경계를 1.1배로 누적 반올림해 총 82틱,
# 휘두르기 시작은 30틱이다.
# 앱은 공격 슬롯 12를 loop 없이 한 번만 재생한다.
SWORD_VERTICAL_ANGLE = -30
SWORD_REVEAL_THRESHOLDS = [36, 26, 16, 6, -4]
ATTACK_STEPS = (
    [(('reveal', threshold), 3)
     for threshold in SWORD_REVEAL_THRESHOLDS]
    + [(('tilt', SWORD_VERTICAL_ANGLE), 3),
       (('tilt', -20), 2), (('tilt', -10), 2), (68, 2),
       (('tilt', 12), 1), (67, 2), (58, 3),
       (59, 3), (60, 3), (61, 3), (62, 3), (63, 6),
       (67, 2), (('tilt', 12), 1), (68, 2),
       (('tilt', -10), 2), (('tilt', -20), 2),
       (('tilt', SWORD_VERTICAL_ANGLE), 3)]
    + [(('reveal', threshold), 3)
       for threshold in reversed(SWORD_REVEAL_THRESHOLDS)])
def _slow_steps(steps, factor=1.1):
    # 단계 경계를 누적 기준으로 늘려 전체 속도를
    # 약 10% 늦춘다(75틱 -> 82틱).
    slowed = []
    elapsed = 0
    slowed_elapsed = 0
    for pose, duration in steps:
        elapsed += duration
        next_slowed = round(elapsed * factor)
        slowed.append((pose, next_slowed - slowed_elapsed))
        slowed_elapsed = next_slowed
    return tuple(slowed)


ATTACK_STEPS = _slow_steps(ATTACK_STEPS)
ATTACK_TOTAL_TICKS = sum(duration for _, duration in ATTACK_STEPS)
# 불 효과는 PC게임 OBS 0508 원본 프레임만 쓴다.
# 소환은 정면 50 수직 불기둥이다. 옆모습
# 25~26은 비스듬한 작은 불꽃이라 수직 검과 각도가
# 맞지 않고, 정면 51은 대각선으로 기울며 52는
# 대각선 쐐기 모양이라 소환 구간에 미리 나오면
# 검보다 먼저 대각선 불꽃이 보인다(2026-12-21
# 실기기 사진). 그래서 소환·소멸은 수직인 50만
# 쓰고 (48,-46)으로 중심선 x≈38·검 끝 y=-142에
# 맞춘다. 검 스르륵 나오는 것처럼 불도 밝기
# 25/50/65/85/100% 단계로 스르륵 나오게
# 슬롯 9~13으로 나눈다. 소환은 0틱부터
# 3/4/4/5/14틱으로 휘두르기 시작 30틱까지
# 이어진다. 검 소멸 구간 66~82틱에는
# 85/65/50/25%를 각 4틱 역순으로 재생해
# 검과 함께 스르륵 사라진다. 밝기는 원본
# 픽셀 색을 비율대로 낮춘 것이며 가산 합성에서
# 페이드로 보인다. 모양·앵커는 원본 그대로다.
# 휘두르기는 옆모습 슬롯 3 프레임 25~36을
# 검 휘두르는 속도와 똑같이 맞춘다. 33틱에
# 시작하면 frame_060에서 궤적이 검보다 앞서
# 나가므로(2026-12-21 실기기 사진), 첫 자세
# frame_058 시작인 30틱에 스폰해 자세별로
# 25=58, 26=59, 27=60, 28=61, 29=62,
# 30~36=63에 맞춘 23틱으로 검 귀환 시작
# 53틱에 끝낸다.
# 원본 PC 0507 슬롯 43은 첫 휘두르기
# frame_058~063에 슬롯 3, 두 번째 frame_064~068에
# 슬롯 4(37~44), 세 번째 frame_069~071에 슬롯
# 5(45~49)를 스폰하므로 37~49는 쓰지 않는다.
FIRE_SUMMON_FRAMES = [50]
# (프레임, 밝기%) 소환 페이드인 단계. 슬롯 9~13이다.
FIRE_FADE_STEPS = [(50, 25), (50, 50), (50, 65),
                   (50, 85), (50, 100)]
FIRE_SUMMON_DURATIONS = [3, 4, 4, 5, 14]
FIRE_SWING_FRAMES = list(range(25, 37))
FIRE_SWING_TICKS = 2
# 검 휘두르기(frame_058~063, 30~53틱)와 같은
# 23틱이다. 궤적 프레임 25~29는 자세
# 58~62 구간 30~46틱에 각각 맞추고, 잔불
# 30~36은 마무리 유지 46~53틱에 맞춘다.
FIRE_SWING_DURATIONS = [3, 3, 4, 3, 3, 1, 1, 1, 1, 1, 1, 1]
ATTACK_FIRE_EFFECTS = [(0, 3, 508, 9, 48, -46),
                       (3, 4, 508, 10, 48, -46),
                       (7, 4, 508, 11, 48, -46),
                       (11, 5, 508, 12, 48, -46),
                       (16, 14, 508, 13, 48, -46),
                       (30, 23, 508, 3, 0, 0),
                       (66, 4, 508, 12, 48, -46),
                       (70, 4, 508, 11, 48, -46),
                       (74, 4, 508, 10, 48, -46),
                       (78, 4, 508, 9, 48, -46)]
# 소리는 사용자가 정확히 찾아준 PC게임 원본이다.
# 검 소환 시작 0틱에 309를 한 번, 휘두르기
# 33틱에 311을 한 번, 검 소멸 시작 66틱에
# 310을 한 번만 직접 둔다. 0508 자체에는
# 소리 이벤트가 없다. 길이는 PC 원본 스폰
# 레코드 59/38/29틱을 속도 완화에 맞춰
# 65/42/32틱으로 늘리고(실제 소리는 약
# 1.74초/1.13초/0.86초), 앱은 시작 틱에 재생한다.
ATTACK_SOUNDS = [(0, 65, 309), (33, 42, 311), (66, 32, 310)]
SLOTS = [
    # 0~2 대기 뒤/옆/앞. 0507 원본 팔 벌린 포즈 한 장에
    # 방향 오라를 붙이고 IDLE_BOB으로 둘 다 숨쉬게 한다.
    ([6], 30, 30, 0, [], []),
    ([42], 30, 30, 12, [], []),
    ([78], 30, 30, 24, [], []),
    # 3~5 이동 뒤/옆/앞. 포즈와 오라가 5틱마다 함께 넘어간다.
    ([7, 8, 9, 10, 11, 12], 5, 30, 6, [], []),
    ([43, 44, 45, 46, 47, 48], 5, 30, 18, [], []),
    ([79, 80, 81, 82, 83, 84], 5, 30, 30, [], []),
    # 6~8 패배 뒤/옆/앞. 옆은 frame_049다.
    ([13], 36, 36, 0, [(0, 15, 1112, 1, -4, -30)], []),
    ([49], 36, 36, 12, [(0, 15, 1112, 1, -4, -30)], []),
    ([85], 36, 36, 24, [(0, 15, 1112, 1, 0, -30)], []),
    # 9~11 상태이상 뒤/옆/앞.
    ([4], 36, 36, 0, [(0, 35, 1114, 0, -27, -55)], []),
    ([39], 36, 36, 12, [(0, 35, 1114, 0, -27, -55)], []),
    ([75], 36, 36, 24, [(0, 35, 1114, 0, -2, -45)], []),
    # 12 공격. 동영상 기준 옆모습 검 등장 -> 한 번
    # 휘두르기 -> 검 소멸이다. 칼 휘두를 때만 오라를
    # 끈다(None).
    # 불 효과는 PC게임 0508 소환 불기둥+휘두르기
    # 궤적이고, 소리는 소환 309·휘두르기 311·소멸 310이다.
    (ATTACK_STEPS, None, ATTACK_TOTAL_TICKS, None,
     ATTACK_FIRE_EFFECTS, ATTACK_SOUNDS),
    # 13 선행 연출. 기존 베라모드 frame_053 자리다.
    # 공격 동작 전부 약 10% 완화에 포함해 원래
    # 24틱을 26틱으로 늘리고 빛 효과도 3틱 11틱으로 둔다.
    ([53], 26, 26, 12, [(3, 11, 1099, 1, -30, -55)], []),
    # 14~16 어빌리티/승리 앞모습 frame_108~121.
    (list(range(108, 122)), 3, 42, 24,
     [(3, 39, 1118, 0, -1, -110)], []),
    (list(range(108, 122)), 3, 42, 24,
     [(3, 39, 1118, 0, -1, -110)], []),
    (list(range(108, 122)), 3, 42, 24,
     [(3, 39, 1118, 0, -1, -110)], []),
]


def load_frames(zip_path):
    """프레임 zip에서 PNG와 frames.json 앵커를 읽는다.

    중복 id·누락 PNG는 StopIteration이 아니라 assert로
    알리고, zip 항목은 크기 상한을 확인한 뒤 해제한다
    (63회차). frames.json 타입과 여분 PNG·접미사만 맞는
    이름도 거부한다(74·75회차).
    """
    with zipfile.ZipFile(zip_path) as archive:
        check_zip_limits(archive)
        names = archive.namelist()
        assert len(names) == len(set(names)), \
            f"zip 중복 항목: {zip_path}"
        meta_names = [n for n in names
                      if n.endswith("frames.json")]
        assert len(meta_names) == 1, \
            f"frames.json {len(meta_names)}개: {zip_path}"
        raw_meta = json.loads(
            read_zip_entry(archive, meta_names[0],
                           max_bytes=16 * 1024 * 1024))
        assert isinstance(raw_meta, list), \
            f"frames.json이 목록 아님: {zip_path}"
        meta = {}
        for entry in raw_meta:
            assert isinstance(entry, dict), entry
            for key in ("id", "width", "height",
                        "offset_x", "offset_y"):
                assert key in entry, (key, entry)
                value = entry[key]
                assert isinstance(value, int) \
                    and not isinstance(value, bool), \
                    (key, value)
            assert entry["width"] > 0 and entry["height"] > 0, entry
            # 작은 zip이 거대 RGBA로 해제되지 않게 픽셀
            # 상한을 둔다(77회차). 실제 프레임 최대
            # 130x148이다.
            assert entry["width"] <= 1024 \
                and entry["height"] <= 1024 \
                and entry["width"] * entry["height"] \
                <= 1_000_000, entry
            # 오프셋 상한이 없으면 합성 캔버스가 폭증한다
            # (94회차). 실제 앵커는 수십 px 범위다.
            assert abs(entry["offset_x"]) <= 1024 \
                and abs(entry["offset_y"]) <= 1024, entry
            assert entry["id"] not in meta, \
                f"frames.json 중복 id: {entry['id']}"
            meta[entry["id"]] = entry
        png_names_all = [n for n in names
                         if n.lower().endswith(".png")]
        for name in png_names_all:
            base = name.rsplit("/", 1)[-1]
            # 실제 프레임 zip에 든 미리보기 시트만 예외다.
            if base == "_preview_sheet.png":
                continue
            match = re.fullmatch(r"frame_(\d+)\.png", base)
            assert match and int(match.group(1)) in meta, \
                f"메타에 없는 PNG: {name}"
        frames = {}
        for entry_id, entry in meta.items():
            png_names = [
                n for n in names
                if n.rsplit("/", 1)[-1]
                == f"frame_{entry_id:03d}.png"]
            assert len(png_names) == 1, \
                f"frame_{entry_id:03d}.png {len(png_names)}개"
            # convert 전에 헤더 치수부터 본다. 메타가 작게
            # 적혀 있어도 실제 PNG가 거대하면 RGBA 할당
            # 전에 거부한다(77회차).
            opened = Image.open(io.BytesIO(
                read_zip_entry(archive, png_names[0])))
            assert opened.size == (entry["width"], entry["height"]), \
                png_names[0]
            image = opened.convert("RGBA")
            frames[entry_id] = (image, entry["offset_x"],
                                entry["offset_y"])
    return frames


def recolor_aura_frames(aura_frames):
    """0575 오라 팔레트만 사진 정도의 연한 분홍으로 교체한다."""
    recolored = {}
    for frame_id, (image, anchor_x, anchor_y) in aura_frames.items():
        pixels = []
        for red, green, blue, alpha in image.getdata():
            if not alpha:
                pixels.append((red, green, blue, alpha))
                continue
            color = AURA_COLOR_MAP.get((red, green, blue))
            assert color is not None, (frame_id, red, green, blue)
            pixels.append((*color, alpha))
        recolored_image = Image.new("RGBA", image.size)
        recolored_image.putdata(pixels)
        recolored[frame_id] = (recolored_image, anchor_x, anchor_y)
    return recolored


def composite(char_frame, aura_frame, bob_dy=0):
    """오라를 뒤에, 캐릭터를 앞에 앵커 기준으로 합성한다.

    bob_dy는 캐릭터와 오라를 함께 위아래로 옮긴다
    (대기 숨쉬기). 둘의 상대 위치는 그대로고 합성 앵커만
    bob_dy만큼 움직인다. aura_frame이 None이면 캐릭터만
    그대로 쓴다(공격 슬롯 12, 오라 끔).
    """
    char_image, char_x, char_y = char_frame
    char_y += bob_dy
    if aura_frame is None:
        return char_image.copy(), char_x, char_y
    aura_image, aura_x, aura_y = aura_frame
    aura_y += bob_dy
    min_x = min(char_x, aura_x)
    min_y = min(char_y, aura_y)
    max_x = max(char_x + char_image.width,
                aura_x + aura_image.width)
    max_y = max(char_y + char_image.height,
                aura_y + aura_image.height)
    assert max_x - min_x <= 2048 and max_y - min_y <= 2048 \
        and (max_x - min_x) * (max_y - min_y) <= 4_000_000, \
        (min_x, min_y, max_x, max_y)
    canvas = Image.new("RGBA", (max_x - min_x, max_y - min_y),
                       (0, 0, 0, 0))
    canvas.alpha_composite(aura_image,
                           (aura_x - min_x, aura_y - min_y))
    canvas.alpha_composite(char_image,
                           (char_x - min_x, char_y - min_y))
    return canvas, min_x, min_y


def fit_defeat_aura(char_frame, idle_frame, aura_frame):
    """패배 자세에 맞게 오라 높이와 중심을 맞춘다.

    패배 자세는 대기 자세보다 낮아(뒤 62/81, 옆
    63/77, 앞 64/77) 대기 오라를 그대로 붙이면
    오라 윗부분이 머리 위로 31~43px 솟아 서 있는
    오라처럼 보인다. 오라 세로를 패배/대기 높이
    비율로 줄이고 밑변은 그대로 둬 발밑 위치를
    유지하며, 중심을 패배 자세 중심에 맞춘다.
    옆모습 frame_049는 너비 56px·중심 x=-5라
    오라 너비 52~53px·중심 x≈0.5와 어긋나므로
    너비도 캐릭터 너비에 맞춘다. 새로 그린 그림은
    없고 0575 원본 픽셀을 최근접으로 줄인 것뿐이다.
    """
    char_image, char_x, _ = char_frame
    idle_image = idle_frame[0]
    aura_image, aura_x, aura_y = aura_frame
    scale_y = char_image.height / idle_image.height
    scale_x = max(1.0, char_image.width / aura_image.width)
    width = round(aura_image.width * scale_x)
    height = round(aura_image.height * scale_y)
    image = aura_image.resize((width, height), Image.NEAREST)
    char_center = char_x + char_image.width / 2
    anchor_x = round(char_center - width / 2)
    anchor_y = aura_y + aura_image.height - height
    return image, anchor_x, anchor_y


def attack_pose_frame(char_frames, pose):
    """공격 포즈를 캐릭터 프레임으로 바꾼다.

    ('tilt', 각도)는 손·팔을 수직으로 둔 채
    frame_068 검날(y<44)만 손잡이 (34, 46)를 축으로
    돌린 포즈다. frame_068 원본 검은 왼쪽으로 약
    30도 기울어 있어 각도 -30에서 손 위로 일직선
    수직이 되고, 0이 원본 대각선, +12가 frame_067
    대각선에 가까운 각도다. ('reveal', 임계값)은
    수직으로 세운 검을 임계값보다 위쪽만 잘라낸
    등장·소멸 중간 단계다. 새로 그린 그림은 없고
    원본 픽셀을 돌리거나 자른 것뿐이다. 수직 검 끝이
    원본 캔버스 위(y≈-7)로 나가므로 확장 캔버스에서
    돌리고, 빈 여백을 잘라낸 만큼 앵커를 옮겨 손과
    발밑 위치를 그대로 유지한다.
    """
    if isinstance(pose, int):
        return char_frames[pose]
    kind, value = pose
    assert kind in ('reveal', 'tilt'), pose
    angle = SWORD_VERTICAL_ANGLE if kind == 'reveal' else value
    image, anchor_x, anchor_y = char_frames[68]
    offset_x, offset_y = 30, 20
    canvas_size = (image.width + offset_x * 2,
                   image.height + offset_y * 2)
    base = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
    body = image.copy()
    body.paste((0, 0, 0, 0), (0, 0, image.width, 44))
    base.alpha_composite(body, (offset_x, offset_y))
    layer = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
    layer.alpha_composite(
        image.crop((0, 0, image.width, 44)),
        (offset_x, offset_y))
    layer = layer.rotate(
        angle, resample=Image.NEAREST,
        center=(offset_x + 34, offset_y + 46))
    if kind == 'reveal':
        # 임계값은 원본 프레임 좌표 기준이다. 수직 검
        # 끝이 y<0까지 나가므로 음수 임계값도 쓴다.
        layer.paste((0, 0, 0, 0),
                    (0, 0, canvas_size[0], offset_y + value))
    base.alpha_composite(layer)
    # 인코더 초기 커서가 첫 행을 가리켜야 하므로 빈
    # 위쪽·왼쪽을 잘라내고 자른 만큼 앵커를 옮긴다.
    bbox = base.getbbox()
    assert bbox is not None
    return (base.crop(bbox),
            anchor_x + bbox[0] - offset_x,
            anchor_y + bbox[1] - offset_y)


def build_frames(char_frames, aura_frames):
    """방향 그룹 오라를 5틱마다 넘기는 슬롯별 합성본."""
    assert len(aura_frames) == 36, len(aura_frames)
    frames = []       # (이미지, 앵커X, 앵커Y)
    slot_steps = []   # 슬롯별 프레임 번호 목록(틱 순서)
    # 14~16은 같은 동작이라 합성본을 공유한다.
    shared_ability = None
    for slot, (poses, pose_ticks, total, aura_start,
               _, _) in enumerate(SLOTS):
        if slot in (15, 16) and shared_ability is not None:
            slot_steps.append(shared_ability)
            continue
        steps = []
        tick = 0
        while tick < total:
            if pose_ticks is None:
                # 공격 슬롯처럼 프레임별 길이가 다른 경우.
                pose_tick = 0
                for pose, duration in poses:
                    if tick < pose_tick + duration:
                        next_pose = pose_tick + duration
                        break
                    pose_tick += duration
                else:  # pragma: no cover
                    raise AssertionError((slot, tick, total))
            else:
                pose = poses[(tick // pose_ticks) % len(poses)]
                next_pose = (tick // pose_ticks + 1) * pose_ticks
            # 오라는 슬롯 방향 그룹 6프레임만 5틱마다 넘긴다.
            # aura_start가 None인 공격 슬롯은 오라 없이
            # 포즈 경계(2틱)만으로 프레임을 나눈다.
            aura_index = (tick // AURA_TICKS) % 6
            if aura_start is None:
                aura_frame = None
                next_aura = total
            else:
                aura_frame = aura_frames[aura_start + aura_index]
                next_aura = (tick // AURA_TICKS + 1) * AURA_TICKS
            next_tick = min(total, next_pose, next_aura)
            # 대기 슬롯만 캐릭터와 오라를 함께 1~2px
            # 흔들어 숨쉬게 한다.
            bob_dy = IDLE_BOB[aura_index] if slot < 3 else 0
            # 옆모습 공격 세트는 이미 왼쪽을 보므로
            # 거울상으로 뒤집지 않는다.
            char_frame = attack_pose_frame(char_frames, pose)
            if slot in (6, 7, 8):
                # 패배 오라는 무릎 꿇은 자세 높이에 맞춰
                # 줄이고 중심을 자세 중심에 맞춘다.
                idle_frame = char_frames[[6, 42, 78][slot - 6]]
                aura_frame = fit_defeat_aura(
                    char_frame, idle_frame, aura_frame)
            image, anchor_x, anchor_y = composite(
                char_frame, aura_frame, bob_dy)
            steps.append((tick, next_tick - tick, len(frames)))
            frames.append((image, anchor_x, anchor_y))
            tick = next_tick
        slot_steps.append(steps)
        if slot == 14:
            shared_ability = steps
    return frames, slot_steps


def encode_frame(image, palette_index):
    """RGBA 이미지를 OBS 프레임 픽셀 데이터로 인코딩한다.

    원본 규약(63회차): 구간 수 = 리터럴 구간 수이고
    종료 구간 00 00은 붙이지 않는다(원본 프레임 7,862개 중
    7,718개가 이 형태). 예전 인코더는 구간 수+1에 00 00을
    전진량 자리에 넣어 종료 헤더가 없었다. 현재 pak의
    커스텀 OBS 507/508/509는 재포장하지 않으므로 그대로고,
    다음 재실행부터 원본 규약으로 쓴다. 디코더는 구간 수를
    버리므로 양쪽 다 읽힌다.
    가로 런이 1023픽셀을 넘으면 구간을 나눠 쓰고, 부분
    알파(0/255 아닌 값)는 불투명으로 바꾸지 않고 거부한다
    (64회차).
    """
    width, height = image.size
    # 커서가 피치 640 선형 버퍼 기준이라 너비 640 초과
    # 프레임은 이 형식으로 표현할 수 없다.
    assert width <= 640, f"프레임 너비 {width} > 640"
    pixels = image.load()
    runs = []  # (선형 커서, 팔레트 인덱스 목록)
    for y in range(height):
        x = 0
        while x < width:
            alpha = pixels[x, y][3]
            assert alpha in (0, 255), \
                f"부분 알파 픽셀 ({x},{y}) alpha={alpha}"
            if alpha == 0:
                x += 1
                continue
            start = x
            indices = []
            while x < width and pixels[x, y][3] != 0:
                assert pixels[x, y][3] == 255, \
                    f"부분 알파 픽셀 ({x},{y})"
                indices.append(palette_index[pixels[x, y][:3]])
                x += 1
            # 구간 헤더 2바이트로는 1023픽셀까지만 적힌다.
            for offset in range(0, len(indices), 1023):
                runs.append((y * 640 + start + offset,
                             indices[offset:offset + 1023]))
    if not runs:
        return b"\0\0"  # 원본 빈 프레임 형태
    assert len(runs) <= 0xFFFF, len(runs)
    body = bytearray()
    cursor = 0
    for index, (start, indices) in enumerate(runs):
        if index:
            advance = start - cursor
            assert advance <= 0xFFFF, \
                f"투명 간격 {advance} > 65535 (표현 불가)"
            body += struct.pack("<H", advance)
        body += bytes((len(indices) // 4, len(indices) % 4))
        body += bytes(indices)
        cursor = start + len(indices)
    # 초기 커서는 첫 구간의 시작 위치여야 한다. 0으로 두면
    # 디코더가 첫 픽셀만큼 전체를 왼쪽으로 밀어, 오라 첫
    # 픽셀 x가 프레임마다 달라 캐릭터가 흔들려 보인다
    # (2026-12-20 실기기 보고). 첫 구간은 항상 y=0이다.
    # 첫 행에 픽셀이 없어도 초기 커서 u16으로 기록할 수
    # 있다(72회차, 원본 프레임 166개가 640 이상). 65,535를
    # 넘으면 표현 불가라 struct.error 대신 명확히 거부한다
    # (70회차).
    assert runs[0][0] <= 0xFFFF, \
        f"초기 커서 {runs[0][0]} > 65535 (표현 불가)"
    return struct.pack("<HH", len(runs),
                       runs[0][0]) + bytes(body)


def encode_obs(frames, slot_steps, slots=SLOTS):
    # 빈 프레임·빈 슬롯·음수 길이는 파서가 거부하거나
    # 애니메이션이 사라지는 OBS를 만들므로 먼저 막는다
    # (76회차).
    assert frames, "프레임 0개 OBS는 만들지 않음"
    assert len(frames) <= 5000, len(frames)
    assert slots, "슬롯 0개 OBS는 만들지 않음"
    assert len(slot_steps) == len(slots), \
        (len(slot_steps), len(slots))
    for image, _ax, _ay in frames:
        assert image.mode == "RGBA", image.mode
        assert 0 < image.width <= 32767 \
            and 0 < image.height <= 32767, image.size
    for slot, (_, _, total, _, effects, sounds) in enumerate(slots):
        steps = slot_steps[slot]
        if total == -1:
            # 빈 슬롯 규격: 레코드가 없어야 한다.
            assert not steps and not effects and not sounds, slot
            continue
        assert total > 0, (slot, total)
        assert steps, f"슬롯 {slot} 프레임 단계 없음"
        for tick, duration, frame in steps:
            assert 0 <= tick < total and duration > 0, \
                (slot, tick, duration, total)
            assert 0 <= frame < len(frames), (slot, frame)
        for start, duration, effect, variant, dx, dy in effects:
            assert 0 <= start < total and duration > 0, \
                (slot, start, duration, total)
            assert effect >= 0 and variant >= 0, (slot, effect)
        for start, duration, sound in sounds:
            assert 0 <= start < total and duration > 0, \
                (slot, start, duration, total)
            assert sound >= 0, (slot, sound)
        # 레코드 필드는 i16이다. 상한을 넘으면 struct.error로
        # 죽지 않고 여기서 거부한다(94회차).
        assert total <= 32767, (slot, total)
        i16_fields = []
        for tick, duration, frame in steps:
            i16_fields += [tick, duration, frame]
        for start, duration, effect, variant, dx, dy in effects:
            i16_fields += [start, duration, effect, variant, dx, dy]
        for start, duration, sound in sounds:
            i16_fields += [start, duration, sound]
        assert all(-32768 <= value <= 32767
                   for value in i16_fields), (slot, i16_fields)
    colors = sorted({pixel[:3]
                     for image, _, _ in frames
                     for pixel in image.getdata() if pixel[3]})
    assert len(colors) <= 255, len(colors)
    # 실제 픽셀이 컬러키 마젠타와 같으면 앱에서만
    # 투명해진다(80회차).
    assert (252, 0, 252) not in colors, \
        "컬러키 마젠타와 같은 실제 픽셀 색"
    palette_index = {color: i for i, color in enumerate(colors)}
    palette = bytearray()
    for color in colors:
        palette += bytes(color)
    # 컬러키(인덱스 255)는 쓰지 않는 마젠타로 둔다.
    palette += b"\xfc\0\xfc" * (256 - len(colors))

    header = bytearray(128)
    header[17] = 255
    struct.pack_into("<H", header, 66, len(frames))
    out = bytearray(struct.pack("<I", 1))
    out += header
    for image, anchor_x, anchor_y in frames:
        assert -32768 <= anchor_x <= 32767 \
            and -32768 <= anchor_y <= 32767, \
            (anchor_x, anchor_y)
        assert image.width <= 32767 and image.height <= 32767, \
            image.size
        data = encode_frame(image, palette_index)
        out += struct.pack("<Ihhhh", len(data), image.width,
                           image.height, anchor_x, anchor_y)
        out += data
    out += palette

    out += struct.pack("<I", len(slots))
    for slot, (_, _, total, _, effects, sounds) in enumerate(slots):
        records = []
        for tick, duration, frame in slot_steps[slot]:
            records.append((tick, duration, 0, 0, frame,
                            9, 9, 9, 9))
            if tick == 0:
                records.append((0, 1, 4, 1, 9, 9, 9, 9, 9))
        for start, duration, effect, variant, dx, dy in effects:
            records.append((start, duration, 2, effect, variant,
                            dx, dy, 0, 9))
        for start, duration, sound in sounds:
            records.append((start, duration, 1, sound, 9,
                            9, 9, 9, 9))
        # 원본 OBS 레코드는 시작 틱 순이다(79회차).
        # stable sort라 같은 틱의 프레임/효과/소리 순서는
        # 만든 순서대로 유지된다.
        records.sort(key=lambda record: record[0])
        out += struct.pack("<iI", total, len(records))
        for record in records:
            out += struct.pack("<9h", *record)
    return bytes(out), len(colors)

def load_pc_frames(path, expected_count, expected_max):
    """PC게임 OBS 메인 스프라이트 프레임을 읽는다.

    컨테이너는 주사위 OBS와 다르다. 파일 헤더의
    스프라이트 표 첫 항목이 메인 스프라이트 오프셋이고,
    그 뒤에 프레임 수·최대 ID·팔레트 768바이트·
    프레임 표(id u16 + 절대 오프셋 u32)가 이어진다.
    프레임 헤더는 id u16/데이터 크기 u32/너비·높이·
    앵커X·앵커Y i16이며 픽셀 RLE는 주사위 OBS와
    같은 구간 형식이지만 구간 수를 지켜야 말미
    4바이트를 오독하지 않는다.
    반환값은 프레임 ID -> (이미지, 앵커X, 앵커Y)다.

    오프셋·팔레트·프레임 표·페이로드 길이를 전부 검사하고
    중복 프레임 ID를 거부한다(64회차). 잘린 입력은
    struct.error/IndexError가 아니라 assert로 멈춘다.
    """
    data = Path(path).read_bytes()
    assert len(data) >= 12, f"{path}: 너무 작음"
    sprite_count = struct.unpack_from("<H", data, 2)[0]
    assert sprite_count >= 1, path
    # 선언 스프라이트 수와 표 항목을 대조한다(109회차).
    # @4는 표 항목 수(=스프라이트 수-1), 표는 @12부터
    # (id u16, 오프셋 u32)가 id 1부터 이어진다.
    table_count = struct.unpack_from("<H", data, 4)[0]
    assert table_count == sprite_count - 1, \
        (path, sprite_count, table_count)
    assert 12 + table_count * 6 <= len(data), path
    table_offsets = []
    for index in range(table_count):
        entry_id, entry_offset = struct.unpack_from(
            "<HI", data, 12 + index * 6)
        assert entry_id == index + 1, (path, entry_id)
        assert entry_offset < len(data), (path, entry_offset)
        table_offsets.append(entry_offset)
    assert table_offsets == sorted(table_offsets), path
    _, sprite_offset = struct.unpack_from("<HI", data, 6)
    assert sprite_offset + 7 + 768 <= len(data), \
        f"{path}: 스프라이트 오프셋/팔레트 범위 밖"
    _, frame_count, max_id = struct.unpack_from(
        "<HHH", data, sprite_offset)
    assert frame_count == expected_count \
        and max_id == expected_max, (frame_count, max_id)
    palette = data[sprite_offset + 7:sprite_offset + 7 + 768]
    table = sprite_offset + 7 + 768
    assert table + frame_count * 6 <= len(data), \
        f"{path}: 프레임 표 범위 밖"
    frames = {}
    for index in range(frame_count):
        frame_id, offset = struct.unpack_from(
            "<HI", data, table + index * 6)
        assert frame_id not in frames, \
            f"{path}: 중복 프레임 ID {frame_id}"
        assert offset + 14 <= len(data), \
            f"{path}: 프레임 {frame_id} 헤더 범위 밖"
        header_id, size, width, height, anchor_x, anchor_y = \
            struct.unpack_from("<HIhhhh", data, offset)
        assert header_id == frame_id
        assert width > 0 and height > 0, \
            f"{path}: 프레임 {frame_id} 크기 {width}x{height}"
        assert offset + 14 + size <= len(data), \
            f"{path}: 프레임 {frame_id} 페이로드 범위 밖"
        payload = data[offset + 14:offset + 14 + size]
        assert len(payload) >= 4, \
            f"{path}: 프레임 {frame_id} 페이로드 너무 작음"
        segments, cursor = struct.unpack_from("<HH", payload, 0)
        image = Image.new("RGBA", (width, height), (0, 0, 0, 0))
        pixels = image.load()
        pos = 4
        for segment in range(segments):
            assert pos + 2 <= len(payload), \
                f"{path}: 프레임 {frame_id} 구간 헤더 잘림"
            assert payload[pos + 1] <= 3, \
                f"{path}: 프레임 {frame_id} 구간 헤더 오류"
            count = payload[pos] * 4 + payload[pos + 1]
            pos += 2
            if count == 0:
                break
            assert pos + count <= len(payload), \
                f"{path}: 프레임 {frame_id} 픽셀 잘림"
            for j in range(count):
                y, x = divmod(cursor + j, 640)
                color = payload[pos + j]
                assert 0 <= x < width and 0 <= y < height, \
                    f"{path}: 프레임 {frame_id} 밖 픽셀 ({x},{y})"
                pixels[x, y] = (
                    *palette[color * 3:color * 3 + 3], 255)
            pos += count
            cursor += count
            if segment < segments - 1:
                assert pos + 2 <= len(payload), \
                    f"{path}: 프레임 {frame_id} 전진량 잘림"
                cursor += struct.unpack_from(
                    "<H", payload, pos)[0]
                pos += 2
        # 페이로드 꼬리는 원본 규약의 4바이트뿐이다.
        # 그 이상 붙은 쓰레기를 수용하지 않는다(74회차).
        # 실제 커스텀 원본(0507/0508/1277) 전 프레임이
        # 정확히 4바이트 꼬리다.
        assert len(payload) - pos == 4, \
            f"{path}: 프레임 {frame_id} 페이로드 꼬리 " \
            f"{len(payload) - pos}바이트"
        frames[frame_id] = (image, anchor_x, anchor_y)
    # 프레임 ID 집합은 0..max_id 전부여야 한다(70회차).
    assert set(frames) == set(range(expected_max + 1)), \
        f"{path}: 프레임 ID 집합 불일치"
    return frames


def load_pc_fire_frames(path):
    """PC게임 OBS 0508 불 효과 프레임(75개)을 읽는다."""
    return load_pc_frames(path, 75, 74)


def validate_pcm_wav(data, label):
    """RIFF/WAVE PCM 소리인지 검증한다(54회차).

    WAVE 서명·RIFF 크기·fmt/data 청크와 PCM 형식을 확인한다.
    fmt가 data보다 먼저 와야 하고 byteRate·blockAlign·
    샘플레이트 하한·홀수 PCM까지 본다(69회차).
    """
    assert len(data) >= 44, label
    assert data[:4] == b"RIFF" and data[8:12] == b"WAVE", label
    riff_size = struct.unpack_from("<I", data, 4)[0]
    # 마지막 패딩 누락 허용(109회차).
    assert riff_size + 8 in (len(data), len(data) + 1), (label, riff_size, len(data))
    fmt = None
    pcm = None
    pos = 12
    while pos + 8 <= len(data):
        chunk = data[pos:pos + 4]
        size = struct.unpack_from("<I", data, pos + 4)[0]
        body = data[pos + 8:pos + 8 + size]
        assert len(body) == size, (label, chunk)
        if chunk == b"fmt ":
            assert fmt is None and size >= 16, label
            assert pcm is None, label
            if size > 16:
                assert size >= 18, label
                cb_size = struct.unpack_from("<H", body, 16)[0]
                assert cb_size == size - 18, (label, cb_size, size)
            fmt = struct.unpack_from("<HHIIHH", body, 0)
        elif chunk == b"data":
            assert fmt is not None, \
                f"{label}: data 청크가 fmt보다 앞"
            assert pcm is None, label
            pcm = body
        pos += 8 + size + (size & 1)
    assert pos in (len(data), len(data) + 1), label
    assert fmt is not None and pcm, label
    audio_format, channels, rate, byte_rate, align, bits = fmt
    assert audio_format == 1 and 1 <= channels <= 2 \
        and 8000 <= rate <= 192000 and bits == 16, (label, fmt)
    assert align == channels * bits // 8, (label, fmt)
    assert byte_rate == rate * align, (label, fmt)
    assert len(pcm) % align == 0, (label, len(pcm))
    return data



def build_fire_obs(fire_frames):
    """0508 소환·휘두르기 프레임을 주사위 OBS로 바꾼다.

    슬롯 3은 원본 옆모습 휘두르기 프레임 25~36을
    검 자세 구간에 맞춰 총 23틱으로 재생한다. 슬롯
    9~13은 소환·소멸용 정면 수직 불기둥
    50만 밝기 25/50/65/85/100% 단계로 담은
    것이다. 대각선인 51/52는 소환 구간에 쓰지
    않는다. 나머지 슬롯은 빈 슬롯(-1)이다.
    소환·소멸은 모양·앵커가 원본 그대로고
    밝기만 비율대로 낮췄다.
    """
    selected = FIRE_SWING_FRAMES + [
        frame_id for frame_id, _ in FIRE_FADE_STEPS]
    frames = [fire_frames[frame_id]
              for frame_id in FIRE_SWING_FRAMES]
    for frame_id, brightness in FIRE_FADE_STEPS:
        image, anchor_x, anchor_y = fire_frames[frame_id]
        dimmed = Image.new("RGBA", image.size)
        dimmed.putdata([
            (red * brightness // 100,
             green * brightness // 100,
             blue * brightness // 100, alpha)
            for red, green, blue, alpha in image.getdata()])
        frames.append((dimmed, anchor_x, anchor_y))
    swing_steps = []
    tick = 0
    for index, duration in enumerate(FIRE_SWING_DURATIONS):
        swing_steps.append((tick, duration, index))
        tick += duration
    assert tick == 23
    summon_steps = [[(0, duration,
                      len(FIRE_SWING_FRAMES) + index)]
                    for index, duration in
                    enumerate(FIRE_SUMMON_DURATIONS)]
    empty = (None, None, -1, None, [], [])
    slots = [empty, empty, empty,
             (None, None, 23, None, [], []),
             empty, empty, empty, empty, empty] + [
                 (None, None, duration, None, [], [])
                 for duration in FIRE_SUMMON_DURATIONS]
    slot_steps = [[], [], [], swing_steps,
                  [], [], [], [], []] + summon_steps
    obs, color_count = encode_obs(frames, slot_steps, slots)
    # 변환본을 다시 읽어 원본 프레임과 픽셀·앵커가
    # 같은지, 슬롯 타이밍이 맞는지 확인한다.
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(sprites) == 1
    assert len(sprites[0].frames) == len(selected)
    assert [a.total_ticks for a in animations] == \
        [-1, -1, -1, 23, -1, -1, -1, -1, -1,
         3, 4, 4, 5, 14]
    assert animations[3].frame_steps == swing_steps
    for index, steps in enumerate(summon_steps):
        assert animations[9 + index].frame_steps == steps
    # 0508 자체에는 소리 이벤트가 없어야 한다.
    assert all(not [r for r in a.records if r[2] == 1]
               for a in animations)
    for index, frame_id in enumerate(selected):
        image, anchor_x, anchor_y = frames[index]
        frame = sprites[0].frames[index]
        assert (frame.width, frame.height) == image.size
        assert (frame.anchor_x, frame.anchor_y) == \
            (anchor_x, anchor_y)
        rgba = decode_frame(frame, sprites[0].palette)
        # 소환 프레임은 밝기를 낮춘 본이 정본이다(93회차
        # 색 비교). 원본과 비교하면 밝기 단계가 걸린다.
        assert_frame_pixels_equal(
            rgba, frames[index][0], frame_id)
    return obs, color_count


def find_custom_file(name):
    """커스텀 원본 파일(0508.obs, 0309/0310/0311.snd)을 찾는다."""
    here = Path(__file__).resolve().parent
    candidates = [
        here / "../ios-port/custom/veramod-awakened" / name,
        here / "../custom/veramod-awakened" / name,
        Path.home() / "workspace/games/4leaf/ios-port/custom"
        / "veramod-awakened" / name,
    ]
    for candidate in candidates:
        if candidate.exists():
            return candidate
    raise SystemExit(f"{name}을 찾지 못했다: {candidates}")


def put_cstring(data, offset, length, text):
    encoded = text.encode("cp949")
    assert len(encoded) < length, text
    data[offset:offset + length] = encoded + b"\0" * (
        length - len(encoded))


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
    # 능력치: [2]방어4 [3]소드(1) [4]Destroy+Block(900)
    # [6]공격4 [7]이동2(삼각 주사위 2개) [8]소환205
    # (2026-12-23 사용자 지정) [9]지력1. [5]는 기존
    # 베라모드 값을 둔다.
    stats = {2: 4, 3: 1, 4: ABILITY_ID, 6: 4, 7: 2,
             8: 205, 9: 1}
    for index, value in stats.items():
        struct.pack_into("<H", data, 448 + index * 2, value)
    return bytes(data)


def build_abl(items):
    """GS ABL을 복제해 Destroy+Block으로 바꾼다."""
    # 짧은 ABL에서 struct.error가 아니라 assert로 멈추고
    # 복제 원본이 GS인지 본다(98회차).
    assert len(items["ABL/0056.abl"]) == 344
    from dice_parse import parse_abl
    source_abl = parse_abl(items["ABL/0056.abl"])
    assert source_abl["name"] == "GS" \
        and source_abl["id"] == 56 \
        and source_abl["gauge_cap"] == 74, source_abl
    data = bytearray(items["ABL/0056.abl"])
    struct.pack_into("<I", data, 252, 74)  # 게이지 최대치(GS와 동일)
    struct.pack_into("<I", data, 256, ABILITY_ID)
    put_cstring(data, 260, 64, "Destroy+Block")
    # GS 꼬리 필드(트리거/효과 타입/보정량) 잔존 제거.
    # 나야트레이 ABL/0901과 같은 처리다(66회차). 현재
    # dice.pak ABL/0900은 재포장 전까지 옛 꼬리가 남는다.
    struct.pack_into("<H", data, 326, 0)
    struct.pack_into("<H", data, 330, 0)
    struct.pack_into("<I", data, 332, 0)
    return bytes(data)


def assert_frame_pixels_equal(rgba, image, label):
    """디코딩 RGBA가 원본 이미지와 색상까지 같은지 본다.

    알파 위치만 비교하면 팔레트 색상 교체 오류를 못 잡는다
    (93회차). 투명 픽셀의 RGB는 의미가 없어 알파만 본다.
    """
    assert len(rgba) == image.width * image.height * 4, label
    pixels = image.load()
    for y in range(image.height):
        for x in range(image.width):
            offset = (y * image.width + x) * 4
            source = pixels[x, y]
            assert rgba[offset + 3] == source[3], (label, x, y)
            if source[3]:
                assert tuple(rgba[offset:offset + 3]) \
                    == source[:3], (label, x, y)


def verify(obs, source_frames=None, char_frames=None):
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(sprites) == 1
    assert len(animations) == 17, len(animations)
    assert [a.total_ticks for a in animations] == \
        [slot[2] for slot in SLOTS]
    # 대기는 방향 오라 6프레임이 5틱씩, 총 30틱이며
    # 숨쉬기 때문에 프레임이 전부 다르다.
    for slot in range(3):
        steps = animations[slot].frame_steps
        assert [(s[0], s[1]) for s in steps] == \
            [(tick, AURA_TICKS) for tick in range(0, 30, AURA_TICKS)], \
            (slot, steps)
        assert len({s[2] for s in steps}) == 6, slot
    # 이동은 걷는 방향 오라 6프레임이 5틱씩, 총 30틱이다.
    for slot in range(3, 6):
        steps = animations[slot].frame_steps
        assert [(s[0], s[1]) for s in steps] == \
            [(tick, AURA_TICKS) for tick in range(0, 30, AURA_TICKS)], \
            (slot, steps)
        assert len({s[2] for s in steps}) == 6, slot
    # 공격은 검 등장 -> 휘두르기 -> 검 귀환 순서로
    # 한 번만 재생된다. 오라 경계(5틱)가 섞이면
    # 단계 수가 ATTACK_STEPS보다 많아진다.
    attack_steps = animations[12].frame_steps
    expected_starts = []
    tick = 0
    for _, duration in ATTACK_STEPS:
        expected_starts.append((tick, duration))
        tick += duration
    assert tick == ATTACK_TOTAL_TICKS == 82
    assert [(s[0], s[1]) for s in attack_steps] == \
        expected_starts, attack_steps
    attack_frames = [step[2] for step in attack_steps]
    assert len(attack_frames) == len(ATTACK_STEPS)
    # 불 효과는 PC게임 0508 소환+휘두르기다.
    attack_effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
                      for r in animations[12].records if r[2] == 2]
    assert attack_effects == ATTACK_FIRE_EFFECTS, attack_effects
    # 소리는 소환 309·휘두르기 311·소멸 310, 각 한 번이다.
    attack_sounds = [(r[0], r[1], r[3])
                     for r in animations[12].records if r[2] == 1]
    assert attack_sounds == ATTACK_SOUNDS, attack_sounds
    if source_frames is not None and char_frames is not None:
        # 공격 프레임은 오라 합성 없이 옆모습 캐릭터
        # 원본(등장·소멸은 수직으로 세운 검을 잘라낸
        # 원본, 기울기는 검날만 돌린 원본)과 같아야 한다.
        for frame_index, (pose, _) in zip(
                attack_frames, ATTACK_STEPS):
            image, anchor_x, anchor_y = source_frames[frame_index]
            char_image, char_x, char_y = attack_pose_frame(
                char_frames, pose)
            assert (anchor_x, anchor_y) == (char_x, char_y), pose
            assert image.size == char_image.size, pose
            assert image.tobytes() == char_image.tobytes(), pose
    for index, frame in enumerate(sprites[0].frames):
        rgba = decode_frame(frame, sprites[0].palette)
        if source_frames is not None:
            # 디코딩 픽셀이 합성본과 색상까지 같아야 한다
            # (93회차). 초기 커서가 틀리면 여기서 어긋난다.
            image = source_frames[index][0]
            assert (frame.width, frame.height) == image.size
            assert_frame_pixels_equal(rgba, image, index)
    return len(sprites[0].frames)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--char-zip", required=True)
    parser.add_argument("--aura-zip", required=True)
    parser.add_argument("--pak", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--fire-obs",
                        help="PC게임 OBS 0508 원본 경로")
    parser.add_argument("--summon-sound",
                        help="PC게임 검 소환 소리 309 원본 경로")
    parser.add_argument("--swing-sound",
                        help="PC게임 검 휘두르기 소리 311 원본 경로")
    parser.add_argument("--vanish-sound",
                        help="PC게임 검 사라지는 소리 310 원본 경로")
    parser.add_argument("--preview",
                        help="합성 미리보기 PNG를 쓸 경로")
    args = parser.parse_args()

    # 출력(미리보기·pak)이 입력 원본을 덮지 않게 먼저
    # 검사하고, 입력 전부 읽은 뒤에야 미리보기를 쓴다
    # (74회차). --pak과 --out이 같은 제자리 갱신은 허용한다.
    fire_path = Path(args.fire_obs) if args.fire_obs \
        else find_custom_file("0508.obs")
    summon_path = Path(args.summon_sound) if args.summon_sound \
        else find_custom_file("0309.snd")
    swing_path = Path(args.swing_sound) if args.swing_sound \
        else find_custom_file("0311.snd")
    vanish_path = Path(args.vanish_sound) if args.vanish_sound \
        else find_custom_file("0310.snd")
    input_paths = [Path(args.char_zip), Path(args.aura_zip),
                   fire_path, summon_path, swing_path,
                   vanish_path]
    for output in (args.preview, args.out):
        if not output:
            continue
        resolved = Path(output).resolve()
        for input_path in input_paths:
            # 하드링크 미리보기도 원본을 덮는다(94회차).
            assert resolved != input_path.resolve() \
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
    char_frames = load_frames(args.char_zip)
    aura_frames = recolor_aura_frames(load_frames(args.aura_zip))
    frames, slot_steps = build_frames(char_frames, aura_frames)
    obs, color_count = encode_obs(frames, slot_steps)
    frame_count = verify(obs, frames, char_frames)
    fire_obs, fire_colors = build_fire_obs(
        load_pc_fire_frames(fire_path))
    summon_sound = validate_pcm_wav(
        summon_path.read_bytes(), summon_path)
    swing_sound = validate_pcm_wav(
        swing_path.read_bytes(), swing_path)
    vanish_sound = validate_pcm_wav(
        vanish_path.read_bytes(), vanish_path)
    items = read_4lpk(Path(args.pak))
    items[f"CHR/{CHAR_ID:04d}.chr"] = build_chr(items)
    items[f"OBS/{CHAR_ID}.obs"] = obs
    items["OBS/508.obs"] = fire_obs
    # 앱 playSoundID(309/311/310)는 SND/309.snd,
    # SND/311.snd, SND/310.snd를 찾는다. 이전 소환 85는 뺀다.
    items.pop("SND/85.snd", None)
    items["SND/309.snd"] = summon_sound
    items["SND/311.snd"] = swing_sound
    items["SND/310.snd"] = vanish_sound
    items[f"ABL/{ABILITY_ID:04d}.abl"] = build_abl(items)
    # 초상 원본 chm_112의 주인 CHR 136이 베라모드인지
    # 대조한다(98회차).
    from dice_parse import parse_chr
    owner = parse_chr(items["CHR/0136.chr"])
    assert owner["name"] == "베라모드" \
        and owner["obs_id"] == "1210", owner
    items[f"CardData/chm_{CHAR_ID}.gif"] = \
        items["CardData/chm_112.gif"]
    items = dict(sorted(items.items()))
    total = pack(items, Path(args.out))
    assert read_4lpk(Path(args.out)) == items
    if args.preview:
        # 대기 앞 숨쉬기 6프레임, 대기 옆/뒤, 공격 중간,
        # 패배 옆을 나란히 보여준다.
        picks = [step[2] for step in slot_steps[2]] + \
            [slot_steps[1][0][2], slot_steps[0][0][2],
             slot_steps[12][3][2], slot_steps[7][0][2]]
        sheet = Image.new("RGBA", (180 * len(picks), 190),
                          (105, 112, 120, 255))
        for i, frame_index in enumerate(picks):
            image, anchor_x, anchor_y = frames[frame_index]
            sheet.alpha_composite(
                image, (i * 180 + 90 + anchor_x, 170 + anchor_y))
        sheet.convert("RGB").save(args.preview)
    digest = hashlib.md5(Path(args.out).read_bytes()).hexdigest()
    print(f"{args.out}: {len(items)} entries, {total} bytes, "
          f"md5 {digest}")
    print(f"OBS/{CHAR_ID}.obs: {len(obs)} bytes, "
          f"{frame_count} frames, {color_count} colors")
    print(f"OBS/508.obs: {len(fire_obs)} bytes, "
          f"{len(FIRE_SWING_FRAMES) + len(FIRE_FADE_STEPS)} "
          f"frames, {fire_colors} colors")
    print(f"SND/309.snd: {len(summon_sound)} bytes")
    print(f"SND/311.snd: {len(swing_sound)} bytes")
    print(f"SND/310.snd: {len(vanish_sound)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
