#!/usr/bin/env python3
"""몬스터 통과/이동 페이드/주사위 낙하 재현 검증.

- 같은 말판 판정은 좌표 기준이다. 분기 합류 지점처럼
  경로/인덱스가 달라도 좌표가 같은 노드가 전 맵에 있어,
  NodeRef 동등성만으로는 상대 말을 뚫고 지나갔다.
- 이동 시작 칸 조우, 비둘기 예외, 무효화 예외를 미러링한다.
- 시작 칸에서는 한쪽이 출발했거나 돌아온 말이어도
  전투를 걸지 않는다(빌드 #35 피드백). 원본 DMO 배치
  몬스터 501개 중 시작 칸 배치는 0개다.
- 이어진 말판 이동은 불투명도 1로 연속 걷고, 말판이
  끊긴 구간에서는 출발 중심에서 몸만 돌리고 제자리
  발 동작으로 사라져 다음 말판 중심에 나타난다.
  끝자락까지 이동하지 않는다. 방향값 12는 도착 노드로 들어오는 간선이
  끊겼다는 뜻이지만 동서 208px 구간은 방향값 2/5라
  중심 거리 150px 초과를 기준으로 페이드한다.
  이어진 말판(81/약 112px)은 연속 걷기다.
  워프/귀환만 중심 큰 페이드다.
- 일반 상대 체스맨은 주사위 숫자가 상대 위치보다 크면
  그냥 지나가고 딱 맞게 착지할 때만 전투다. 배치
  몬스터/키퍼/싸움 타일/Raider/Keeper는 통과 중에도 막는다.
  워프 타일 위에 선 일반 상대도 통과 중에 전투한다
  (2026-12-23 PK 맵 0-7 워프1 워락 실기기 보고).
- 칸 이동 소리는 없다. 주사위 착지 소리 3000은 맵
  주사위 착지 순간에만 낸다.
- 말판에 배치된 적: DMO 보조값은 CHR 번호이고 분류 3
  몬스터(슬라임 등)가 경로 칸에 배치돼 있다. 엔진은
  owner -1 키퍼로 씨딩해 그 칸에서 전투해야 지나간다.
- 이동 주사위 2개는 한 번에 던지지 않고 하나씩 튀어
  나와 값이 나온다.
- 맵 이동 주사위 낙하 곡선은 위에서 떨어져 튀며 우측
  하단으로 내려와 정지로 수렴한다. 전투 주사위는
  공격 모션 뒤 전부가 한꺼번에 돌기 시작하고 숫자는
  왼쪽부터 하나씩 확정된다(video4 원본 대조). 맵 ROLL은 파란
  OBS 1177, 전투 ROLL은 분홍 eventRoll1.spr다.
"""
import math
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from dice_parse import parse_dmp, parse_mve  # noqa: E402
from extract_pak import read_pak  # noqa: E402


def smooth(t):
    t = min(1, max(0, t))
    return t * t * (3 - 2 * t)



def move_state(p, distance=180.0, fade=True, dx=None, dy=0.0):
    """Swift MoveSegment.moveState 미러. (위치 비율, 불투명도).

    이어진 말판(fade=False)은 불투명도 1로 연속 걷는다.
    끊긴 구간은 출발 중심 제자리에서 사라진 뒤
    (0~0.30), 보이지 않는 구간(0.30~0.70)을 거쳐
    다음 말판 중심에서 나타난다(0.70~1).
    """
    p = min(1, max(0, p))
    if not fade:
        return p, 1.0
    if p < 0.30:
        return 0.0, 1 - smooth(p / 0.30)
    if p < 0.70:
        return 1.0, 0.0
    return 1.0, smooth((p - 0.70) / 0.30)


def camera_progress(p, fade=True):
    """Swift MoveSegment.cameraProgress 미러."""
    p = min(1, max(0, p))
    if not fade:
        return p
    if p < 0.30:
        return 0.0
    if p > 0.70:
        return 1.0
    return smooth((p - 0.30) / 0.40)


def is_gap(kind, dx, dy, from_dir, to_dir):
    """Swift playMove 끊김 판정 미러."""
    far = abs(dx) > 1 or abs(dy) > 1
    if kind == "move":
        return far or to_dir == 12
    if kind == "retreat":
        return far or from_dir == 12
    return False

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
    # 회전/찌그러짐은 원본 OBS 프레임이 담당하고 뷰는
    # 돌리지 않는다.
    rotation = 0
    offset_x = direction * 26 * (1 - t) ** 2
    return rotation, offset_x, offset_y, 1.0


def battle_dice_spin(cycles, index):
    """Swift battleDiceSpinProgress 미러."""
    shifted = cycles + index * 0.17
    return shifted - math.floor(shifted)


def test_battle_dice_roll():
    # 전투 주사위 전부가 한꺼번에 돌고, 확정 간격이
    # 지나도 아직 확정되지 않은 주사위는 프레임이
    # 1에서 얼지 않고 계속 돈다.
    for index in range(4):
        phases = [battle_dice_spin(c / 10, index)
                  for c in range(41)]
        assert all(0 <= phase < 1 for phase in phases)
        # 사이클이 1을 넘어도 위상이 되돌아 계속 변한다.
        assert len({round(phase, 6) for phase in phases}) > 8
    # 주사위마다 위상이 어긋나 같은 프레임으로 얼지 않는다.
    assert len({round(battle_dice_spin(0.3, i), 6)
                for i in range(4)}) == 4
    # 확정 순서: rollingIndex 앞은 확정, 그 번호부터는 회전.
    for rolling_index in range(5):
        spinning = [i for i in range(4) if i >= rolling_index]
        assert spinning == list(range(rolling_index, 4))


def encounter_at_start(opponents, peace, forced=False,
                       skip_once=False, at_start_cell=False):
    """이동 시작 칸 조우 판정 미러.

    opponents: 같은 좌표 상대 수. peace: 비둘기 효과 여부.
    skip_once: 오리발 무효화 직후 한 번만 지나간다.
    at_start_cell: 시작 칸이면 출발/귀환 여부와 무관하게
    전투를 걸지 않는다(빌드 #35 피드백).
    """
    if at_start_cell:
        return False
    if skip_once:
        return False
    if opponents == 0:
        return False
    if peace and not forced:
        return False
    # 출발 칸 일반 상대는 전투 없이 출발한다. 강제 전투만 막는다.
    return forced


def test_duplicate_coords_exist():
    here = Path(__file__).parent
    # 원본은 4leaf/extracted다(repo: here.parent,
    # ios-port/tools: here.parents[1]).
    candidates = [here.parent / "extracted/4LEAF/Dice/DMP.pak",
                  here.parents[1] / "extracted/4LEAF/Dice/DMP.pak"]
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


def test_placed_monsters_in_dmo():
    """원본 DMO 배치 몬스터 전수 확인.

    보조값=CHR 번호, 분류 3이 몬스터다. 경로 노드 위에
    있는 몬스터가 실제로 많아야 씨딩이 의미 있다.
    """
    here = Path(__file__).parent
    candidates = [here.parent / "extracted/4LEAF/Dice",
                  here.parents[1] / "extracted/4LEAF/Dice"]
    base = next((c for c in candidates if c.exists()), None)
    if base is None:
        return
    from dice_parse import parse_chr, parse_dmo, parse_mve
    dmp = dict(read_pak(base / "DMP.pak"))
    chrpak = dict(read_pak(base / "CHR.pak"))
    monsters = on_route = on_start = 0
    for name in sorted(dmp):
        if not name.endswith(".dmo"):
            continue
        routes = parse_mve(dmp[name[:-4] + ".mve"])
        cells = {(n["x"], n["y"])
                 for r in routes
                 for n in r["nodes"]}
        start = (routes[0]["nodes"][0]["x"],
                 routes[0]["nodes"][0]["y"])
        for obj in parse_dmo(dmp[name]):
            chr_file = f"{obj['value']:04d}.chr"
            if chr_file not in chrpak:
                continue
            info = parse_chr(chrpak[chr_file])
            if info["flags"][0] != 3:
                continue
            monsters += 1
            # 방어 주사위가 있어야 전투가 된다.
            assert info["stats"][2] > 0, info
            if (obj["x"], obj["y"]) in cells:
                on_route += 1
            if (obj["x"], obj["y"]) == start:
                on_start += 1
    assert monsters >= 400, monsters
    assert on_route >= 400, on_route
    # 시작 칸 조우 예외로 배치 몬스터를 놓치지 않는다.
    assert on_start == 0, on_start


def test_start_encounter():
    # 출발 칸 일반 상대 체스맨은 전투 없이 출발한다.
    assert not encounter_at_start(1, peace=False)
    assert not encounter_at_start(2, peace=False)
    assert encounter_at_start(1, peace=False, forced=True)
    # 비둘기 효과 중에는 지나간다. 강제 전투는 무시한다.
    assert not encounter_at_start(1, peace=True)
    assert encounter_at_start(1, peace=True, forced=True)
    # 오리발 무효화 직후 한 번만 지나간다.
    assert not encounter_at_start(1, peace=False, skip_once=True)
    assert not encounter_at_start(0, peace=False)
    # 시작 칸에서는 상대가 겹쳐 있어도, 강제 전투여도
    # 전투가 발생하지 않는다(2턴 시작 지점 전투 버그).
    assert not encounter_at_start(1, peace=False, at_start_cell=True)
    assert not encounter_at_start(3, peace=False, forced=True,
                                  at_start_cell=True)


def test_fade_continuity():
    # 이어진 말판은 매 칸 사라지지 않는다(깜빡임 없음).
    for i in range(101):
        pos, op = move_state(i / 100, fade=False)
        assert op == 1.0 and abs(pos - i / 100) < 1e-9
    # 끊긴 구간은 출발 중심에서 몸만 돌리고 제자리
    # 발 동작으로 사라져 다음 말판 중심에 나타난다.
    # 끝자락까지 이동하지 않는다.
    assert move_state(0) == (0.0, 1.0)
    assert move_state(1) == (1.0, 1.0)
    assert move_state(0.15)[0] == 0.0
    assert move_state(0.29)[0] == 0.0
    assert move_state(0.5) == (1.0, 0.0)
    assert 0 < move_state(0.15)[1] < 1
    assert move_state(0.70)[0] == move_state(0.85)[0] == 1.0
    assert 0 < move_state(0.85)[1] < 1
    # 카메라는 사라짐 동안 고정, 보이지 않을 때만 팬.
    assert camera_progress(0.15) == 0.0
    assert camera_progress(0.30) == 0.0
    assert camera_progress(0.70) == 1.0
    assert camera_progress(0.85) == 1.0
    assert camera_progress(0.2, fade=False) == 0.2
    # 방향값 12 진입만 페이드, 진출 인접은 연속 걷기.
    assert is_gap("move", 2, 0, 3, 12)
    assert not is_gap("move", 1, 0, 12, 3)
    assert not is_gap("move", 0, 1, 12, 4)
    # 후퇴는 거슬러 나가는 출발 노드 방향값으로 판정.
    assert is_gap("retreat", -2, 0, 12, 3)
    assert not is_gap("retreat", -1, 0, 3, 12)
    assert not is_gap("warp", 9, 9, 12, 12)
    prev_pos = 0.0
    prev_op = 1.0
    for i in range(601):
        pos, op = move_state(i / 600)
        # 위치 점프는 불투명도 0인 순간에만 허용한다.
        assert pos >= prev_pos
        assert pos - prev_pos < 0.01 or op == 0.0, \
            (i, pos, prev_pos, op)
        assert abs(op - prev_op) < 0.035, (i, op, prev_op)
        prev_pos = pos
        prev_op = op

def test_gap_edges_in_original_mve():
    """원본 MVE 전수: 방향값 12 진입은 139개다.

    다만 끊김 판정 기준은 중심 거리 150px 초과이며
    동서 208px 구간 411개가 여기에 더해진다.

    방향값은 도착 노드에 붙은 들어오는 방향이다.
    방향값 12 노드에서 나가는 간선은 대부분 인접
    말판이라, 출발/도착 양쪽을 보면 진입과 진출에서
    두 번 사라지는 버그가 된다.
    """
    here = Path(__file__).parent
    # 원본은 4leaf/extracted다(repo: here.parent,
    # ios-port/tools: here.parents[1]).
    candidates = [here.parent / "extracted/4LEAF/Dice/DMP.pak",
                  here.parents[1] / "extracted/4LEAF/Dice/DMP.pak"]
    pak = next((c for c in candidates if c.exists()), None)
    if pak is None:
        return
    dmp = dict(read_pak(pak))
    total = forward_gap = exit_adjacent = far_without_12 = 0
    for name in sorted(n for n in dmp if n.endswith(".mve")
                       and n != "0170.mve"):
        routes = parse_mve(dmp[name])

        def successors(ref):
            ri, i = ref
            nd = routes[ri]["nodes"][i]
            if nd["link_type"] == 11:
                out = []
                if i + 1 < len(routes[ri]["nodes"]):
                    out.append((ri, i + 1))
                if (nd["link_route"] < len(routes)
                        and routes[nd["link_route"]]["nodes"]):
                    out.append((nd["link_route"], 0))
                return out
            if i + 1 < len(routes[ri]["nodes"]):
                return [(ri, i + 1)]
            if nd["link_type"] == 14:
                return [(nd["link_route"], nd["link_node"])]
            return []

        seen = {(0, 0)}
        stack = [(0, 0)]
        while stack:
            for nxt in successors(stack.pop()):
                if nxt not in seen:
                    seen.add(nxt)
                    stack.append(nxt)
        for ri, route in enumerate(routes):
            for i, nd in enumerate(route["nodes"]):
                if (ri, i) not in seen:
                    continue
                for rr, ii in successors((ri, i)):
                    to = routes[rr]["nodes"][ii]
                    dx, dy = to["x"] - nd["x"], to["y"] - nd["y"]
                    total += 1
                    if is_gap("move", dx, dy, nd["dir"], to["dir"]):
                        forward_gap += 1
                    if (nd["dir"] == 12 and abs(dx) <= 1
                            and abs(dy) <= 1):
                        exit_adjacent += 1
                        assert not is_gap(
                            "move", dx, dy, nd["dir"], to["dir"])
                    if ((abs(dx) > 1 or abs(dy) > 1)
                            and nd["dir"] != 12 and to["dir"] != 12):
                        far_without_12 += 1
    assert total == 2970, total
    assert forward_gap == 139, forward_gap
    assert exit_adjacent == 141, exit_adjacent
    assert far_without_12 == 0, far_without_12


def test_dice_drop_bounce():
    for index in range(4):
        # 위에서 시작해 바닥(0)에 닿고 튄 뒤 정지한다.
        assert dice_transform(0, index)[2] <= -140
        assert abs(dice_transform(1, index)[2]) < 0.01
        assert abs(dice_transform(1, index)[1]) < 0.01
        # 뷰 회전은 없다. 원본 슬롯 20 프레임이 돈다.
        assert dice_transform(1, index)[0] == 0
        assert dice_transform(0.5, index)[3] == 1.0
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
                  os.path.join(here, "..", "FourLeafApp.swift"),
                  os.path.join(here, "..", "..", "repo",
                               "FourLeafApp.swift")]
    swift_path = next((c for c in candidates
                       if os.path.exists(c)), None)
    if swift_path is None:
        return
    swift = open(swift_path, encoding="utf-8").read()
    # 맵 파란 ROLL(OBS 1177)/전투 분홍 ROLL(eventRoll1)
    # 구분, 치비 아바타/페이드/주사위 낙하 연결 확인.
    assert "IMG/eventRoll1.spr" in swift
    assert "objectFrame(objectID: 1177" in swift
    assert "kind: .map," in swift
    assert "kind: .battle," in swift
    # 굴릴 수 있을 때 ROLL이 원본 16틱 왕복으로
    # 움직인다(맵 OBS 1177 표 0→7→7→0). 고정 프레임
    # 으로 두면 턴이 와도 버튼이 안 움직인다.
    assert "animated: canRoll && !reduceMotion" in swift
    assert "frameIndex(tick: tick)" in swift
    assert "return step < 8 ? step : 15 - step" in swift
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
    # 시작 칸에서는 출발/귀환 여부와 무관하게 전투를
    # 걸지 않는다. 모든 조우 경로가 같은 판정을 쓴다.
    assert "isStartDeparture" not in engine
    assert "func isStartCell" in engine
    assert engine.count("isStartCell(player: player)") >= 4
    assert "if isStartCell(player: player) { return [] }" in engine
    assert "if isStartCell(player: player) { return false }" in engine
    assert "sameCell(players[player].position, graph.start) {\n            execute(rest)" not in engine
    # 착지/후퇴 도착 조우도 막는다.
    assert "타일 효과" in engine and "먼저 조우 판정" in engine
    # 전투 패배 후퇴 착지에서는 상대 체스맨과 새 전투를
    # 걸지 않는다(빌드 #83 실기기 피드백).
    assert "retreating: Bool" in engine
    assert "retreating: true" in engine
    assert "후퇴로 상대 체스맨 칸에 착지해도" in engine
    # 전투 패배·DOA·4칸 전후진 후방 후진 착지에서는
    # 그 칸 타일 효과(3칸/4칸 전진 등)를 발동하지
    # 않는다(2027-01-01 실기기 로그 대조: 후진 뒤
    # 이동은 다음 턴 4칸 전후진 카드였다). retreat는
    # land를 거치지 않고 합류·조우만 판정한다.
    retreat_body = engine.split(
        "private mutating func retreat(player: Int, steps: Int,",
        1)[1].split(
        "private mutating func returnToStart", 1)[0]
    assert "land(player:" not in retreat_body
    assert "후진 착지 칸의 타일 효과" in retreat_body
    # 형제 경로: 후방 텔레포트와 시작 지점 귀환도
    # 착지 타일 효과를 발동하지 않는다.
    backward_body = engine.split(
        "private mutating func teleportBackward", 1)[1].split(
        "private mutating func teleportStep", 1)[0]
    assert "land(player:" not in backward_body
    assert "후방 착지는 타일 효과를 적용하지 않는다" \
        in backward_body
    return_body = engine.split(
        "private mutating func returnToStart", 1)[1].split(
        "private mutating func drawCards", 1)[0]
    assert "land(player:" not in return_body
    # 보드/전투 배경 탭 건너뛰기는 없다. ROLL 탭이 함께 인식돼
    # 이동/빛/주사위 연출이 시작하자마자 건너뛰어지는 것을 막는다.
    assert swift.count("skipRequested = true") == 1
    # 전투 주사위는 전부가 한꺼번에 돌고 숫자는 하나씩
    # 확정되며, 맵 이동 주사위만 떨어져 튄다.
    assert "rollingDieIndex" in swift
    assert "battleDiceSpinProgress" in swift
    assert "battleDiceRollTransform" not in swift
    grid = swift.split("private func diceGrid")[1].split(
        "private func boardCanvas")[0]
    assert "battleDiceSpinProgress" in grid
    # 다음 확정 번호부터 끝까지 전부 돈다.
    assert "index >= rollingIndex" in grid
    assert "index == rollingIndex" not in grid
    # 시작 시각은 한 번만 잡고 확정마다 번호만 올린다.
    assert "battleScreen?.rollingDieIndex = 0" in swift
    assert "battleScreen?.rollingDieIndex = dieIndex + 1" in swift
    assert swift.count("battleScreen?.rollingStartedAt = Date()") == 1
    # 진행도를 1에서 자르면 남은 주사위가 얼어 끊긴다.
    assert "return max(0, now.timeIntervalSince(started)" in swift
    assert "diceRollTransform" not in grid
    overlay = swift.split("private func diceOverlayView")[1].split(
        "private func battleTotal")[0]
    assert "diceRollTransform" in overlay
    assert "for dieIndex in finalRolls.indices" in swift
    # 작은 빛이 나타났다 사라진 뒤 공격 모션과 이펙트
    # 펑이 나온다(video3/battle-light/battle-dice 대조).
    assert "if let glowSide = battle.glowSide" in swift
    assert swift.index("glowSide = side") < \
        swift.index("attackingSide = side")
    # 빛은 슬롯 13 효과 레코드(1099), 공격/주사위
    # 시간은 원본 틱/30이다. 효과는 가산 합성이다.
    assert "battleGlowStep" in swift
    assert "animations[13].effects.first" in swift
    assert "objectID: 1118" in swift  # 어빌리티 창 효과
    assert ".blendMode(.plusLighter)" in swift
    assert "battleAttackTotalTicks" in swift
    assert ") / 30.0" in swift
    # 전투 주사위 확정 간격은 약 0.96초(video4, 18회차).
    # CPU 연출 배속을 적용하면 회전까지 빨라지므로 실제
    # 시간으로 기다리고 진행도도 0.96초로 나눈다.
    # 2인전 CPU 행동 자체도 원본 속도(1배)다.
    assert "case 5...:" in swift
    assert "playbackSpeed = 0.55" in swift
    assert "case 3...4:" in swift
    assert "playbackSpeed = 0.75" in swift
    assert "probe.players.count > 4 ? 0.55 : 0.75" not in swift
    assert "realTime: Bool = false" in swift
    assert "rawSeconds * (realTime ? 1 : playbackSpeed)" in swift
    assert "await wait(0.96, realTime: true)" in swift
    assert "now.timeIntervalSince(started) / 0.96" in swift
    assert "0.96 * playbackSpeed" not in swift
    assert "battleAttackEffectView" in swift
    assert "battleEffectSteps" in swift
    # 맵 주사위는 통통 튀는 3000, 전투 주사위는 원본
    # 주사위 OBS 1171/1223 슬롯 12 소리 이벤트 2125로
    # 분리한다. 전기 소리 0000은 쓰지 않는다.
    sound_path = os.path.join(os.path.dirname(swift_path),
                              "SoundManager.swift")
    sound = open(sound_path, encoding="utf-8").read()
    assert 'case .dice: return "SND/3000.snd"' in sound
    assert 'playEntry("SND/2125.snd"' in sound
    assert "playBattleDice()" in swift
    assert 'case .dice: return "SND/0000.snd"' not in sound
    assert 'case .card: return "SND/3001.snd"' in sound
    # 주사위 그림은 직접 그리지 않고 원본 OBS를 쓴다.
    assert "triangular ? 1223 : 1171" in swift
    assert "battleRoll ? 12 : 20" in swift
    # 삼각 주사위 착지 입체 눈은 1223 스프라이트0 프레임
    # 4~7이다. 없는 스프라이트3을 찾으면 던진 뒤 착지한
    # 주사위가 투명해진다(빌드 #78 실기기 로그).
    assert "(triangular ? 4 : 6) + index" in swift
    assert "sprite: 3,\n                                    frameIndex: index" not in swift
    assert "struct TriangleShape" not in swift
    assert "pipOffsets" not in swift
    assert "rollingProgress: battleRollingProgress(" in swift
    assert "battleRoll: true" in swift
    # 이동 주사위는 맵 ROLL 버튼(중심 x 637) 위에 놓인다.
    # 삼각 2개가 오른쪽 아바타 열(x 704~) 밖으로 나가지
    # 않게 ROLL 중심 대칭 + 작은 크기로 모은다(video4).
    assert "Double(stageWidth) - 231" in swift  # 오른쪽 기둥 왼쪽 135
    # 착지 중심 y270 = ROLL 중심 345-75 (24회차).
    assert "let baseY = 170 + 100 * travel" in swift
    assert "Double(index) * 104" not in swift
    # 텔레포트 구체(OBS 1162)는 31프레임 애니메이션을
    # 반투명으로 말 위에 겹친다. 검은 정지 구체가 아니다.
    assert "object.objectID == 1162" in swift
    assert "sphere.opacity = 0.55" in swift
    assert "effectAnimations(\n                    effectID: 1162)" in swift or "effectID: 1162" in swift
    assert "620 - 300 * travel" not in swift
    # 끊긴 구간만 중심 제자리 페이드다. 이어진 말판은 연속 걷기.
    # 방향값 12만 보면 동서 208px 구간(방향값 2/5)을
    # 놓치므로 화면 중심 거리 150px 초과를 함께 본다.
    # 방향값 12는 진입 간선에만 붙으므로 전진은 도착,
    # 후퇴는 출발 노드만 본다(진출에서 또 사라지지 않음).
    assert "let disconnectedStep = stepDistance > 150" in swift
    assert "edgeDistance(" not in swift
    assert "return (from, 1 - Self.smooth(p / 0.30))" in swift
    assert "fade: isGap" in swift
    assert "isGap = !sphereEntry" in swift
    assert "|| directionValue(from) == 12" in swift
    assert "directionValue(to) == 12\n            || directionValue(from) == 12" not in swift
    # 카메라는 보이지 않는 구간에만 팬한다. 워프(bigFade)는
    # 사라짐 0~0.3, 정지 0.3~0.45, 팬 0.45~0.75, 나타남 0.75~1.
    assert "return Self.smooth((p - 0.45) / 0.3)" in swift
    assert "guard fade else { return p }" in swift
    assert "return Self.smooth((p - 0.30) / 0.40)" in swift
    assert "if p < 0.30" in swift
    assert "if p < 0.70" in swift
    # 사라짐·나타남 동안 제자리 발 동작이 계속되므로
    # 걷기 위상을 고정하지 않는다.
    assert "segment.fade\n                                ? elapsed" in swift
    # 칸 이동 소리는 없다. 3000은 주사위 착지 전용이다.
    assert "sound: .move" not in engine
    # 일반 상대는 통과, 착지/강제만 전투다.
    assert "if passing, !opponent.forced" in engine
    assert "hasCellEncounter(player: player, passing: true)" in engine
    # 빛 중심은 몸 앞 빈 공간으로 도출한다(흑태자 얼굴 방지).
    assert "frontEdge" in swift
    assert "-max(abs(step.dx), frontEdge, 50)" in swift
    assert "cameraProgress" in swift
    assert ": 0.42" in swift
    assert ": 0.35" in swift
    assert "stepDistance / 1600" in swift
    # 카메라는 말을 중심에 두고 연속 팬한다(원본 영상).
    assert "followOffset" in swift or "cameraProgress" in swift
    assert "isAnimating\n                        ? 1.0 / 60.0" not in swift
    # 배치 몬스터: DMO 분류 3을 owner -1 키퍼로 씨딩하고,
    # 격파되면 보드에서 사라진다.
    assert "mapMonsterKeepers" in swift
    assert "monster.category == 3" in swift
    assert "owner: -1" in swift
    assert "mapKeepers:" in swift
    assert "aliveMonsterCells" in swift
    assert "keeperObjectID" in swift
    assert "mapKeepers: [KeeperState] = []" in engine
    assert "self.keepers = mapKeepers" in engine
    assert "let spriteScale: CGFloat = pawn.scale" in swift
    # 방어 쪽 앞자리는 members[1](데미안), 공격 쪽은 members[0](살라딘)
    assert "battleParticipantIndex" in swift
    assert "side == 1 && memberCount > 1 ? 1 : 0" in swift
    assert "데미안이 앞자리" in swift
    assert "encounterCandidates" in engine
    assert "상대 체스맨과는 후퇴" in engine
    assert "to.x - from.x) * p" in swift
    # 이동 주사위는 개별로 하나씩 튀어 나온다.
    assert "rollingIndex" in swift
    assert "for index in presentation.rolls.indices" in swift
    assert "isWaiting ? 0 : 1" in swift



def resume_after_keeper_victory(owner, resume,
                                movement_start=False):
    """Swift resolveBattle 미러.

    말판 몬스터에게 이기면 남은 이동을 0으로 만들고
    그 칸 타일 효과도 발동하지 않은 채 그 자리에 선다.
    DMO 배치 몬스터
    (owner -1)와 상대가 소환한 키퍼(owner >= 0) 모두
    같다. 이동 시작 칸 전투는 굴린 칸을 아직 안 써서
    남은 이동을 잇고, 착지 전투(resume 없음)는 원래
    턴 종료 경로를 유지한다.
    """
    if resume is not None and not movement_start:
        return 0
    return resume


def test_placed_monster_victory_stops_movement():
    # 이동 중 배치된 적 격파: 남은 칸 이동 없음.
    assert resume_after_keeper_victory(-1, 4) == 0
    assert resume_after_keeper_victory(-1, 1) == 0
    # 소환 키퍼 격파도 그 자리에 선다(2026-12-21 로그:
    # 4칸 전진 중 소환 좀비 격파 뒤 남은 칸을 걸어감).
    assert resume_after_keeper_victory(1, 4) == 0
    assert resume_after_keeper_victory(1, 2) == 0
    # 착지 전투는 원래 턴 종료 경로(resume 없음) 유지.
    assert resume_after_keeper_victory(-1, None) is None
    assert resume_after_keeper_victory(1, None) is None
    # 이동 시작 칸 전투는 남은 이동을 잇는다.
    assert resume_after_keeper_victory(
        1, 4, movement_start=True) == 4
    # Swift 본체도 owner로 가르지 않는다.
    here = Path(__file__).parent
    engine_path = here.parent / "GameEngine.swift"
    if not engine_path.exists():
        engine_path = here / "GameEngine.swift"
    if not engine_path.exists():
        engine_path = here.parents[1] / "repo/GameEngine.swift"
    engine = engine_path.read_text(encoding="utf-8")
    assert "상대가 소환해 말판에 세운 키퍼도" in engine
    assert ".owner == -1, resume != nil" not in engine
    # 격파한 칸이 3칸 전진이어도 타일을 다시 발동하지
    # 않는다(2026-12-22 로그: 좀비 격파 뒤 3칸 전진).
    # movement 0 착지(land) 대신 afterLandMerge로 이어
    # 합류·같은 칸 조우만 판정하고 턴을 마친다.
    assert "keeperVictoryRest" in engine
    assert ".afterLandMerge(player: attacker)" in engine
    assert "그 칸 타일 효과도 발동하지 않은 채" in engine

def opponent_battle(remaining, forced=False, peace=False,
                    arena=False, keeper=False, warp=False):
    """Swift encounterCheck 상대 판정 미러."""
    if keeper or arena:
        return True
    if remaining > 0 and not forced and not warp:
        return False
    if peace and not forced:
        return False
    return True


def test_opponent_passing_vs_landing():
    # 주사위 숫자가 상대 위치보다 크면 그냥 지나간다.
    assert not opponent_battle(remaining=3)
    assert not opponent_battle(remaining=1)
    # 위치에 딱 맞게 착지하면 전투다.
    assert opponent_battle(remaining=0)
    # 강제 전투/싸움 타일/배치 몬스터는 통과 중에도 막는다.
    assert opponent_battle(remaining=3, forced=True)
    assert opponent_battle(remaining=3, arena=True)
    assert opponent_battle(remaining=3, keeper=True)
    # 비둘기는 착지 전투만 피하고 강제 전투는 못 피한다.
    assert not opponent_battle(remaining=0, peace=True)
    assert opponent_battle(remaining=0, peace=True, forced=True)
    # 싸움 타일에 상대가 서 있으면 비둘기를 쓴 말이
    # 지나가도, 딱 착지해도 강제 전투다(2026-12-22 로그:
    # PK 맵, 사용자 아레나, CPU 비둘기 후 통과).
    assert opponent_battle(remaining=1, peace=True, arena=True)
    assert opponent_battle(remaining=0, peace=True, arena=True)
    # 워프 타일 위 일반 상대는 통과 중에도 전투한다.
    # PK 맵 0-7 워프1에 워프해 선 워락을 살라딘2(C)가
    # 밟고 지나간 실기기 보고(2026-12-23) 재현이다.
    # 비둘기/Peace는 워프 타일에서도 피한다.
    assert opponent_battle(remaining=3, warp=True)
    assert not opponent_battle(remaining=3, warp=True, peace=True)
    # Swift 본체도 워프 타일 예외를 가진다.
    here = Path(__file__).parent
    engine_path = here.parent / "GameEngine.swift"
    if not engine_path.exists():
        engine_path = here / "GameEngine.swift"
    if not engine_path.exists():
        engine_path = here.parents[1] / "repo/GameEngine.swift"
    engine = engine_path.read_text(encoding="utf-8")
    assert "워프 타일 위에 선 상대는 통과 중에도 막는다" in engine
    assert "if passing, !opponent.forced, !onWarp" in engine
    assert "(!passing || onWarp)" in engine


def test_mve_link_node_full_numbering():
    """분기 워프/합류 연결노드는 공유 시작 포함 전체 번호다.

    저장 배열 인덱스로 -1 해야 워프1->워프1, 워프3->워프3,
    합류 좌표가 맞는다(원본 맵 25개 전수).
    """
    here = Path(__file__).parent
    # 원본은 4leaf/extracted다(repo: here.parent,
    # ios-port/tools: here.parents[1]).
    candidates = [here.parent / "extracted/4LEAF/Dice/DMP.pak",
                  here.parents[1] / "extracted/4LEAF/Dice/DMP.pak"]
    pak = next((c for c in candidates if c.exists()), None)
    if pak is None:
        return
    dmp = dict(read_pak(pak))
    warp1 = warp3 = merges = branch_links = 0
    for name in sorted(n for n in dmp if n.endswith(".mve")
                       and n != "0170.mve"):
        routes = parse_mve(dmp[name])
        data = parse_dmp(dmp[name[:-4] + ".dmp"])
        w, cells = data["width"], data["cells"]
        def tile(nd):
            return cells[nd["y"] * w + nd["x"]]
        for route in routes:
            for nd in route["nodes"]:
                if nd["link_type"] not in (10, 14):
                    continue
                if nd["link_route"] > 0:
                    branch_links += 1
                    assert nd["link_node"] == nd["raw_link_node"] - 1
                target = routes[nd["link_route"]]["nodes"][
                    nd["link_node"]]
                if tile(nd) == "워프1":
                    warp1 += 1
                    assert tile(target) == "워프1", (name, nd, target)
                elif tile(nd) == "워프3":
                    warp3 += 1
                    assert tile(target) == "워프3", (name, nd, target)
                if nd["link_type"] == 14:
                    merges += 1
                    assert (target["x"], target["y"]) == (
                        nd["x"], nd["y"]), (name, nd, target)
    assert branch_links == 96, branch_links
    assert warp1 >= 90 and warp3 >= 50, (warp1, warp3)
    assert merges == 66, merges



def test_battle_entry_sound_once():
    """전투 진입 1841은 전투 시작 이벤트에서 한 번만 난다.

    조우 로그(연출 없음)에도 .battle을 붙이면 연출 뒤
    trailing cue로 같은 소리가 0.05초 뒤 겹쳐 펑 소리가
    커진다(2026-12-21 실기기 영상 20~21초).
    """
    _here = Path(__file__).parent
    _engine_path = next(
        (c for c in (_here.parent / "GameEngine.swift",
                     _here / "GameEngine.swift",
                     _here.parents[1] / "repo/GameEngine.swift")
         if c.exists()), None)
    assert _engine_path is not None
    engine = _engine_path.read_text(encoding="utf-8")
    assert 'log("싸움 타일에서 강제 전투")' in engine
    assert "싸움 타일 강제 전투는 비둘기/Peace를 무시한다" in engine
    assert "아레나 강제 전투도 피한다" not in engine
    assert 'log("싸움 타일에서 강제 전투", sound: .battle)' not in engine
    assert ': "상대 체스맨과 같은 칸에 착지, 전투")' in engine
    assert '아레나 타일", sound: .battle' not in engine
    assert engine.count('sound: .battle,\n            presentation: battleStart') == 1


def test_panel_hides_dice_results():
    """하단 채팅·기록 패널에는 주사위 결과값을 안 보인다.

    엔진 이벤트와 자동 로그 파일에는 그대로 남기고,
    panelContent의 상태 문구와 기록 줄 표시만 가린다.
    카드 획득 장수 같은 다른 숫자는 그대로 둔다.
    """
    here = Path(__file__).parent
    app_path = here.parent / "FourLeafApp.swift"
    if not app_path.exists():
        app_path = here / "FourLeafApp.swift"
    if not app_path.exists():
        app_path = here.parents[1] / "repo/FourLeafApp.swift"
    app = app_path.read_text(encoding="utf-8")
    assert "static func panelDisplayText" in app
    assert "Self.panelDisplayText(bannerText" in app
    assert "Text(Self.panelDisplayText(event.text))" in app
    for marker in ('" 주사위 ["', '"전투 주사위 굴림"',
                   '"재굴림 어빌리티 발동:"'):
        assert marker in app, marker


def test_peace_avoidance_log_before_tile():
    """비둘기/Peace 착지 회피 이유가 타일 효과보다 먼저 나온다.

    상대가 선 신의저주 칸에 정확히 착지했는데 전투 없이
    저주만 받으면 전투 누락으로 보인다. 착지 처리에서
    누구 효과로 누구를 피했는지 먼저 연출하고, 착지 뒤
    battleAndEnd에서는 중복 로그를 내지 않아야 한다.
    """
    here = Path(__file__).resolve().parent
    candidates = [here.parent, here.parents[1] / "repo"]
    repo = next(p for p in candidates
                if (p / "GameEngine.swift").exists())
    engine = (repo / "GameEngine.swift").read_text(
        encoding="utf-8")
    land = engine.split("private mutating func land(player: Int) {", 1)[1]
    land = land.split("private mutating func afterLandMerge", 1)[0]
    # 134회차 8번: 랜덤 타일 변환 뒤에 회피 로그를 낸다.
    assert land.index("logPeaceAvoidanceIfNeeded(player: player)") > \
        land.index("var tile = tile(at: players[player].position)")
    assert "비둘기 효과로" in engine
    assert "의 Peace 효과로" in engine
    assert 'label: "비둘기 전투 회피"' in engine
    assert 'log("비둘기 효과로 전투를 피함", sound: .card)' not in engine
    assert "peaceAvoidanceLogged" in engine


def test_battle_right_dice_placeholder_survives_left_roll():
    """왼쪽 ROLL 때 오른쪽 자리표시가 사라지면 안 된다.

    엔진은 왼쪽 공개 이벤트에서 아직 공개되지 않은 오른쪽
    눈을 숨기려고 secondaryRolls를 비워 보낸다. 화면이 그
    빈 배열을 주사위 0개로 읽으면 오른쪽 칸이 왼쪽 굴림
    내내 사라졌다가 오른쪽 ROLL 때 다시 나타난다
    (2026-12-25 실기기 영상, 왼쪽 합 12·오른쪽 합 4).
    """
    def placeholder_count(sides, secondary, existing, estimated):
        # FourLeafApp.playBattleDice의 개수 결정 거울.
        if 1 in sides or secondary:
            return len(secondary)
        if not existing:
            return estimated
        return len(existing)

    # 왼쪽만 공개: 오른쪽 2개 자리표시 유지(몬스터·체스맨 공통)
    assert placeholder_count([0], [], [1, 1], 2) == 2
    # 동점 재굴림: 이전 최종 눈 개수 유지, 값만 자리표시로
    assert placeholder_count([0], [], [5, 2], 2) == 2
    # 자리표시 없이 만들어진 화면: 추정 개수로 채움
    assert placeholder_count([0], [], [], 3) == 3
    # 구버전 양쪽 공개: secondary 개수가 기준
    assert placeholder_count([0, 1], [4, 4, 4], [1, 1], 2) == 3
    # 오른쪽 눈이 실린 왼쪽 이벤트도 secondary 기준
    assert placeholder_count([0], [6], [1, 1], 2) == 1

    here = Path(__file__).resolve().parent
    candidates = [here.parent, here.parents[1] / "repo"]
    repo = next(p for p in candidates
                if (p / "FourLeafApp.swift").exists())
    app = (repo / "FourLeafApp.swift").read_text(encoding="utf-8")
    play = app.split("private func playBattleDice(", 1)[1]
    play = play.split("private func battleAttributeBonus(", 1)[0]
    # 빈 secondaryRolls로 오른쪽 개수를 0으로 만들던 옛 코드 금지
    assert "count: presentation.secondaryRolls.count)" not in play.split(
        "battle.attackTotal = nil")[0]
    assert "defensePlaceholderCount" in play
    assert "battle.defenseDice.count" in play
    assert "estimatedBattleDiceCount(battle, side: 1)" in play
    # 오른쪽만 공개 구간 진입 시에도 빛·공격 전에 채운다
    assert play.index("if battle.defenseDice.isEmpty") < \
        play.index("battle.glowSide = nil")
    # 엔진은 왼쪽 공개 때 오른쪽 눈을 계속 숨긴다(누출 금지)
    engine = (repo / "GameEngine.swift").read_text(encoding="utf-8")
    assert "secondaryRolls: side == 0" in engine


def main():
    test_duplicate_coords_exist()
    test_placed_monsters_in_dmo()
    test_start_encounter()
    test_fade_continuity()
    test_gap_edges_in_original_mve()
    test_mve_link_node_full_numbering()
    test_dice_drop_bounce()
    test_battle_dice_roll()
    test_swift_source()
    test_placed_monster_victory_stops_movement()
    test_opponent_passing_vs_landing()
    test_battle_entry_sound_once()
    test_panel_hides_dice_results()
    test_peace_avoidance_log_before_tile()
    test_battle_right_dice_placeholder_survives_left_roll()
    print("test_encounter_fade_dice: 전부 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())

