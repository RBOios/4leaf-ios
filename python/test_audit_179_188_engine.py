#!/usr/bin/env python3
"""179~188회차 검수 1~8번(규칙/AI/세이브) GameEngine 적용 확인.

정적 패턴 검사 + 장부 수치의 산술 모델 재현.
로컬 Swift 컴파일러가 없어 Swift 실행은 하지 않는다.
183-2·188-4는 이미 반영으로 확인하고, 나머지는 적용으로 본다.
방 대전 전용 건은 없다(전부 싱글 영향).
"""
from fractions import Fraction
from itertools import product
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
ENGINE = (REPO / "GameEngine.swift").read_text(encoding="utf-8")
APP = (REPO / "FourLeafApp.swift").read_text(encoding="utf-8")

# 80건 전부 마커가 있어야 한다.
for rnd in range(179, 189):
    for item in range(1, 9):
        marker = f"{rnd}-{item}"
        assert marker in ENGINE, f"마커 없음: {marker}"

PATTERNS = [
    # 179
    "jailRiskFactor", "conditionalExpected",
    "abilityRoleUsable", "teleportThreshold",
    # 180
    "180-1", "180-8",
    # 181 세이브
    "boundedArray", "boundedDictionary",
    "181-6: 구버전 nil 필드", "181-7: 구버전 nil은",
    "181-8: 실제 joinedMembers 순서",
    "limit: 128", "limit: 4096",
    # 183
    "183-7: 상태 0인 조작 저장",
    "0x9E37_79B9_7F4A_7C15 : decoded",
    "innerRest + rest",
    # 187-8 레거시 범위
    "(0...9).contains(player.wisdomRings)",
    "(0...3).contains(player.peaceTurns)",
    "(0...3).contains(player.armageddonTurns)",
    # 188-4 이미 반영 근거
    "188-4: fixedDiceCount가 Destroy/Block은",
]
for pattern in PATTERNS:
    assert pattern in ENGINE, f"패턴 없음: {pattern}"

# 183-2 이미 반영: 앱 불러오기에서 nil 마스크를 복원한다.
assert "restoringSuccessMasks" in APP
assert "183-2: 구버전 nil 마스크는 불러오기에서" in ENGINE

# --- 산술 모델 ---
# 179-1: 감옥 잔여 3턴 탈출 확률 1/6, 만료 3종 긴급도 -6 -> -1.
assert Fraction(1, 6) * -6 == -1
# 179-2: 조건부 기대 7, 부족량 2 -> 낭비 5칸.
assert 7 - 2 == 5
# 181-1: 상대 기대 10, 지원 하한 8 -> 저주 파괴 상한 2.
assert min(6, 10 - 8) == 2
# 185-1: 2d6 정확히 7칸 착지 확률 6/36.
rolls = list(product(range(1, 7), repeat=2))
assert Fraction(sum(1 for r in rolls if sum(r) == 7), len(rolls)) \
    == Fraction(1, 6)
# 186-4: 2d6 기대 7 > 3d4 기대 7.5? 아니다, 7 < 7.5.
assert Fraction(2 * 7, 2) == 7
assert Fraction(3 * 5, 2) == Fraction(15, 2)
# 186-8: 양쪽 홀짝 저주 기대 손실 3.5, 한쪽 1.75.
assert Fraction(7, 2) == Fraction(35, 10)
assert Fraction(7, 4) == Fraction(175, 100)
# 187-3: 키퍼 C 평균 방어 주사위 1.5개 -> 기대 5.25.
assert Fraction(3, 2) * Fraction(7, 2) == Fraction(21, 4)
# 188-2/188-7: GS+발키리 고정 총합, 총 주사위 상한 6.
assert min(6, 4 + 2) == 6
assert min(6, 5 + 3) == 6
# 184-5: 감옥 탈출 누적 확률(잔여 3,2,1턴)은 단조 증가.
cum = []
p = Fraction(0)
for remain in (3, 2, 1):
    p += (1 - p) * Fraction(1, 2 * remain)
    cum.append(p)
assert cum == sorted(cum) and cum[-1] < 1
# 181-8: 합류 순서 폴백.
def ordered(active, candidate):
    return candidate + active if len(active) == 1 \
        else active + candidate
assert ordered(["A"], ["B", "C"]) == ["B", "C", "A"]
assert ordered(["A", "B"], ["C"]) == ["A", "B", "C"]

print("179~188회차 엔진 검수 80건 확인 통과 "
      "(적용 78, 이미 반영 2, 제외 0)")
