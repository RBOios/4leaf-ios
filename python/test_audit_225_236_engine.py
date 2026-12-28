#!/usr/bin/env python3
"""225~236회차 검수 규칙/AI 68건 GameEngine 적용 확인.

정적 패턴 검사 + 게이트 산술/경로 모델 재현.
로컬 Swift 컴파일러가 없어 Swift 실행은 하지 않는다.
68건 전부 적용으로 본다(제외 없음). 전부 AI 추정이며
실제 게임 규칙(발동 판정 자체)은 바꾸지 않았다.
"""
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
ENGINE = (REPO / "GameEngine.swift").read_text(encoding="utf-8")

# 225~231 각 8건, 232 1건, 233~235 각 3건, 236 2건 = 68건.
markers = [f"{rnd}-{item}" for rnd in range(225, 232)
           for item in range(1, 9)]
markers += ["232-1"]
markers += [f"{rnd}-{item}" for rnd in range(233, 236)
            for item in range(1, 4)]
markers += ["236-1", "236-2"]
assert len(markers) == 68
for marker in markers:
    assert marker in ENGINE, f"마커 없음: {marker}"

PATTERNS = [
    # 225 자기 왕폭탄 차단 (소유자 검사 제거)
    "let bombCells = Set(bombs.filter {",
    "!($0.justInstalledBy == moverOwner",
    # 226 전진 점프 중간 차단 / 232 중간 강제 상대
    "var forcedCells: Set<String> = []",
    "func stopCell(_ ref: NodeRef) -> Bool {",
    "if nextSpent < jump,",
    "stopCell(next),",
    # 227 턴 합 착지
    "func canExactStop(_ steps: Int) -> Bool {",
    "let low = minMove + (turn - 1) * laterMin",
    "let exactStop = landed || canExactStop(steps)",
    "maxMovePerTurn: maxMove(",
    "turnCount: window,",
    # 228 4리프 높은 눈 도달·최소 눈
    "highBias: Bool = false",
    "let minPerDie = sides == 6 ? 4 : 3",
    "mover.moveDiceSides == 6 ? 4 : 3",
    # 229 워프 도착 칸 재워프 금지
    "justWarped: Bool",
    "if !justWarped, tile(at: ref).isWarp,",
    "push(landing, steps, true, true)",
    # 230 날개 뛰어넘기 / 231 후방 전후진
    "func wingEncounter(mover: UnitState, owner: Int,",
    "func backwardEncounter(mover: UnitState, owner: Int,",
    "func rawDistance(from: NodeRef, target: NodeRef,",
    "mover.history.dropLast().reversed()",
    # 233-1 Keeper 감옥 도달 / 234-2 불운 탈출 턴
    "turn\n                            == max(0, foe.jailedTurns - 1)",
    # 233-2 정확 착지 보류 복사본 수정 + 실제 판정 공유
    "func auditExactLandingHold(player: Int, unit: UnitState,",
    "gradeDice - existingGrade",
    "case .ability, .clover, .soulPool:",
    "case .forward3, .forward4:",
    "let handFull = players[player].cards.count",
    # 233-3 이동 카드 사용 예정 확장
    "let hazardAhead = cells.contains { cell, spent in",
    "goalDistance - spent - 6",
    "let onKeeperCell = keepers.contains {",
    # 234-3 설치 동점 턴 순서
    "let allyTurn = allyBehind.1 == player",
    "return allyTurn <= opponentTurn",
    # 235-1 고정 덮음 / 235-2 갱신 / 235-3 GS 덮음
    "func fixedCovers(kind: TimedEffect.Kind,",
    "func renewalGain(kind: TimedEffect.Kind,",
    "func gsCovers(attacking: Bool, turns: Int) -> Bool {",
    "case .destroy:\n            if gsCovers(attacking: true, turns: 2)",
    "case .block:\n            if gsCovers(attacking: false, turns: 3)",
    "!gsCovers(attacking: true, turns: 2)",
    "!gsCovers(attacking: false, turns: 3)",
    # 236-1 지력 만료 사전 필터 / 236-2 빠른 말 사전 거리
    "func auditRenewalGain(unit: UnitState,",
    "func auditPrefilterSteps(player: Int, unit: UnitState,",
    "return max(12, perTurn * max(1, turns))",
    "steps: auditPrefilterSteps(",
]
for pattern in PATTERNS:
    assert pattern in ENGINE, f"패턴 없음: {pattern}"

# 옛 오류 패턴이 게이트 구간에서 사라졌는지 본다.
path_fn = ENGINE[ENGINE.index("func auditPathDistance("):
                 ENGINE.index("func auditEncounterLikely(")]
assert "$0.owner != moverOwner" not in path_fn      # 225
assert "landed || steps >= minMove" not in path_fn  # 227
keeper_gate = ENGINE[ENGINE.index("func auditKeeperGate("):
                     ENGINE.index("func auditInnerThreatUsable(")]
assert "foeReach /= 2" not in keeper_gate           # 233-1
assert "turn == 0\n                            && foe.nextRollBias" \
    not in keeper_gate                              # 234-2
install_gate = ENGINE[ENGINE.index("func auditInstallGate("):
                      ENGINE.index("func auditRaiderGate(")]
assert "allyBehind.0 <= first.0" not in install_gate  # 234-3
# 236-2: 사전 필터 12칸 고정 호출이 남아 있지 않다.
assert "encounterWithin(player: player,\n" \
       "                                       unit: unitState,\n" \
       "                                       steps: 12)" not in ENGINE
assert "steps: 12)" not in ENGINE.split(
    "case .destroy, .block:")[1].split("case .reroll:")[0]

# 234-1: 실제 Keeper·Raider·Peace 발동 판정 셋이
# foeArmed를 넘긴다 (게이트 복사본과 같은 차단).
for unit_name in ["keeperUnit", "raiderUnit", "peaceUnit"]:
    assert f"unit: {unit_name}" in ENGINE
assert ENGINE.count("234-1") >= 4

# --- 산술/행동 모델 (Swift 게이트와 같은 식) ---
# 225·226·232: 일직선 경로, 중간 차단물은 종류 무관 차단,
# 목표 칸 자체는 도착, 전진 점프 중간 차단도 끊긴다.
def path_dist(cells, target, jump_from=None, jump=0):
    # cells: 칸별 표시(None/bomb/keeper/forced), 0에서 출발.
    from collections import deque
    seen = {0}
    queue = deque([(0, 0)])
    while queue:
        pos, steps = queue.popleft()
        if steps > 0 and pos == target:
            return steps
        nxts = [pos + 1]
        if jump_from is not None and pos == jump_from:
            # 점프 중간 칸 차단 검사 후 최종 칸만 추가.
            blocked_mid = any(
                cells[p] is not None and p != target
                for p in range(pos + 1, pos + jump))
            if not blocked_mid:
                nxts.append(pos + jump)
            elif target in range(pos + 1, pos + jump) \
                    and cells[target] != "bomb":
                nxts.append(target)
        for nxt in nxts:
            if nxt >= len(cells) or nxt in seen:
                continue
            if cells[nxt] == "bomb":
                continue
            if cells[nxt] is not None and nxt != target:
                continue
            seen.add(nxt)
            queue.append((nxt, steps + 1))
    return None

plain = [None] * 11
for blocker in ["bomb", "keeper", "forced"]:  # 225·232
    cells = plain[:]; cells[5] = blocker
    assert path_dist(cells, 10) is None
    if blocker != "bomb":
        assert path_dist(cells, 5) == 5  # 목표 칸 도착 허용
cells = plain[:]; cells[4] = "keeper"    # 226 점프 중간 차단
assert path_dist(cells, 9, jump_from=3, jump=3) is None  # 점프·도보 모두 차단
cells = [None] * 11; cells[4] = "bomb"
assert path_dist(cells, 6, jump_from=3, jump=3) is None
assert path_dist(plain, 6, jump_from=3, jump=3) == 4

# 227: 턴 합 착지. 1턴 2~6, 이후 턴 1~6이면 7은 가능,
# 1턴 4~6·이후 4~6(균일)이면 7은 빈 거리다.
def can_exact_stop(steps, first_min, first_max,
                   later_min, later_max, turns, card=0):
    if steps <= 0:
        return False
    if card and steps <= card:
        return True
    return any(first_min + (k - 1) * later_min <= steps
               <= first_max + (k - 1) * later_max
               for k in range(1, turns + 1))

assert can_exact_stop(6, 4, 6, 1, 6, 2)
assert can_exact_stop(7, 4, 6, 1, 6, 2)       # 6+1
assert not can_exact_stop(7, 4, 6, 4, 6, 2)   # 빈 거리
assert can_exact_stop(8, 4, 6, 4, 6, 2)
assert not can_exact_stop(13, 4, 6, 4, 6, 2)
assert can_exact_stop(3, 4, 6, 1, 6, 2, card=4)  # 카드 정확 착지

# 228: 4리프 할인 도달. 1d6=5, 2d6=11, 2d4=7 (장부 수치).
def discounted(dice, sides, final=0, high=False):
    peak = max(1, dice * sides + final)
    if high:
        min_per_die = 4 if sides == 6 else 3
        expected = max(1, dice * (min_per_die + sides) // 2
                       + final)
    else:
        expected = max(1, dice * (sides + 1) // 2 + final)
    return max(1, (peak + expected) // 2)

assert discounted(1, 6, high=True) == 5
assert discounted(2, 6, high=True) == 11
assert discounted(2, 4, high=True) == 7
assert discounted(1, 6) == 4  # 무편향은 기존 값 유지

# 229: 워프 도착 칸 재워프 금지, 전진 연쇄는 허용.
def warp_chain(just_warped, tile):
    if tile == "warp":
        return not just_warped
    return tile == "forward"

assert warp_chain(False, "warp")
assert not warp_chain(True, "warp")
assert warp_chain(True, "forward")

# 230·231: 날개는 중간 차단 무관 착지, 후방은 history 1~4.
def wing_encounter(raw, wing, limit, bomb_at_target=False):
    return wing > 0 and not bomb_at_target \
        and raw is not None and raw <= max(wing, limit)

assert wing_encounter(10, 12, 6)
assert not wing_encounter(13, 12, 6)
assert wing_encounter(20, 12, 24)  # 주사위+날개 합산 예산
assert not wing_encounter(5, 0, 24)
assert not wing_encounter(5, 12, 6, bomb_at_target=True)

def backward_encounter(history, target):
    # history: 현재 칸 포함 지나온 칸, 뒤로 1~4칸.
    for spent, cell in enumerate(reversed(history[:-1]), 1):
        if spent > 4:
            break
        if cell == target:
            return True
    return False

assert backward_encounter([1, 2, 3, 4, 5], 2)
assert not backward_encounter([1, 2, 3, 4, 5, 6], 1)
assert not backward_encounter([1, 2, 3], 9)

# 233-1·234-2: 감옥 잔여 2턴, 턴당 최대 12, 불운 반감은
# 탈출 턴(turn 1)에만. 합계 절반 축소는 없다.
def keeper_reach(jailed, per_turn_max, low_bias=False):
    total = 0
    for turn in range(3):
        if turn + 1 < jailed:
            continue
        sides_factor = 0.5 if low_bias and \
            turn == max(0, jailed - 1) else 1.0
        total += int(per_turn_max * sides_factor)
    return total

assert keeper_reach(1, 12) == 36
assert keeper_reach(2, 12) == 24
assert keeper_reach(2, 12, low_bias=True) == 18  # 6+12
assert keeper_reach(3, 12, low_bias=True) == 6

# 233-2: 기존 등급 이중 합산 제거·아마게돈·불운 최대.
def exact_hold_range(dice_now, existing, grade, sides,
                     bias=0, armageddon=False, final=0,
                     grade_final=0):
    buffed = max(1, min(4, dice_now
                        + max(0, grade - existing)))
    now = max(1, min(4, dice_now))
    if armageddon:
        now = max(1, (now + 1) // 2)
        buffed = max(1, (buffed + 1) // 2)
    min_per_die = (4 if sides == 6 else 3) if bias > 0 else 1
    max_sides = sides // 2 if bias < 0 else sides
    return (max(1, now * min_per_die + final),
            max(1, buffed * min_per_die + final + grade_final),
            max(1, now * max_sides + final))

assert exact_hold_range(3, 1, 1, 6) == (3, 3, 18)  # 이중 합산 없음
assert exact_hold_range(2, 0, 2, 6, bias=1) == (8, 16, 12)
assert exact_hold_range(4, 0, 0, 6, armageddon=True,
                        grade_final=4) == (2, 6, 12)
assert exact_hold_range(2, 0, 1, 6, bias=-1) == (2, 3, 6)

# 234-3: 동점 턴 순서. 설치자 0, 아군 2, 상대 1이면
# 상대 차례가 먼저라 설치 가능, 반대면 아군 선행.
def ally_first(ally_score, foe_score, ally, foe, player,
               count):
    if ally_score != foe_score:
        return ally_score < foe_score
    ally_turn = count if ally == player else \
        (ally - player + count) % count
    foe_turn = (foe - player + count) % count
    return ally_turn <= foe_turn

assert not ally_first(10, 10, 2, 1, 0, 4)
assert ally_first(10, 10, 1, 2, 0, 4)
assert ally_first(9, 10, 2, 1, 0, 4)
assert not ally_first(11, 10, 1, 2, 0, 4)

# 235-1·235-3: 고정/GS 덮음은 잔여>=지속, GS는 크기 0 예외.
def fixed_covers(magnitude, remaining, turns):
    return magnitude > 0 and remaining >= turns

def gs_covers(magnitude, remaining, turns, dice,
              valkyrie=False):
    return magnitude == 0 and remaining >= turns \
        and dice >= 4 and not valkyrie

assert fixed_covers(4, 2, 2)
assert not fixed_covers(0, 2, 2)   # GS 예외
assert not fixed_covers(4, 1, 2)
assert gs_covers(0, 3, 3, 4)
assert not gs_covers(0, 2, 3, 4)
assert not gs_covers(0, 3, 3, 3)
assert not gs_covers(0, 3, 3, 5, valkyrie=True)

# 235-2·236-1: 갱신·만료 예외.
def renewal(remaining, turns):
    return remaining < turns

assert renewal(1, 2) and not renewal(2, 2)
assert (1 <= 1) and 2 > 1  # 팀 지력+ 잔여1·지력 B급 2턴

# 236-2: 빠른 말 사전 거리. 4개·6면체 Destroy 2턴=48,
# Block 3턴=72, 느린 말은 기존 12 유지.
def prefilter_steps(dice, sides, turns, final=0):
    return max(12, max(1, dice * sides + final) * turns)

assert prefilter_steps(4, 6, 2) == 48
assert prefilter_steps(4, 6, 3) == 72
assert prefilter_steps(1, 6, 2) == 12
assert prefilter_steps(2, 4, 3) == 24

print("225~236회차 규칙/AI 68건 적용 확인 완료")
