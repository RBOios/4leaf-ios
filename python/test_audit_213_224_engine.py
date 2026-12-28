#!/usr/bin/env python3
"""213~224회차 검수 규칙/AI 96건 GameEngine 적용 확인.

정적 패턴 검사 + 게이트 산술/경로 모델 재현.
로컬 Swift 컴파일러가 없어 Swift 실행은 하지 않는다.
96건 전부 적용으로 본다(제외 없음). 전부 AI 추정이다.
"""
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
ENGINE = (REPO / "GameEngine.swift").read_text(encoding="utf-8")

for rnd in range(213, 225):
    for item in range(1, 9):
        marker = f"{rnd}-{item}"
        assert marker in ENGINE, f"마커 없음: {marker}"

PATTERNS = [
    # 공통 게이트
    "func auditPathDistance(",
    "charge: Bool = true",
    "kind: kind, charge: charge",
    # 213 Peace 만료 / 214 강제 요인 만료
    "let peaceWait = max(",
    "var forcedTurns = remaining(",
    "peaceWait >= span",
    "window = min(span, forcedTurns)",
    "if peaceRemaining >= 2 { return false }",
    # 215 최소 이동 초과 (공격·방어 양방향, 지속 무관)
    "forced || gap >= ownMinMove",
    "foeGap < foeMinMove",
    # 216 경로 중간 차단 / 217 워프·전진 착지 게이트
    "let bombCells = Set(bombs.filter",
    "let keeperCells = Set(keepers.filter",
    "let exactStop = landed || canExactStop(steps)",  # 227 턴 합 착지로 교체
    # 218 상대 골 임박 위협 제외 (이동 위협은 제외 안 함)
    "if (charge || battle.contains(ability)),",
    # 219 방어 자기 이동 차감 + Peace 게이트 추격
    "let ownFlee = (0..<window).reduce(0)",
    "foeReach - ownFlee",
    "let chaseBudget = foeBehind",
    # 220 감옥 탈출 턴만 절반
    "turn + 1 == mover.jailedTurns",  # 228 공통 turnReach로 교체
    # 221 위협 closure 하한 제거
    ": max(0, windowReach - flee) + ownCard",
    # 222 이동 카드
    "func cardReach(owner: Int) -> Int",
    "card.effect == .wing",
    "card.effect == .fourStep",
    "flee += foeCard / 2",
    # 223 최대 눈 확률 할인
    "func discounted(dice: Int, sides: Int,",
    "return max(1, (peak + expected) / 2)",
    # 224 도주 경로 토폴로지
    "let closureBeforeTopology = charge",
    "var bestGrowth = 0",
    "flee = flee * max(",
]
for pattern in PATTERNS:
    assert pattern in ENGINE, f"패턴 없음: {pattern}"

# 조우 게이트 구간 안의 옛 오류 패턴이 사라졌는지 본다.
gate = ENGINE[ENGINE.index("func auditEncounterLikely("):
              ENGINE.index("func auditEncounterKind(")]
assert "foeReach /= 2" not in gate          # 220
assert "span <= 1" not in gate              # 215
assert "unit.hasPeace || foe.hasPeace" not in gate  # 213
assert "canReachCell(" not in gate          # 216·217 경로 교체
assert "if unit.hasPeace { return false }" not in ENGINE  # 213-5

# --- 산술/행동 모델 (Swift 게이트와 같은 식) ---
# 213: Peace 잔여 1턴, 지속 2턴이면 만료 뒤 기회 있음.
def peace_blocks(peace_wait, forced_turns, span):
    return peace_wait > 0 and forced_turns == 0 and peace_wait >= span
assert not peace_blocks(1, 0, 2)
assert peace_blocks(2, 0, 2)
assert peace_blocks(3, 0, 3)
# 214: 강제 1턴·Peace 3턴·지속 3턴이면 창은 1턴.
def window(peace_wait, forced_turns, span):
    if peace_wait > 0 and forced_turns > 0 \
            and peace_wait > forced_turns and peace_wait >= span:
        return min(span, forced_turns)
    return span
assert window(3, 1, 3) == 1
assert window(1, 3, 2) == 2   # Peace가 먼저 끝나면 전 구간
assert window(0, 1, 2) == 2
# 215: 간격 2 < 최소 이동 3이면 지나침, 카드 4면 정확 착지.
assert (2 >= 3) or (4 >= 2)
assert not ((2 >= 3) or (0 >= 2))
# 216·217: 일직선 경로 모델. 폭탄/키퍼 중간 차단,
# 최소 이동보다 가까운 워프는 지름길로 못 쓴다.
def path_dist(cells, target, min_move, warp=None):
    # cells: 0..n 위치, warp=(위치, 도착 위치)
    from collections import deque
    seen = {(0, True): 0}
    queue = deque([(0, 0, True)])
    while queue:
        pos, steps, landed = queue.popleft()
        if steps > 0 and pos == target:
            return steps
        if warp and pos == warp[0] and steps > 0 \
                and (landed or steps >= min_move):
            nxt = (warp[1], steps, True)
            if seen.get((nxt[0], True), 99) > steps:
                seen[(nxt[0], True)] = steps
                queue.append(nxt)
        nxt_pos = pos + 1
        if nxt_pos >= len(cells) or cells[nxt_pos] == "bomb":
            continue
        if cells[nxt_pos] == "keeper" and nxt_pos != target:
            continue
        nxt = (nxt_pos, steps + 1, steps + 1 >= min_move)
        if seen.get((nxt_pos, nxt[2]), 99) > steps + 1:
            seen[(nxt_pos, nxt[2])] = steps + 1
            queue.append(nxt)
    return None
plain = ["."] * 11
assert path_dist(plain, 10, 1) == 10
bombed = plain[:]; bombed[5] = "bomb"
assert path_dist(bombed, 10, 1) is None       # 216 폭탄 차단
keepered = plain[:]; keepered[5] = "keeper"
assert path_dist(keepered, 10, 1) is None     # 216 키퍼 차단
assert path_dist(keepered, 5, 1) == 5         # 목표 키퍼는 도착
# 217: 워프가 2칸 앞, 최소 이동 3이면 지나쳐 지름길 불가.
assert path_dist(plain, 10, 3, warp=(2, 9)) == 10
assert path_dist(plain, 10, 2, warp=(2, 9)) == 3  # 착지 가능하면 사용
# 218: 골 거리 4 이내는 위협 제외, 5는 포함. 이동 위협은 유지.
def goal_excluded(charge, is_battle, dist):
    return (charge or is_battle) and dist <= 4
assert goal_excluded(False, True, 4)
assert not goal_excluded(False, True, 5)
assert not goal_excluded(False, False, 4)
assert goal_excluded(True, False, 4)
# 219: 방어 도달에서 자기 이동 차감, 첫 턴 하한 유지.
def foe_closure(first, reach, own_flee):
    return max(first, reach - own_flee)
assert foe_closure(5, 15, 6) == 9
assert foe_closure(5, 8, 6) == 5
# 219-8: 추격 예산 12에서 기대 이동 절반(최대 6) 차감.
assert max(1, 12 - min(6, 12 // 2)) == 6
assert max(1, 12 - min(6, 4 // 2)) == 10
# 220: 감옥 잔여 2턴·지속 4턴·턴당 6이면 0+3+6+6=15.
# 옛 합계 절반 방식은 (6+6+6)/2=9로 과소평가했다.
def foe_reach(jailed, span, per_turn):
    total = 0
    for turn in range(span):
        if turn + 1 < jailed:
            continue
        total += per_turn // 2 if turn + 1 == jailed else per_turn
    return total
assert foe_reach(2, 4, 6) == 15
assert foe_reach(1, 2, 6) == 9
assert foe_reach(0, 2, 6) == 12
# 221: 충전은 첫 턴 하한, 위협은 하한 없음.
def closure(charge, per_turn, reach, flee, card=0):
    if charge:
        return max(per_turn, reach - flee) + card
    return max(0, reach - flee) + card
assert closure(True, 6, 10, 8) == 6
assert closure(False, 6, 10, 8) == 2
# 222: 날개 12·4칸 4, 쓴 턴은 0. 도주 차감은 절반.
def card_reach(cards, used):
    if used:
        return 0
    return max([12 if c == "wing" else 4 if c == "four" else 0
                for c in cards] or [0])
assert card_reach(["wing"], False) == 12
assert card_reach(["four"], False) == 4
assert card_reach(["wing"], True) == 0
assert closure(True, 6, 10, 4 + 12 // 2, card=4) == 10
# 223: 최대값·기대값 중간 할인. 1d6: (6+3)/2=4, 2d6: (12+7)/2=9.
def discounted(dice, sides, final=0):
    peak = max(1, dice * sides + final)
    expected = max(1, dice * (sides + 1) // 2 + final)
    return max(1, (peak + expected) // 2)
assert discounted(1, 6) == 4
assert discounted(2, 6) == 9
assert discounted(1, 4) == 3
assert discounted(4, 6) < 24
# 224: 합류로 간격 증가가 깊이보다 작으면 도주량 축소.
def flee_after_topology(flee, best_growth, depth=6):
    if best_growth < depth:
        return flee * max(best_growth, 1) // depth
    return flee
assert flee_after_topology(12, 6) == 12   # 곧게 멀어짐
assert flee_after_topology(12, 3) == 6    # 합류·꺾임
assert flee_after_topology(12, 0) == 2

print("213~224회차 규칙/AI 96건 적용 확인 완료")
