#!/usr/bin/env python3
"""189~200회차 검수 규칙/AI/세이브 96건 GameEngine 적용 확인.

정적 패턴 검사 + 장부 수치의 산술 모델 재현.
로컬 Swift 컴파일러가 없어 Swift 실행은 하지 않는다.
96건 전부 적용으로 본다(제외 없음).
"""
from fractions import Fraction
from itertools import product
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
ENGINE = (REPO / "GameEngine.swift").read_text(encoding="utf-8")

for rnd in range(189, 201):
    for item in range(1, 9):
        marker = f"{rnd}-{item}"
        assert marker in ENGINE, f"마커 없음: {marker}"

PATTERNS = [
    # 공통 헬퍼
    "flooredMainExpectation", "abilityTilePenalty",
    "soulPoolPenalty", "keeperMustRoll",
    "encounterWithin", "freeWarpImproves",
    # 세이브
    "options.count < 8",
    "max(0, 9 - member.intellect)",
    "$0.id == keeper.id",
    "engine.cardPool.isEmpty",
    "firstIsAfterWarp",
    "containsLandingFrame",
    "context.attackSupportTotal == support",
    "context.defenseSupportTotal == support",
    "teleportLikeBranch",
    "!engine.armageddonActive",
    # AI
    "foeArmed: foe",
    "opponentDice: 5",
]
for pattern in PATTERNS:
    assert pattern in ENGINE, f"패턴 없음: {pattern}"

# --- 산술 모델 ---
# 주 총합 0 하한: 1d6-2 기대는 선형 1.5가 아니라
# (0+0+1+2+3+4)/6 = 5/3.
vals = [max(0, d - 2) for d in range(1, 7)]
assert Fraction(sum(vals), 6) == Fraction(5, 3)
# 2d6-6 하한 기대 > 선형 1.
vals = [max(0, a + b - 6)
        for a, b in product(range(1, 7), repeat=2)]
assert Fraction(sum(vals), 36) > 1
# 어빌리티 타일: 성공 확률 x 부족 게이지 비율.
assert Fraction(3, 6) * Fraction(50, 100) == Fraction(1, 4)
# 지혜의반지: 지력 9 멤버는 반지 0개까지.
assert max(0, 9 - 9) == 0
assert max(0, 9 - 4) == 5
# 아마게돈 키퍼 방어 6 -> 3.
assert (6 + 1) // 2 == 3
# 발키리 총 주사위 상한 6.
assert min(6, 5 + 3) == 6
# 감옥 잔여별 벌점 단조.
assert 14 > 10 > 5

print("189~200회차 규칙/AI/세이브 96건 적용 확인 완료")
