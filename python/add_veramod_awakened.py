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
두른다. 공격 연출은 2026-12-23 사용자가 확정해
dice.pak에 넣으라고 한 샘플 GIF
veramod-awakened-empty-hand-summon-side.gif 기준이다.
빈손으로 수직 치켜든 frame_118에서 불이 주먹 위에
자라고, 그 안에서 틀어진 칼날이 수직으로 서며 넓은
가드 아래 주먹이 붙고 손잡이 뒷부분은 보이지 않는다.
수직 검은 옆모습 frame_068의 큰 검(넓은 가드·두꺼운
틀어진 칼날)을 주먹 축으로 30도 돌려 수직으로 세운
것이며, 사진 픽셀을 가져다 쓴 게 아니라 원본 프레임
합성이다. frame_035의 작은 검을 얹으면 실기기에서
칼날이 가늘고 가드가 작아 기준 사진과 달라 보였다
(2026-12-24 실기기 사진). 유지 뒤
검만 12도·24도·30도 기울여 frame_067 대각선으로
넘어가 frame_058~063으로 한 번 휘두르고, 잔불이
남은 마무리 뒤 frame_063 잔상(체커보드 반투명)을
뒤에 남긴 채 수직 자세로 돌아와 불 속에서 검이
사라지고 빈손으로 끝난다. 샘플 31프레임·약 3.68초를
30틱/초로 바꿔 총 112틱 한 번만 재생한다.
불 효과는 PC게임 OBS 0508 원본 프레임만 쓴다.
소환·소멸 불은 정면 50을 17x60으로 맞춰 밝은 줄
중심이 검 중심축 x≈41·윗변 y=-142·밑동 주먹에
붙이고, 위쪽을 28/10/4/0/8px 잘라낸 단계로
아래에서 위로 자라며 검 안에서 잦아들게 한다.
수직 유지 구간에서는 불을 반복하지 않는다. 정면
50은 어두운 몸통과 밝은 줄이 나뉜 그림이라 가산
합성으로 유지 구간 내내 반복하면 칼날 옆에 불이
두 줄기로 갈려 보였다(2026-12-24 실기기 사진). 휘두르기 궤적은 옆모습
프레임 27~36을 frame_060 시작에 맞춰 23틱 재생한다.
소리는 PC게임 원본으로, 불 소환 시작 7틱에
309(SND/309.snd), 휘두르기 궤적 시작 58틱에
311(SND/311.snd), 검 소멸 시작 86틱에
310(SND/310.snd)을 한 번씩 직접 둔다.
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
from pack_dice import (assert_out_path_available,
                       assert_preview_path_available,  # noqa: E402
                       check_zip_limits, is_same_file, pack,
                       read_4lpk, read_zip_entry)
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
# 공격은 2026-12-23 확정 샘플 GIF 기준이다.
# 빈손 frame_118(22틱, 불이 자라는 동안) ->
# 수직 검 유지(18틱) -> 검만 12/24/30도 기울이기
# (각 3틱) -> frame_067 대각선(3틱) ->
# frame_058~062 휘두르기(각 3틱) -> frame_063
# 마무리·잔불(14틱) -> frame_063 잔상 뒤 수직
# 복귀(5틱) -> 수직 검 소멸 구간(14틱) ->
# 빈손(12틱), 총 112틱이다. 샘플 프레임 길이
# (220/130/130/120/110/110/150/320/90...ms)를
# 30틱/초로 반올림해 같은 자세끼리 합쳤다.
# 수직 검은 frame_068의 큰 검을 주먹 (40,-83)
# 축으로 30도 돌려 세운 합성이고, 기울기는 그
# 검만 같은 축으로 되돌린 것이다. 기울기 30도면
# frame_068 대각선 자세 그대로가 된다.
# 앱은 공격 슬롯 12를 loop 없이 한 번만 재생한다.
SWORD_TILT_ANGLES = [12, 24, 30]
ATTACK_STEPS = (
    [(118, 22), (('vertical', 0), 18)]
    + [(('tilt', angle), 3) for angle in SWORD_TILT_ANGLES]
    + [(67, 3), (58, 3), (59, 3), (60, 3), (61, 3),
       (62, 3), (63, 14), (('afterimage', 0), 5),
       (('vertical', 0), 14), (118, 12)])
ATTACK_TOTAL_TICKS = sum(duration for _, duration in ATTACK_STEPS)
# 불 효과는 PC게임 OBS 0508 원본 프레임만 쓴다.
# 소환·소멸은 정면 50을 17x60으로 맞춰
# (51,-46) 스폰으로 왼쪽 x=34·윗변 y=-142·
# 밑동 y=-82(주먹)에 붙인다. 밝은 줄 중심이
# 검 중심축 x≈41에 오게 한 값이다. 위쪽을
# 잘라낸 단계가 슬롯 9~13이며, 자른 만큼
# 앵커를 내려 밑동이 주먹에 붙은 채 아래에서
# 위로 자란다. 소환은 7틱부터 잘림
# 28/10/4/0/8px 단계로 자라고 30틱에 꺼져
# 수직 유지 구간(22~40틱) 후반에는 틀어진
# 칼날이 그대로 보인다. 정면 50을 유지 구간
# 내내 반복하면 어두운 몸통과 밝은 줄이 가산
# 합성에서 두 줄기로 갈려 보였다(2026-12-24
# 실기기 사진). 소멸은 86틱부터
# 8/0/28px 역순으로 104틱에 꺼진다.
# 휘두르기 궤적은 옆모습 프레임 27~36을
# frame_060 시작 58틱에 스폰해 자세·잔불에
# 맞춘 23틱으로 수직 복귀 시작 81틱에 끝낸다.
# 25~26은 검보다 먼저 나오는 작은 불꽃이라
# 샘플처럼 쓰지 않는다.
FIRE_SUMMON_FRAMES = [50]
# 정면 50 위쪽 잘림량(px). 슬롯 9~13이다.
FIRE_REVEAL_CROPS = [28, 10, 4, 0, 8]
# 변이 총 틱. 스폰 길이가 더 짧으면 앱이
# 레코드 길이까지만 보여준다.
FIRE_SUMMON_DURATIONS = [4, 4, 4, 10, 5]
FIRE_SWING_FRAMES = list(range(27, 37))
FIRE_SWING_TICKS = 2
FIRE_SWING_DURATIONS = [3, 3, 3, 2, 2, 2, 2, 2, 2, 2]
ATTACK_FIRE_EFFECTS = [(7, 4, 508, 9, 51, -46),
                       (11, 4, 508, 10, 51, -46),
                       (15, 4, 508, 11, 51, -46),
                       (19, 6, 508, 12, 51, -46),
                       (25, 5, 508, 13, 51, -46),
                       (58, 23, 508, 3, 0, 0),
                       (86, 4, 508, 13, 51, -46),
                       (90, 10, 508, 12, 51, -46),
                       (100, 4, 508, 9, 51, -46)]
# 소리는 사용자가 정확히 찾아준 PC게임 원본이다.
# 불 소환 시작 7틱에 309를 한 번, 휘두르기
# 궤적 시작 58틱에 311을 한 번, 검 소멸
# 시작 86틱에 310을 한 번만 직접 둔다.
# 0508 자체에는 소리 이벤트가 없다. 길이는
# 기존 레코드 길이 65/42/32틱을 유지하고
# 앱은 시작 틱에 재생한다.
ATTACK_SOUNDS = [(7, 65, 309), (58, 42, 311), (86, 32, 310)]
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
    # 12 공격. 확정 샘플 기준 빈손 소환 -> 한 번
    # 휘두르기 -> 잔상 복귀 -> 검 소멸이다. 칼 휘두를 때만 오라를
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
        def no_dup_keys(pairs):
            obj = {}
            for key, value in pairs:
                # 중복 키를 뒤 값으로 조용히 덮지 않는다
                # (123회차).
                assert key not in obj, \
                    f"frames.json 중복 키: {key}"
                obj[key] = value
            return obj
        raw_meta = json.loads(
            read_zip_entry(archive, meta_names[0],
                           max_bytes=16 * 1024 * 1024),
            object_pairs_hook=no_dup_keys)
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
            # APNG를 첫 프레임만 조용히 채택하지 않는다
            # (129회차).
            assert getattr(opened, "n_frames", 1) == 1, \
                png_names[0]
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

    정수 포즈는 원본 프레임 그대로다. ('vertical', 0)은
    빈손으로 수직 치켜든 frame_118 몸통에 옆모습
    frame_068의 큰 검(두꺼운 틀어진 칼날·넓은 가드)을
    주먹 (40,-83) 축으로 30도 돌려 수직으로 세운
    자세다. frame_068 몸통은 frame_118과 같은 자세라
    두 프레임의 차이 픽셀만 검으로 분리해 돌린다.
    위쪽 55px만 잘라 몸통 아래에 깔면 가드 가운데
    구슬 아래쪽이 주먹에 가려 잘려 보였다(2026-12-24
    실기기 사진). 수직에서는 검을 2px 올려 구슬이
    주먹 위에 온전히 앉게 하고, 칼날·가드(원본
    y<=-80)는 몸통 위에 다시 얹어 구슬을 살린다.
    손잡이 뒷부분은 몸통 뒤에 남아 수직에서는
    보이지 않고, 기울일수록 옆으로 드러난다.
    frame_035의 작은 검을 얹으면 칼날이 가늘고
    가드가 작아 기준 사진과 달라 보인다(2026-12-24
    실기기 사진). ('tilt', 각도)는 그 검만 같은 축으로
    왼쪽으로 기울인 중간 단계이며, 30도면 frame_068
    대각선 자세 그대로다. ('afterimage', 0)은 수직 자세 뒤에
    frame_063 마무리 자세를 체커보드로 남긴 잔상
    복귀 자세다. 새로 그린 그림은 없고 원본 픽셀을
    합성·회전·체커보드 처리한 것뿐이다.
    """
    if isinstance(pose, int):
        return char_frames[pose]
    kind, value = pose
    assert kind in ('vertical', 'tilt', 'afterimage'), pose
    # 상대 좌표 캔버스: x -80..99, y -160..59.
    offset_x, offset_y = 80, 160
    canvas = Image.new("RGBA", (180, 220), (0, 0, 0, 0))
    if kind == 'afterimage':
        ghost_image, ghost_x, ghost_y = char_frames[63]
        ghost = ghost_image.copy()
        pixels = ghost.load()
        for yy in range(ghost.height):
            for xx in range(ghost.width):
                if (xx + yy) % 2:
                    pixels[xx, yy] = (0, 0, 0, 0)
        canvas.alpha_composite(
            ghost, (offset_x + ghost_x, offset_y + ghost_y))
    body_image, body_x, body_y = char_frames[118]
    sword_image, sword_x, sword_y = char_frames[68]
    tilt = value if kind == 'tilt' else 0
    # 수직에서 2px, 기울기 12도에서 1px 올려 가드
    # 구슬이 주먹에 잘리지 않게 하고, 24도부터는
    # 원본 대각선 위치로 돌아온다.
    lift = round(2 * (30 - tilt) / 30)

    def sword_layer(guard_only):
        # frame_068과 빈손 frame_118의 차이만 검이다.
        # guard_only면 칼날·가드(원본 y<=-80)만 남겨
        # 몸통 위에 얹고, 손잡이는 뒤에 둔다.
        layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        pixels = layer.load()
        for yy in range(sword_image.height):
            rel_y = sword_y + yy
            if guard_only and rel_y > -80:
                continue
            for xx in range(sword_image.width):
                rel_x = sword_x + xx
                pixel = sword_image.getpixel((xx, yy))
                if not pixel[3]:
                    continue
                body_xx = rel_x - body_x
                body_yy = rel_y - body_y
                body_pixel = (
                    body_image.getpixel((body_xx, body_yy))
                    if 0 <= body_xx < body_image.width
                    and 0 <= body_yy < body_image.height
                    else (0, 0, 0, 0))
                if pixel != body_pixel:
                    pixels[offset_x + rel_x,
                           offset_y + rel_y - lift] = pixel
        # 수직은 -30도(시계 방향), 기울이기는 그만큼
        # 되돌려 30도에서 원본 대각선이 된다.
        return layer.rotate(
            -(30 - tilt), resample=Image.NEAREST,
            center=(offset_x + 40, offset_y - 83))

    # 검 전체를 먼저 깔고 몸통을 겹쳐 주먹이
    # 손잡이를 덮게 한 뒤, 칼날·가드만 위에 다시
    # 얹어 구슬 아래쪽이 잘리지 않게 한다.
    canvas.alpha_composite(sword_layer(False))
    canvas.alpha_composite(
        body_image, (offset_x + body_x, offset_y + body_y))
    canvas.alpha_composite(sword_layer(True))
    # 인코더 초기 커서가 첫 행을 가리켜야 하므로 빈
    # 위쪽·왼쪽을 잘라내고 자른 만큼 앵커를 옮긴다.
    bbox = canvas.getbbox()
    assert bbox is not None
    return (canvas.crop(bbox),
            bbox[0] - offset_x,
            bbox[1] - offset_y)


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
    # decode_frame 상한을 넘는 OBS를 만들지 않는다
    # (128회차).
    assert 0 < height <= 1024 \
        and width * height <= 1_000_000, (width, height)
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


def encode_obs(frames, slot_steps, slots=SLOTS,
               effect_last_slots=()):
    # 빈 프레임·빈 슬롯·음수 길이는 파서가 거부하거나
    # 애니메이션이 사라지는 OBS를 만들므로 먼저 막는다
    # (76회차).
    assert frames, "프레임 0개 OBS는 만들지 않음"
    assert len(frames) <= 5000, len(frames)
    assert slots, "슬롯 0개 OBS는 만들지 않음"
    # 파서 상한(슬롯 512)을 넘는 OBS를 만들지 않는다
    # (129회차).
    assert len(slots) <= 512, len(slots)
    assert len(slot_steps) == len(slots), \
        (len(slot_steps), len(slots))
    for image, _ax, _ay in frames:
        assert image.mode == "RGBA", image.mode
        # decode_frame 치수 상한과 맞춘다(128회차).
        assert 0 < image.width <= 1024 \
            and 0 < image.height <= 1024 \
            and image.width * image.height <= 1_000_000, \
            image.size
        assert -640 <= _ax <= 640 and -640 <= _ay <= 640, \
            (_ax, _ay)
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
        # 슬롯당 레코드 1000 상한(129회차). tick 0 마커
        # 레코드까지 센다.
        record_count = len(steps) + len(effects) \
            + len(sounds) + sum(
                1 for tick, _d, _f in steps if tick == 0)
        assert record_count <= 1000, (slot, record_count)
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
        # 만든 순서대로 유지된다. effect_last_slots는
        # 현재 pak에 이펙트가 맨 뒤로 붙은 슬롯의
        # 재현용이다(197-11 나야트레이 슬롯 14).
        if slot in effect_last_slots:
            records.sort(key=lambda record: (
                record[2] == 2, record[0]))
        else:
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
        # 거대 RGBA 할당 전에 치수 상한을 본다(128회차).
        assert width <= 1024 and height <= 1024 \
            and width * height <= 1_000_000, \
            f"{path}: 프레임 {frame_id} 치수 과대"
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


# 베라모드 검 소리 원본 크기(135회차 16번). 소환/소멸을
# 바꿔 넣으면 크기가 달라져 걸린다.
SWORD_SOUND_SIZES = {309: 76804, 311: 50074, 310: 37972}


def validate_pcm_wav(data, label, expected_size=None):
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
    # 원본 검 소리·흑태자 2179는 전부 PCM 22050Hz 모노
    # 16비트다. 스테레오·다른 레이트를 받지 않는다
    # (136회차 16번).
    assert audio_format == 1 and channels == 1 \
        and rate == 22050 and bits == 16, (label, fmt)
    if expected_size is not None:
        assert len(data) == expected_size, \
            (label, len(data), expected_size)
    assert align == channels * bits // 8, (label, fmt)
    assert byte_rate == rate * align, (label, fmt)
    assert len(pcm) % align == 0, (label, len(pcm))
    return data



def build_fire_obs(fire_frames):
    """0508 소환·휘두르기 프레임을 주사위 OBS로 바꾼다.

    슬롯 3은 원본 옆모습 휘두르기 프레임 27~36을
    확정 샘플 궤적 구간에 맞춰 총 23틱으로 재생한다.
    슬롯 9~13은 소환·소멸용 정면 수직 불기둥 50을
    17x60으로 맞추고 위쪽을 28/10/4/0/8px 잘라낸
    단계다. 자른 만큼 앵커를 내려 밑동이 주먹에
    붙은 채 아래에서 위로 자란다. 나머지 슬롯은
    빈 슬롯(-1)이다.
    """
    selected = FIRE_SWING_FRAMES + [
        FIRE_SUMMON_FRAMES[0]] * len(FIRE_REVEAL_CROPS)
    frames = [fire_frames[frame_id]
              for frame_id in FIRE_SWING_FRAMES]
    image, anchor_x, anchor_y = fire_frames[
        FIRE_SUMMON_FRAMES[0]]
    resized = image.resize((17, 60), Image.NEAREST)
    for crop_top in FIRE_REVEAL_CROPS:
        frames.append((
            resized.crop((0, crop_top, 17, 60)),
            anchor_x, anchor_y + crop_top))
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
        [-1, -1, -1, 23, -1, -1, -1, -1, -1] + \
        FIRE_SUMMON_DURATIONS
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
        # 소환 프레임은 크기를 맞추고 잘라낸 본이
        # 정본이다(93회차 색 비교).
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
        if candidate.is_file():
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
    # GS 꼬리 필드 잔존 제거. 지속값과 미확인 필드도
    # 명시한다(133회차): Destroy+Block 지속 2, @328은 0.
    # 나야트레이 ABL/0901과 같은 처리다(66회차).
    struct.pack_into("<H", data, 324, 2)
    struct.pack_into("<H", data, 326, 0)
    struct.pack_into("<H", data, 328, 0)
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
    # 공격은 빈손 소환 -> 휘두르기 -> 잔상 복귀 -> 검 소멸 순서로
    # 한 번만 재생된다. 오라 경계(5틱)가 섞이면
    # 단계 수가 ATTACK_STEPS보다 많아진다.
    attack_steps = animations[12].frame_steps
    expected_starts = []
    tick = 0
    for _, duration in ATTACK_STEPS:
        expected_starts.append((tick, duration))
        tick += duration
    assert tick == ATTACK_TOTAL_TICKS == 112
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
    parser.add_argument("--force", action="store_true",
                        help="기존 출력 파일을 교체한다")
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
    # --out이 입력 pak 아닌 기존 파일을 덮지 않게
    # 한다(174회차 14번). 제자리 갱신은 허용한다.
    assert_out_path_available(
        args.out, [args.pak], args.force)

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
        assert_preview_path_available(args.preview)
    char_frames = load_frames(args.char_zip)
    aura_frames = recolor_aura_frames(load_frames(args.aura_zip))
    frames, slot_steps = build_frames(char_frames, aura_frames)
    obs, color_count = encode_obs(frames, slot_steps)
    frame_count = verify(obs, frames, char_frames)
    fire_obs, fire_colors = build_fire_obs(
        load_pc_fire_frames(fire_path))
    summon_sound = validate_pcm_wav(
        summon_path.read_bytes(), summon_path,
        expected_size=SWORD_SOUND_SIZES[309])
    swing_sound = validate_pcm_wav(
        swing_path.read_bytes(), swing_path,
        expected_size=SWORD_SOUND_SIZES[311])
    vanish_sound = validate_pcm_wav(
        vanish_path.read_bytes(), vanish_path,
        expected_size=SWORD_SOUND_SIZES[310])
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
          f"{len(FIRE_SWING_FRAMES) + len(FIRE_REVEAL_CROPS)} "
          f"frames, {fire_colors} colors")
    print(f"SND/309.snd: {len(summon_sound)} bytes")
    print(f"SND/311.snd: {len(swing_sound)} bytes")
    print(f"SND/310.snd: {len(vanish_sound)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
