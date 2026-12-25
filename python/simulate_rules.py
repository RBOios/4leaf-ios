#!/usr/bin/env python3
"""이동 규칙 다인전 시뮬레이션.

MVE 경로 그래프 위에서 주사위 이동, 분기 선택(목표에 가까운 쪽),
워프 착지, 전진 타일, 감옥, 상대 체스맨 착지 전투
(주사위 숫자가 상대 위치보다 크면 그냥 지나가고 딱 맞게
착지할 때만 전투, 패배 시 후진/시작 귀환),
목표 도달을 흉내 내어 맵 25개 x 인원수(2/4/8명)에서 게임이
끝나지 않고 막히는 경우가 없는지 검증한다.
게임 데이터 자체는 포함하지 않는다.
"""
import argparse
import random
import sys
from collections import deque
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from dice_parse import parse_dmp, parse_maplist, parse_mve, read_pak  # noqa: E402


def build_graph(dmp, routes):
    w, cells = dmp["width"], dmp["cells"]
    tiles = {}
    h = dmp["height"]
    assert len(cells) == w * h, (len(cells), w, h)
    for ri, route in enumerate(routes):
        for i, nd in enumerate(route["nodes"]):
            # 지도 밖 좌표를 다음 행으로 감아 읽지 않는다
            # (102회차).
            assert 0 <= nd["x"] < w and 0 <= nd["y"] < h, nd
            tiles[(ri, i)] = cells[nd["y"] * w + nd["x"]]
    return tiles


def successors(routes, ref):
    """한 칸 이동으로 갈 수 있는 다음 노드들. 분기면 2개."""
    ri, i = ref
    nodes = routes[ri]["nodes"]
    nd = nodes[i]
    # 연결 대상이 실제 노드일 때만 후계자로 낸다. 빈
    # 분기/범위 밖 연결이 없는 노드로 이동하지 않게
    # 한다(71회차).
    def valid(ref):
        return 0 <= ref[0] < len(routes) \
            and 0 <= ref[1] < len(routes[ref[0]]["nodes"])
    def same_coord(ref):
        other = routes[ref[0]]["nodes"][ref[1]]
        return (other["x"], other["y"]) == (nd["x"], nd["y"])

    if nd["link_type"] == 11:
        out = []
        if i + 1 < len(nodes):
            out.append((ri, i + 1))
        branch = (nd["link_route"], 0)
        if valid(branch):
            out.append(branch)
            # 같은 좌표면 한 칸을 더 쓰지 않고 그 다음
            # 노드까지 갈 수 있다(101회차).
            if same_coord(branch):
                out.extend(successors(routes, branch))
        return list(dict.fromkeys(out))
    out = []
    if i + 1 < len(nodes):
        out.append((ri, i + 1))
    if nd["link_type"] == 14:
        # 경로 중간 합류도 후계자다(103회차).
        target = (nd["link_route"], nd["link_node"])
        if valid(target):
            out.append(target)
            if same_coord(target):
                out.extend(successors(routes, target))
    return list(dict.fromkeys(out))


def warp_target(routes, ref):
    """워프(link 10) 착지 도착 노드. 없으면 None."""
    ri, i = ref
    if not (0 <= ri < len(routes)
            and 0 <= i < len(routes[ri]["nodes"])):
        return None
    nd = routes[ri]["nodes"][i]
    if nd["link_type"] != 10:
        return None
    target = (nd["link_route"], nd["link_node"])
    if 0 <= target[0] < len(routes) \
            and 0 <= target[1] < len(routes[target[0]]["nodes"]):
        return target
    return None


def goal_distances(routes, tiles):
    goals = [ref for ref, t in tiles.items() if t == "종료"]
    reverse = {}
    warp_reverse = {}
    for ri, route in enumerate(routes):
        for i in range(len(route["nodes"])):
            for nxt in successors(routes, (ri, i)):
                reverse.setdefault(nxt, []).append((ri, i))
            # 워프는 착지하면 비용 없이 도착 칸으로 간다.
            # 거리 계산에 0비용 간선으로 넣는다(81회차).
            target = warp_target(routes, (ri, i))
            if target is not None:
                warp_reverse.setdefault(target, []).append((ri, i))
            # 전진 타일 착지는 비용 없이 3/4칸 앞까지
            # 간다(108회차).
            tile = tiles.get((ri, i))
            if tile in ("3칸전진", "4칸전진"):
                steps = 3 if tile == "3칸전진" else 4
                frontier = {(ri, i)}
                landings = set()
                for _ in range(steps):
                    frontier = {
                        nxt for ref in frontier
                        for nxt in successors(routes, ref)}
                    if not frontier:
                        break
                    # 전진 도중 종료에 닿으면 거기서 끝난다.
                    landings |= frontier
                for landing in landings:
                    warp_reverse.setdefault(
                        landing, []).append((ri, i))
    # 0-1 BFS는 방문한 노드도 더 짧은 경로가 오면 다시
    # 완화해야 한다(89회차). 예전에는 먼저 방문한 값이
    # 고정돼 뒤에 오는 워프 간선이 거리를 줄이지 못해
    # 원본 5개 맵 38노드가 실제보다 1 크게 계산됐다.
    dist = {g: 0 for g in goals}
    queue = deque(goals)
    while queue:
        cur = queue.popleft()
        for prev in warp_reverse.get(cur, []):
            if dist[cur] < dist.get(prev, 10 ** 9):
                dist[prev] = dist[cur]
                queue.appendleft(prev)
        for prev in reverse.get(cur, []):
            if dist[cur] + 1 < dist.get(prev, 10 ** 9):
                dist[prev] = dist[cur] + 1
                queue.append(prev)
    return dist


def coord(routes, ref):
    nd = routes[ref[0]]["nodes"][ref[1]]
    return nd["x"], nd["y"]


def simulate_game(tiles, routes, dist, rng, player_count,
                  max_rounds=10000):
    """player_count명이 번갈아 이동한다. 먼저 종료에 닿으면 끝난다.

    반환: (라운드 수, 승자) 또는 막힘/상한 초과 시 None.
    """
    positions = [(0, 0)] * player_count
    histories = [[(0, 0)] for _ in range(player_count)]
    jailed = [0] * player_count
    move_dice = [rng.choice((1, 2)) for _ in range(player_count)]

    def retreat(player, steps):
        hist = histories[player]
        for _ in range(steps):
            if len(hist) <= 1:
                break
            hist.pop()
        positions[player] = hist[-1]

    for round_no in range(1, max_rounds + 1):
        for player in range(player_count):
            if jailed[player] > 0:
                jailed[player] -= 1
                if rng.randint(1, 6) == rng.randint(1, 6):
                    jailed[player] = 0
                else:
                    continue
            steps = (rng.randint(1, 6) if move_dice[player] == 1
                     else rng.randint(1, 4) + rng.randint(1, 4))
            while steps > 0:
                options = successors(routes, positions[player])
                if not options:
                    return None  # 막힘
                positions[player] = min(
                    options, key=lambda r: dist.get(r, 10 ** 9))
                histories[player].append(positions[player])
                steps -= 1
                if tiles[positions[player]] == "종료":
                    return round_no, player
                # 상대 체스맨은 주사위 숫자가 상대 위치보다
                # 크면 그냥 지나가고, 위치에 딱 맞게 착지할
                # 경우에만 전투다. 배치 몬스터는 이 흉내에 없다.
                # 워프 착지 뒤 도착 칸의 전투·감옥·전진도
                # 이어서 처리한다(81회차). 워프 쌍 재발동은
                # 막아 왕복하지 않는다.
                lost = False
                warped = False
                battle_attempts = 0
                while steps == 0:
                    # 같은 말판 판정은 좌표 기준이다. 합류
                    # 지점처럼 경로가 달라도 같은 칸이면 전투한다.
                    opponents = [q for q in range(player_count)
                                 if q != player
                                 and coord(routes, positions[q])
                                 == coord(routes, positions[player])]
                    if not opponents:
                        break
                    battle_attempts += 1
                    if battle_attempts > 100:
                        # 후퇴 불가로 같은 칸 전투가 무한
                        # 반복되지 않게 끊는다(106회차).
                        break
                    while True:
                        attack = sum(rng.randint(1, 6)
                                     for _ in range(rng.randint(1, 4)))
                        defense = sum(rng.randint(1, 6)
                                      for _ in range(rng.randint(1, 4)))
                        if attack != defense:
                            break
                    diff = abs(attack - defense)
                    loser = opponents[0] if attack > defense else player
                    if diff >= 7:
                        positions[loser] = (0, 0)
                        histories[loser] = [(0, 0)]
                    else:
                        retreat(loser, diff)
                    if loser == player:
                        lost = True
                        break
                if lost:
                    break
                # steps가 0인 동안 착지 효과를 연쇄 처리한다.
                while steps == 0:
                    tile = tiles[positions[player]]
                    nd = routes[positions[player][0]][
                        "nodes"][positions[player][1]]
                    if nd["link_type"] == 10 and not warped:
                        target = warp_target(
                            routes, positions[player])
                        if target is None:
                            break
                        warped = True
                        positions[player] = target
                        histories[player].append(positions[player])
                        if tiles[positions[player]] == "종료":
                            return round_no, player
                        # 도착 칸 전투를 먼저 본다.
                        opponents = [
                            q for q in range(player_count)
                            if q != player
                            and coord(routes, positions[q])
                            == coord(routes, positions[player])]
                        # 워프 도착 칸 상대가 여럿이면 차례로
                        # 전부 싸운다(130·133회차).
                        battle_attempts = 0
                        while opponents and not lost:
                            battle_attempts += 1
                            if battle_attempts > 100:
                                break
                            battle_rounds = 0
                            while True:
                                battle_rounds += 1
                                if battle_rounds > 100:
                                    break
                                attack = sum(
                                    rng.randint(1, 6)
                                    for _ in range(
                                        rng.randint(1, 4)))
                                defense = sum(
                                    rng.randint(1, 6)
                                    for _ in range(
                                        rng.randint(1, 4)))
                                if attack != defense:
                                    break
                            diff = abs(attack - defense)
                            loser = (opponents[0]
                                     if attack > defense
                                     else player)
                            if diff >= 7:
                                positions[loser] = (0, 0)
                                histories[loser] = [(0, 0)]
                            else:
                                retreat(loser, diff)
                            if loser == player:
                                lost = True
                                break
                            opponents = [
                                q for q in range(player_count)
                                if q != player
                                and coord(routes, positions[q])
                                == coord(
                                    routes, positions[player])]
                        if lost:
                            break
                        continue
                    elif tile == "3칸전진":
                        steps = 3
                    elif tile == "4칸전진":
                        steps = 4
                    elif tile == "감옥":
                        jailed[player] = 3
                    break
                if lost:
                    break
    return None


def _default_dice_dir():
    candidates = [
        Path(__file__).parent.parent / "extracted/4LEAF/Dice",
        Path(__file__).parents[2] / "extracted/4LEAF/Dice",
        Path.home() / "workspace/games/4leaf/extracted/4LEAF/Dice",
    ]
    for candidate in candidates:
        if (candidate / "MapList.d1").is_file():
            return candidate
    return None


def main(argv=None):
    # 여분 인자와 --help를 argparse가 처리한다(104회차).
    parser = argparse.ArgumentParser(
        description="이동 규칙 다인전 시뮬레이션")
    parser.add_argument("dice_dir", nargs="?",
                        help="extracted/4LEAF/Dice 폴더 "
                             "(판수만 숫자로 줘도 됨)")
    parser.add_argument("games", nargs="?", type=int,
                        default=200, help="맵·인원별 판수")
    args = parser.parse_args(argv)
    games = args.games
    # 판수만으로 실행하면(simulate_rules.py 10) 숫자를
    # dice_dir로 해석해 죽던 것을 판수로 받는다
    # (174회차 11번).
    if args.dice_dir and args.dice_dir.isdigit() \
            and games == 200:
        games = int(args.dice_dir)
        args.dice_dir = None
    if args.dice_dir:
        dice = Path(args.dice_dir)
    else:
        dice = _default_dice_dir()
        if dice is None:
            parser.error(
                "Dice 폴더를 찾지 못했다. "
                "extracted/4LEAF/Dice 경로를 인자로 줄 것")
    if not (dice / "MapList.d1").is_file() \
            or not (dice / "DMP.pak").is_file():
        parser.error(
            f"Dice 폴더에 MapList.d1/DMP.pak이 없음: {dice}")
    # 게임 수 0 이하는 "실패: 0"으로 성공 종료하지 않는다
    # (60회차).
    assert games > 0, f"게임 수는 1 이상이어야 함: {games}"
    # 판수 상한(129회차). 맵 25개x인원 3조합을 전부
    # 돌리므로 거대 입력은 사실상 끝나지 않는다.
    assert games <= 5000, f"게임 수 상한 5000: {games}"
    maps = parse_maplist((dice / "MapList.d1").read_bytes())
    pak = read_pak(dice / "DMP.pak")
    failures = 0
    for info in maps:
        mid = f"{info['id']:04d}"
        dmp = parse_dmp(pak[mid + ".dmp"])
        routes = parse_mve(pak[mid + ".mve"])
        tiles = build_graph(dmp, routes)
        dist = goal_distances(routes, tiles)
        line = [f"{mid} {info['name']}:"]
        for player_count in (2, 4, 8):
            rounds = []
            for seed in range(games):
                # 맵마다 다른 시드 열을 쓴다(127회차).
                rng = random.Random(
                    seed * 1_000_000 + info["id"] * 10
                    + player_count)
                result = simulate_game(
                    tiles, routes, dist, rng, player_count)
                if result is None:
                    failures += 1
                    print(f"{mid} {player_count}명 seed={seed} 막힘")
                else:
                    rounds.append(result[0])
            line.append(
                f"{player_count}명 {len(rounds)}/{games}판 완주"
                f"(평균 {sum(rounds)/max(1,len(rounds)):.1f}라운드,"
                f" 최대 {max(rounds) if rounds else 0})")
        print(" ".join(line))
    print("실패:", failures)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
