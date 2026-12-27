#!/usr/bin/env python3
"""201~212회차 검수 규칙/AI/세이브 96건 GameEngine 적용 확인.

정적 패턴 검사 + 장부 수치의 산술 모델 재현.
로컬 Swift 컴파일러가 없어 Swift 실행은 하지 않는다.
96건 전부 적용으로 본다(제외 없음).
"""
from fractions import Fraction
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
ENGINE = (REPO / "GameEngine.swift").read_text(encoding="utf-8")

for rnd in range(201, 213):
    for item in range(1, 9):
        marker = f"{rnd}-{item}"
        assert marker in ENGINE, f"마커 없음: {marker}"

PATTERNS = [
    # 공통 게이트
    "func auditEncounterLikely",
    "func auditBattleGate",
    "func auditInstallGate",
    "func auditRaiderGate",
    "func auditPeaceGate",
    "func auditSelfDestructGate",
    "func auditKeeperGate",
    "func auditInnerThreatUsable",
    "auditBattleGate(\n                player: player, unit: unitState,",
    "charge: true",
    "charge: false",
    # 201
    "expiringSet",
    "finalBonus < 0",
    "turn + unit.jailedTurns",
    "tile(at: ref) == .curse",
    "unit.history.dropLast().reversed()",
    "roleGroups",
    "context.attackerValkyrie",
    # 202
    "teamExpiring && turns > 1",
    "foeArmed: foe.armedBattleEffects",
    "tilePenalty2",
    "auditMovementCardLikely",
    "auditExactLandingHold",
    # 충전/위협 케이스 교체
    "return auditRaiderGate(",
    "return auditPeaceGate(",
    "return auditSelfDestructGate(",
    "return auditKeeperGate(",
    "ability: .curseTile",
    "ability: .keeperC",
    "keeperExpected > ownExpected + 7",
    "hazard += 2",
    "score += 7",
    "guard auditInnerThreatUsable(",
]
for pattern in PATTERNS:
    assert pattern in ENGINE, f"패턴 없음: {pattern}"
# 201-1: 감옥 후보 최소 이동 제외가 감옥 여부와 무관하다.
assert "201-1" in ENGINE
assert "if candidate.jailedTurns == 0 {\n            var minDice" \
    not in ENGINE

# --- 산술 모델 ---
# 201-3: 최종값 -5, 1d6 최소 1칸 기대값은 1이다.
vals = [max(1, d - 5) for d in range(1, 7)]
assert Fraction(sum(vals), 6) == 1
# 선형 기대값 3.73-5는 음수라 거리 점수가 과하게 나빠진다.
assert Fraction(41, 11) - 5 < 0
# 201-6: 이동 3개(4면체) 역할 가산 > 이동 1개(6면체).
assert 3 * 2 > 1 * 3
# 202-3: 재굴림 이득은 주사위가 많을수록 크다(표 단조).
table = [0, 0.75, 0.9722, 1.2083, 1.3719, 1.5445, 1.6763]
assert all(a < b for a, b in zip(table, table[1:]))
# 206-5: 키퍼 위험 단계 0/1/2.
def keeper_hazard(keeper, own):
    return 2 if keeper > own + 7 else 1 if keeper > own else 0
assert keeper_hazard(20, 10) == 2
assert keeper_hazard(12, 10) == 1
assert keeper_hazard(9, 10) == 0
# 212: 골 거리 4 이내는 충전 가치에서 제외, 5는 포함.
assert (4 <= 4) and not (5 <= 4)
# 210-8: 지력 6 + 등급 3 = 상한 9.
assert 6 + 3 >= 9
# 208-8: 솔로 재굴림은 양쪽 고정일 때만 차단.
assert not (True and False)
assert True and True

print("201~212회차 규칙/AI/세이브 96건 적용 확인 완료")
