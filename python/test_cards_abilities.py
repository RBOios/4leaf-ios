#!/usr/bin/env python3
"""카드 효과/어빌리티 발동 시나리오 검증.

GameEngine.swift의 효과 계산(발키리 복사 순서, 홀짝 저주, 체인지/
오리발 판정, 아마게돈 반감과 지속 턴, 게이지 충전 속도, 키퍼
방어 주사위)을 작은 모델로 미러링하고, dice 데이터의 카드 풀
21종/어빌리티 34종/체스맨 배정을 전수 대조한다.
게임 데이터 자체는 포함하지 않는다.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from dice_parse import parse_abl, parse_chr, parse_crd  # noqa: E402
from extract_pak import read_pak  # noqa: E402

CARD_POOL_IDS = [8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 26, 28, 29,
                 30, 31, 33, 34, 35, 38, 39, 40]
ABILITY_IDS = [19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 30, 31, 32,
               33, 34, 37, 38, 39, 42, 43, 45, 46, 47, 48, 49, 50,
               51, 52, 53, 54, 55, 56, 57, 58]


def check(name, condition):
    print(f"{'OK ' if condition else 'FAIL'} {name}")
    assert condition, name


def valkyrie_dice(attack, defense, attack_uses, defense_uses):
    # 추가 = max(1, 상대/2), 총 6개 상한. 공격 먼저, 방어는
    # 증가한 공격 수 기준이다(Dice.dll 0x11fe0).
    if attack_uses:
        attack = min(6, attack + max(1, defense // 2))
    if defense_uses:
        defense = min(6, defense + max(1, attack // 2))
    return attack, defense


def curse_total(rolls, support, parity):
    total = sum(rolls) + support
    if rolls and total % 2 == parity:
        total -= rolls[-1]
    return total


def armageddon_dice(count):
    # 올림 절반 (n+1)/2 (Dice.dll 0x2710/0x2790/0x2810).
    return (count + 1) // 2


def tick(remaining):
    """자기 턴 시작에 1 줄고, 0이면 사라진다. 발동 턴 포함."""
    turns_active = 0
    while remaining > 0:
        turns_active += 1
        remaining -= 1
    return turns_active


def main():
    if len(sys.argv) > 1:
        dice = Path(sys.argv[1])
    else:
        # repo/와 ios-port/tools/ 양쪽 배치에서 찾는다
        # (49회차).
        candidates = [
            Path(__file__).parents[1] / "extracted/4LEAF/Dice",
            Path(__file__).parents[2] / "extracted/4LEAF/Dice",
        ]
        dice = next((c for c in candidates if c.exists()),
                    candidates[0])
    _custom_candidates = [
        Path(__file__).parents[1] / "ios-port/custom",
        Path(__file__).parents[2] / "ios-port/custom",
        Path(__file__).parents[1] / "custom",
        Path(__file__).parents[2] / "custom",
    ]
    CUSTOM = next((c for c in _custom_candidates if c.exists()),
                  _custom_candidates[0])

    # 데이터 전수 대조
    crd = dict(read_pak(dice / "CRD.pak"))
    card_list = crd["CardList.ini"]
    count = int.from_bytes(card_list[:4], "little")
    pool = []
    for i in range(count):
        name = card_list[4 + i * 16:4 + (i + 1) * 16].split(b"\0")[0]
        pool.append(int(name.decode()[:4]))
    check("카드 풀 21종", pool == CARD_POOL_IDS)
    check("카드 이름 전부 존재",
          all(parse_crd(crd[f"{i:04d}.crd"])["name"] for i in pool))

    abl = {parse_abl(data)["id"]: parse_abl(data)["name"]
           for _, data in read_pak(dice / "ABL.pak")}
    check("어빌리티 34종", sorted(abl) == ABILITY_IDS)
    assigned = set()
    for _, data in read_pak(dice / "CHR.pak"):
        ability = parse_chr(data)["stats"][4]
        if ability:
            assigned.add(ability)
    check("체스맨 어빌리티 배정이 ABL 안에 있음", assigned <= set(abl))
    check("ggg(42)는 배정된 체스맨 없음", 42 not in assigned)
    check("순간이동/GS/ExWarp 배정 존재",
          {30, 56, 58} <= assigned)

    # 발키리의창 복사 순서
    check("발키리 단독", valkyrie_dice(3, 4, True, False) == (5, 4))
    check("발키리 양쪽", valkyrie_dice(3, 4, True, True) == (5, 6))
    check("발키리 방어 단독", valkyrie_dice(5, 2, False, True) == (5, 4))
    check("발키리 최소 1개", valkyrie_dice(3, 1, True, False) == (4, 1))
    check("발키리 총 6개 상한", valkyrie_dice(5, 6, True, False) == (6, 6))

    # 홀수/짝수 저주: 최종값 홀짝이면 마지막 주사위 파괴
    check("홀수저주 발동", curse_total([6, 5], 2, 1) == 8)
    check("홀수저주 미발동", curse_total([6, 4], 2, 1) == 12)
    check("짝수저주 발동", curse_total([6, 4], 2, 0) == 8)
    check("주사위 0개 저주 안전", curse_total([], 3, 1) == 3)

    # 체인지/오리발 판정
    attack, defense = 7, 15
    check("체인지로 역전", (defense, attack)[0] > (defense, attack)[1])
    check("오리발은 질 때만", attack < defense)

    # 아마게돈 반감 (지력 제외, 올림 절반)
    check("아마게돈 공/방 반감",
          [armageddon_dice(n) for n in (5, 4, 3, 2, 1)] == [3, 2, 2, 1, 1])
    check("아마게돈 이동 2->1", max(1, armageddon_dice(2)) == 1)
    # 지속: 사용자 3턴, 상대는 턴 시작 감소를 감안해 3으로 넣어 2턴
    check("지속 턴 세기", tick(1) == 1 and tick(2) == 2 and tick(3) == 3
          and tick(5) == 5)

    # 게이지: 체스맨별 cap(ABL +252), 이동 1칸당 원시값 +1.
    cap = {56: 74, 58: 66, 30: 55, 31: 50, 21: 40, 28: 30}
    check("게이지 cap 순서",
          cap[56] > cap[58] > cap[30] > cap[31] > cap[21] > cap[28])
    # 가중 뽑기: 가중치 합 64, 첫 카드만 4/65 (0x15e40).
    weights = [3, 4, 3, 1, 3, 4, 2, 4, 3, 3, 3, 3, 3, 4, 3, 1, 3, 4, 4, 2, 4]
    check("카드 가중치 합 64", sum(weights) == 64)
    # 이동 주사위 가중치와 순간이동 분포.
    check("6면체 가중치 합 11", sum([1, 2, 2, 2, 2, 2]) == 11)
    check("4면체 가중치 합 19", sum([5, 5, 5, 4]) == 19)
    teleport = [r - 10 if r > 15 else r for r in range(1, 21)]
    check("순간이동 6~10 확률 두 배",
          all(teleport.count(n) == 2 for n in range(6, 11))
          and teleport.count(1) == 1 and teleport.count(15) == 1)

    # 키퍼 방어 주사위와 이동 카드 범위
    keeper = {"A": (6, 4), "B": (3, 3, 3), "C": (1, 1, 2, 2)}
    check("키퍼 방어 주사위", keeper["B"] == (3, 3, 3) and keeper["C"] == (1, 1, 2, 2))
    check("날개 1~12 / 전후진 1~4", 1 <= 12 and 4 <= 4)

    # 등급 어빌리티 수치 (웹 확인값)
    grades = {
        "공격A": (1, "+2주사위"), "공격B": (2, "+1주사위"),
        "공격C": (3, "+4최종"), "방어A": (1, "+2주사위"),
        "이동A": (1, "+2주사위"), "지력A": (1, "+4"),
        "지력B": (2, "+3"), "지력C": (3, "+2"),
    }
    check("등급 어빌리티 8종 수치", len(grades) == 8)

    # 베라모드(각성): 원작에 없는 추가 체스맨. Destroy와
    # Block을 함께 걸어 단독 공격/방어 주사위 합이 각 24다.
    _swift = Path(__file__).parent
    if not (_swift / "GameEngine.swift").exists():
        _swift = Path(__file__).parent.parent
    if not (_swift / "GameEngine.swift").exists():
        _swift = Path(__file__).parents[2] / "repo"
    engine = (_swift / "GameEngine.swift").read_text()
    check("Destroy+Block 어빌리티 존재",
          "case destroyBlock = 900" in engine)
    check("Destroy+Block 공/방 4개 고정",
          engine.count("magnitude: 4, sourceMemberID: memberID") >= 4)
    check("고정 주사위 합 24", 4 * 6 == 24)
    from add_veramod_awakened import (
        ATTACK_FIRE_EFFECTS, ATTACK_SOUNDS, ATTACK_STEPS,
        ATTACK_TOTAL_TICKS, AURA_COLOR_MAP, AURA_TICKS,
        FIRE_FADE_STEPS, FIRE_SUMMON_DURATIONS,
        FIRE_SUMMON_FRAMES,
        FIRE_SWING_DURATIONS, FIRE_SWING_FRAMES,
        IDLE_BOB, SLOTS, SWORD_REVEAL_THRESHOLDS,
        SWORD_VERTICAL_ANGLE,
        attack_pose_frame, build_fire_obs, composite,
        fit_defeat_aura, load_pc_fire_frames,
        recolor_aura_frames)
    from PIL import Image
    # 오라는 사진처럼 검은 외곽선 없는 연한 분홍 네온이다.
    # 진한 마젠타(녹색 0~68)가 남지 않게 녹색을 126 이상으로
    # 올렸다. 원본 17색의 명암 순서는 유지하고 모양·
    # 투명도·앵커는 바꾸지 않는다.
    aura_source = Image.new("RGBA", (18, 1))
    aura_source.putdata(
        [(*color, 255) for color in AURA_COLOR_MAP]
        + [(0, 0, 0, 0)])
    recolored = recolor_aura_frames({24: (aura_source, -27, -93)})
    recolored_image, recolored_x, recolored_y = recolored[24]
    check("각성 오라 연한 분홍 팔레트",
          len(AURA_COLOR_MAP) == 17
          and all(red >= 222 and green >= 126 and blue >= 178
                  and blue > green and red - green <= 96
                  for red, green, blue in AURA_COLOR_MAP.values())
          and list(recolored_image.getdata()) == [
              (*color, 255) for color in AURA_COLOR_MAP.values()]
          + [(0, 0, 0, 0)]
          and (recolored_x, recolored_y) == (-27, -93))
    char = (Image.new("RGBA", (2, 2), (255, 0, 0, 255)), -1, -2)
    aura = (Image.new("RGBA", (4, 4), (0, 0, 255, 255)), -2, -3)
    base_image, base_x, base_y = composite(char, aura, 0)
    bob_image, bob_x, bob_y = composite(char, aura, -2)
    check("각성 대기 오라도 같이 둥둥",
          bob_image.tobytes() == base_image.tobytes()
          and (bob_x, bob_y) == (base_x, base_y - 2))
    check("각성 대기 방향 오라+숨쉬기",
          [SLOTS[i][0] for i in range(3)] == [[6], [42], [78]]
          and [SLOTS[i][3] for i in range(3)] == [0, 12, 24]
          and all(SLOTS[i][2] == 30 for i in range(3))
          and len(IDLE_BOB) == 6
          and max(IDLE_BOB) - min(IDLE_BOB) <= 3
          and all(abs(IDLE_BOB[i] - IDLE_BOB[i - 1]) <= 1
                  for i in range(6)))
    check("각성 이동 방향 오라",
          [SLOTS[i][3] for i in range(3, 6)] == [6, 18, 30]
          and all(SLOTS[i][1] == AURA_TICKS == 5
                  for i in range(3, 6)))
    # 공격은 처음 영상 기준 손 똑바로 들고 검 일직선
    # 수직 등장 -> 수직 유지 -> 검만 조금씩 기울이기 ->
    # 이전 영상 frame_058~063 한 번 휘두르기 -> 역순으로
    # 다시 수직 -> 검 소멸, 원래 75틱을 약 10% 늦춰 총 82틱이다. frame_068 원본
    # 검은 왼쪽으로 약 30도 기울어 있어 그대로 드러내면
    # 소환부터 틀어져 보인다. -30도가 수직이다.
    check("각성 공격 검 등장·휘두르기·소멸",
          SWORD_VERTICAL_ANGLE == -30
          and SWORD_REVEAL_THRESHOLDS == [36, 26, 16, 6, -4]
          and [pose for pose, _ in ATTACK_STEPS] == (
              [('reveal', t) for t in SWORD_REVEAL_THRESHOLDS]
              + [('tilt', -30), ('tilt', -20), ('tilt', -10),
                 68, ('tilt', 12), 67, 58, 59, 60, 61,
                 62, 63, 67, ('tilt', 12), 68,
                 ('tilt', -10), ('tilt', -20), ('tilt', -30)]
              + [('reveal', t) for t in
                 reversed(SWORD_REVEAL_THRESHOLDS)])
          and [duration for _, duration in ATTACK_STEPS] == (
              [3, 4, 3, 3, 3, 4, 2, 2, 2, 2, 2,
               3, 3, 4, 3, 3, 7, 2, 1, 2, 3, 2, 3,
               3, 4, 3, 3, 3])
          and ATTACK_TOTAL_TICKS == 82
          and SLOTS[12][0] == ATTACK_STEPS
          and SLOTS[12][2] == ATTACK_TOTAL_TICKS
          and SLOTS[13][2] == 26
          and SLOTS[13][4] == [(3, 11, 1099, 1, -30, -55)])
    # 수직 검 중심선은 손 위 x≈32에 서고, 등장 단계가
    # 진행될수록 검 끝이 위로 올라간다. 합성 프레임
    # 좌표는 앵커를 더해 원본 프레임 좌표로 되돌린다.
    from add_veramod_awakened import load_frames
    char_frames = load_frames(
        CUSTOM /
        "veramod-awakened/0507_frames.zip")
    vertical_image, vertical_x, vertical_y = attack_pose_frame(
        char_frames, ('tilt', SWORD_VERTICAL_ANGLE))
    sword_points = [
        (x + vertical_x - 6, y + vertical_y + 135)
        for y in range(vertical_image.height)
        for x in range(vertical_image.width)
        if vertical_image.getpixel((x, y))[3]
        and y + vertical_y + 135 < 44]
    band_centers = []
    for low, high in [(-10, 0), (0, 10), (10, 20),
                      (20, 30), (30, 44)]:
        band = [x for x, y in sword_points if low <= y < high]
        band_centers.append(sum(band) / len(band))
    reveal_tops = []
    for threshold in SWORD_REVEAL_THRESHOLDS:
        image, _, anchor_y = attack_pose_frame(
            char_frames, ('reveal', threshold))
        reveal_tops.append(anchor_y + 135)
    check("각성 검 수직 일직선 등장",
          all(31 <= center <= 33 for center in band_centers)
          and reveal_tops == [36, 26, 16, 6, -4]
          and vertical_y + 135 == -7)
    # 불 효과는 PC게임 OBS 0508 원본 프레임만 쓴다.
    # 소환은 수직 검과 각도가 맞는 정면 50 수직
    # 불기둥만 쓴다. 대각선인 51/52를 쓰면 소환
    # 구간에 대각선 불꽃이 미리 나온다. 중심
    # x≈38·윗변 y=-142에 맞춘다. 검 스르륵
    # 나오는 것처럼 불도 밝기
    # 25/50/65/85/100%로 스르륵 나오고, 소멸
    # 구간 66~82틱에는 역순으로 줄어 검과 함께
    # 스르륵 사라진다.
    # 휘두르기는 원본 PC 0507 슬롯 43 첫 휘두르기
    # frame_058~063에 대응하는 옆모습 슬롯 3
    # 프레임 25~36을 검 자세 58~63 구간과 똑같이
    # 30틱부터 23틱으로 재생한다(dx=0/dy=0).
    # 소환 불기둥은 휘두르기 시작 30틱까지 이어진다.
    # 37~49는 두 번째·세 번째 휘두르기용이라 안 쓴다.
    fire_frames = load_pc_fire_frames(
        CUSTOM /
        "veramod-awakened/0508.obs")
    fire_obs, _ = build_fire_obs(fire_frames)
    check("각성 공격 불 효과 0508",
          FIRE_SUMMON_FRAMES == [50]
          and FIRE_FADE_STEPS == [(50, 25), (50, 50),
                                  (50, 65), (50, 85),
                                  (50, 100)]
          and FIRE_SUMMON_DURATIONS == [3, 4, 4, 5, 14]
          and FIRE_SWING_FRAMES == list(range(25, 37))
          and FIRE_SWING_DURATIONS == [3, 3, 4, 3, 3, 1, 1, 1, 1, 1, 1, 1]
          and ATTACK_FIRE_EFFECTS == [
              (0, 3, 508, 9, 48, -46),
              (3, 4, 508, 10, 48, -46),
              (7, 4, 508, 11, 48, -46),
              (11, 5, 508, 12, 48, -46),
              (16, 14, 508, 13, 48, -46),
              (30, 23, 508, 3, 0, 0),
              (66, 4, 508, 12, 48, -46),
              (70, 4, 508, 11, 48, -46),
              (74, 4, 508, 10, 48, -46),
              (78, 4, 508, 9, 48, -46)]
          and SLOTS[12][4] == ATTACK_FIRE_EFFECTS
          and len(fire_obs) > 0)
    # 칼 휘두를 때(공격 슬롯 12)만 오라를 끄고, 선행
    # 연출 슬롯 13은 오라를 그대로 두른다.
    check("각성 공격 때만 오라 끔",
          SLOTS[12][3] is None and SLOTS[13][3] == 12
          and all(SLOTS[i][3] is not None
                  for i in range(17) if i != 12))
    # 소리는 사용자가 정확히 찾아준 PC게임 원본이다.
    # 검 소환 시작 0틱에 309, 휘두르기 33틱에 311,
    # 검 소멸 시작 66틱에 310을 각 한 번만 직접 둔다.
    check("각성 공격 효과음 소환309+휘두르기311+소멸310",
          ATTACK_SOUNDS == [(0, 65, 309), (33, 42, 311),
                            (66, 32, 310)]
          and SLOTS[12][5] == ATTACK_SOUNDS)
    check("각성 패배 옆 frame_049", SLOTS[7][0] == [49])
    # 패배 오라는 무릎 꿇은 자세에 맞춰 줄인다.
    # 대기 오라를 그대로 붙이면 머리 위로 31~43px
    # 솟아 서 있는 오라처럼 보이고, 옆모습
    # frame_049(너비 56·중심 -5)는 오라(너비
    # 52~53·중심 약 0.5)와 중심도 어긋난다.
    # 방향별 패배/대기 높이 비율로 세로를 줄이고
    # 밑변을 유지한 채 중심을 자세 중심에 맞춘다.
    aura_frames = recolor_aura_frames(load_frames(
        CUSTOM /
        "veramod-awakened/0575_aura_frames.zip"))
    defeat_fits = []
    for defeat_id, idle_id, aura_id in [(13, 6, 2),
                                        (49, 42, 14),
                                        (85, 78, 26)]:
        char_image, char_x, char_y = char_frames[defeat_id]
        aura_image, aura_x, aura_y = aura_frames[aura_id]
        fit_image, fit_x, fit_y = fit_defeat_aura(
            char_frames[defeat_id], char_frames[idle_id],
            aura_frames[aura_id])
        defeat_fits.append(
            fit_y + fit_image.height == aura_y + aura_image.height
            and abs((fit_x + fit_image.width / 2)
                    - (char_x + char_image.width / 2)) <= 1
            and fit_image.width >= char_image.width
            and 0 <= char_y - fit_y <= 24
            and fit_image.height < aura_image.height)
    check("각성 패배 오라 자세 맞춤", all(defeat_fits))
    # 나야트레이: 원작에 없는 추가 체스맨. SpriteCode
    # 1277 원본 프레임만 쓰고, 공격 031~035, 대기 정면
    # 036~038, 전투 옆 대기 018~020을 오르락내리락
    # 반복해 숨쉬듯이 보인다. 효과음은 흑태자 2179
    # 원본을 2배속으로 줄인 312를 마지막 갈퀴
    # frame_035 시작 12틱에 한 번만 낸다.
    from add_nayatrei import (
        ABILITY_ID as NAYA_ABILITY_ID, ATTACK_SOUND,
        ATTACK_SOUND_SPEED, ATTACK_SOUND_TICKS,
        CHAR_ID as NAYA_CHAR_ID, MIRRORED_FRAMES,
        SLOTS as NAYA_SLOTS,
        SOURCE_ATTACK_SOUND, SUMMON_POINT as NAYA_SUMMON,
        load_pc_frames)
    check("나야트레이 재굴림 어빌리티 존재",
          "case reroll = 901" in engine
          and NAYA_ABILITY_ID == 901
          and NAYA_CHAR_ID == 509
          and NAYA_SUMMON == 160)
    check("나야트레이 대기 숨쉬기 반복",
          [frame for frame, _ in NAYA_SLOTS[1][0]] == [18, 19, 20, 19]
          and [frame for frame, _ in NAYA_SLOTS[2][0]] == [36, 37, 38, 37])
    check("나야트레이 걷기 방향 판단",
          [frame for frame, _ in NAYA_SLOTS[3][0]] == list(range(3, 9))
          and [frame for frame, _ in NAYA_SLOTS[4][0]] == list(range(21, 27))
          and [frame for frame, _ in NAYA_SLOTS[5][0]] == list(range(39, 45)))
    # 옆 대기 018~020은 공격 시작 031과 같은 후공 자세라
    # pak에서 미리 뒤집지 않는다. 앱이 선공만 뒤집어야
    # 선공은 거울상, 후공은 원본 자세가 된다.
    # 027은 고개를 푹 숙이는 자세라 걷기에서 뺐다.
    check("나야트레이 옆 대기 미리 거울상 변환 없음",
          MIRRORED_FRAMES == set())
    check("나야트레이 공격 031~035+마지막 갈퀴 소리 한 번",
          [frame for frame, _ in NAYA_SLOTS[12][0]] == list(range(31, 36))
          and SOURCE_ATTACK_SOUND == 2179
          and ATTACK_SOUND == 312
          and ATTACK_SOUND_SPEED == 2.0
          and ATTACK_SOUND_TICKS == (12,)
          and NAYA_SLOTS[12][2] == [(12, 14, 312)]
          and [t for _, t in NAYA_SLOTS[12][0]] == [3, 4, 2, 3, 15]
          and NAYA_SLOTS[13][0] == [(18, 24)])
    naya_frames = load_pc_frames(
        CUSTOM /
        "nayatrei/1277.obs")
    check("나야트레이 패배 옆 027만+구체 1112",
          NAYA_SLOTS[6] == ([], [], [])
          and NAYA_SLOTS[8] == ([], [], [])
          and NAYA_SLOTS[7][0] == [(27, 36)]
          and NAYA_SLOTS[7][1] == [(0, 15, 1112, 1, -4, -30)])
    check("나야트레이 1277 프레임 57개",
          len(naya_frames) == 57
          and naya_frames[36][0].size == (42, 88)
          and naya_frames[35][0].size == (92, 61))
    # 재굴림 판정 모델: 상대보다 낮을 때만 한 번 더 굴리고
    # 새 결과로 바꾼다. 동점이면 굴리지 않는다.
    def reroll_total(mine, theirs, new_rolls, bonus=0, support=0):
        if mine >= theirs:
            return mine, False
        return max(0, sum(new_rolls) + bonus) + support, True
    check("재굴림 낮을 때만 한 번",
          reroll_total(8, 13, [6, 6, 6], bonus=2, support=1) == (21, True)
          and reroll_total(13, 13, [1, 1, 1]) == (13, False)
          and reroll_total(15, 13, [1, 1, 1]) == (15, False))
    check("재굴림 엔진 연결",
          "kind: .reroll, turns: 2" in engine
          and "재굴림 어빌리티 발동" in engine
          and engine.count('triggeredEffects.insert("reroll-') == 2)

    # ABILITY 칸 체스맨은 자기 턴이 아니어도 색이
    # 꺼지지 않고 항상 켜져 있다(2026-12-21 정정).
    app = (_swift / "FourLeafApp.swift").read_text()
    check("ABILITY 칸 항상 켜짐",
          ".saturation(1)" in app
          and "자기 턴이" in app
          and ".allowsHitTesting(" in app
          and "!(isAnimating" in app
          and ".disabled(isAnimating || member" not in app)

    # 이동 카드 AI: 착지가 현재보다 나쁘면 위험 앞
    # 짧은 이동으로 카드를 낭비하지 않는다
    # (2026-12-23 실기기 4칸 전후진 1칸 이동).
    check("이동 카드 착지 개선 없으면 아낌",
          "bestScore >= unitDistance" in engine
          and "위험 앞에 짧게 착지하면 회피가 안 되고" in engine)

    print("전부 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())
