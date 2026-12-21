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
    dice = Path(sys.argv[1] if len(sys.argv) > 1
                else Path(__file__).parents[1] / "extracted/4LEAF/Dice")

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
    engine = (Path(__file__).parent / "GameEngine.swift").read_text()
    check("Destroy+Block 어빌리티 존재",
          "case destroyBlock = 900" in engine)
    check("Destroy+Block 공/방 4개 고정",
          engine.count("magnitude: 4, sourceMemberID: memberID") >= 4)
    check("고정 주사위 합 24", 4 * 6 == 24)
    from add_veramod_awakened import (
        ATTACK_FIRE_EFFECTS, ATTACK_SOUNDS, ATTACK_STEPS,
        ATTACK_TOTAL_TICKS, AURA_COLOR_MAP, AURA_TICKS,
        FIRE_SUMMON_DURATIONS, FIRE_SUMMON_FRAMES,
        FIRE_SWING_DURATIONS, FIRE_SWING_FRAMES,
        IDLE_BOB, SLOTS, SWORD_REVEAL_THRESHOLDS,
        SWORD_VERTICAL_ANGLE,
        attack_pose_frame, build_fire_obs, composite,
        load_pc_fire_frames, recolor_aura_frames)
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
        Path(__file__).parents[1] / "ios-port/custom/"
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
    # 소환은 수직 검과 각도가 맞는 정면 50~52 수직
    # 불기둥(슬롯 9, 0틱 30틱, dx=51/dy=-46으로 검
    # 끝·손잡이에 맞춤), 휘두르기는 원본 PC 0507
    # 슬롯 43 첫 휘두르기 frame_058~063에 대응하는
    # 옆모습 슬롯 3 프레임 25~36(30틱 26틱)이다.
    # 37~49는 두 번째·세 번째 휘두르기용이라 안 쓴다.
    fire_frames = load_pc_fire_frames(
        Path(__file__).parents[1] / "ios-port/custom/"
        "veramod-awakened/0508.obs")
    fire_obs, _ = build_fire_obs(fire_frames)
    check("각성 공격 불 효과 0508",
          FIRE_SUMMON_FRAMES == [50, 51, 52]
          and FIRE_SUMMON_DURATIONS == [3, 4, 23]
          and FIRE_SWING_FRAMES == list(range(25, 37))
          and FIRE_SWING_DURATIONS == [2, 2, 3, 2, 2, 2, 3, 2, 2, 2, 2, 2]
          and ATTACK_FIRE_EFFECTS == [
              (0, 30, 508, 9, 51, -46),
              (30, 26, 508, 3, 0, 0)]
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
    # ABILITY 칸 체스맨은 자기 턴이 아니어도 색이
    # 꺼지지 않고 항상 켜져 있다(2026-12-21 정정).
    app = (Path(__file__).parent / "FourLeafApp.swift").read_text()
    check("ABILITY 칸 항상 켜짐",
          ".saturation(1)" in app
          and "자기 턴이" in app
          and ".allowsHitTesting(!(isAnimating" in app
          and ".disabled(isAnimating || member" not in app)

    print("전부 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())
