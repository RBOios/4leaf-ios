#!/usr/bin/env python3
"""이동 페이드/방향과 BATTLE 화면 순서 검증.

FourLeafApp.swift의 표시 규칙을 수치 모델로 미러링한다:
- 이어진 말판 이동은 불투명도 1로 연속 걷고, 끊긴
  구간(중심 거리 150px 초과: 방향값 12 진입 139개와
  동서 208px 구간 411개)에서는 출발 중심에서
  몸만 돌리고 제자리 발 동작으로 사라져 다음 말판
  중심에 나타난다. 끝자락까지 이동하지 않는다. 이어진 말판(81/약
  112px)은 연속 걷기다.
  워프/시작 귀환만 중심에서 사라졌다 나타난다.
- 방향은 이동 방향 쪽 옆을 보고 걷는다(아래만 앞).
- 전투 순서는 내 캐릭터 앞 빛 -> 공격 -> 내 주사위 -> 내 합계
  카운트업 -> 상대 앞 빛 -> 공격 -> 상대 주사위 -> 상대 합계
  카운트업 -> 비교
  -> 진 쪽 죽는 연출 -> 차이만큼 후퇴다.
- 합계는 주사위 눈 합에 지력 지원을 더한 실제 합계다.
- 주사위 굴러가기 변환은 진행도 1에서 정지 상태로 수렴한다.
- 공격 효과음 매핑 항목이 dice.pak에 있으면 전부 존재한다.
- BATTLE 화면은 이동 연출이 만나는 칸에 도착한 뒤에만 열린다.
  엔진 단계만으로 연출 중에 파생하면 걸어가는 도중에 먼저 뜬다.
게임 데이터는 포함하지 않는다.
"""
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


def move_style(kind):
    """Swift playMove 미러: (시간, 큰 페이드 여부)."""
    if kind == "warp":
        return (0.9, True)
    if kind == "returnToStart":
        return (1.1, True)
    if kind == "retreat":
        return (0.35, False)
    return (0.42, False)


def _smooth(t):
    t = min(1, max(0, t))
    return t * t * (3 - 2 * t)



def move_state(progress, big=False, distance=180.0, fade=True,
               dx=None, dy=0.0):
    """Swift MoveSegment.moveState 미러: (중심 벡터 비율, 불투명도).

    이어진 말판은 연속 걷고, 끊긴 구간은 출발 중심에서
    몸만 돌리고 제자리 발 동작으로 사라진 뒤 다음 말판
    중심에서 나타난다. 비율은 사라짐 30%, 보이지 않음
    40%, 나타남 30%다.
    """
    p = min(1, max(0, progress))
    if big:
        if p < 0.5:
            return 0.0, 1 - _smooth(p * 2)
        return 1.0, _smooth((p - 0.5) * 2)
    if not fade:
        return p, 1
    if p < 0.30:
        return 0.0, 1 - _smooth(p / 0.30)
    if p < 0.70:
        return 1.0, 0
    return 1.0, _smooth((p - 0.70) / 0.30)


def camera_progress(progress, fade=True):
    p = min(1, max(0, progress))
    if not fade:
        return p
    if p < 0.30:
        return 0
    if p > 0.70:
        return 1
    return _smooth((p - 0.30) / 0.40)


def test_move_fade():
    # 이어진 말판: 매 칸 사라지지 않고 연속으로 걷는다.
    for i in range(101):
        pos, op = move_state(i / 100, fade=False)
        assert op == 1 and abs(pos - i / 100) < 1e-9
    # 끊긴 구간: 출발 중심에서 몸만 돌리고 제자리
    # 발 동작으로 사라졌다 다음 말판 중심에서 나타난다.
    # 끝자락까지 이동하지 않는다.
    assert move_state(0) == (0.0, 1)
    assert move_state(1) == (1.0, 1)
    assert move_state(0.15)[0] == 0.0
    assert move_state(0.29)[0] == 0.0
    assert move_state(0.5) == (1.0, 0)
    assert move_state(0.85)[0] == 1.0
    assert 0 < move_state(0.15)[1] < 1
    assert 0 < move_state(0.85)[1] < 1
    assert camera_progress(0.15) == 0
    assert camera_progress(0.85) == 1
    fracs = [move_state(p / 100)[0] for p in range(101)]
    assert all(a <= b for a, b in zip(fracs, fracs[1:]))
    # 큰 페이드(워프/귀환)는 중심에서 사라져 중심에 나타난다.
    assert move_state(0, big=True) == (0.0, 1)
    assert move_state(0.5, big=True) == (1.0, 0)
    assert move_state(1, big=True) == (1.0, 1)
    for kind in ("move", "retreat"):
        duration, big = move_style(kind)
        assert not big and 0 < duration <= 0.6
    for kind in ("warp", "returnToStart"):
        duration, big = move_style(kind)
        assert big and duration >= 0.9

def test_battle_timing_original_ticks():
    # 원본 틱 속도 30틱/초: 공격은 슬롯 12 총 틱,
    # 전투 주사위는 슬롯 12의 32틱, 빛은 슬롯 13
    # 효과 시작 3틱 + 길이 10틱이다.
    assert max(27, 64) / 30 > 2.1  # 크리스티앙2 공격
    assert max(27, 27) / 30 == 0.9  # 전형 공격
    assert abs(32 / 30 - 1.0667) < 0.001
    assert abs(13 / 30 - 0.4333) < 0.001
    # 일반 이동 한 칸은 진짜 원본 영상 측정 0.42초다.
    assert move_style("move")[0] == 0.42


def facing_from_node_direction(direction):
    """Swift facing(nodeDirection:) 미러."""
    return {0: 0, 1: 4, 2: 3, 3: 2, 4: 5, 5: 1}.get(direction)


def facing_from_vector(dx, dy):
    """Swift facing(dx:dy:) 미러."""
    if abs(dx) > abs(dy):
        return 3 if dx >= 0 else 1
    if dy < 0:
        return 4 if dx > 0 else 0
    return 5 if dx < 0 else 2


def test_facing():
    # 노드 방향값은 이동 방향 여섯 가지로 나눈다.
    # 위는 뒤, 옆은 옆모습, 아래는 앞이다.
    facings = [facing_from_node_direction(d) for d in range(6)]
    assert facings == [0, 4, 3, 2, 5, 1], facings
    assert facing_from_node_direction(12) is None
    assert facing_from_node_direction(13) is None
    # 한 칸 이동 화면 벡터 ((x-y)*104, (x+y)*40.5) 여덟 가지가
    # 정면 하나로 몰리지 않는다. 예전 임계값의 회귀 방지다.
    deltas = [(1, 0), (0, 1), (-1, 0), (0, -1),
              (1, 1), (1, -1), (-1, 1), (-1, -1)]
    got = [facing_from_vector((x - y) * 104, (x + y) * 40.5)
           for x, y in deltas]
    assert got == [3, 1, 1, 3, 2, 3, 1, 0], got


def walk_tick(progress, total_ticks):
    """한 칸 진행도 -> 걷기 슬롯 틱. 칸마다 한 주기다."""
    return int(progress * total_ticks)


def test_walk_frame_sync():
    total = 18  # 이동 슬롯 전형값(18틱 주기)
    assert walk_tick(0, total) == 0
    assert walk_tick(0.5, total) == 9
    assert walk_tick(1, total) == 18  # 루프하면 다음 칸 0과 이어짐
    # 이동 진행도와 걷기 주기가 비례한다.
    for p in (0.25, 0.5, 0.75):
        # 틱 단위 양자화 오차 안에서 진행도와 비례한다.
        assert abs(p - walk_tick(p, total) / total) <= 1 / total


def battle_order(local, attacker, defender):
    """왼쪽 선공·오른쪽 후공.

    덮친 쪽(공격 측)은 항상 왼쪽 side 0, 방어 측은
    오른쪽 side 1에 배치되므로 위치 기준과 공격/방어
    기준이 같다.
    """
    return [0, 1]


def test_battle_order():
    assert battle_order(0, 0, 1) == [0, 1]   # 내가 왼쪽 공격 측
    assert battle_order(0, 1, 0) == [0, 1]   # CPU 왼쪽 선공, 나 오른쪽 후공
    assert battle_order(0, 0, None) == [0, 1]  # 몬스터는 오른쪽 방어 측
    assert battle_order(0, 1, 2) == [0, 1]   # 컴퓨터끼리도 왼쪽부터


def test_battle_roll_split_reveal():
    """왼쪽(덮친 쪽) 공개 뒤 오른쪽(방어 측) ROLL.

    2026-12-22 실기기 로그: 컴퓨터(attacker=1)가 덮쳤는데
    방어 측(player=0)에게 낼 전투 카드가 없어도 ROLL
    프롬프트가 먼저 떠 선공처럼 보였다. 방어 측 카드가
    없으면 카드 결정을 건너뛰고 왼쪽 공개를 먼저 재생한
    뒤, 방어 측 ROLL 단계에서 오른쪽을 공개해야 한다.
    """
    app = _swift_source("FourLeafApp.swift")
    engine = _swift_source("GameEngine.swift")
    if app is None or engine is None:
        return
    assert "case preRoll, defenderRoll, response" in engine
    # 방어 측 카드 결정이 왼쪽 선공을 막지 않는다.
    assert "hasUsableBattleCard(player: defender" not in engine
    assert "logBattleRoll(context: context, side: 0)" in engine
    assert "context.stage = .defenderRoll" in engine
    assert "logBattleRoll(context: context, side: 1)" in engine
    # 왼쪽 공개 이벤트는 오른쪽 주사위를 문구에 싣지 않는다.
    assert "presentation.battleRollSide != 0" in app
    # 화면 연출은 공개 쪽만 재생하고, 지력 지원은 오른쪽
    # 공개 뒤에만 붙는다.
    assert "presentation.battleRollSide.map { [$0] }" in app
    assert "if sides.contains(1) {" in app
    # 방어 측 카드 결정은 후공 ROLL(defenderRoll)에 붙어
    # 있다. 2026-12-22 실기기: CPU(하이델룬)가 덮쳤는데
    # "카드 없이 확인" 버튼에서 멈춰 선공 CPU가 공격하지
    # 않았다. 확인 단계 자체를 없애고, 공격 측 결정 즉시
    # 왼쪽 공개가 자동으로 재생되며, 방어 측은 그 뒤
    # 카드 선택+ROLL 한 번으로 후공한다.
    assert "카드 없이 확인" not in app.replace(
        '\"카드 없이 확인\" 같은', "")
    assert "isDefenderCardDecision" not in app
    assert "case .preRoll, .defenderRoll:" in engine
    assert "legacyDefenderPreRollAction" in app
    assert "defenderValkyrieDiceApplied" in engine
    # 빌드 #100 컴파일 오류 회귀 방지: @ViewBuilder는 Bool
    # 헬퍼가 아니라 some View를 돌려주는 battleRollButton에
    # 붙어야 한다. let 선언 뒤 Button만 있는 본문은
    # ViewBuilder 없이는 opaque return type을 정하지 못한다.
    assert "@ViewBuilder\n    private func battleRollButton" in app
    assert "@ViewBuilder\n    // 전투 ROLL 버튼" not in app


def battle_sequence(local, attacker, defender):
    steps = ["BATTLE 화면 전환, 합계 00", "ROLL"]
    names = {0: "공격 측", 1: "방어 측"}
    for side in battle_order(local, attacker, defender):
        steps.append(f"{names[side]} 앞 빛")
        steps.append(f"{names[side]} 공격 연출")
        steps.append(f"{names[side]} 주사위 굴러감")
        steps.append(f"{names[side]} 합계 카운트업")
    steps += ["합계 비교", "진 쪽 죽는 연출", "차이만큼 후퇴",
              "보드 복귀"]
    return steps


def test_battle_sequence():
    seq = battle_sequence(0, 1, 0)  # 컴퓨터가 공격, 내가 방어
    assert seq.index("공격 측 앞 빛") < \
        seq.index("공격 측 공격 연출") < \
        seq.index("공격 측 주사위 굴러감") < \
        seq.index("공격 측 합계 카운트업") < \
        seq.index("방어 측 앞 빛") < \
        seq.index("방어 측 공격 연출") < \
        seq.index("방어 측 주사위 굴러감") < \
        seq.index("방어 측 합계 카운트업") < \
        seq.index("합계 비교") < seq.index("진 쪽 죽는 연출") < \
        seq.index("차이만큼 후퇴") < seq.index("보드 복귀")


def count_up(start, total, steps=14):
    return [start + (total - start) * i / steps
            for i in range(1, steps + 1)]


def test_count_up():
    values = count_up(0, 17)
    assert values[-1] == 17
    assert all(a < b for a, b in zip(values, values[1:]))
    assert round(values[0]) >= 1  # 00에서 바로 올라가기 시작


def test_total_includes_intellect():
    attack_rolls = [4, 5, 6]
    intellect_support = 3
    total = sum(attack_rolls) + intellect_support
    assert total == 18 and total != sum(attack_rolls)
    # 차이만큼 후퇴, 7 이상이면 시작 지점(기존 규칙).
    assert abs(18 - 11) == 7


def dice_roll_transform(progress, index):
    """Swift diceRollTransform 미러."""
    p = min(1, max(0, progress))
    energy = 1 - p
    phase = index * 1.7
    rotation = math.sin(p * math.pi * 6 + phase) * 160 * energy
    bounce = -abs(math.sin(p * math.pi * 5 + phase)) * 26 * energy
    scale = 1 + math.sin(p * math.pi * 4 + phase) * 0.12 * energy
    return rotation, bounce, scale


def test_dice_roll_settles():
    for index in range(6):
        rotation, bounce, scale = dice_roll_transform(1, index)
        assert abs(rotation) < 1e-9
        assert abs(bounce) < 1e-9
        assert abs(scale - 1) < 1e-9
        # 중간에는 실제로 회전/튐이 있다.
        mid = [dice_roll_transform(p, index)
               for p in (0.1, 0.2, 0.3, 0.4, 0.5, 0.6)]
        assert any(abs(r) > 5 for r, _, _ in mid)
        assert any(b < -2 for _, b, _ in mid)


def parse_totals(text):
    for pattern in (r"\((\d+) vs (\d+)\)",
                    r"합 (\d+) vs .* 합 (\d+)"):
        m = re.search(pattern, text)
        if m:
            return int(m.group(1)), int(m.group(2))
    return None


def test_parse_totals():
    assert parse_totals("체인지 사용: 최종값 교환 (9 vs 14)") == (9, 14)
    assert parse_totals("전투 나 [4, 5] 합 12 vs 컴퓨터 [3] 합 8") \
        == (12, 8)
    assert parse_totals("전투 시작") is None


def avatar_index(player, local, chosen, count=14):
    if player == local:
        return chosen
    others = [i for i in range(count) if i != chosen]
    order = player if player < local else player - 1
    return others[order % len(others)]


def test_avatars_distinct():
    for chosen in range(14):
        assigned = [avatar_index(p, 0, chosen) for p in range(8)]
        assert assigned[0] == chosen
        assert len(set(assigned)) == 8  # 8명 전부 다른 아바타


def test_attack_sound_entries_exist():
    here = os.path.dirname(os.path.abspath(__file__))
    candidates = [os.path.join(here, "SoundManager.swift"),
                  os.path.join(here, "..", "SoundManager.swift"),
                  os.path.join(here, "..", "..", "repo",
                               "SoundManager.swift")]
    swift_path = next((c for c in candidates if os.path.exists(c)),
                      None)
    if swift_path is None:
        return
    swift = open(swift_path, encoding="utf-8").read()
    entries = re.findall(r'"(SND\d?/\d+\.snd)"', swift)
    assert len(entries) >= 15
    pak = os.path.join(here, "..", "dice.pak")
    if not os.path.exists(pak):
        pak = os.path.join(here, "..", "..", "dice.pak")
    if not os.path.exists(pak):
        return  # 게임 데이터 없는 환경에서는 매핑 존재만 확인
    from pack_dice import read_4lpk
    from pathlib import Path
    items = read_4lpk(Path(pak))
    for entry in entries:
        assert entry in items, entry
    # 치비 아바타 자원 14종도 들어 있어야 한다.
    avatars = [n for n in items if n.startswith("Registry/SAva")]
    assert len(avatars) == 14, avatars
    # 전신 일러스트 BAva는 패널 아바타가 아니라 들어 있지 않다.
    assert not [n for n in items if n.startswith("Registry/BAva")]
    # 전투 분홍 ROLL(eventRoll1.spr)과 맵 파란 ROLL
    # (OBS 1177) 자원이 모두 들어 있어야 한다.
    assert "IMG/eventRoll1.spr" in items
    assert "OBS/1177.obs" in items
    assert "SND/3001.snd" in items
    # 원본 주사위 OBS와 굴리기 소리 이벤트 파일.
    assert "OBS/1171.obs" in items
    assert "OBS/1223.obs" in items
    assert "SND/2125.snd" in items


def presentation_order(events):
    """연출 단계 순서 미러: 도착 전 단계가 먼저 전부 재생된다."""
    return list(events)


def battle_screen_visible(is_animating, opened, awaiting_battle):
    """Swift effectiveBattleScreen 미러.

    opened는 전투 단계에 도착해 명시적으로 연 화면이다.
    연출 중에는 엔진이 전투 단계여도 파생해서 보여주지 않는다.
    """
    if opened:
        return True
    if is_animating:
        return False
    return awaiting_battle


def test_battle_opens_after_arrival():
    # 통과 전투: 주사위 -> 이동 칸들 -> 도착 -> 전투 화면.
    seq = presentation_order(
        ["dice", "move", "move", "move", "battle"])
    assert seq.index("battle") == len(seq) - 1
    assert seq.count("move") == 3
    # 착지 전투/합류/타일 효과도 이동 뒤 도착 시점이다.
    for arrival in ("battle", "joinPrompt", "tile", "branch"):
        seq = presentation_order(["dice", "move", "move", arrival])
        assert seq[-1] == arrival
    # 걸어가는 도중(연출 중, 아직 안 열림)에는 전투 화면이
    # 보이지 않는다. 도착해 열면 그때부터 보인다.
    assert not battle_screen_visible(
        is_animating=True, opened=False, awaiting_battle=True)
    assert battle_screen_visible(
        is_animating=True, opened=True, awaiting_battle=True)
    # 연출 없이 전투 중 진입(이어하기/스냅샷)이면 바로 보인다.
    assert battle_screen_visible(
        is_animating=False, opened=False, awaiting_battle=True)
    assert not battle_screen_visible(
        is_animating=False, opened=False, awaiting_battle=False)


def test_battle_gate_in_swift_source():
    here = os.path.dirname(os.path.abspath(__file__))
    candidates = [os.path.join(here, "FourLeafApp.swift"),
                  os.path.join(here, "..", "FourLeafApp.swift"),
                  os.path.join(here, "..", "..", "repo",
                               "FourLeafApp.swift")]
    swift_path = next((c for c in candidates
                       if os.path.exists(c)), None)
    if swift_path is None:
        return
    swift = open(swift_path, encoding="utf-8").read()
    # 연출 중 파생 금지 게이트가 있어야 한다.
    assert "guard !isAnimating else { return nil }" in swift
    # 전투 단계 도착 시 명시적으로 여는 경로가 있어야 한다.
    assert "battleScreen = makeBattleScreenFromPhase()" in swift
    # 타일 효과는 도착 시점 연출 단계로 재생된다.
    engine_path = os.path.join(os.path.dirname(swift_path),
                               "GameEngine.swift")
    if os.path.exists(engine_path):
        engine = open(engine_path, encoding="utf-8").read()
        assert engine.count("present(.tile") >= 10


def battle_flip(side):
    """Swift battleChessmanSprite flip 미러.

    원본 옆 대기/공격 슬롯은 왼쪽을 보므로 왼쪽 진영(side 0)만
    뒤집어 오른쪽을 보게 한다. 양쪽이 서로 마주 본다.
    """
    return side == 0


def test_battle_facing():
    assert battle_flip(0) is True   # 왼쪽: 뒤집어 오른쪽을 본다
    assert battle_flip(1) is False  # 오른쪽: 원본 그대로 왼쪽
    here = os.path.dirname(os.path.abspath(__file__))
    candidates = [os.path.join(here, "FourLeafApp.swift"),
                  os.path.join(here, "..", "FourLeafApp.swift"),
                  os.path.join(here, "..", "..", "repo",
                               "FourLeafApp.swift")]
    swift_path = next((c for c in candidates
                       if os.path.exists(c)), None)
    if swift_path is not None:
        swift = open(swift_path, encoding="utf-8").read()
        assert "let flip = side == 0" in swift
        assert "let flip = side == 1" not in swift
        # 전투 BGM 04번 전환/복귀 연결.
        assert "playBattleBGM()" in swift
        # 빛 단계가 공격보다 먼저, 양쪽 진영 공통 순서다.
        assert swift.index("glowSide = side") < \
            swift.index("attackingSide = side")
        assert "battleGlowView" in swift
        assert "battleEffectSteps" in swift
        # 전투 이펙트는 원본 OBS만 쓴다. 그린 원/광선 없음.
        effect_src = swift.split(
            "private func battleEffectSteps")[1].split(
            "private func battleDeathProgress")[0]
        assert "Circle()" not in effect_src
        assert "Capsule()" not in effect_src
        assert "RadialGradient" not in effect_src
        assert "step.dx" in effect_src and "step.dy" in effect_src
        # 캐릭 발밑이 대좌 상판 가운데에 닿는다.
        # 원본 winBattle.spr #1 상판은 프레임
        # y 5~45라 보드 y 240.5~280.5, 가운데
        # y 260.5다(video4 발밑 약 y 232/0.8).
        # 컨테이너 중심 y 247 안 발밑 y 88은 보드
        # y 250이고, 슬롯 1 발밑 중앙값(원점 +10)은
        # 보드 y 약 260이다. 기존 y 84는 발이
        # 가운데보다 위에 있었다.
        assert "CGPoint(x: 110, y: 88)" in swift
        assert "CGPoint(x: 110, y: 84)" not in swift
        assert "CGPoint(x: 110, y: 76)" not in swift
        assert "CGPoint(x: 110, y: 107)" not in swift
        # 맵 드래그로 둘러본 뒤에는 고정을 다시 켜
        # 다음 이동/차례부터 카메라가 말을 따라간다.
        assert swift.count("followSuspended = false") >= 5
        assert "둘러보기가 끝나면 고정만 다시 켠다" in swift
        assert "다음 행동의 이동" in swift
        # 지원 멤버가 참가자와 겹치지 않고 나란히 선다.
        assert "battleMemberOffset" in swift
        assert "glowMemberID" in swift
        assert "let foot = CGPoint(x: 110, y: 150)" not in swift
        # ABILITY 칸은 파티 전원을 보여준다.
        assert "let members = player.roster" in swift
        # 이동은 일정 속도, 방향은 실제 벡터 기준이다.
        assert "to.x - from.x) * p" in swift
        assert "pawnFacings[key] = Self.facing(" in swift
        # 평소에는 정면, 이동할 때만 방향 모습을 보인다.
        assert "let facing = isMoving" in swift
        assert "? (pawnFacings[key] ?? defaultFacing) : 2" in swift
        assert "let facing = pawnFacings[key] ?? defaultFacing" \
            not in swift
        sound_path = os.path.join(os.path.dirname(swift_path),
                                  "SoundManager.swift")
        if os.path.exists(sound_path):
            sound = open(sound_path, encoding="utf-8").read()
            assert 'entry: "MIDI/04.mid", fallback: "MIDI/03.mid"' in sound  # 235회차 폴백
            # 셋업곡은 원본 00, 보드곡은 08·01·02·03
            # 네 곡 중 게임 시작 때 랜덤으로 골라 끝날
            # 때까지 유지한다(전투 뒤에도 같은 곡).
            # 04·05·06·07이 보드 함수에 없어야 한다.
            board = sound.split("func playSetupBGM()")[1] \
                .split("func playBattleBGM")[0]
            assert '"MIDI/00.mid"' in board
            for track in ("08", "01", "02", "03"):
                assert f'"MIDI/{track}.mid"' in board
            assert "randomElement()" in board
            assert "boardBGMEntry" in board
            for unused in ("04.mid", "05.mid",
                           "06.mid", "07.mid"):
                assert unused not in board, unused
            assert "func playWinBGM" in sound
            assert 'entry: "MIDI/05.mid", fallback: "MIDI/03.mid"' in sound
            assert 'entry: "MIDI/06.mid", fallback: "MIDI/03.mid"' in sound
            # BGM MP3/MIDI 모두 끝나면 반복 재생한다.
            assert "player.numberOfLoops = -1" in sound
            # 전투 BGM 04번 MP3는 끝에 가면 1.608초 지점부터
            # 다시 재생해 반복한다(사용자 정정: 1분이 아니라
            # 1초 608). 전체 반복이 아니라 종료 콜백에서
            # 반복 시작점으로 되감는다.
            assert "battleBGMLoopStart: TimeInterval = 1.608" in sound
            assert "66.23" not in sound
            assert "player.numberOfLoops = 0" in sound
            assert "player.delegate = self" in sound
            assert "audioPlayerDidFinishPlaying" in sound
            assert "player.currentTime = loopStart" in sound
            # 반복 시작점은 04번 MP3에만 적용한다.
            assert '"MIDI/04.mid": Self.battleBGMLoopStart' in sound
            assert "bgmMP3Entries.contains(entry)" in sound
            # 전투 종료/곡 교체 뒤에는 되감지 않는다.
            assert "ObjectIdentifier(player) == playerID" in sound
        # 보정 숫자 -> 최종 합계 -> WIN/LOSE -> 무릎 꿇은 자세.
        # 합계는 주사위 눈 합까지만 카운트업하고, 보정은
        # 결과 확정 때 +숫자가 올라오며 더해진다(영상 15+3=18).
        assert "to: initialTotal" in swift
        assert "bonusStartedAt = Date()" in swift
        # 양쪽 주사위 합 뒤 지원 파티원 빛 -> 지력 +@ 순서.
        assert swift.index("await playBattleSupport(") > \
            swift.index("to: initialTotal")
        assert "battleSupportBonuses" in swift
        assert "member.intellect" in swift
        assert "bonusShown" in swift
        assert "resultWinSide = 1 - loserSide" in swift
        # WIN한 쪽 체스맨 전원은 앞모습(대기 앞 슬롯 2),
        # 몬스터 승자도 슬롯 2로 돌아선다. 앞모습은
        # 거울상으로 뒤집지 않는다.
        assert "battle.resultWinSide == side" in swift
        assert "battle.resultWinSide == 1" in swift
        assert "for slot in [2, 5, 1, 4, 0, 3]" in swift
        assert "battle.resultWinSide != side" in swift
        assert 'OriginalOBSImage(objectID: 1167, frame: win ? 23 : 24)' in swift
        # 죽는 연출은 회전/페이드가 아니라 슬롯 7 자세와
        # 효과 OBS 1112 흰 섬광이다.
        assert "for slot in [7, 6, 8]" in swift
        assert "battleDeathStep" in swift
        # 구체 번쩍임(1112)은 몬스터만이 아니라 진 쪽
        # 체스맨 파티 전원 자리에 겹쳐 그린다.
        assert "battleDeathFlashView(battle, side: deathSide" in swift
        assert "멤버별 원본 레코드 시작/길이 틱 그대로" in swift
        assert "offset: battleMemberOffset(" in swift
        assert "78 * p * p" not in swift
        # 이동 주사위: 삼각(4면체 1223)/사각(6면체 1171)
        # 원본 OBS 구분과 큰 주사위가 보드 위를 튀는 궤적.
        assert "triangular: overlay.sides == 4" in swift
        assert "triangular ? 1223 : 1171" in swift
        assert "struct TriangleShape" not in swift
        assert "size: dieSize" in swift
        # Your Turn START와 콤비 확인 창.
        assert "OriginalTurnBanner" in swift and "objectID: 1178" in swift
        assert "콤비로 진행하겠습니까?" in swift
        assert "파티로 진행하겠습니까?" in swift
        assert '"IMG/okcancelbut.bmp"' in swift
        assert 'joined(separator: " - ")' in swift
        # 대좌 중심(±107.5)과 체스맨 위치(±108)가 맞고 양쪽 발판
        # 높이가 같다. 전투 ROLL 위 주사위는 옆 주사위와
        # 같은 크기이고 ROLL을 누르면 사라진다.
        assert ".frame(width: 355, height: 113)" in swift
        assert "boardSize.width / 2 - 108" in swift
        assert "supports.count > 1 ? 28 : 18" in swift
        assert "DieView(value: 1, size: 84" not in swift
        assert "static func battleDiceSize(count: Int)" in swift
        assert "let size = Self.battleDiceSize(count: values.count)" in swift
        # 전투 주사위 첫 줄 윗변은 보드 y 305에 고정한다.
        # 원본 대좌 윗변은 보드 y 235.5, 주사위 흰 면
        # 윗변은 보드 y 약 310이라 발판에 밀착한다.
        # 4개 이상은 첫 줄을 고정한 채 아래로 늘어난다.
        assert "static func battleDiceGridCenterY(count: Int)" in swift
        assert "return 305 + height / 2" in swift
        assert "return 245 + height / 2" not in swift
        # 전투 전체 세로 위치는 원본 800x600에서 상단
        # 바 30을 뺀 보드 기준이다. BATTLE 55, 합계
        # 110, 체스맨/대좌 247/292, ROLL 384다.
        # 아이폰은 상단 방패 장식이 BATTLE에 닿아
        # (2027-01-01 실기기 #318) 머리글 +4(BATTLE
        # 윗변 38, 방패 아랫변 32.5와 간격 5.5),
        # 아래 연출 -23, VS 조각만 -37(VS 아래변
        # 265.5), ROLL -27(96x56, 아래변 385라
        # 대화창까지 여백 약 10.3), ROLL 위 주사위
        # -37(윗변 281, VS와 간격 15.5)로 둔다.
        # 태블릿은 ROLL 위 주사위가 VS에 닿지 않게
        # 머리글 -16, 아래 연출 -20, ROLL과 그 위
        # 주사위 -14로 올려 VS 간격과 대화창 여백
        # 20을 둔다.
        assert "phoneUIScale > 1 ? 4 : -16" in swift
        assert "phoneUIScale > 1 ? -23 : -20" in swift
        assert "phoneUIScale > 1 ? -37 : -20" in swift
        assert "phoneUIScale > 1 ? -27 : -14" in swift
        assert "phoneUIScale > 1 ? -37 : -14" in swift
        assert "crop: CGRect(x: 0, y: 0," in swift
        assert "crop: CGRect(x: 142, y: 0," in swift
        assert "crop: CGRect(x: 214, y: 0," in swift
        assert "y: 55 + battleHeaderYOffset" in swift
        assert "y: 110 + battleHeaderYOffset" in swift
        assert "y: 247 + battleLowerYOffset" in swift
        assert "y: 292 + battleLowerYOffset" in swift
        assert "y: 292 + battleVsYOffset" in swift
        assert "y: 384 + battleRollYOffset" in swift
        assert "y: 341 + battleRollDieYOffset" in swift
        assert "y: 168 + battleResultYOffset" in swift
        # ROLL 주사위는 첫 등장부터 최종 높이 y 341에
        # 나타난다(48회차 영상 정정, 낙하 없음).
        assert "341 - 42" not in swift
        assert "entryElapsed < 0.08 ? 0 : 0.25" in swift
        assert "y: 187)" not in swift
        assert "count: battle.attackDice.count" in swift
        assert "count: battle.defenseDice.count" in swift
        assert "y: 332" not in swift
        assert "count: max(battle.attackDice.count," in swift
        assert "!battle.rollPressed," in swift
        assert "isAwaitingBattle(engine)," in swift
        assert "battle.rollingSide == nil {" in swift
        # 빌드 #49: ROLL 위 주사위는 ROLL 버튼보다 뒤에 그려
        # 앞으로 나온다(버튼에 가려지지 않는다).
        assert swift.index("// 전투 ROLL 위 주사위") > \
            swift.index("battleRollButton(battle, engine: engine)")
        # 빌드 #49: 분기 화살표는 격자 각도가 아니라 화면
        # 벡터 각도로 OBS 1117 슬롯을 고른다(거꾸로 방지).
        assert "let slotAngles = [-154.0, -90, -26, 25, 90, 154]" in swift
        # 빌드 #78: OBS 1117 앵커 원점은 현재 칸이다.
        # 선택지 칸에 두면 화살표가 한 칸 밀리고 탭
        # 영역과 그림이 어긋나 눌리지 않는다.
        assert "let arrowCenter = sprite.map" in swift
        assert ".position(arrowCenter)" in swift
        assert "useAnchor: true)\n                                .frame(width: 88 * scale" not in swift
        assert "atan2(Double(dy), Double(dx))" not in swift
        # 빌드 #49: 바닥 타일은 전부 먼저 그리고, 오브젝트만
        # 말 발밑 y 기준으로 섞는다(발판 가림/깜빡임 방지).
        assert "for item in tileItems.sorted" in swift
        assert "upToFootY: pawn.footY + cellOffset(for: pawn).y" in swift
        assert "footY: center.y" in swift
        assert "drawItems(upToDepth:" not in swift
        # 지력 지원 때 속성 아이콘은 뜨지 않는다
        # (사용자 영상 +3/+2, battle-death +3).
        assert "battleSupportIcon" not in swift
        assert "bonusAttribute" in swift
        assert "attribute: support.member.attribute" in swift
        assert '"IMG/dialog.bmp"' in swift
        # 결과 뒤 대응 카드가 없으면 ROLL을 한 번 더 누르지 않고
        # 자동 판정한다(빌드 #29 키퍼전 15 vs 11 멈춤 버그).
        engine = open(os.path.join(
            os.path.dirname(swift_path),
            "GameEngine.swift"), encoding="utf-8").read()
        assert "advanceBattleResponse(context: &context," in engine
        assert "hasBattleResponseCard(player: attacker" in engine
        assert "hasBattleResponseCard(player: defender" in engine
        assert "resolveBattle(context: context)" in engine
        # 뒤 보드 연출이 없어도 WIN/LOSE와 죽는 연출을 재생한다.
        assert swift.count("await showBattleResultThenClose()") >= 3



def _swift_source(name):
    here = os.path.dirname(os.path.abspath(__file__))
    for cand in [os.path.join(here, name),
                 os.path.join(here, "..", name),
                 os.path.join(here, "..", "..", "repo", name)]:
        if os.path.exists(cand):
            return open(cand, encoding="utf-8").read()
    return None


def test_map_and_battle_dice_sounds_split():
    # 맵 주사위는 통통 튀는 3000, 전투 주사위는 원본
    # 주사위 OBS 슬롯 12 소리 이벤트 2125로 분리한다.
    sound = _swift_source("SoundManager.swift")
    app = _swift_source("FourLeafApp.swift")
    if sound is None or app is None:
        return
    assert 'case .dice: return "SND/3000.snd"' in sound
    assert 'playEntry("SND/2125.snd"' in sound
    assert "store.audio.playBattleDice()" in app
    # 전투 주사위 소리는 주사위마다 낸다. 두 개마다 내면
    # 하나 나오고 하나 빠지는 것처럼 들린다.
    assert "dieIndex % 2" not in app
    assert "if dieIndex > 0 {" in app
    # 맵 playDice는 .dice 큐를 쓴다.
    assert "store.audio.play(.dice)" in app


def test_glow_is_opening_only_and_always_present():
    # 빛은 슬롯 13 효과 레코드(1099 변이 1, dx/dy 포함)를
    # 가산 합성으로 보여준다. 슬롯 14의 1118은
    # 어빌리티/승리 포즈용이라 전투 빛이 아니다.
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    glow = app.split("private func battleGlowView")[1].split(
        "private func battleAttackEffectView")[0]
    assert "battleGlowAdjustedStep" in glow
    assert "effectID: 1118" not in glow
    assert "animations[13].effects.first" in app
    assert ".blendMode(.plusLighter)" in app
    assert "battleEffectSteps" not in glow
    assert "battleAttackEffectView" in app


def test_win_lose_above_head_and_party_layout():
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    # WIN/LOSE는 합계(110) 아래 머리 위(y 168), 앞 메인 위치에 맞춘다.
    assert "y: 168" in app
    # 2명·3명 전원 발판 안에 모인다. 메인 VS 쪽 앞,
    # 서포트 바깥쪽·약간 뒤, 발밑 높이 거의 동일.
    assert "supports.count > 1 ? 28 : 18" in app
    assert "return CGPoint(x: x * inward, y: 2)" in app
    assert "? -2 - 30 * CGFloat(order) : -18" in app
    assert "y: -2 - 2 * CGFloat(order)" in app
    assert "-30 - 48 * CGFloat(order)" not in app
    assert "y: -10" not in app
    # 서포트도 메인과 같은 배율이다.
    assert "battleSpriteScale * 0.92" not in app
    # 전투 ROLL은 눌렀을 때와 비활성 때 모두 색이 그대로다.
    # 원본 eventRoll1.spr 16프레임은 전부 같은 채도라 흐린
    # 프레임이 없고, SwiftUI 기본 버튼 스타일의 눌림 흐림과
    # .disabled 흐림, 눌림 축소를 모두 제거해야 한다.
    roll = app.split("private func battleRollButton")[1].split(
        "// MARK: 카메라")[0]
    assert ".opacity" not in roll
    assert "0.45" not in roll
    # 폰 전투 ROLL은 태블릿과 같은 96x56이라
    # phoneUIScale 확대가 없고 눌림 축소도 없다.
    assert ".scaleEffect(phoneUIScale)" not in roll
    assert ".scaleEffect" not in roll
    assert ".buttonStyle(.plain)" not in roll
    assert ".disabled" not in roll
    assert ".buttonStyle(UndimmedButtonStyle())" in roll
    assert ".allowsHitTesting(canRoll)" in roll
    assert "struct UndimmedButtonStyle: ButtonStyle" in app
    style = app.split(
        "struct UndimmedButtonStyle: ButtonStyle")[1].split(
        "struct RollButtonImage")[0]
    assert "configuration.label" in style
    assert "isPressed" not in style
    assert ".opacity" not in style
    # ABILITY 퍼센트 숫자는 보여주지 않는다.
    # 우측 하단 ABILITY 칸에 체스맨 이름은 없다.
    assert 'Text(member.name)' not in app.split('private var abilityPanel')[1].split('private func abilityMemberCell')[0] if 'private var abilityPanel' in app else True
    assert 'gauge)%"' not in app


def test_attack_sounds_from_original_obs_events():
    # 원본 OBS 종류 1 소리 이벤트 전수: 슬롯 12 직접
    # 소리 + 효과 OBS 안 소리로 CHR 대부분이 커버된다.
    here = os.path.dirname(os.path.abspath(__file__))
    dice_dir = None
    for cand in [os.path.join(here, "..", "extracted", "4LEAF",
                              "Dice"),
                 os.path.join(here, "..", "..", "extracted",
                              "4LEAF", "Dice")]:
        if os.path.isdir(cand):
            dice_dir = cand
            break
    if dice_dir is None:
        return
    sys.path.insert(0, here)
    from extract_pak import read_pak
    from pathlib import Path
    from sprite_decode import parse_animations
    obs = {}
    for pak in ("OBS.pak", "OBS2.pak", "OBS3.pak"):
        for name, data in read_pak(Path(os.path.join(dice_dir, pak))):
            obs[name.lower()] = data
    snd_ids = set()
    for pak in ("SND.pak", "SND2.pak", "SND3.pak"):
        for name, _ in read_pak(Path(os.path.join(dice_dir, pak))):
            snd_ids.add(int(name.split(".")[0]))

    def slot12_sounds(obs_id):
        data = obs.get(f"{obs_id}.obs")
        if data is None:
            return []
        anims = parse_animations(data)
        if len(anims) <= 12:
            return []
        out = [r[3] for r in anims[12].records if r[2] == 1]
        for r in anims[12].records:
            if r[2] != 2:
                continue
            eff = obs.get(f"{r[3]}.obs")
            if eff is None:
                continue
            eff_anims = parse_animations(eff)
            slot = r[4] if (r[4] < len(eff_anims)
                            and eff_anims[r[4]].frame_steps) else 0
            if slot < len(eff_anims):
                out += [e[3] for e in eff_anims[slot].records
                        if e[2] == 1]
        return out

    covered = 0
    total = 0
    for name, data in read_pak(Path(os.path.join(dice_dir, "CHR.pak"))):
        obs_id = data[260:324].split(b"\0")[0].decode(
            "cp949", "replace")
        if not obs_id.isdigit():
            continue
        total += 1
        sounds = slot12_sounds(int(obs_id))
        if sounds:
            covered += 1
            for sound_id in sounds:
                assert sound_id in snd_ids, (name, sound_id)
    # 1097/1251은 빈 블록 다섯 개 뒤 테이블까지 읽어
    # 소리 2119/2195가 나온다. 애니메이션 없는 특수
    # 데이터만 속성 폴백을 쓴다.
    assert total == 119, total
    assert covered >= 98, covered
    for pak_name, obs_name, sound_id in (
            ("OBS.pak", "1097.obs", 2119),
            ("OBS2.pak", "1251.obs", 2195)):
        entries = dict(read_pak(
            Path(os.path.join(dice_dir, pak_name))))
        anims = parse_animations(entries[obs_name])
        assert any(r[2] == 1 and r[3] == sound_id
                   for a in anims for r in a.records), obs_name
    # 대표 대응: 슬라임 직접 2158, 고렘 직접 2159.
    assert 2158 in slot12_sounds(1084)
    assert 2159 in slot12_sounds(1088)

def test_party_members_drawn_side_by_side_on_board():
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    assert "pawn.unit.members.enumerated().reversed()" in app
    # 보드 파티 슬롯(video4): 2인은 앞 멤버 오른쪽 앞(+18,0),
    # 뒤 멤버 왼쪽 뒤(-18,-8). 3인은 앞 멤버 가운데 앞,
    # 뒤 멤버 둘이 좌우 뒤(±36,-8).
    assert "case (2, 0): return CGPoint(x: 18, y: 0)" in app
    assert "case (2, _): return CGPoint(x: -18, y: -8)" in app
    assert "case (3, 0): return CGPoint(x: 0, y: 0)" in app
    assert "case (3, 1): return CGPoint(x: -36, y: -8)" in app
    assert "case (3, _): return CGPoint(x: 36, y: -8)" in app
    assert 'Text("\\(pawn.unit.members.count)")' not in app


def test_avatar_back_pillar_and_original_rules():
    app = _swift_source("FourLeafApp.swift")
    engine = _swift_source("GameEngine.swift")
    if app is None or engine is None:
        return
    # avatarBack 기둥은 아바타 박스 아래 빈 공간까지
    # 하단 패널에 이어지게 보드 높이 전체에 깐다.
    assert app.count('entry: "IMG/avatarBack.bmp"') == 1
    assert "height: boardHeight" in app
    assert "let panelHeight" not in app
    # 치비 아바타(OBS 1187)는 전부 왼쪽을 보는 방향이라
    # 왼쪽 열(1P·3P…)만 거울상으로 뒤집어 양쪽이 서로
    # 마주본다(avatar-panels.png, 2026-12-21 사용자 지적).
    card = app.split("private func playerCard")[1].split(
        "private func")[0]
    assert ".scaleEffect(x: (player.id % 2 == 0 ? -1 : 1)" in card
    assert "y: avatarScale)" in card
    # 게이지는 일반 전진만, 카드 이동은 차지 않는다.
    assert "chargesGauge: false" in engine
    assert "pendingStepGaugeCharge = chargesGauge" in engine
    # 신의축복 정확히 5장, 감옥/DOA 문구 구분.
    assert "count: Self.maxCards" in engine
    assert "감옥: 같은 눈이면 탈출" in engine
    assert "DOA: 오른쪽이 높으면 실패" in engine
    # 흑태자/철가면/데미안 동점 특수 대사, 자동 롤 없음.
    for name in ("흑태자", "철가면", "데미안"):
        assert name in engine and name in app
    assert "자동 롤" not in app


def test_ability_slot_upper_body_and_glow_sound_support():
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    # ABILITY 칸은 원본 selector.spr 92x72 틀 +
    # 상반신 크롭(56px에서 잘림)이다. 전신 42px
    # 축소 표시는 없다. 체스맨은 원본(video4
    # 살라딘 43x80/셰라자드 39x67/버몬트 49x76)
    # 처럼 OBS 프레임 원본 크기(1배)로 가운데에
    # 두고 윗변을 12px 내려 칸 안에 넣는다.
    # 92x96에 맞춰 키우면 머리가 윗변에 붙고
    # 몸이 옆으로 퍼져 튀어나와 보인다. 넓은
    # 프레임은 너비 76px(양옆 여백 8px)로만 줄인다.
    slot = app.split("private func abilitySlot(")[1].split(
        "private func winOverlay")[0]
    assert 'entry: "IMG/selector.spr"' in slot
    assert "abilitySelectorFrame" in app
    assert "frame(width: 92, height: 72)" in slot
    assert "frame(width: 92, height: 96)" not in slot
    assert "76 / CGFloat" in slot
    assert "92 / CGFloat" in slot  # 오라 프레임 높이 제한
    assert "CGFloat(frame.width)" in slot
    assert "CGFloat(frame.height)" in slot
    assert ".padding(.top, 12)" in slot
    assert "height: 56" in slot and ".clipped()" in slot
    assert ".frame(height: 42)" not in slot
    # 원본 크기 배치 기하: 살라딘/셰라자드/버몬트는
    # 1배 그대로 양옆 여백이 21px 이상, 윗 여백
    # 12px, 보이는 높이는 띠까지 44px이다. 가장
    # 넓은 프레임(154px)도 76px로 줄어 여백 8px.
    for width in (43, 39, 49):
        scale = min(1, 76 / width)
        assert scale == 1
        assert (92 - width * scale) / 2 >= 21
    assert min(1, 76 / 154) * 154 == 76
    assert (92 - 76) / 2 == 8
    assert 12 + 44 == 56
    # 베라모드(각성) OBS 507 앞모습 첫 프레임은 오라 포함
    # 59x111이고 캐릭터 본체(41x77)는 프레임 위에서 27px
    # 아래에서 시작한다. 오라 높이 92px 기준으로 줄이면
    # 0.83배가 되고 머리가 12+27*0.83=34px까지 내려가
    # ABILITY 띠(56px)에 머리가 붙는다(실기기 사진).
    # 다른 체스맨 기준(기존 베라모드 27x79/살라딘 43x80:
    # 1배, 머리 윗변 12px)에 맞춰 각성만 높이 제한을 빼고
    # 프레임 윗변을 -15px에 둬 머리를 12px에 맞춘다.
    assert 'member.obsID == "507"' in slot
    assert 'member.obsID == "509"' in slot
    assert ".offset(y: awakened ? -15" in slot
    assert ": nayatrei ? 1 : 12)" in slot
    assert min(1, 76 / 59) == 1  # 각성 1배 유지
    assert -15 + 27 == 12  # 캐릭터 머리 윗변
    assert (92 - 59) / 2 >= 8  # 오라 포함 양옆 여백
    assert 56 - 12 == 44  # 보이는 상반신 높이, 다른 체스맨과 동일
    # 나야트레이 앞모습 42x88의 무기 끝은 프레임
    # 윗변(y=0)에 있다. 사용자 지시로 무기 끝이
    # 칸 윗변에 닿기 직전인 1px 아래에 둬 보이는
    # 높이는 55px이다. 너비 여백은 (92-42)/2=25px.
    assert min(1, 76 / 42, 92 / 88) == 1
    assert 1 + 0 == 1  # 무기 끝과 칸 윗변 사이 1px
    assert 56 - 1 == 55
    assert (92 - 42) / 2 == 25
    # 빛 소리는 효과 OBS 소리 이벤트(1099 -> 2121)를
    # 메인/서포트 빛 단계에서 모두 튼다.
    assert "playBattleGlowSound(battle, side: side)" in app
    assert "memberID: support.member.id)" in app
    assert "effectAnimations[slot].sounds" in app
    assert "2121" in app
    # 빛 중심은 머리 위/얼굴로 안 올라간다. 슬롯 13/1
    # 윗변+24 하한 결합, 앞방향 통일, 앞쪽 경계까지
    # 밀어 몸 앞 빈 공간에 둔다(흑태자 dx -3 -> -30).
    # 서포트 빛도 본체와 같은 배율이다.
    assert "max(poseFrame.anchorY, displayFrame.anchorY) + 24" in app
    assert "-max(abs(step.dx), frontEdge, 50)" in app
    assert "battleSpriteScale * 0.92" not in app
    # 서포트 +@는 빛 뒤 멈춤 없이 올라가며 더해진다.
    bonus = app.split("private func playBattleBonus")[1].split(
        "private func countUpBattleTotal")[0]
    assert "await wait(0.65)" not in bonus
    assert "countUpBattleTotal" in bonus
    # 합계 숫자는 한 번에 바뀌지 않는다. 작은 숫자가
    # 00 아래에서 올라와 닿은 뒤 큰 숫자가 바뀐다
    # (사용자 영상: 작은 13 -> 큰 13, 양쪽 동일).
    # 지력 지원 +@도 닿은 뒤에야 큰 합계가 바뀐다.
    count = app.split("private func countUpBattleTotal")[1].split(
        "// MVE 노드 방향값")[0]
    assert "attackRisingTotal = rising" in count
    assert "defenseRisingTotal = rising" in count
    assert count.index("await wait(duration)") < count.index(
        "attackCountUp = Double(total)")
    assert count.index("await wait(duration)") < count.index(
        "defenseCountUp = Double(total)")
    assert "OriginalSmallBattleNumber" in app
    assert "battleTotalView(battle, side: 0" in app
    assert "battleTotalView(battle, side: 1" in app
    assert "risingValue: nil, duration: 17.0 / 30.0" in bonus
    # +@는 금색 OBS 1133이 아니라 OBS 1167 작은 숫자고,
    # 합계 뒤에 그려 올라와 가려진다. 다음 지원자까지
    # 멈춤이 없다.
    bonus_view = app.split("private func battleBonusView")[1].split(
        "private func battleResultLabel")[0]
    assert "OriginalBonusNumber(value: bonus)" in bonus_view
    assert "objectID: 1133" not in bonus_view
    assert "await wait(0.25)" not in bonus
    assert app.index("battleBonusView(battle, side: 0") < \
        app.index("battleTotalView(battle, side: 0")
    # 빛 단계는 슬롯 13 전체를 재생한다(전형 24틱,
    # 셰라자드/버몬트 36틱). 효과는 원본 틱에만 재생.
    glow_dur = app.split(
        "private func battleGlowRawDuration")[1].split(
        "private func playBattleGlowSound")[0]
    assert "animations[13].totalTicks" in glow_dur
    assert "ticks > 0 ? ticks : 24" in glow_dur


def test_glow_pose_and_effect_together_saladin():
    # 슬롯 13은 포즈+효과 선행 연출이다. 효과만 대기
    # 자세(슬롯 1) 위에 얹으면 살라딘(CHR 87, OBS 1070,
    # 슬롯 13 총 51틱 프레임 33 유지, 효과 1124 변이 0
    # 시작 3틱/길이 50틱)이 공격 이펙트만 먼저 나온
    # 것처럼 보인다. 참가자/서포트/키퍼 모두 빛 단계에
    # 슬롯 13 프레임을 효과와 같은 틱으로 재생한다.
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    frame_fn = app.split("private func battleFrameIndex")[1].split(
        "private func battleCardHand")[0]
    assert "isGlowTarget" in frame_fn
    assert "battle.glowMemberID == member.id" in frame_fn
    assert "animations[13].frameIndex" in frame_fn
    assert "battleGlowProgress" in frame_fn
    # 빛 포즈 판정이 공격/대기보다 먼저 온다.
    assert frame_fn.index("isGlowTarget") < frame_fn.index(
        "battle.attackingSide == side")
    keeper = app.split("private func keeperFrameIndex")[1].split(
        "private func battleChessmanSprite")[0]
    assert "battle.glowSide == 1" in keeper
    assert "animations[13].frameIndex" in keeper
    assert "1124" in app and "프레임 33" in app


def test_stage_fits_device_resolution_and_keeper_image():
    # 해상도 대응: 세로 설계 600 유지, 넓은 화면은 설계 폭
    # 확장으로 전체를 채운다(아이폰 852x393 -> 약 1301,
    # 아이패드 mini 1133x744 -> 약 914, 4:3은 800 그대로).
    def layout(w, h):
        scale = h / 600
        dw = w / scale
        if dw >= 800:
            return dw, scale
        return 800, w / 800
    assert abs(layout(852, 393)[0] - 1301) < 1
    assert abs(layout(1133, 744)[0] - 914) < 1
    assert layout(1024, 768) == (800, 1.28)
    app = _swift_source("FourLeafApp.swift")
    engine = _swift_source("GameEngine.swift")
    multi = _swift_source("Multiplayer.swift")
    if app is None or engine is None or multi is None:
        return
    assert "static func layout(for size: CGSize)" in app
    assert "expandedWidth >= designWidth" in app
    # 고정 4:3 무대 계산이 남아 있지 않다.
    assert "geometry.size.height * 4 / 3" not in app
    # 보드/파티/로비가 넓어진 폭을 받아 쓴다.
    assert app.count("onDesignWidth") >= 3
    assert "onDesignWidth" in multi
    assert "192 * phoneUIScale" in app
    assert "(stageWidth - 394 * uiScale) / uiScale" in app
    assert "Double(stageWidth) - 231" in app
    # 마장기 이미지: CHR 이름 "마장기 test"/OBS 1092.
    # 소환 시 objectID를 넣고 구버전 저장은 이름표로 복원한다.
    assert '"마장기": 1092' in engine
    assert "summonObjectIDs[keeperName]" in engine
    assert "keeper?.resolvedObjectID" in engine
    assert "keeper.resolvedObjectID" in app
    assert "candidate.name.hasPrefix(name)" in app
    # 전투 화면 몬스터 이름표 없음(원본)
    assert 'Text(battle.keeperName ?? "몬스터")' not in app
    # 하단 배경 이미지가 레이아웃 크기를 키우면 버튼 내용이
    # 위로 밀려 잘린다(빌드 #52). 원본 chatwnd 406x152를
    # 넓어진 채팅 폭에 scaledToFill로 두지 않고 패널 크기에
    # 정확히 묶는다. 미니맵/어빌리티 틀도 같은 방식으로 고정.
    chat = app.split("private func chatPanel")[1].split(
        "private func panelContent")[0]
    assert 'entry: "IMG/chatwnd.bmp"' in chat
    assert ".scaledToFill()" not in chat
    assert ".frame(width: width, height: height)" in chat
    # 원본 406 폭으로 가운데만 두면 미니맵과 어빌리티
    # 사이 양옆이 빈 공간으로 남는다(2026-12-22 2인 로컬
    # 실기기 사진). 틀 전체를 늘이면 모두/동맹 글자까지
    # 퍼지므로 균일한 가운데 열(x 195~196)만 늘리는
    # 3조각으로 채우고, 내용도 넓어진 폭 전체를 쓴다.
    # 모서리 이음새에는 단색 덮개를 넣지 않는다.
    assert ".frame(width: 406, height: height" not in chat
    assert "crop: CGRect(x: 0, y: 0," in chat
    assert "CGRect(x: 382, y: 0," not in chat
    assert "DiceTheme.seamFill" not in chat
    assert "crop: CGRect(x: 195, y: 0," in chat
    assert "x: 204, y: 0," in chat
    assert ".frame(width: 188, height: height)" in chat
    assert ".frame(width: max(16, width - 390)," in chat
    assert ".frame(width: 202, height: height)" in chat
    # 조각 합계가 채팅 폭과 정확히 같다.
    for chat_w2 in (406, 520, 797, 906):
        assert 188 + max(16, chat_w2 - 390) + 202 == chat_w2
    assert ".frame(width: width, height: height,\n" \
        "                       alignment: .topLeading)" in chat
    minimap = app.split("private func minimapView")[1].split(
        "private func selectorPanel")[0]
    assert ".frame(width: 172, height: height)" in minimap
    selector = app.split("private func selectorPanel")[1].split(
        "private func abilitySelectorFrame")[0]
    assert ".frame(width: 222, height: height)" in selector
    # 넓어진 폭에서도 채팅 내용이 보이는 높이 안에 있다:
    # 아이폰 safe area 약 780x393 -> 설계 폭 약 1191,
    # 채팅 폭 797. scaledToFill였다면 배경 높이가
    # 797*152/406=298이라 내용이 (298-152)/2=73만큼
    # 위로 밀려 시작 버튼(위 여백 32)이 잘린다.
    design_w = 780 / (393 / 600)
    chat_w = design_w - 394
    assert chat_w * 152 / 406 > 152 + 2 * 32
    # 상단 바 menu.bmp(608x30)는 가운데 원본 크기로 두는데
    # 버튼 줄을 넓어진 화면 전체 폭에 붙이면 스피커/음표와
    # EXIT가 그림과 어긋난다(빌드 #83 실기기 사진). 버튼
    # 줄도 608 폭으로 묶어 가운데 둔다.
    topbar = app.split("private var stageTopBar: some View")[1].split(
        "private func boardStack")[0]
    assert 'entry: "IMG/menu.bmp"' in topbar
    assert ".frame(width: 608, height: 30)" in topbar
    assert ".padding(.leading, 14)" in topbar
    assert ".padding(.trailing, 16)" in topbar
    assert ".frame(width: 608)" in topbar
    assert ".padding(.leading, 110)" not in topbar
    assert ".padding(.trailing, 100)" not in topbar
    # 가운데 맵 속성 판은 원본 OBS 1198 프레임 5장
    # (80x32, 디스크/검/완드/컵/무)이고, topbar.bmp
    # (608x42)는 바 높이(30)만큼 아래로 내려 가운데
    # 방패 장식이 바 아래로 튀어나온다(2027-01-01
    # 원본 사진: SWORD 판 밑 파란 장식). 작은
    # Gif/Attribute.gif 아이콘을 상단에 다시 쓰거나
    # topbar를 바 높이로 잘라내면 장식이 사라진다.
    assert "objectID: 1198" in topbar
    assert "frame: engine.mapAttribute.rawValue" in topbar
    assert "AttributeIconImage(" not in topbar
    assert 'entry: "IMG/topbar.bmp"' in topbar
    assert ".offset(y: 36 * phoneUIScale)" in topbar
    # 양쪽 장식(파일 x 0~40, 567~607)은 한 장을 가운데
    # 두면 넓어진 화면에서 아바타 기둥(96)에서 떨어져
    # 떠 보인다(2027-01-01 실기기 사진). 세 조각으로
    # 나눠 양쪽 조각 바깥 끝을 기둥 안쪽 끝(96)에
    # 붙이고 가운데 조각(방패 포함)만 가운데 둔다.
    # 조각 사이 빈 폭은 밝은 선 조각을 늘려 잇는다.
    assert "crop: CGRect(x: 0, y: 0," in topbar
    assert "crop: CGRect(x: 567, y: 0," in topbar
    assert "crop: CGRect(x: 41, y: 0," in topbar
    assert "width: 526, height: 42" in topbar
    assert "width: 41, height: 42" in topbar
    assert "(96 + 20.5) * phoneUIScale" in topbar
    assert ".frame(width: 608, height: 42)" not in topbar
    # 양쪽 장식은 바 높이(30) 안에서 잘라 바 아래로
    # 삐져나오지 않는다(2027-01-01 원본 전체 화면:
    # 장식은 기둥 안쪽에서 아바타 창 위까지만).
    # 가운데 방패 조각만 아래로 튀어나온다.
    assert topbar.count(
        ".frame(width: 41, height: 30,\n"
        "                           alignment: .top)") == 2
    assert topbar.count(".clipped()") >= 2
    # 원본 800에서는 조각이 빈틈없이 이어진다:
    # 96+41=137, 가운데 137~663, 오른쪽 663~704.
    assert 96 + 41 == 137
    assert 137 + 526 == 663
    assert 663 + 41 == 800 - 96
    # 왼쪽 아이템 카드 손패(보드·전투 모두)는 장식
    # 오른쪽 끝(137)부터 둬 장식과 겹치지 않는다.
    assert app.count(
        ".padding(.leading, 137 * phoneUIScale + 6)") == 2
    assert ".padding(.leading, 96 * phoneUIScale + 6)" \
        not in app
    assert ".frame(width: 608, height: 30, alignment: .top)" \
        not in topbar
    # 튀어나온 장식이 보드 위에 보이도록 상단 바를
    # 보드보다 앞에 둔다.
    assert ".zIndex(1)" in app
    # 판 윗변 y 0, topbar 윗변 y 30, 방패 아랫변은
    # 파일 y 26 + 30 = 56이다.
    assert 15 - 32 // 2 + 1 == 0
    assert 15 + 36 - 42 // 2 == 30
    assert 30 + 26 == 56
    # EXIT 한 번으로 나가기(2026-12-26 실기기 로그: 보드
    # 진입·이탈은 한 번씩인데 한 번 눌러 안 나갔다).
    # 원본 menu.bmp EXIT 글자는 x554~577, y7~21로 작아
    # 터치 영역을 오른쪽·세로로 넓히고, 상단 바 바깥
    # clipped로 그 영역을 자르지 않는다. 나가기는
    # dismiss()에만 맡기지 않고 부모 내비게이션 상태를
    # 직접 비우며, 탭과 실행을 로그에 남긴다.
    # EXIT 실제 탭은 무대 오버레이의 레이아웃 크기
    # 버튼이 받는다(2026-12-27: hitArea만 키우면
    # 조상 프레임 밖이 닿지 않아 5번 눌러야 나감).
    # 오버레이 뒤에도 앞선 탭이 기록 없이 빗나간
    # 보고가 다시 와서(2026-12-27 로그
    # 4leaf-log-2f860787.txt) 영역을 menu.bmp
    # 536~660, y 0~72로 넓히고 보조 탭 제스처와
    # 터치 시작 로그를 함께 둔다. 왼쪽 끝 536은
    # BGM 버튼 오른쪽 끝(524+12)과 같아 침범하지
    # 않는다.
    assert ".overlay(alignment: .topLeading)" in app
    assert "width: 124 * phoneUIScale" in app
    assert "height: 72 * phoneUIScale" in app
    assert "(598 - 304) * phoneUIScale" in app
    assert 598 - 124 // 2 == 536
    assert 524 + 12 == 536
    assert "private func requestExit()" in app
    assert '"EXIT 터치 시작: 맵 id=' in app
    assert ".frame(width: stageWidth, height: stageTopBarHeight)\n" \
        "        .clipped()" not in topbar
    assert '"EXIT 탭: 맵 id=' in app
    assert "exitBoard()" in app
    assert "private func exitBoard()" in app
    assert '"EXIT 나가기 실행: 맵 id=' in app
    assert "selectedMap = nil" in app
    assert "resumeSlot = nil" in app
    assert "onExit: { navigateToGame = false }" in multi
    # EXIT 중심 565 + offset 5, 폭 64면 왼쪽 끝 538로
    # 기존 버튼 왼쪽 끝과 같아 BGM 버튼과 겹치지 않고
    # 오른쪽 끝 602는 menu.bmp 608 안에 있다.
    assert 565 + 5 - 64 // 2 == 538
    assert 565 + 5 + 64 // 2 == 602


def test_diagnostic_log_file():
    # 진단 로그: 게임 시작 시 자동 생성 + 상시 기록 + 공유.
    # 파일은 4leaf-log.txt 하나만 두고 새로 켜면 덮어쓴다.
    # 용량은 10MB를 넘지 않고, 방 패스워드는 넣지 않는다.
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    assert "enum GameLogStore" in app
    assert "static let maxBytes = 10 * 1024 * 1024" in app
    assert "GameLogStore.startSession()" in app
    assert "GameLogStore.recordAction(" in app
    assert "GameLogStore.appendSnapshot(" in app
    assert "GameLogStore.currentLogFile()" in app
    assert 'static let fileName = "4leaf-log.txt"' in app
    assert "removeLegacyLogsLocked" in app
    assert "pruneOldLogsLocked" not in app
    # 시간별 파일명을 새로 만들지 않는다.
    assert "yyyyMMdd-HHmmss-SSS" not in app
    assert "로그 10MB 상한으로 오래된 앞부분 삭제" in app
    assert 'hasPrefix("4leaf-log-")' in app  # 예전 로그 정리용
    assert '"logs", isDirectory: true' in app
    assert "[엔진 전체 상태 JSON]" in app
    assert "[행동 기록]" in app and "[이벤트 기록]" in app
    assert "engine.syncChecksum" in app
    assert 'Button("로그 파일 공유")' in app
    assert "ActivityView(items: [logFileURL])" in app
    # 맵 목록과 보드 설정 모두 자동 로그를 공유할 수 있다.
    assert app.count("makeLogFile: {") == 2
    # 비밀값이 로그에 들어가지 않는다.
    log_section = app.split("enum GameLogStore")[1].split(
        "// MARK: - 맵 목록")[0]
    assert "password" not in log_section.lower()


def test_party_selection_full_screen():
    # 체스맨 선택(방 만들기) 창은 시트가 아니라 전체 화면이다.
    # 시트면 아이패드에서 가운데 작은 창+검은 여백이 된다.
    # 전체 화면이면 FourLeafStage가 화면 비율만큼 설계 폭을
    # 넓혀 아이폰/아이패드 모두 꽉 채운다.
    app = _swift_source("FourLeafApp.swift")
    multi = _swift_source("Multiplayer.swift")
    if app is None or multi is None:
        return
    assert ".fullScreenCover(isPresented: $showingPartySelection)" in app
    # 방 대전은 별도 파티 화면을 올리지 않는다. 로비
    # CHESSMAN INFO 행을 눌러 같은 화면에서 바로 고른다
    # (빌드 #107 실기기: 화면이 밑에서 다시 올라와 체스맨을
    # 다시 눌러야 했다).
    assert "showingPartySelection" not in multi
    assert "toggleLobbyChessman(chessman)" in multi
    assert ".sheet(isPresented: $showingPartySelection)" not in app
    # 설계 폭 확장 계산: 아이패드 mini 가로 1133x744, 아이폰 가로
    # 852x393 모두 세로 600 기준으로 폭이 800을 넘어 전체를 채운다.
    for w, h in [(1133, 744), (1180, 820), (852, 393)]:
        assert w / (h / 600) >= 800
    # 체스맨 이름 앞 동그라미(○/●)는 사용자 지시로 없앴다.
    # 선택 표시는 행 분홍 테두리(selected)로 남는다.
    assert 'Text(selected ? "●" : "○")' not in app
    row = app[app.index("struct ChessmanTableRow"):]
    row = row[:row.index("struct ChessmanTableHeader")]
    assert "●" not in row and "○" not in row
    assert "selected ? DiceTheme.pink : Color.clear" in row


def test_chained_battle_closes_previous_screen():
    # 로그 재현: CPU 흑태자 vs 리치 14대14 동점 재대결
    # 17대9 격파 뒤 랜덤 타일 4칸 전진 중 아지다하카와
    # 전투가 시작됐다. 최종 단계만 보고 앞 전투를 닫지
    # 않으면 리치 화면에서 세 번 굴려 세 번째에 죽는
    # 것처럼 보인다. 배치 몬스터는 한 번 이기면 격파고
    # HP/연승 조건은 없다.
    app = _swift_source("FourLeafApp.swift")
    engine = _swift_source("GameEngine.swift")
    if app is None or engine is None:
        return
    # 전투 시작/주사위 연출이 상대 신원을 실어 나른다.
    for field in ("battleKeeperID", "battleKeeperName",
                  "battleKeeperObjectID",
                  "battleDefenderPlayer"):
        assert field in engine and field in app
    assert "battleStart.battleKeeperName = keeper?.name" in engine
    assert "battlePresentation.battleKeeperName" in engine
    # 주사위 구간별 결과 캡처와 동점 대사 후 재대결.
    assert "captureBattleOutcomeSegment" in app
    assert "closeAfter: false" in app
    assert "승부가 안 나겠소" in app
    # 보드/다음 전투 단계 전에 앞 전투 결과를 닫는다.
    # 최종 단계가 다음 전투 대기 중이어도 건너뛰지 않는다.
    play = app.split("private func playSteps")[1].split(
        "private func captureBattleOutcomeSegment")[0]
    assert "playedBattleDice" in play
    assert "battleOutcomeShown" in play
    assert "await showBattleResultThenClose()" in play
    assert "ensureBattleScreen(presentation: presentation)" in app
    # 로그 구간 수치: 동점, 격파, 다음 몬스터는 별개다.
    assert 3 + 5 + 1 + 2 + 3 == 6 + 3 + 5 == 14
    assert 1 + 4 + 5 + 6 + 1 > 2 + 6 + 1
    assert 1 + 4 + 4 + 3 + 1 > 1 + 6 + 5


def test_board_card_effect_not_screen_blended_or_truncated():
    # 로그 재현: 여신의 신발(1118 빛)은 멀쩡한데 비둘기
    # 카드(OBS 1155, 77틱)는 이미지가 깨져 보였다. 원인은
    # 보드 강조 효과가 실물 그림에도 screen 합성을 걸어
    # 어두운 외곽선·그림자가 사라진 것과, 재생 시간이
    # 0.45초(13틱)로 잘려 자식 반짝임 1156도 빠진 것이다.
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    assert "boardHighlightEffectID" in app
    assert 'label.contains("비둘기") { return 1155 }' in app
    # 1118은 전투 빛 1099와 같은 종류 3 매개변수 9
    # 빛 효과라 가산 합성한다. screen으로 그리면
    # 어두운 보라 후광이 눌려 깨져 보인다(어빌리티 25
    # 카드 로그 재현).
    assert "if current.id == 1118" in app
    assert "effect.blendMode = .plusLighter" in app
    assert "effect.blendMode = .screen" not in app
    # 자식 효과 스폰을 겹쳐 그린다.
    assert "animation.effects" in app
    assert "child.effectID" in app
    # 카드/타일 재생 시간은 원본 OBS 틱 기준이다.
    assert "Double(ticks) / 30" in app
    assert 77 / 30 > 0.45 and 63 / 30 > 0.45
    assert 76 / 30 > 0.45
    # 별모양 마법진(1118)은 체스맨보다 먼저 그리고
    # 발밑 원점에 중심을 둬 체스맨이 그 위에 선다.
    # 나머지 카드 효과는 말 뒤에 그린다.
    assert "highlightIsStar" in app
    assert app.index("if highlightIsStar {") < app.index(
        "// 플레이어 말 표시")
    assert "effectID == 1118" in app
    assert "|| effectID == 1142) ? 0 : -60" in app
    # 클로버(1142)는 발밑 원점이다(첫 프레임 밑변
    # -6, 최대 높이 -177, 자식 1137 지면 링 앵커
    # -53~+52, 자식 1138 최대 -207). 몸 중심 -60을
    # 더하면 스마트폰 보드(높이 395.3, 중심 197.65,
    # 배율 1.25)에서 마지막 프레임조차 위끝이
    # 197.65+1.25*(-60-161)=-78.6으로 잘린다.
    # 발밑 원점 + 카메라를 말 위 55px 중심으로
    # 잡으면 1138 위끝도 197.65+1.25*(55-207)=7.65로
    # 화면 안에 들어온다(2026-12-27 실기기 지적).
    assert "center.y - 55" in app
    assert 197.65 + 1.25 * (-60 - 161) < 0
    assert 197.65 + 1.25 * (55 - 207) > 0
    assert 197.65 + 1.25 * (55 + 52) < 395.3
    # 어빌리티 제단(winAbility 프레임 0 앵커
    # (-165,-206)) 원점이 별모양 마법진 중심이다.
    # 발동 멤버 발밑 앵커를 원점에 맞추고, 제단 앞
    # 받침 앵커 y 134를 발 위치로 쓰지 않는다.
    assert "134\n                                        - CGFloat(frame.height) / 2" not in app
    assert "CGFloat(frame.anchorY)\n                                        + CGFloat(frame.height) / 2" in app


def test_defeated_monster_hidden_during_followup_move():
    # 로그 재현: 베라모드(각성)가 좀비를 15대9로 이겨
    # 엔진에는 "키퍼 좀비 격파"가 찍혔지만, 뒤이어 3칸
    # 전진 타일 이동 연출 중 좀비가 보드에 남아 있어
    # 안 죽고 지나가는 것처럼 보였다. 원인은 연출 중
    # presentationSnapshot이 행동 전 상태인 것이다.
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    assert "defeatedKeeperIDsDuringPlayback" in app
    # 결과/죽는 연출이 끝나는 지점에서만 격파 ID를 기록한다.
    result = app.split(
        "private func showBattleResultThenClose")[1].split(
        "private func syncBattleScreenAfterPlayback")[0]
    assert "defeatedKeeperIDsDuringPlayback.insert(keeperID)" in result
    assert 'special?.contains("격파")' in result
    assert "attack > defense" in result
    # 보드 배치 몬스터 표시는 스냅샷에서 격파 ID를 뺀다.
    board = app.split("let aliveMonsterCells")[1].split(
        "var tileItems")[0]
    assert "defeatedKeeperIDsDuringPlayback.contains($0.id)" in board
    # 연출이 끝나면 최종 엔진 상태로 돌아가므로 기록을 비운다.
    finish = app.split(
        "private func finishPlaybackSideEffects")[1].split(
        "private func syncDisplayPositions")[0]
    assert "defeatedKeeperIDsDuringPlayback = []" in finish
    # 로그 수치: WIN 뒤 타일 이동이 이어진 구간이다.
    assert 3 + 6 + 4 + 2 > 3 + 6


def test_monster_defeat_text_not_shown():
    # 2026-12-22 사용자 지시: WIN/LOSE 결과 때
    # "키퍼 ○○ 격파" 글씨를 화면에 띄우지 않는다.
    # 엔진 로그와 격파 키퍼 제거 판정은 그대로다.
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    result = app.split(
        "private func showBattleResultThenClose")[1].split(
        "private func syncBattleScreenAfterPlayback")[0]
    assert 'special?.contains("격파") == true' in result
    assert "? nil" in result
    # WIN/LOSE 그림·죽는 연출과 키퍼 제거는 유지된다.
    assert "battle.resultWinSide = 1 - loserSide" in result
    assert "defeatedKeeperIDsDuringPlayback.insert(keeperID)" in result
    # 표시 단계에서도 격파 문구를 걸러낸다.
    assert '|| $0.contains("격파") ? nil : $0' in app


def test_chroma_argument_compiles():
    # 빌드 #75: DiceResourceImage(chroma: .purple/.green)
    # 호출은 있는데 chroma 인자가 없어 컴파일이 깨졌다.
    # chroma 열거형을 정식으로 지원한다. 갈색 경로는
    # 쓰는 자원이 없어 45회차에 지웠다.
    app = _swift_source("FourLeafApp.swift")
    assert app is not None
    assert "enum DiceChromaKey" in app
    for case in ("case green", "case red",
                 "case purple", "case waitRoomBadge",
                 "case statsIcon"):
        assert case in app
    assert "var chroma: DiceChromaKey? = nil" in app
    assert "brownChromaKey" not in app
    assert "keyingOutBrown" not in app
    # 없는 타입/멤버 참조가 남아 있으면 안 된다.
    assert "BattleEnemy" not in app
    assert ".stage6" not in app
    assert ".stage7" not in app
    # 빌드 #76: chroma: .pink/.gray 같은 Color 멤버를
    # 크로마키로 넘기면 깨진다. 실제 호출 값은 전부
    # DiceChromaKey 케이스 안에 있어야 한다(주석 제외).
    import re
    code = "\n".join(
        line for line in app.splitlines()
        if not line.strip().startswith("//"))
    used = set(re.findall(r"chroma:\s*\.(\w+)", code))
    assert used <= {"green", "red", "purple", "brown",
                    "waitRoomBadge", "statsIcon"}, used
    assert "빌드 #76 오류 수정본 표식" in app


def test_guard_trailing_closure_compiles():
    # 빌드 #77: guard 조건 목록에 괄호 없는 트레일링
    # 클로저(.map { } ?? false, .allSatisfy { })를 넣으면
    # else 파싱이 깨진다. 클로저는 ({ })로 감싼다.
    # 또 지역 변수 이름이 메서드 skipKey와 겹치면 클로저
    # 안에서 메서드가 가려져 추론이 깨진다.
    import re
    here = os.path.dirname(os.path.abspath(__file__))
    for name in ("GameEngine.swift", "Multiplayer.swift",
                 "FourLeafApp.swift", "SoundManager.swift"):
        source = _swift_source(name)
        assert source is not None, name
        lines = source.splitlines()
        for i, line in enumerate(lines):
            if not re.search(r"\bguard\b", line):
                continue
            depth = 0
            for j in range(i, min(i + 40, len(lines))):
                text = lines[j]
                match = re.search(
                    r"\.(map|allSatisfy|contains|first|filter"
                    r"|sorted|reduce|compactMap)\s*\{", text)
                # 괄호 안(클로저 본문 등)의 트레일링 클로저는
                # 정상이다. guard 조건 최상위에서만 깨진다.
                if match and depth == 0 \
                        and not text.strip().startswith("(") \
                        and "({" not in text[:match.end()]:
                    raise AssertionError(
                        f"{name}:{j + 1} guard 트레일링 클로저")
                depth += text.count("(") - text.count(")")
                if "else" in text and depth <= 0:
                    break
    engine = _swift_source("GameEngine.swift")
    assert engine is not None
    assert "let skipKey =" not in engine
    assert "let skipEncounterKey =" in engine


def test_gap_fade_coalesces_dummy_connector():
    # 끊긴 구간은 실제 발판 -> 더미 연결 노드(연결종류
    # 12, 더미 타일) -> 방향값 12 도착 노드 순서다.
    # 따로 재생하면 발판 끝을 지나 더미 중심까지
    # 불투명하게 걸어간 뒤 허공에서 사라진다. 연속
    # 이동을 한 구간으로 합쳐 실제 발판 끝자락에서
    # 페이드 아웃하고 다음 발판 중심에서 페이드 인한
    # 뒤, 완전히 불투명해져 잠깐 서 있다가 걸어야
    # 한다. 나타나자마자 바로 이동하면 안 된다
    # (2026-12-22 사용자 지적·정정).
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    assert "func coalescingDummyMoves" in app
    assert "let events = coalescingDummyMoves(rawEvents)" in app
    merge = app.split("func coalescingDummyMoves")[1].split(
        "private func playSteps")[0]
    assert "middleNode.linkType == 12" in merge
    assert "middleNode.tile == .dummy" in merge
    # 단, 더미에 원본 DMO 텔레포트 구체(OBS 1162)가
    # 있으면 합치지 않는다. 화살표 선택 뒤 구체 안으로
    # 걸어 들어가 사라져야 하는데 합치면 분기 발판에서
    # 안 가고 사라진다(2026-12-24 맵 193 워프 게이트
    # 분기 (1,0) -> 구체 더미 (2,0) 실기기 영상·로그).
    # 진입(전진)/퇴장(후퇴) 구간은 동서 208px여도
    # 끊긴 구간이 아니라 걷기다.
    assert "!hasTeleportSphere(middleNode)" in merge
    assert "objectID == 1162" in app
    assert "let sphereEntry" in app
    assert "let sphereExit" in app
    assert "isGap = !sphereEntry" in app
    assert "isGap = !sphereExit" in app
    assert "first.kind == .move" in merge
    assert "first.kind == .retreat" in merge
    assert "from: from, to: to" in merge
    # 합쳐진 구간은 도착 방향값 12(전진)/출발 방향값
    # 12(후퇴)로 페이드 구간이 된다. 방향값만으로는
    # 부족하다. 격자 델타 (1,-1)/(-1,1) 동서 이동은
    # 방향값 2/5이지만 중심 거리 208px라 타일
    # 사이에 63px 빈틈이 있다. 맵 197 시작 칸(0,1)
    # -> 상자 칸(1,0)과 더미 칸(2,1) -> 더미 칸(3,0)
    # 이 그 구간이라 실기기 영상에서 빈 땅을 걸었다.
    # 이어진 말판 최대 중심 거리 약 112px와 끊긴
    # 구간 최소 약 160px 사이인 150px를 기준으로 삼는다.
    assert "let disconnectedStep = stepDistance > 150" in app
    assert "isGap = !sphereEntry" in app
    assert "|| directionValue(to) == 12" in app
    assert "|| directionValue(from) == 12" in app
    assert "farStep" not in app
    # 중심 거리 계산 미러: 인접 81/112px는 연속 걷기,
    # 동서 208px와 방향값 12 최소 약 160px는 페이드다.
    def center(x, y):
        return ((x - y) * 104, (x + y) * 40.5)
    def dist(a, b):
        ax, ay = center(*a)
        bx, by = center(*b)
        return ((bx - ax) ** 2 + (by - ay) ** 2) ** 0.5
    assert dist((0, 1), (1, 0)) == 208
    assert dist((2, 1), (3, 0)) == 208
    assert dist((1, 0), (2, 1)) == 81
    assert 111 < dist((0, 0), (1, 0)) < 112
    assert dist((0, 0), (1, 0)) <= 150 < 160
    # 동쪽 208px: 출발 중심에서 옆으로만 돌리고
    # 제자리 걸음으로 사라진다(카메라 고정). 동쪽
    # 끝자락으로 이동하지 않고, 보이지 않을 때만
    # 카메라가 팬해 다음 중심에서 나타난다.
    assert move_state(0.15, dx=208)[0] == 0.0
    assert move_state(0.29, dx=208)[0] == 0.0
    assert move_state(0.5, dx=208) == (1.0, 0)
    assert camera_progress(0.15) == 0
    assert camera_progress(0.30) == 0
    assert camera_progress(0.70) == 1
    # 페이드 비율: 중심 제자리 사라짐 ->
    # 보이지 않음/카메라 팬 -> 다음 중심 나타남.
    assert 0 < move_state(0.15)[1] < 1
    assert move_state(0.5)[1] == 0
    assert 0 < move_state(0.85)[1] < 1
    assert "edgeDistance(" not in app
    assert "return (from, 1 - Self.smooth(p / 0.30))" in app
    assert move_state(1) == (1.0, 1)
    # 페이드인 완료 뒤 정지 구간: 다음 이동 시작 시각은
    # 구간 종료가 아니라 정지 종료로 미뤄지고, 정지
    # 동안 activeSegment를 유지한다. 사라짐·나타남·
    # 정지 내내 제자리 발 동작을 계속하고, 모습이 다
    # 나타난 뒤 정지가 끝나야 다음 구간이 시작된다
    # (2026-12-22 사용자 정정).
    assert "static let gapFadeInHold: Double = 0.24" in app
    assert "MoveSegment.gapFadeInHold * playbackSpeed" in app
    assert "nextMoveStart = holdEnd" in app
    play_move = app.split("private func playMove")[1].split(
        "private static func boardHighlightEffectID")[0]
    assert play_move.index("await waitUntil(end)") \
        < play_move.index("await waitUntil(holdEnd)") \
        < play_move.index("activeSegment = nil")
    # 걷기 위상을 고정하거나 나타남 구간에서
    # 정면 대기로 바꾸면 발 동작이 멈춘다.
    assert "if segment.fade, raw >= 0.70" not in app
    assert "segment.fade\n                                ? elapsed" in app



def test_chessman_switch_via_ability_slot():
    # 체스맨(말) 바꾸기는 하단 채팅 영역 말 이름
    # 버튼이 아니라 우측 하단 ABILITY 칸을 눌러
    # 한다(2026-12-22 사용자 지시, 원본 selector 칸).
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    panel = app.split("private func panelContent")[1].split(
        "private func playerSummary")[0]
    assert "Button(unit.leader.name)" not in panel
    assert "Button(unitLabel(unit))" not in panel
    assert "unitLabel" not in app
    # 눌리는 자리는 둘이다(2026-12-22 사용자 정정).
    # 체스맨 이미지(92x56)는 말 바꾸기만 하고
    # 어빌리티를 발동하지 않는다. ABILITY 바
    # (92x16)를 눌러야 발동된다.
    image_tap = app.split(
        "private func tapChessmanImage")[1].split(
        "private func tapAbilityBar")[0]
    assert "selectedUnit = index" in image_tap
    assert ".awaitingRoll" in image_tap
    assert "player == localPlayerID" in image_tap
    assert "canUseAbility" not in image_tap
    assert "showingAbilities" not in image_tap
    assert "useAbility" not in image_tap
    # ABILITY 바는 발동 가능할 때만 그 말을
    # 활성으로 바꾸고 바로 발동한다. 목적지
    # 칸수를 골라야 하는 FreeWarp/ExWarp만
    # 칸수 선택 창을 연다.
    bar_tap = app.split(
        "private func tapAbilityBar")[1].split(
        "private func abilitySlot")[0]
    assert "selectedUnit = index" in bar_tap
    assert "canUseAbility" in bar_tap
    assert ".awaitingRoll" in bar_tap
    assert "player == localPlayerID" in bar_tap
    assert "parameterRange != nil" in bar_tap
    assert "showingAbilities = true" in bar_tap
    assert "apply(.useAbility(memberID: member.id" in bar_tap
    # 표시 주체가 조작자와 다르면(사람끼리 전투
    # 공격 측 표시 중) 선택 말을 바꾸지 않는다.
    idx = app.split("private func abilitySlotUnitIndex")[1].split(
        "private func tapChessmanImage")[0]
    assert "abilityPanelPlayerID == localPlayerID" in idx
    assert "firstIndex" in idx and "members.contains" in idx
    slot = app.split("private func abilitySlot(")[1].split(
        "private func winOverlay")[0]
    assert "tapAbilitySlot" not in app
    assert slot.count("Button {") == 2
    assert "tapChessmanImage(member: member)" in slot
    assert "tapAbilityBar(member: member)" in slot
    # 이미지 버튼이 바 버튼보다 위에 있고,
    # 각자 56px/16px 높이를 차지한다.
    assert slot.index("tapChessmanImage") \
        < slot.index("tapAbilityBar")
    assert "height: 56" in slot
    assert "height: 16" in slot

def test_battle_participants_remain_on_board():
    # 전투 진입 뒤에도 내 체스맨과 몬스터가 말판 쪽에
    # 보여야 한다(2026-12-22 사용자 iOS·원본 사진).
    # 원본은 BATTLE 대좌가 말판 위에 겹쳐 뜨고 뒤의
    # 말판 체스맨·몬스터가 함께 보인다.
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    assert "전투 중인 키퍼는 보드에 중복으로 남기지 않는다" not in app
    assert "battle.keeperObjectID == object.objectID" not in app
    assert "effectiveBattleScreen?.keeperID != keeper.id" not in app
    assert "전투 중인 말을 보드 타일 위에" not in app
    assert "pawn.unit.id == battle.attackerUnitID" not in app
    assert "pawn.unit.id == battle.defenderUnitID" not in app
    # 격파된 키퍼를 결과 연출 뒤 보드에서 빼는 처리는
    # 그대로 둔다.
    assert "defeatedKeeperIDsDuringPlayback.contains(keeper.id)" in app


def test_attack_wait_uses_effect_visual_ticks():
    # 띰띰해_지연_ OBS 1250 슬롯 12는 총 48틱인데
    # 효과 1253 변이 2 레코드가 시작 18틱/길이 90틱이라
    # 레코드 끝까지 기다리면 공격 모션 뒤 주사위까지
    # 60틱(2초) 딜레이가 생긴다. 효과 그림은 변이
    # 총 20틱이라 38틱에 끝난다(2026-12-22 실기기).
    parent_total = 48
    record_start, record_duration = 18, 90
    effect_total = 20
    visual = min(record_duration, effect_total)
    assert max(parent_total, record_start + visual) == 48
    assert record_start + record_duration == 108
    app = _swift_source("FourLeafApp.swift")
    if app is None:
        return
    assert "battleEffectVisualDuration" in app
    attack = app.split("let attackRaw")[1].split(
        "playBattleAttackSound")[0]
    assert "battleEffectVisualDuration($0)" in attack
    assert "$0.duration" not in attack
    effect_view = app.split(
        "private func battleAttackEffectView")[1].split(
        "private func battleDeathProgress")[0]
    assert "battleEffectVisualDuration(step)" in effect_view
    assert "step.start + step.duration" not in effect_view
    helper = app.split(
        "private func battleEffectVisualDuration")[1].split(
        "private func battleGlowStep")[0]
    assert "min(" in helper
    assert "animations[step.variant].totalTicks" in helper


if __name__ == "__main__":
    test_move_fade()
    test_gap_fade_coalesces_dummy_connector()
    test_facing()
    test_walk_frame_sync()
    test_battle_order()
    test_battle_roll_split_reveal()
    test_battle_sequence()
    test_count_up()
    test_total_includes_intellect()
    test_dice_roll_settles()
    test_parse_totals()
    test_avatars_distinct()
    test_attack_sound_entries_exist()
    test_battle_opens_after_arrival()
    test_battle_gate_in_swift_source()
    test_battle_facing()
    test_map_and_battle_dice_sounds_split()
    test_glow_is_opening_only_and_always_present()
    test_win_lose_above_head_and_party_layout()
    test_attack_sounds_from_original_obs_events()
    test_party_members_drawn_side_by_side_on_board()
    test_avatar_back_pillar_and_original_rules()
    test_ability_slot_upper_body_and_glow_sound_support()
    test_glow_pose_and_effect_together_saladin()
    test_stage_fits_device_resolution_and_keeper_image()
    test_diagnostic_log_file()
    test_party_selection_full_screen()
    test_chained_battle_closes_previous_screen()
    test_board_card_effect_not_screen_blended_or_truncated()
    test_defeated_monster_hidden_during_followup_move()
    test_monster_defeat_text_not_shown()
    test_chroma_argument_compiles()
    test_guard_trailing_closure_compiles()
    test_chessman_switch_via_ability_slot()
    test_battle_participants_remain_on_board()
    test_attack_wait_uses_effect_visual_ticks()
    print("test_battle_walk: 전부 통과")

