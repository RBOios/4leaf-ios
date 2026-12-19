#!/usr/bin/env python3
"""규칙 엔진 1단계 이동 규칙 시뮬레이션.

MVE 경로 그래프 위에서 주사위 이동, 분기 선택(목표에 가까운 쪽),
워프 착지, 전진 타일, 감옥, 목표 도달을 흉내 내어 맵 25개 전부
게임이 끝나지 않고 막히는 경우가 없는지 검증한다.
게임 데이터 자체는 포함하지 않는다.
"""
import random
import sys
from collections import deque
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from dice_parse import parse_dmp, parse_maplist, parse_mve, read_pak  # noqa: E402


def build_graph(dmp, routes):
    w, cells = dmp["width"], dmp["cells"]
    tiles = {}
    for ri, route in enumerate(routes):
        for i, nd in enumerate(route["nodes"]):
            tiles[(ri, i)] = cells[nd["y"] * w + nd["x"]]
    return tiles


def successors(routes, ref):
    """한 칸 이동으로 갈 수 있는 다음 노드들. 분기면 2개."""
    ri, i = ref
    nodes = routes[ri]["nodes"]
    nd = nodes[i]
    if nd["link_type"] == 11:
        out = []
        if i + 1 < len(nodes):
            out.append((ri, i + 1))
        out.append((nd["link_route"], 0))
        return out
    if i + 1 < len(nodes):
        return [(ri, i + 1)]
    if nd["link_type"] == 14:
        return [(nd["link_route"], nd["link_node"])]
    return []


def goal_distances(routes, tiles):
    goals = [ref for ref, t in tiles.items() if t == "종료"]
    reverse = {}
    for ri, route in enumerate(routes):
        for i in range(len(route["nodes"])):
            for nxt in successors(routes, (ri, i)):
                reverse.setdefault(nxt, []).append((ri, i))
    dist = {g: 0 for g in goals}
    queue = deque(goals)
    while queue:
        cur = queue.popleft()
        for prev in reverse.get(cur, []):
            if prev not in dist:
                dist[prev] = dist[cur] + 1
                queue.append(prev)
    return dist


def simulate_one(dmp, routes, rng, move_dice=1, max_turns=10000):
    tiles = build_graph(dmp, routes)
    dist = goal_distances(routes, tiles)
    pos = (0, 0)
    jailed = 0
    for turn in range(1, max_turns + 1):
        if jailed > 0:
            jailed -= 1
            if rng.randint(1, 6) == rng.randint(1, 6):
                jailed = 0
            else:
                continue
        steps = (rng.randint(1, 6) if move_dice == 1
                 else rng.randint(1, 4) + rng.randint(1, 4))
        while steps > 0:
            options = successors(routes, pos)
            if not options:
                return None  # 막힘
            pos = min(options, key=lambda r: dist.get(r, 10 ** 9))
            steps -= 1
            if tiles[pos] == "종료":
                return turn
            if steps == 0:
                # 착지 효과
                tile = tiles[pos]
                nd = routes[pos[0]]["nodes"][pos[1]]
                if nd["link_type"] == 10:
                    pos = (nd["link_route"], nd["link_node"])
                    if tiles[pos] == "종료":
                        return turn
                elif tile == "3칸전진":
                    steps = 3
                elif tile == "4칸전진":
                    steps = 4
                elif tile == "감옥":
                    jailed = 3
    return None


def main():
    dice = Path(sys.argv[1] if len(sys.argv) > 1
                else Path(__file__).parents[2] / "extracted/4LEAF/Dice")
    maps = parse_maplist((dice / "MapList.d1").read_bytes())
    pak = read_pak(dice / "DMP.pak")
    failures = 0
    for info in maps:
        mid = f"{info['id']:04d}"
        dmp = parse_dmp(pak[mid + ".dmp"])
        routes = parse_mve(pak[mid + ".mve"])
        turns = []
        for seed in range(200):
            for move_dice in (1, 2):
                result = simulate_one(dmp, routes, random.Random(seed * 10 + move_dice),
                                      move_dice)
                if result is None:
                    failures += 1
                    print(f"{mid} {info['name']}: seed={seed} dice={move_dice} 막힘")
                else:
                    turns.append(result)
        print(f"{mid} {info['name']}: 400판 완주, 평균 {sum(turns)/len(turns):.1f}턴, "
              f"최대 {max(turns)}턴")
    print("실패:", failures)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
