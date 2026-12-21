#!/usr/bin/env python3
"""4LEAF Dice(주사위의 잔영) 데이터 파서.

게임 데이터 자체는 포함하지 않는다. extracted/4LEAF/Dice 폴더를 인자로 받아
MapList.d1, DMP/DMO/MVE, CHR, ABL, CRD, TIS를 해석하고 JSON으로 출력한다.
포맷 상세와 확정/추정 구분은 ../DICE_DATA.md 참고.
"""
import argparse
import json
import struct
import sys
from pathlib import Path


def read_pak(path: Path):
    raw = path.read_bytes()
    count = struct.unpack("<I", bytes(b ^ 0xFF for b in raw[:4]))[0]
    header_end = 4 + count * 28
    header = bytes(b ^ 0xFF for b in raw[:header_end])
    entries = {}
    for i in range(count):
        off = 4 + i * 28
        name = header[off:off + 20].split(b"\0")[0].decode("cp949", "replace")
        start, end = struct.unpack_from("<II", header, off + 20)
        assert name not in entries, f"중복 항목: {name}"
        entries[name] = raw[header_end + start:header_end + end + 1]
    return entries


def cstr(buf: bytes) -> str:
    return buf.split(b"\0")[0].decode("cp949", "replace")


def parse_maplist(data: bytes):
    """레코드 1048바이트 x N + 말미 u32 N.
    u32 맵ID, u32 분류(0/1/2), char[16] 이름, char[256] 설명 x4 (CP949, NUL 종료,
    뒤쪽은 0xCC 패딩과 이전 문자열 잔재)."""
    count = struct.unpack_from("<I", data, len(data) - 4)[0]
    assert len(data) == count * 1048 + 4, len(data)
    maps = []
    for i in range(count):
        rec = data[i * 1048:(i + 1) * 1048]
        map_id, category = struct.unpack_from("<II", rec)
        maps.append({
            "id": map_id,
            "category": category,
            "name": cstr(rec[8:24]),
            "description": [cstr(rec[24 + j * 256:24 + (j + 1) * 256]) for j in range(4)],
        })
    return maps


def parse_dmp(data: bytes):
    """u32 W, u32 H, 264바이트 헤더(작성자/날짜/버전 문자열 포함),
    u32 타일종류수 N, N x 128바이트 타일표(+4 char[16] .tis 파일명,
    +68 char[16] 한국어 타일 이름), u32 1개, W*H x char[16] 격자(타일 이름, 빈 셀은 0)."""
    w, h = struct.unpack_from("<II", data)
    n = struct.unpack_from("<I", data, 272)[0]
    tiles = []
    for i in range(n):
        rec = data[272 + i * 128:272 + (i + 1) * 128]
        tiles.append({"file": cstr(rec[4:20]), "name": cstr(rec[68:84])})
    grid_off = 272 + n * 128 + 4
    assert len(data) == grid_off + w * h * 16, (len(data), grid_off, w, h)
    cells = [cstr(data[grid_off + i * 16:grid_off + (i + 1) * 16]) for i in range(w * h)]
    return {"width": w, "height": h, "tiles": tiles, "cells": cells}


def parse_dmo(data: bytes):
    """u32 개수 + 16바이트 레코드(i32 x, y, 오브젝트ID, 보조값)."""
    count = struct.unpack_from("<I", data)[0]
    assert len(data) == 4 + count * 16
    return [dict(zip(("x", "y", "object_id", "value"),
                      struct.unpack_from("<iiii", data, 4 + i * 16)))
            for i in range(count)]


def parse_mve(data: bytes):
    """이동 경로. u32 경로수 A, u32 0, u32 본경로 노드수 C, 본경로 노드 C개.
    이후 분기 경로 (A-1)개: 8 x u32 헤더(경로ID, 시작노드 포함 총수, ?, 시작x, 시작y,
    15, 0, 본경로 시작 노드 인덱스) + (총수-1)개 노드.
    노드 24바이트: u32 방향(0-5, 12, 13=시작), x, y, 연결종류, 연결경로, 연결노드.
    연결종류 0=없음, 10=워프(연결경로/노드로 이동), 11=분기 선택(연결경로 첫 노드),
    12=미확정(더미 타일), 14=분기 합류(연결경로/노드로 이동)."""
    ints = struct.unpack("<%dI" % (len(data) // 4), data)
    route_count, _zero, main_count = ints[:3]
    pos = 3

    def take_nodes(count):
        nonlocal pos
        nodes = []
        for _ in range(count):
            d, x, y, link_type, link_route, link_node = ints[pos:pos + 6]
            pos += 6
            # 분기 경로는 공유 시작 노드를 빼고 저장되지만
            # 워프(10)/합류(14) 연결노드는 공유 시작 포함
            # 전체 번호라 저장 배열 인덱스로 -1 한다.
            stored_link_node = (link_node - 1
                                if link_type in (10, 14)
                                and link_route > 0 and link_node > 0
                                else link_node)
            nodes.append({"dir": d, "x": x, "y": y, "link_type": link_type,
                          "link_route": link_route,
                          "link_node": stored_link_node,
                          "raw_link_node": link_node})
        return nodes

    routes = [{"id": 0, "start_node": 0, "nodes": take_nodes(main_count)}]
    for _ in range(1, route_count):
        hdr = ints[pos:pos + 8]
        pos += 8
        routes.append({"id": hdr[0], "start_node": hdr[7],
                       "header": list(hdr), "nodes": take_nodes(hdr[1] - 1)})
    assert pos == len(ints), (pos, len(ints))
    return routes


def reachable_goals(dmp, routes):
    """시작 노드(본경로 0)에서 간선(다음 노드/워프/분기/합류)을 따라 종료 타일 도달 검사."""
    w, cells = dmp["width"], dmp["cells"]
    adj = {}
    for ri, route in enumerate(routes):
        for i, nd in enumerate(route["nodes"]):
            edges = []
            if i + 1 < len(route["nodes"]):
                edges.append((ri, i + 1))
            if nd["link_type"] in (10, 14):
                edges.append((nd["link_route"], nd["link_node"]))
            if nd["link_type"] == 11:
                edges.append((nd["link_route"], 0))
            adj[(ri, i)] = edges
    seen, stack = {(0, 0)}, [(0, 0)]
    while stack:
        for nxt in adj.get(stack.pop(), []):
            if nxt not in seen:
                seen.add(nxt)
                stack.append(nxt)
    goals = [(ri, i) for ri, route in enumerate(routes)
             for i, nd in enumerate(route["nodes"])
             if cells[nd["y"] * w + nd["x"]] == "종료"]
    return goals, [g for g in goals if g in seen], len(seen)


def parse_chr(data: bytes):
    """472바이트. char[64] 작성자@0, 날짜@64, 버전@128, (4바이트 잔재),
    char[64] 이름@196, char[64] OBS ID 문자열@260, char[64] 별자리@324,
    u32 플래그 7개@388, char[32]@416('NULL'), u16 능력치 12개@448."""
    assert len(data) == 472
    return {
        "author": cstr(data[0:64]), "date": cstr(data[64:128]),
        "name": cstr(data[196:260]), "obs_id": cstr(data[260:324]),
        "zodiac": cstr(data[324:388]),
        "flags": list(struct.unpack_from("<7I", data, 388)),
        "field416": cstr(data[416:448]),
        "stats": list(struct.unpack_from("<12H", data, 448)),
    }


def parse_abl(data: bytes):
    """336바이트(20개)/344바이트(14개). char[64] 작성자@0, 날짜@64, 버전@128,
    u32 ID@256(파일명 번호와 일치), char[64] 이름@260,
    336형: u16 6개@324. 344형: 헤더가 비어 있고 말미 u16에 100 포함(미확정)."""
    return {
        "size": len(data), "author": cstr(data[0:64]),
        "id": struct.unpack_from("<I", data, 256)[0],
        "name": cstr(data[260:324]),
        "stats_u16_tail": list(struct.unpack_from("<6H", data, len(data) - 12)),
    }


def parse_crd(data: bytes):
    """대부분 12,050바이트. char[64] 카드 이름@0, char[64] .spr 파일명@64,
    char[64] 작성자@128, u32 분류@324, u32 효과 ID@328, u32 뽑기 가중치@332
    (Swift 파서와 같은 오프셋, CRD 22장 전부 보유)."""
    result = {"size": len(data), "name": cstr(data[0:64]),
              "sprite": cstr(data[64:128]),
              "author": cstr(data[128:192])}
    if len(data) >= 336:
        result["category"], result["effect_id"], result["weight"] = \
            struct.unpack_from("<3I", data, 324)
    return result


def parse_tis(data: bytes):
    """대부분 12,341바이트. char[64] .spr 파일명@0, 작성자@64, 날짜@128,
    char[16] 타일 이름@256, u16 너비@272, u16 높이@274, u16 타일 ID@282."""
    result = {"size": len(data), "sprite": cstr(data[0:64]),
              "author": cstr(data[64:128]), "date": cstr(data[128:192])}
    if len(data) >= 284:
        result["tile_name"] = cstr(data[256:272])
        result["width"], result["height"] = \
            struct.unpack_from("<2H", data, 272)
        result["tile_id"] = struct.unpack_from("<H", data, 282)[0]
    return result


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dice_dir", help="extracted/4LEAF/Dice 폴더")
    ap.add_argument("--maplist-json", help="MapList JSON 저장 경로")
    ap.add_argument("--verify", action="store_true", help="맵 그래프 검증 출력")
    args = ap.parse_args()
    dice = Path(args.dice_dir)

    maps = parse_maplist((dice / "MapList.d1").read_bytes())
    print(f"MapList: {len(maps)} maps")
    if args.maplist_json:
        Path(args.maplist_json).write_text(
            json.dumps(maps, ensure_ascii=False, indent=2), encoding="utf-8")
        print(f"wrote {args.maplist_json}")

    dmp_pak = read_pak(dice / "DMP.pak")
    map_ids = {m["id"] for m in maps}
    for name in sorted(dmp_pak):
        if not name.endswith(".mve"):
            continue
        map_id = int(name[:4])
        routes = parse_mve(dmp_pak[name])
        node_total = sum(len(r["nodes"]) for r in routes)
        if f"{map_id:04d}.dmp" not in dmp_pak:
            print(f"{name}: routes={len(routes)} nodes={node_total} (대응 DMP 없음)")
            continue
        dmp = parse_dmp(dmp_pak[f"{map_id:04d}.dmp"])
        dmo = parse_dmo(dmp_pak[f"{map_id:04d}.dmo"])
        w, cells = dmp["width"], dmp["cells"]
        coord_ok = sum(1 for r in routes for nd in r["nodes"]
                       if nd["x"] < w and nd["y"] < dmp["height"]
                       and cells[nd["y"] * w + nd["x"]])
        goals, reached, visited = reachable_goals(dmp, routes)
        if args.verify:
            print(f"{map_id:04d}: {w}x{dmp['height']} tiles={len(dmp['tiles'])} "
                  f"objects={len(dmo)} routes={len(routes)} nodes={node_total} "
                  f"coord_match={coord_ok}/{node_total} "
                  f"goals={len(reached)}/{len(goals)} visited={visited}/{node_total} "
                  f"in_maplist={map_id in map_ids}")

    for pak_name, parser in [("CHR.pak", parse_chr), ("ABL.pak", parse_abl),
                             ("CRD.pak", parse_crd), ("TIS.pak", parse_tis)]:
        entries = read_pak(dice / pak_name)
        parsed = {k: parser(v) for k, v in entries.items()
                  if k.lower().endswith((".chr", ".abl", ".crd", ".tis"))}
        print(f"{pak_name}: {len(entries)} entries, parsed {len(parsed)}")
        for k in sorted(parsed)[:3]:
            print(f"  {k}: {parsed[k]}")


if __name__ == "__main__":
    main()
