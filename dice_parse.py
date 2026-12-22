#!/usr/bin/env python3
"""4LEAF Dice(주사위의 잔영) 데이터 파서.

게임 데이터 자체는 포함하지 않는다. extracted/4LEAF/Dice 폴더를 인자로 받아
MapList.d1, DMP/DMO/MVE, CHR, ABL, CRD, TIS를 해석하고 JSON으로 출력한다.
포맷 상세와 확정/추정 구분은 DICE_DATA.md 참고
(repo 배치에서는 같은 폴더, ios-port 배치에서는
../DICE_DATA.md다. 55회차).
"""
import argparse
import json
import struct
import sys
from pathlib import Path


def read_pak(path: Path):
    # 잘린 엔트리·중복·구간 겹침/간격 처리를 extract_pak과
    # 똑같이 한다(52회차). 예전에는 짧은 데이터를 그대로
    # 반환하고 중복은 첫 항목을 썼다.
    sys.path.insert(0, str(Path(__file__).parent))
    from extract_pak import read_pak as _read_pak_entries
    return dict(_read_pak_entries(path))


def cstr(buf: bytes) -> str:
    return buf.split(b"\0")[0].decode("cp949", "replace")


def parse_maplist(data: bytes):
    """레코드 1048바이트 x N + 말미 u32 N.
    u32 맵ID, u32 분류(0/1/2), char[16] 이름, char[256] 설명 x4 (CP949, NUL 종료,
    뒤쪽은 0xCC 패딩과 이전 문자열 잔재)."""
    assert len(data) >= 4, len(data)
    count = struct.unpack_from("<I", data, len(data) - 4)[0]
    assert count >= 1, count
    assert len(data) == count * 1048 + 4, len(data)
    maps = []
    seen_ids = set()
    for i in range(count):
        rec = data[i * 1048:(i + 1) * 1048]
        map_id, category = struct.unpack_from("<II", rec)
        # 중복 맵 ID·범위 밖 분류는 손상 목록이다(71회차).
        # 원본 25맵은 중복 없고 분류 0/1/2뿐이다.
        assert map_id not in seen_ids, f"중복 맵 ID {map_id}"
        seen_ids.add(map_id)
        assert category in (0, 1, 2), f"맵 분류 {category}"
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
    assert len(data) >= 276, len(data)
    w, h = struct.unpack_from("<II", data)
    n = struct.unpack_from("<I", data, 272)[0]
    # 길이 공식을 먼저 검사해 거대한 N으로 레코드를
    # 만들다 죽지 않는다(72회차). 원본 W 12~40·H 12~30이다.
    # 헤더는 W/H 포함 272바이트이고 @272의 N이 타일표
    # 첫 레코드 +0과 겹친다(69회차 정정).
    assert 1 <= w <= 512 and 1 <= h <= 512, (w, h)
    # 타일표 0개·이름 없는 타일은 정상 맵이 아니다(78회차).
    # 원본 25맵은 타일 17~24종, 셀은 전부 타일표 안이다.
    assert n >= 1, n
    grid_off = 272 + n * 128 + 4
    assert len(data) == grid_off + w * h * 16, (len(data), grid_off, w, h)
    tiles = []
    for i in range(n):
        rec = data[272 + i * 128:272 + (i + 1) * 128]
        tiles.append({"file": cstr(rec[4:20]), "name": cstr(rec[68:84])})
    cells = [cstr(data[grid_off + i * 16:grid_off + (i + 1) * 16]) for i in range(w * h)]
    tile_names = {t["name"] for t in tiles}
    assert "" not in tile_names, tiles
    assert all(not cell or cell in tile_names for cell in cells), \
        "타일표에 없는 셀 이름"
    return {"width": w, "height": h, "tiles": tiles, "cells": cells}


def parse_dmo(data: bytes):
    """u32 개수 + 16바이트 레코드(i32 x, y, 오브젝트ID, 보조값)."""
    assert len(data) >= 4, len(data)
    count = struct.unpack_from("<I", data)[0]
    assert len(data) == 4 + count * 16
    # 개수 0·음수 좌표·범위 밖 ID는 손상 배치다(77회차).
    # 원본 25맵은 15~61개, x 0~38·y 0~28,
    # object_id 1084~1250, value(CHR 번호) 105~155다.
    assert count >= 1, count
    objects = [dict(zip(("x", "y", "object_id", "value"),
                         struct.unpack_from("<iiii", data, 4 + i * 16)))
               for i in range(count)]
    for obj in objects:
        assert 0 <= obj["x"] <= 512 and 0 <= obj["y"] <= 512, obj
        assert 1 <= obj["object_id"] <= 10000, obj
        assert 0 <= obj["value"] <= 10000, obj
    return objects


def parse_mve(data: bytes):
    """이동 경로. u32 경로수 A, u32 0, u32 본경로 노드수 C, 본경로 노드 C개.
    이후 분기 경로 (A-1)개: 8 x u32 헤더(경로ID, 시작노드 포함 총수, ?, 시작x, 시작y,
    15, 0, 본경로 시작 노드 인덱스) + (총수-1)개 노드.
    노드 24바이트: u32 방향(0-5, 12, 13=시작), x, y, 연결종류, 연결경로, 연결노드.
    연결종류 0=없음, 10=워프(연결경로/노드로 이동), 11=분기 선택(연결경로 첫 노드),
    12=미확정(더미 타일), 14=분기 합류(연결경로/노드로 이동)."""
    assert len(data) % 4 == 0 and len(data) >= 12, len(data)
    ints = struct.unpack("<%dI" % (len(data) // 4), data)
    route_count, zero, main_count = ints[:3]
    # 둘째 u32는 원본 25맵 전부 0이다(76회차).
    assert zero == 0, zero
    # 경로 수 0·본경로 노드 0은 정상 맵이 아니다(55회차).
    assert route_count >= 1, route_count
    assert main_count >= 1, main_count
    pos = 3

    def take_nodes(count):
        nonlocal pos
        assert count >= 0 and pos + count * 6 <= len(ints), \
            (pos, count, len(ints))
        nodes = []
        for _ in range(count):
            d, x, y, link_type, link_route, link_node = ints[pos:pos + 6]
            pos += 6
            # 방향·연결종류는 원본 분포 밖 값을 거부한다
            # (76회차). dir {0-5,12,13}, link {0,10,11,12,14}.
            assert d in (0, 1, 2, 3, 4, 5, 12, 13), d
            assert link_type in (0, 10, 11, 12, 14), link_type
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
        assert pos + 8 <= len(ints), (pos, len(ints))
        hdr = ints[pos:pos + 8]
        pos += 8
        # 분기 헤더 ID는 경로 인덱스와 같고, 저장 노드는
        # 원본 최소 2개(총수 3 이상)이며, 시작 노드는
        # 본경로 안이다(71회차).
        route_index = len(routes)
        assert hdr[0] == route_index, hdr
        assert hdr[1] >= 3, hdr
        assert hdr[7] < main_count, hdr
        routes.append({"id": hdr[0], "start_node": hdr[7],
                       "header": list(hdr), "nodes": take_nodes(hdr[1] - 1)})
    assert pos == len(ints), (pos, len(ints))
    # 연결 대상이 실제 경로/노드인지 본다. 빈 분기를
    # 가리키는 연결이 없는 노드로 이동하지 않게 한다.
    for route in routes:
        for nd in route["nodes"]:
            if nd["link_type"] in (10, 11, 14):
                assert nd["link_route"] < len(routes), nd
                if nd["link_type"] == 11:
                    assert nd["link_route"] > 0, nd
                    assert routes[nd["link_route"]]["nodes"], nd
                else:
                    assert nd["raw_link_node"] <= len(
                        routes[nd["link_route"]]["nodes"]), nd
    return routes


def reachable_goals(dmp, routes):
    """시작 노드(본경로 0)에서 간선(다음 노드/워프/분기/합류)을 따라 종료 타일 도달 검사."""
    w, cells = dmp["width"], dmp["cells"]
    h = dmp["height"]
    assert len(cells) == w * h, (len(cells), w, h)
    # 범위 밖 노드 좌표에서 IndexError로 죽지 않는다
    # (68회차).
    for route in routes:
        for nd in route["nodes"]:
            assert nd["x"] < w and nd["y"] < h, nd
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
        "version": cstr(data[128:192]),
        "name": cstr(data[196:260]), "obs_id": cstr(data[260:324]),
        "zodiac": cstr(data[324:388]),
        "flags": list(struct.unpack_from("<7I", data, 388)),
        "field416": cstr(data[416:448]),
        "stats": list(struct.unpack_from("<12H", data, 448)),
    }


def parse_abl(data: bytes):
    """336바이트(20개)/344바이트(14개). char[64] 작성자@0, 날짜@64, 버전@128,
    u32 게이지 최대치@252, u32 ID@256(파일명 번호와 일치),
    char[64] 이름@260, u16 지속@324, u16 트리거@326,
    u16 효과 타입@330, u32 보정량@332(Dice.dll 로더 확정).
    원본에 없는 크기는 거부한다(66·73·75회차)."""
    assert len(data) in (336, 344), len(data)
    # 수치 범위를 본다(82회차). 원본 34개 gauge_cap
    # 30~123·id 19~58, 커스텀 900/901(gauge 74/50)까지
    # 허용하고 전부 0·999999·빈 이름은 거부한다.
    gauge_cap = struct.unpack_from("<I", data, 252)[0]
    abl_id = struct.unpack_from("<I", data, 256)[0]
    correction = struct.unpack_from("<I", data, 332)[0]
    assert 1 <= gauge_cap <= 1000, gauge_cap
    assert 1 <= abl_id <= 10000, abl_id
    assert correction <= 10000, correction
    assert cstr(data[260:324]), "ABL 이름 없음"
    duration, trigger = struct.unpack_from("<2H", data, 324)
    effect_type = struct.unpack_from("<H", data, 330)[0]
    # 원본 최대 duration 16390·trigger 96·effect 16407이다.
    assert duration <= 20000 and trigger <= 1000 \
        and effect_type <= 20000, (duration, trigger, effect_type)
    return {
        "size": len(data), "author": cstr(data[0:64]),
        "gauge_cap": struct.unpack_from("<I", data, 252)[0],
        "id": struct.unpack_from("<I", data, 256)[0],
        "name": cstr(data[260:324]),
        "duration_u16": struct.unpack_from("<H", data, 324)[0],
        "trigger": struct.unpack_from("<H", data, 326)[0],
        "effect_type": struct.unpack_from("<H", data, 330)[0],
        "correction": struct.unpack_from("<I", data, 332)[0],
        "stats_u16_tail": list(struct.unpack_from("<6H", data, 324)),
    }


def parse_crd(data: bytes):
    """대부분 12,050바이트. char[64] 카드 이름@0, char[64] .spr 파일명@64,
    char[64] 작성자@128, u32 분류@324, u32 효과 ID@328, u32 뽑기 가중치@332
    (Swift 파서와 같은 오프셋, CRD 22장 전부 보유)."""
    # 짧은 입력에서 이름만 잘린 부분 결과를 정상으로
    # 돌려주지 않는다(66회차). 원본은 12,050x21·12,056x1이다.
    # 원본 CRD 22장은 12,050x21·12,056x1뿐이다(82회차).
    assert len(data) in (12050, 12056), len(data)
    result = {"size": len(data), "name": cstr(data[0:64]),
              "sprite": cstr(data[64:128]),
              "author": cstr(data[128:192])}
    result["category"], result["effect_id"], result["weight"] = \
        struct.unpack_from("<3I", data, 324)
    # 원본 분류 {1,4,8,9,11}·효과 1~24·가중치 1~4다.
    assert result["name"] and result["sprite"], result
    assert result["category"] in (1, 4, 8, 9, 11), result
    assert 1 <= result["effect_id"] <= 24, result
    assert 1 <= result["weight"] <= 4, result
    return result


def parse_tis(data: bytes):
    """대부분 12,341바이트. char[64] .spr 파일명@0, 작성자@64, 날짜@128,
    char[16] 타일 이름@256, u16 너비@272, u16 높이@274, u16 타일 ID@282."""
    # 원본 TIS 32개 크기는 12341/12421/15647뿐이다(82회차).
    assert len(data) in (12341, 12421, 15647), len(data)
    result = {"size": len(data), "sprite": cstr(data[0:64]),
              "author": cstr(data[64:128]), "date": cstr(data[128:192])}
    result["tile_name"] = cstr(data[256:272])
    result["width"], result["height"] = \
        struct.unpack_from("<2H", data, 272)
    result["tile_id"] = struct.unpack_from("<H", data, 282)[0]
    # 원본 너비 0/145·높이 97·tile_id 0~123이다.
    assert result["sprite"] and result["tile_name"], result
    assert result["width"] in (0, 145), result
    assert result["height"] == 97, result
    assert result["tile_id"] <= 123, result
    return result


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dice_dir", help="extracted/4LEAF/Dice 폴더")
    ap.add_argument("--maplist-json", help="MapList JSON 저장 경로")
    ap.add_argument("--verify", action="store_true", help="맵 그래프 검증 출력")
    args = ap.parse_args()
    dice = Path(args.dice_dir)

    # 출력이 입력 파일과 같으면 원본을 JSON으로 덮지
    # 않는다(71회차). 쓰기는 전부 파싱한 뒤 마지막에 한다.
    if args.maplist_json:
        # 입력 6개만 막으면 같은 폴더 OBS.pak 등을 JSON으로
        # 덮을 수 있어 입력 폴더 안 출력을 전부 막는다
        # (76회차).
        out_resolved = Path(args.maplist_json).resolve()
        dice_resolved = dice.resolve()
        assert out_resolved != dice_resolved \
            and dice_resolved not in out_resolved.parents, \
            f"출력 경로가 입력 폴더 안임: {args.maplist_json}"
    maps = parse_maplist((dice / "MapList.d1").read_bytes())
    print(f"MapList: {len(maps)} maps")

    dmp_pak = read_pak(dice / "DMP.pak")
    map_ids = {m["id"] for m in maps}
    for name in sorted(dmp_pak):
        if not name.endswith(".mve"):
            continue
        # isdigit은 유니코드 숫자(², 아랍-인도 숫자)도
        # 통과시켜 int() 크래시·맵 ID 오인이 된다(77회차).
        if not (len(name) >= 4 and name[:4].isascii()
                and name[:4].isdigit()):
            print(f"{name}: 파일명 앞 4자가 숫자가 아니라 건너뜀")
            continue
        map_id = int(name[:4])
        routes = parse_mve(dmp_pak[name])
        node_total = sum(len(r["nodes"]) for r in routes)
        if f"{map_id:04d}.dmp" not in dmp_pak:
            print(f"{name}: routes={len(routes)} nodes={node_total} (대응 DMP 없음)")
            continue
        dmp = parse_dmp(dmp_pak[f"{map_id:04d}.dmp"])
        if f"{map_id:04d}.dmo" not in dmp_pak:
            print(f"{name}: 대응 DMO 없음, 건너뜀")
            continue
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
    if args.maplist_json:
        Path(args.maplist_json).write_text(
            json.dumps(maps, ensure_ascii=False, indent=2), encoding="utf-8")
        print(f"wrote {args.maplist_json}")


if __name__ == "__main__":
    main()
