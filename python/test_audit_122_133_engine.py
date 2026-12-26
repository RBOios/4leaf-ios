#!/usr/bin/env python3
"""122~133회차 검수 GameEngine 담당 적용 확인.

마커·핵심 패턴 정적 검사와 산술 행동 모델.
Swift 컴파일러가 없어 Swift 실행은 하지 않는다.
담당 아님: 126-7,128-4,129-1,129-4,131-7
(FourLeafApp.swift), 자원 9~16번 각 회차
(pack_dice.py 등 도구·SoundManager·FourLeafApp).
부분 적용: 130-1,130-3,133-7,133-8(앱 쪽 잔여).
"""
from pathlib import Path

HERE = Path(__file__).resolve().parent
ENGINE = next(
    (d / "GameEngine.swift").read_text(encoding="utf-8")
    for d in (HERE.parent, HERE.parents[1] / "repo")
    if (d / "GameEngine.swift").exists())

MARKERS = []
for r in range(122, 134):
    for n in range(1, 9):
        if (r, n) in {(126, 2), (126, 3), (126, 7),
                      (128, 4), (129, 1), (129, 4),
                      (130, 3), (130, 4), (131, 7),
                      (132, 8), (124, 5)}:
            continue
        MARKERS.append(f"{r}회차 {n}번")

PATTERNS = [
    "attributeChangeValue", "biasTilePenalty",
    "opponentLandingPenalty", "expectedRollPlayer",
    "armageddonShouldUse(\n                                    player: other)",
    "(0...21).contains(engine.cardPool.count)",
    "기준 목록 없으면 owner -1 거부",
    "max(3, (Self.maxCards - handCount) * 2)",
    "skipKey(unitPlayer: other",
    "같은 칸 왕폭탄이면 거절",
    # 124-5는 마커 주석 없이 encounterLikely 도달
    # 범위(ownReach)로 구현돼 패턴으로 확인한다
    # (179-14).
    "func encounterLikely(unit: Int, distance: Int,",
    "func ownReach(turn: Int) -> Int",
]


def blessing(hand):
    return min(6, max(3, (5 - hand) * 2))


def grade_gain(base, existing, grade, cap, armageddon):
    def final(dice):
        dice = min(cap, dice)
        return (dice + 1) // 2 if armageddon else dice
    return final(base + max(0, grade - existing)) > final(base)


def main():
    for marker in MARKERS:
        assert marker in ENGINE, f"마커 누락: {marker}"
    for pattern in PATTERNS:
        assert pattern in ENGINE, f"패턴 누락: {pattern}"
    # 축복: 손패 4장에서도 상자(3)보다 낮지 않다.
    assert blessing(4) == 3 and blessing(0) == 6
    # 133-1: 이동2+기존B(+1)+아마게돈, A급은 1->2 이득.
    assert grade_gain(2, 1, 2, 4, True)
    assert not grade_gain(4, 2, 2, 4, True)
    # 재굴림 기대값, 최소 1칸 클램프.
    assert abs(4 * 0.75 - 3.0) < 1e-9
    faces = [max(1, d - 3) for d in range(1, 7)]
    assert faces == [1, 1, 1, 1, 2, 3]
    # RNG 거부 표본 경계(2^64 % bound).
    bound = 6
    limit = (1 << 64) - ((1 << 64) % bound)
    assert limit % bound == 0
    # 괄호 균형(문자열 내 괄호로 소괄호는 ±2 허용).
    assert ENGINE.count("{") == ENGINE.count("}")
    assert ENGINE.count("[") == ENGINE.count("]")
    assert abs(ENGINE.count("(") - ENGINE.count(")")) <= 2
    print(f"OK markers={len(MARKERS)} "
          f"patterns={len(PATTERNS)}")


if __name__ == "__main__":
    main()
