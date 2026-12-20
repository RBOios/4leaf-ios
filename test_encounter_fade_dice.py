#!/usr/bin/env python3
"""몬스터 통과/이동 페이드/주사위 낙하 재현 검증.

- 같은 말판 판정은 좌표 기준이다. 분기 합류 지점처럼
  경로/인덱스가 달라도 좌표가 같은 노드가 전 맵에 있어,
  NodeRef 동등성만으로는 상대 말을 뚫고 지나갔다.
- 이동 시작 칸 조우, 비둘기 예외, 무효화 예외를 미러링한다.
- 일반 이동은 말판 끝자락까지 걸어가 사라지고 다음
  말판 끝자락에 나타나 중심까지 걸어온다. 걷는 구간은
  투명도 1이고 경계에서 투명도가 튀지 않아 깜빡임이
  없다. 워프/귀환만 중심 큰 페이드다.
- 이동 주사위 2개는 한 번에 던지지 않고 하나씩 튀어
  나와 값이 나온다.
- 맵 이동 주사위 낙하 곡선은 위에서 떨어져 튀며 우측
  하단으로 내려와 정지로 수렴한다. 전투 주사위는
  떨어져 튀거나 옆으로 굴러 들어오지 않고 자기 칸
  제자리에서 돈다(참고 영상 battle-death/dice-roll 대조,
  빌드 #31 피드백).
"""
import math
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from dice_parse import parse_mve  # noqa: E402
from extract_pak import read_pak  # noqa: E402


def smooth(t):
    t = min(1, max(0, t))
    return t * t * (3 - 2 * t)


def move_state(p):
    """Swift MoveSegment.moveState 미러. (위치 비율, 불투명도).

    중심에서 말판 경계(0.5)까지 걷고, 경계에서 사라져
    같은 경계에 나타나 다음 말판 중심까지 걸어온다.
    """
    p = min(1, max(0, p))
    edge = 0.5
    if p < 0.34:
        return edge * smooth(p / 0.34), 1.0
    if p < 0.5:
        return edge, 1 - smooth((p - 0.34) / 0.16)
    if p < 0.66:
        return edge, smooth((p - 0.5) / 0.16)
    return edge + edge * smooth((p - 0.66) / 0.34), 1.0

def dice_transform(progress, index):
    """Swift diceRollTransform 미러."""
    p = min(1, max(0, progress))
    t = p  # 주사위마다 따로 재생되므로 시차 없음
    if t < 0.42:
        u = t / 0.42
        offset_y = -150 * (1 - u * u)
        squash = 1.0
    elif t < 0.68:
        u = (t - 0.42) / 0.26
        offset_y = -52 * 4 * u * (1 - u)
        squash = 1 - 0.18 * math.exp(-u * 9)
    elif t < 0.86:
        u = (t - 0.68) / 0.18
        offset_y = -24 * 4 * u * (1 - u)
        squash = 1 - 0.12 * math.exp(-u * 9)
    else:
        u = (t - 0.86) / 0.14
        offset_y = -8 * 4 * u * (1 - u)
        squash = 1 - 0.06 * math.exp(-u * 9)
    direction = 1 if index % 2 == 0 else -1
    rotation = direction * 720 * (1 - (1 - t) ** 2)
    offset_x = direction * 26 * (1 - t) ** 2
    return rotation, offset_x, offset_y, squash


def battle_dice_spin(progress):
    """Swift battleDiceSpinTransform 미러."""
    p = min(1, max(0, progress))
    eased = 1 - (1 - p) ** 3
    return -360 * (1 - eased), 0.0, 0.0


def test_battle_dice_spin():
    # 전투 주사위는 가로/세로 이동 없이 제자리에서 돈다.
    for i in range(101):
        rotation, offset_x, offset_y = battle_dice_spin(i / 100)
        assert offset_x == 0
        assert offset_y == 0
        assert -360 <= rotation <= 0
    assert battle_dice_spin(0) == (-360, 0.0, 0.0)
    assert battle_dice_spin(1) == (0, 0, 0.0)
    # 중간에는 실제로 돌고 있다.
    assert abs(battle_dice_spin(0.5)[0]) > 10


def encounter_at_start(opponents, peace, forced=False,
                       skip_once=False):
    """이동 시작 칸 조우 판정 미러.

    opponents: 같은 좌표 상대 수. peace: 비둘기 효과 여부.
    skip_once: 오리발 무효화 직후 한 번만 지나간다.
    """
    if skip_once:
        return False
    if opponents == 0:
        return False
    if peace and not forced:
        return False
    return True


def test_duplicate_coords_exist():
    here = Path(__file__).parent
    candidates = [here.parents[1] / "extracted/4LEAF/Dice/DMP.pak",
                  here.parents[2] / "extracted/4LEAF/Dice/DMP.pak"]
    pak = next((c for c in candidates if c.exists()), None)
    if pak is None:
        return  # 게임 데이터 없는 환경에서는 건너뛴다
    dmp = dict(read_pak(pak))
    dup_maps = 0
    dup_coords = 0
    for name in sorted(n for n in dmp if n.endswith(".mve")):
        routes = parse_mve(dmp[name])
        seen = {}
        dups = 0
        for ri, route in enumerate(routes):
            for ii, nd in enumerate(route["nodes"]):
                key = (nd["x"], nd["y"])
                if key in seen and seen[key] != (ri, ii):
                    dups += 1
                seen.setdefault(key, (ri, ii))
        dup_coords += dups
        dup_maps += bool(dups)
    # 좌표 중복이 실제로 있어 NodeRef 판정으로는 샌다.
    assert dup_maps >= 10, dup_maps
    assert dup_coords >= 50, dup_coords


def test_start_encounter():
    # 같은 칸 몬스터는 잡아야 출발한다.
    assert encounter_at_start(1, peace=False)
    assert encounter_at_start(2, peace=False)
    # 비둘기 효과 중에는 지나간다. 강제 전투는 무시한다.
    assert not encounter_at_start(1, peace=True)
    assert encounter_at_start(1, peace=True, forced=True)
    # 오리발 무효화 직후 한 번만 지나간다.
    assert not encounter_at_start(1, peace=False, skip_once=True)
    assert not encounter_at_start(0, peace=False)


def test_fade_continuity():
    # 끝자락에서 사라졌다 다음 말판 끝자락에 나타난다.
    # 걷는 구간은 불투명도 1이고, 사라짐/나타남 경계에서
    # 투명도가 튀지 않아 깜빡임이 없다.
    assert move_state(0) == (0.0, 1.0)
    assert move_state(1) == (1.0, 1.0)
    assert move_state(0.34) == (0.5, 1.0)
    assert abs(move_state(0.5)[0] - 0.5) < 1e-9 and move_state(0.5)[1] == 0.0
    assert abs(move_state(0.66)[0] - 0.5) < 1e-9 and move_state(0.66)[1] == 1.0
    prev_pos, prev_op = move_state(0)
    for i in range(1, 601):
        pos, op = move_state(i / 600)
        assert 0 <= op <= 1, (i, op)
        assert abs(op - prev_op) < 0.05, (i, op, prev_op)
        # 위치 점프는 완전히 사라진 순간(0.5)에만 허용한다.
        if abs(i / 600 - 0.5) > 1 / 600:
            assert 0 <= pos - prev_pos < 0.01, (i, pos, prev_pos)
        prev_pos, prev_op = pos, op

def test_dice_drop_bounce():
    for index in range(4):
        # 위에서 시작해 바닥(0)에 닿고 튄 뒤 정지한다.
        assert dice_transform(0, index)[2] <= -140
        assert abs(dice_transform(1, index)[2]) < 0.01
        assert abs(dice_transform(1, index)[1]) < 0.01
        # 총 회전은 360의 배수라 끝에서 방향이 튀지 않는다.
        assert abs(abs(dice_transform(1, index)[0]) - 720) < 0.01
        # 착지 지점들에서 바닥에 닿는다.
        for p in (0.42, 0.68, 0.86):
            assert abs(dice_transform(p, index)[2]) < 1.0
        # 튐 높이는 줄어든다.
        heights = []
        for a, b in ((0.42, 0.68), (0.68, 0.86), (0.86, 1.0)):
            heights.append(min(
                dice_transform(a + (b - a) * i / 50, index)[2]
                for i in range(51)))
        assert heights[0] < heights[1] < heights[2] <= 0


def test_swift_source():
    here = os.path.dirname(os.path.abspath(__file__))
    candidates = [os.path.join(here, "FourLeafApp.swift"),
                  os.path.join(here, "..", "..", "repo",
                               "FourLeafApp.swift")]
    swift_path = next((c for c in candidates
                       if os.path.exists(c)), None)
    if swift_path is None:
        return
    swift = open(swift_path, encoding="utf-8").read()
    # 분홍 ROLL/치비 아바타/페이드/주사위 낙하 연결 확인.
    assert "IMG/eventRoll1.spr" in swift
    assert "IMG/roll.spr" not in swift
    assert "Registry/SAva" in swift
    assert "Registry/BAva" not in swift
    assert "nextMoveStart" in swift
    assert "1.0 / 60.0" in swift
    engine_path = os.path.join(os.path.dirname(swift_path),
                               "GameEngine.swift")
    engine = open(engine_path, encoding="utf-8").read()
    assert "func sameCell" in engine
    assert "hasCellEncounter" in engine
    assert "skipStartEncounterOnce" in engine
    # 상대 말 위치 비교는 전부 좌표 판정을 쓴다.
    assert "$0.position == players[player].position" not in engine
    assert "unit.position == position" not in engine
    # 시작 칸 예외는 아직 출발하지 않은 말끼리만이다.
    # 시작 칸에 배치된 적/돌아온 적은 무시하지 않는다.
    assert "isStartDeparture" in engine
    assert "hasLeftStart" in engine
    assert "sameCell(players[player].position, graph.start) {\n            execute(rest)" not in engine
    # 착지/후퇴 도착 조우도 막는다.
    assert "타일 효과" in engine and "먼저 조우 판정" in engine
    assert "후퇴 도착 칸에 배치된 적" in engine
    # 보드/전투 배경 탭 건너뛰기는 없다. ROLL 탭이 함께 인식돼
    # 이동/빛/주사위 연출이 시작하자마자 건너뛰어지는 것을 막는다.
    assert swift.count("skipRequested = true") == 1
    # 전투 주사위는 개별로 하나씩 제자리에서 돌고,
    # 맵 이동 주사위만 떨어져 튄다. 서로 섞이지 않는다.
    assert "rollingDieIndex" in swift
    assert "battleDiceSpinTransform" in swift
    grid = swift.split("private func diceGrid")[1].split(
        "private func boardCanvas")[0]
    assert "battleDiceSpinTransform" in grid
    assert "diceRollTransform" not in grid
    overlay = swift.split("private func diceOverlayView")[1].split(
        "private func battleTotal")[0]
    assert "diceRollTransform" in overlay
    assert "for dieIndex in finalRolls.indices" in swift
    # 빛 효과는 BATTLE 화면 최상위에서 그리고, 공격보다
    # 먼저 다 재생된다. 불투명한 코어가 있어 확실히 보인다.
    assert "if let glowSide = battle.glowSide" in swift
    assert swift.index("glowSide = side") < \
        swift.index("attackingSide = side")
    assert "glowDuration = 0.9 * playbackSpeed" in swift
    assert "await wait(0.9)" in swift
    assert "불투명한 중심 코어" in swift
    # 이동 주사위는 우측 하단으로 내려와 멈춘다.
    assert "let baseX = 350 + 240 * travel" in swift
    assert "let baseY = 205 + 125 * travel" in swift
    assert "620 - 300 * travel" not in swift
    # 일반 이동은 끝자락에서 사라졌다 다음 말판 끝자락에
    # 나타난다. 중심-중심 연속 걷기가 아니다.
    assert "let edge: CGFloat = 0.5" in swift
    assert "cameraProgress" in swift
    assert "let spriteScale: CGFloat = 1.15 * pawn.scale" in swift
    assert "encounterCandidates" in engine
    assert "후퇴 중간 칸도 그냥 지나가지 않는다" in engine
    assert "return (point(Self.smooth(p)), 1)" not in swift
    # 이동 주사위는 개별로 하나씩 튀어 나온다.
    assert "rollingIndex" in swift
    assert "for index in presentation.rolls.indices" in swift
    assert "isWaiting ? 0 : 1" in swift


def main():
    test_duplicate_coords_exist()
    test_start_encounter()
    test_fade_continuity()
    test_dice_drop_bounce()
    test_battle_dice_spin()
    test_swift_source()
    print("test_encounter_fade_dice: 전부 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())
