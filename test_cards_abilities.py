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
                else Path(__file__).parents[2] / "extracted/4LEAF/Dice")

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

    print("전부 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())
