#!/usr/bin/env python3
"""몬스터 통과/이동 페이드/주사위 낙하 재현 검증.

- 같은 말판 판정은 좌표 기준이다. 분기 합류 지점처럼
  경로/인덱스가 달라도 좌표가 같은 노드가 전 맵에 있어,
  NodeRef 동등성만으로는 상대 말을 뚫고 지나갔다.
- 이동 시작 칸 조우, 비둘기 예외, 무효화 예외를 미러링한다.
- 이동 페이드 곡선은 칸 경계에서 투명도가 튀지 않는다.
- 맵 이동 주사위 낙하 곡선은 위에서 떨어져 튀고 정지로
  수렴한다. 전투 주사위는 떨어져 튀지 않고 돌면서 칸으로
  굴러 들어온다(참고 영상 battle-death/dice-roll 대조).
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
    """Swift MoveSegment.moveState 미러. (위치 비율, 불투명도)."""
    p = min(1, max(0, p))
    if p < 0.28:
        return 0.36 * smooth(p / 0.28), 1.0
    if p < 0.5:
        t = (p - 0.28) / 0.22
        return 0.36 + 0.06 * smooth(t), 1 - smooth(t)
    if p < 0.72:
        t = (p - 0.5) / 0.22
        return 0.58 + 0.06 * smooth(t), smooth(t)
    t = (p - 0.72) / 0.28
    return 0.64 + 0.36 * smooth(t), 1.0


def dice_transform(progress, index):
    """Swift diceRollTransform 미러."""
    p = min(1, max(0, progress))
    stagger = (index % 3) * 0.04
    t = min(1, max(0, (p - stagger) / (1 - stagger)))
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
    return -360 * (1 - eased), -54 * (1 - eased), 0.0


def test_battle_dice_spin():
    # 전투 주사위는 세로 이동/튐 없이 돌면서 칸으로 들어온다.
    for i in range(101):
        rotation, offset_x, offset_y = battle_dice_spin(i / 100)
        assert offset_y == 0
        assert -54 <= offset_x <= 0
        assert -360 <= rotation <= 0
    assert battle_dice_spin(0) == (-360, -54, 0.0)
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
    # 칸 경계(0과 1)에서 불투명도 1, 위치는 중심이다.
    assert move_state(0) == (0.0, 1.0)
    assert move_state(1) == (1.0, 1.0)
    # 중간 지점에서 완전히 사라진다.
    assert move_state(0.5)[1] == 0.0
    # 전 구간에서 투명도/위치가 튀지 않는다(60fps 기준).
    prev_pos, prev_op = move_state(0)
    for i in range(1, 601):
        pos, op = move_state(i / 600)
        assert abs(op - prev_op) < 0.03, (i, op, prev_op)
        # 위치 점프는 완전히 투명한 중간 지점에서만 허용한다.
        if op > 0.01 and prev_op > 0.01:
            assert -0.001 <= pos - prev_pos < 0.01, (i, pos, prev_pos)
        prev_pos, prev_op = pos, op
    # 페이드 구간이 전체의 40% 이상이라 깜빡이지 않는다.
    fade = sum(1 for i in range(1001)
               if move_state(i / 1000)[1] < 0.99)
    assert fade >= 400, fade


def test_dice_drop_bounce():
    for index in range(4):
        # 위에서 시작해 바닥(0)에 닿고 튄 뒤 정지한다.
        assert dice_transform(0, index)[2] <= -140
        assert abs(dice_transform(1, index)[2]) < 0.01
        assert abs(dice_transform(1, index)[1]) < 0.01
        # 총 회전은 360의 배수라 끝에서 방향이 튀지 않는다.
        assert abs(abs(dice_transform(1, index)[0]) - 720) < 0.01
        # 착지 지점들에서 바닥에 닿는다.
        stagger = (index % 3) * 0.04
        for p in (0.42, 0.68, 0.86):
            # 내부 진행도 p가 되는 겉 진행도를 역산한다.
            progress = stagger + p * (1 - stagger)
            assert abs(dice_transform(progress, index)[2]) < 1.0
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
    # 시작 칸은 전원이 겹쳐 출발하므로 상대 말 조우를 판정하지
    # 않는다. 걸리면 체스맨이 출발하지 못한다(빌드 #28).
    assert engine.count("sameCell(position, graph.start)") >= 1
    assert "sameCell(players[player].position, graph.start)" in engine
    # 보드/전투 배경 탭 건너뛰기는 없다. ROLL 탭이 함께 인식돼
    # 이동/빛/주사위 연출이 시작하자마자 건너뛰어지는 것을 막는다.
    assert swift.count("skipRequested = true") == 1
    # 전투 주사위는 개별로 하나씩 돌면서 굴러 들어오고,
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
    # 빛 효과는 BATTLE 화면 최상위에서 그린다.
    assert "if let glowSide = battle.glowSide" in swift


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
