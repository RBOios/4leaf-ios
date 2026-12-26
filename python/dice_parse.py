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
    # 깨진 CP949를 대체 문자로 수용하지 않는다(87회차).
    # Swift cString도 실패하면 빈 문자열이라 이름 검사에서
    # 걸린다. 원본 문자열은 전부 CP949로 디코딩된다.
    # NUL 종료가 없는 고정폭 문자열은 손상이다(128회차).
    # 현재 CHR/ABL 이름 필드는 전부 NUL이 있다. 단
    # 16바이트 필드는 원본 TIS/0020 타일 이름
    # "계속 바뀌는 랜덤"처럼 꽉 차 NUL이 없을 수 있어
    # 32바이트 이상 필드에만 요구한다.
    assert len(buf) < 32 or b"\0" in buf, \
        "NUL 종료 없는 문자열 필드"
    try:
        return buf.split(b"\0")[0].decode("cp949")
    except UnicodeDecodeError as exc:
        raise AssertionError(f"깨진 CP949 문자열: {exc}") from exc


def _validate_display_name(name, label):
    # CHR·ABL·CRD·TIS 이름 제어문자·앞뒤 공백 거부
    # (135회차 12번). 맵 이름과 같은 기준이다.
    assert name and name == name.strip() and all(
        ord(ch) >= 32 and ord(ch) != 127 for ch in name), \
        f"{label} 이름 오류 {name!r}"


def _header_field(data, offset, label):
    """64바이트 헤더 문자열과 NUL 뒤 0 패딩을 본다."""
    field = data[offset:offset + 64]
    assert b"\0" in field, f"{label} NUL 종료 없음"
    text, _, padding = field.partition(b"\0")
    assert not any(padding), f"{label} 패딩 비0"
    return cstr(field)


def parse_maplist(data: bytes):
    """레코드 1048바이트 x N + 말미 u32 N.
    u32 맵ID, u32 분류(0/1/2), char[16] 이름, char[256] 설명 x4 (CP949, NUL 종료,
    뒤쪽은 0xCC 패딩과 이전 문자열 잔재)."""
    assert len(data) >= 4, len(data)
    count = struct.unpack_from("<I", data, len(data) - 4)[0]
    # 앱 parseMapList 상한과 맞춘다(133회차).
    assert 1 <= count <= 1000, count
    assert len(data) == count * 1048 + 4, len(data)
    maps = []
    seen_ids = set()
    seen_names = set()
    for i in range(count):
        rec = data[i * 1048:(i + 1) * 1048]
        map_id, category = struct.unpack_from("<II", rec)
        # 중복 맵 ID·범위 밖 분류는 손상 목록이다(71회차).
        # 원본 25맵은 중복 없고 분류 0/1/2뿐이다.
        # 빈 이름·중복 이름·ID 0/거대값·빈 설명도 거부한다
        # (85·95회차). 원본 ID 149~221, 이름·설명 전부 있다.
        assert 1 <= map_id <= 9999, f"맵 ID {map_id}"
        assert map_id not in seen_ids, f"중복 맵 ID {map_id}"
        seen_ids.add(map_id)
        assert category in (0, 1, 2), f"맵 분류 {category}"
        name = cstr(rec[8:24])
        # 후행 공백·탭은 표시 설명에 합쳐지지 않게
        # 벗긴다(199-10). "...\t"도 "..."가 된다.
        description = [
            cstr(rec[24 + j * 256:24 + (j + 1) * 256])
            .strip() for j in range(4)]
        assert name, f"빈 맵 이름 ID {map_id}"
        assert name not in seen_names, f"중복 맵 이름 {name}"
        seen_names.add(name)
        assert all(description), f"빈 맵 설명 ID {map_id}"
        # 앞뒤 공백·제어문자가 든 맵 이름은 표시까지
        # 그대로 가므로 거부한다(130회차). 설명은 원본에
        # 줄바꿈용 끝 공백·탭이 있어 제어문자(탭 제외)만
        # 거부한다.
        assert name == name.strip() and all(
            ord(ch) >= 32 and ord(ch) != 127
            for ch in name), f"맵 이름 오류 {name!r}"
        for text in description:
            assert all(
                ch == "\t" or 32 <= ord(ch) != 127
                for ch in text), f"맵 설명 오류 {text!r}"
        maps.append({
            "id": map_id,
            "category": category,
            "name": name,
            "description": description,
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
    # 헤더 작성자@78·날짜@142·버전@206을 읽는다
    # (141회차 11번). 현재 25맵 작성자
    # hangyu10 20·jiesang 4·xgaboard 1, 버전 전부 1.0이다.
    author = _header_field(data, 78, "DMP 작성자")
    date = _header_field(data, 142, "DMP 날짜")
    version = _header_field(data, 206, "DMP 버전")
    _validate_display_name(author, "DMP 작성자")
    import re as _re_date
    # 0221만 ISO형(2001-12-04 10:31:49)이다.
    assert _re_date.fullmatch(
        r"(\d{2}-\d{2}-\d{2} (오전|오후) "
        r"\d{1,2}:\d{2}:\d{2}|"
        r"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})",
        date), f"DMP 날짜 {date!r}"
    assert version == "1.0", f"DMP 버전 {version!r}"
    # 타일표 0개·이름 없는 타일은 정상 맵이 아니다(78회차).
    # 원본 25맵은 타일 17~24종, 셀은 전부 타일표 안이다.
    assert n >= 1, n
    grid_off = 272 + n * 128 + 4
    assert len(data) == grid_off + w * h * 16, (len(data), grid_off, w, h)
    tiles = []
    for i in range(n):
        rec = data[272 + i * 128:272 + (i + 1) * 128]
        tiles.append({"file": cstr(rec[4:20]), "name": cstr(rec[68:84])})
    # 중복 타일 이름/파일·빈 파일명은 거부한다(85회차).
    # 원본 타일 17~24종은 이름·파일 중복이 없고 전부
    # NNNN.tis다. Swift tiles.first 조회에서 뒤 항목이
    # 도달 불가가 되는 것도 막는다.
    tile_names_list = [t["name"] for t in tiles]
    tile_files = [t["file"] for t in tiles]
    assert len(set(tile_names_list)) == len(tile_names_list), tiles
    assert len(set(tile_files)) == len(tile_files), tiles
    # 타일 파일명은 원본 전부 NNNN.tis 정규형이다(108회차).
    import re as _re
    assert all(_re.fullmatch(r"\d{4}\.tis", f)
               for f in tile_files), tiles
    cells = [cstr(data[grid_off + i * 16:grid_off + (i + 1) * 16]) for i in range(w * h)]
    tile_names = {t["name"] for t in tiles}
    assert "" not in tile_names, tiles
    assert all(not cell or cell in tile_names for cell in cells), \
        "타일표에 없는 셀 이름"
    return {"width": w, "height": h, "tiles": tiles,
            "cells": cells, "author": author,
            "date": date, "version": version}


def parse_dmo(data: bytes, width=None, height=None):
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
    # 지도 밖 좌표는 거부한다(92회차). 지도 크기를 주면
    # 그 안인지 보고, 안 주면 원본 최대 지도(40x30) 안에
    # 드는지 본다. 원본 배치 x 최대 38·y 최대 28이다.
    max_x = width if width is not None else 40
    max_y = height if height is not None else 30
    for obj in objects:
        assert 0 <= obj["x"] < max_x \
            and 0 <= obj["y"] < max_y, obj
        assert 1 <= obj["object_id"] <= 10000, obj
        assert 0 <= obj["value"] <= 10000, obj
    return objects


def parse_mve(data: bytes):
    """이동 경로. u32 경로수 A, u32 0, u32 본경로 노드수 C, 본경로 노드 C개.
    이후 분기 경로 (A-1)개: 8 x u32 헤더(경로ID, 공유 시작노드
    포함 총수, 부모 노드 방향, 시작x, 시작y, 15, 부모 경로,
    부모 노드 번호)
    + (총수-1)개 노드. 부모가 본경로면 부모 노드 번호가 저장
    인덱스와 같고, 부모가 분기면 공유 시작 포함 번호라 저장
    인덱스는 번호-1이다(98·101회차 실측).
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
            # 연결 없음(0)·더미(12)는 연결경로·노드가 전부
            # 0이다(85회차, 원본 전수).
            if link_type in (0, 12):
                assert link_route == 0 and link_node == 0, \
                    (link_type, link_route, link_node)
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
    # 본경로 첫 노드 방향은 원본 25맵 전부 13(시작)이다
    # (85회차).
    assert routes[0]["nodes"][0]["dir"] == 13, \
        routes[0]["nodes"][0]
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
        # 분기 헤더[5]는 원본 전부 15다(85회차).
        assert hdr[5] == 15, hdr
        # 부모 경로·노드와 시작 좌표가 실제로 맞는지 본다
        # (98회차). 부모는 먼저 나온 경로여야 한다.
        parent_route = hdr[6]
        assert parent_route < route_index, hdr
        parent_index = hdr[7] if parent_route == 0 \
            else hdr[7] - 1
        parent_nodes = routes[parent_route]["nodes"]
        assert 0 <= parent_index < len(parent_nodes), hdr
        parent_node = parent_nodes[parent_index]
        assert (parent_node["x"], parent_node["y"]) == \
            (hdr[3], hdr[4]), hdr
        # 헤더[2]는 부모 노드 방향값과 전수 일치한다
        # (122회차, 분기 76개 실측).
        assert hdr[2] == parent_node["dir"], hdr
        routes.append({"id": hdr[0],
                       "start_node": parent_index,
                       "parent_route": parent_route,
                       "header": list(hdr),
                       "nodes": take_nodes(hdr[1] - 1)})
    assert pos == len(ints), (pos, len(ints))
    # 연결 대상이 실제 경로/노드인지 본다. 빈 분기를
    # 가리키는 연결이 없는 노드로 이동하지 않게 한다.
    for route_index, route in enumerate(routes):
        for node_index, nd in enumerate(route["nodes"]):
            if nd["link_type"] in (10, 11, 14):
                assert nd["link_route"] < len(routes), nd
                if nd["link_type"] == 11:
                    assert nd["link_route"] > 0, nd
                    target = routes[nd["link_route"]]
                    assert target["nodes"], nd
                    # 대상 분기의 부모 역참조가 이 노드와
                    # 일치해야 한다(101회차).
                    assert target["parent_route"] == \
                        route_index, nd
                    assert target["start_node"] == \
                        node_index, nd
                    hdr = target["header"]
                    assert (hdr[3], hdr[4]) == \
                        (nd["x"], nd["y"]), nd
                else:
                    # 본경로 끝 다음 노드를 가리키는 워프를
                    # 통과시키지 않는다(86회차). Swift
                    # parseRoutes와 같은 저장 인덱스 변환으로
                    # 실제 노드 범위인지 본다.
                    index = (nd["raw_link_node"] - 1
                             if nd["link_route"] > 0
                             and nd["raw_link_node"] > 0
                             else nd["raw_link_node"])
                    assert index < len(
                        routes[nd["link_route"]]["nodes"]), nd
    # 방향값 0~5는 들어오는 이동 델타와 전수 일치한다
    # (131회차). 분기 첫 노드는 부모 공유 노드 기준이다.
    # 방향 12는 점프형이 대부분이지만 인접 대각 델타도
    # 원본에 있어 델타를 강제하지 않는다.
    _delta_dirs = {
        0: {(-1, 0), (-1, -1)}, 1: {(0, -1)},
        2: {(1, 0), (1, -1)}, 3: {(1, 0), (1, 1)},
        4: {(0, 1)}, 5: {(-1, 0), (-1, 1)}}
    for route_index, route in enumerate(routes):
        if route_index == 0:
            previous = None
        else:
            previous = routes[route["parent_route"]][
                "nodes"][route["start_node"]]
        for nd in route["nodes"]:
            if previous is not None:
                delta = (nd["x"] - previous["x"],
                         nd["y"] - previous["y"])
                if nd["dir"] in _delta_dirs:
                    assert delta in _delta_dirs[nd["dir"]], \
                        (nd, delta)
                elif nd["dir"] == 12:
                    pass
                else:
                    raise AssertionError(
                        f"시작 방향 13이 경로 중간에 있음: {nd}")
            previous = nd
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
            assert 0 <= nd["x"] < w and 0 <= nd["y"] < h, nd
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
    result = {
        "author": cstr(data[0:64]), "date": cstr(data[64:128]),
        "version": cstr(data[128:192]),
        "name": cstr(data[196:260]), "obs_id": cstr(data[260:324]),
        "zodiac": cstr(data[324:388]),
        "flags": list(struct.unpack_from("<7I", data, 388)),
        "field416": cstr(data[416:448]),
        "stats": list(struct.unpack_from("<12H", data, 448)),
    }
    # 수치·이름 범위를 본다(84회차). 원본 CHR 119개와
    # 커스텀 507·509·510·512 전수 분포이며 Swift parseChessman과
    # 같은 기준이다. stat0/1/11은 전부 0, stat5 0~5,
    # stat10 0~2, 플래그[0] 분류 0~4, 나머지는 성공 눈
    # 마스크 0/1이다.
    stats = result["stats"]
    _validate_display_name(result["name"], "CHR")
    assert result["version"] == "1.0", result["version"]
    # OBS ID는 선행 0 없는 1~4자리 양의 정수, field416은
    # 원본·커스텀 전부 NULL이다(107회차).
    import re as _re
    assert _re.fullmatch(r"[1-9]\d{0,3}",
                         result["obs_id"]), result["obs_id"]
    assert result["field416"] == "NULL", result["field416"]
    assert stats[0] == 0 and stats[1] == 0 and stats[11] == 0, stats
    assert 0 <= stats[2] <= 6 and 0 <= stats[3] <= 4, stats
    assert stats[4] <= 1000 and 0 <= stats[5] <= 5, stats
    assert 0 <= stats[6] <= 6 and 0 <= stats[7] <= 3, stats
    assert 0 <= stats[8] <= 221 and 0 <= stats[9] <= 5, stats
    assert 0 <= stats[10] <= 2, stats
    assert 0 <= result["flags"][0] <= 4, result["flags"]
    assert all(flag in (0, 1) for flag in result["flags"][1:]), \
        result["flags"]
    return result


def parse_abl(data: bytes):
    """336바이트(원본 20개)/344바이트(원본 14개+커스텀 3개). char[64] 작성자@0, 날짜@64, 버전@128,
    u32 게이지 최대치@252, u32 ID@256(파일명 번호와 일치),
    char[64] 이름@260, u16 지속@324, u16 트리거@326,
    u16 효과 타입@330, u32 보정량@332(Dice.dll 로더 확정).
    원본에 없는 크기는 거부한다(66·73·75회차)."""
    assert len(data) in (336, 344), len(data)
    # 수치 범위를 본다(82회차). 원본 34개 gauge_cap
    # 30~123·id 19~58, 커스텀 900/901/902(gauge 74/50/50)까지
    # 허용하고 전부 0·999999·빈 이름은 거부한다.
    gauge_cap = struct.unpack_from("<I", data, 252)[0]
    abl_id = struct.unpack_from("<I", data, 256)[0]
    correction = struct.unpack_from("<I", data, 332)[0]
    assert 1 <= gauge_cap <= 1000, gauge_cap
    assert 1 <= abl_id <= 10000, abl_id
    assert correction <= 10000, correction
    _validate_display_name(cstr(data[260:324]), "ABL")
    # 버전@128: 336형은 1.0, 344형은 빈 문자열이
    # 현재 37개 전수다(138회차 11번, 183-12 정정).
    abl_version = cstr(data[128:192])
    assert abl_version == ("1.0" if len(data) == 336 else ""), \
        abl_version
    duration, trigger = struct.unpack_from("<2H", data, 324)
    effect_type = struct.unpack_from("<H", data, 330)[0]
    # 원본 최대 duration 16390·trigger 96·effect 16407이다.
    assert duration <= 20000 and trigger <= 1000 \
        and effect_type <= 20000, (duration, trigger, effect_type)
    # @328 미확인 필드는 원본 34개에서 0(29개)/2(5개)뿐이다
    # (95회차). 커스텀 900·901·902도 0이다.
    assert struct.unpack_from("<H", data, 328)[0] in (0, 2), \
        struct.unpack_from("<H", data, 328)[0]
    # 344바이트형 마지막 8바이트는 현재 17개 전부
    # 64 00 00 00 00 00 00 00(u32 100, u32 0)이다
    # (124회차). 읽지 않고 통과시키지 않는다.
    if len(data) == 344:
        assert data[336:] == \
            b"\x64\0\0\0\0\0\0\0", data[336:].hex()
    return {
        "size": len(data), "author": cstr(data[0:64]),
        "version": abl_version,
        "gauge_cap": struct.unpack_from("<I", data, 252)[0],
        "id": struct.unpack_from("<I", data, 256)[0],
        "name": cstr(data[260:324]),
        "duration_u16": struct.unpack_from("<H", data, 324)[0],
        "trigger": struct.unpack_from("<H", data, 326)[0],
        "effect_type": struct.unpack_from("<H", data, 330)[0],
        "correction": struct.unpack_from("<I", data, 332)[0],
        "stats_u16_tail": list(struct.unpack_from("<6H", data, 324)),
        "extra_tail": list(struct.unpack_from("<2I", data, 336))
        if len(data) == 344 else [],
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
              "author": cstr(data[128:192]),
              "date": cstr(data[192:256]),
              "version": cstr(data[256:320])}
    result["category"], result["effect_id"], result["weight"] = \
        struct.unpack_from("<3I", data, 324)
    # 원본 분류 {1,4,8,9,11}·효과 1~24·가중치 1~4다.
    _validate_display_name(result["name"], "CRD")
    assert result["sprite"], result
    assert result["version"] == "1.0", result["version"]
    # 스프라이트 파일명은 원본 22장 전부 .spr로 끝난다
    # (95회차).
    assert result["sprite"].endswith(".spr"), result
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
              "author": cstr(data[64:128]),
              "date": cstr(data[128:192]),
              "version": cstr(data[192:256])}
    result["tile_name"] = cstr(data[256:272])
    result["width"], result["height"] = \
        struct.unpack_from("<2H", data, 272)
    result["tile_id"] = struct.unpack_from("<H", data, 282)[0]
    # @276/@278은 현재 TIS 32장 전부 65/17이다(126회차).
    result["field276"], result["field278"] = \
        struct.unpack_from("<2H", data, 276)
    assert (result["field276"], result["field278"]) == \
        (65, 17), result
    # 원본 너비 0/145·높이 97·tile_id 0~123이다.
    assert result["sprite"], result
    _validate_display_name(result["tile_name"], "TIS")
    assert result["version"] == "1.0", result["version"]
    assert result["width"] in (0, 145), result
    assert result["height"] == 97, result
    assert result["tile_id"] <= 123, result
    return result


# --verify가 요구하는 Dice 폴더 핵심 자원(173회차
# 15번). OBS/SND/IMG 등 핵심 pak이 없어도 성공하던
# 것을 막는다. 원본 extracted/4LEAF/Dice 실측 목록이다.
VERIFY_REQUIRED_PAKS = (
    "ABL.pak", "BNR.pak", "CHR.pak", "CRD.pak",
    "D1Region.pak", "DMP.pak", "Dialog.pak", "Gif.pak",
    "IMG.pak", "Map.pak", "OBS.pak", "OBS2.pak",
    "OBS3.pak", "Region.pak", "Room.pak", "SND.pak",
    "SND2.pak", "SND3.pak", "TIS.pak")
VERIFY_REQUIRED_FILES = (
    "MapList.d1", "Dice.ini", "G3P1.crd",
    "dice_banner.ini")


def verify_dice_folder(dice):
    """Dice 폴더 핵심 자원이 전부 있고 읽히는지 본다.

    존재만 보지 않고 Dice.ini·dice_banner.ini·G3P1.crd·
    MapList.d1과 BGM MP3 내용까지 검증한다(180-15).
    쓰레기 바이트로 바꾼 설정·곡을 정상으로 보고하지
    않는다.
    """
    dice = Path(dice)
    assert dice.is_dir(), f"Dice 폴더 없음: {dice}"
    for name in VERIFY_REQUIRED_FILES:
        assert (dice / name).is_file(), \
            f"핵심 자원 누락: {name}"
    sys.path.insert(0, str(Path(__file__).parent))
    from pack_dice import validate_mp3, validate_resource_content
    for name in ("Dice.ini", "dice_banner.ini", "G3P1.crd"):
        validate_resource_content(name, (dice / name).read_bytes())
    assert parse_maplist((dice / "MapList.d1").read_bytes()), \
        "MapList.d1 맵 없음"
    total = 0
    for name in VERIFY_REQUIRED_PAKS:
        pak = dice / name
        assert pak.is_file(), f"핵심 PAK 누락: {name}"
        entries = read_pak(pak)
        assert entries, f"핵심 PAK 빈 항목: {name}"
        total += len(entries)
    for track in range(7):
        mp3 = dice / "MIDI" / f"{track:02d}.mp3"
        mid = dice / "MIDI" / f"{track:02d}.mid"
        if mp3.is_file():
            validate_mp3(mp3.read_bytes(), f"MIDI/{track:02d}.mp3")
        elif mid.is_file():
            assert mid.read_bytes()[:4] == b"MThd", \
                f"BGM MIDI 헤더 오류: MIDI/{track:02d}.mid"
        else:
            raise AssertionError(f"BGM 누락: MIDI/{track:02d}")
    return total


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dice_dir", help="extracted/4LEAF/Dice 폴더")
    ap.add_argument("--maplist-json", help="MapList JSON 저장 경로")
    ap.add_argument("--verify", action="store_true", help="맵 그래프 검증 출력")
    args = ap.parse_args()
    dice = Path(args.dice_dir)
    if args.verify:
        total = verify_dice_folder(dice)
        print(f"verify: 핵심 PAK {len(VERIFY_REQUIRED_PAKS)}개, "
              f"항목 {total}개, BGM 7곡 확인")

    # 출력이 입력 파일과 같으면 원본을 JSON으로 덮지
    # 않는다(71회차). 쓰기는 전부 파싱한 뒤 마지막에 한다.
    if args.maplist_json:
        # 입력 6개만 막으면 같은 폴더 OBS.pak 등을 JSON으로
        # 덮을 수 있어 입력 폴더 안 출력을 전부 막는다
        # (76회차). 하드링크 출력도 막는다(89회차).
        # 부모 폴더가 없으면 파싱 전에 알린다(104회차).
        parent = Path(args.maplist_json).parent
        assert parent.is_dir(), \
            f"출력 부모 폴더 없음: {parent}"
        out_resolved = Path(args.maplist_json).resolve()
        dice_resolved = dice.resolve()
        assert out_resolved != dice_resolved \
            and dice_resolved not in out_resolved.parents, \
            f"출력 경로가 입력 폴더 안임: {args.maplist_json}"
        sys.path.insert(0, str(Path(__file__).parent))
        from extract_pak import is_same_file
        for input_file in dice.iterdir():
            if input_file.is_file():
                assert not is_same_file(
                    args.maplist_json, input_file), \
                    f"출력 경로가 입력 파일의 하드링크임: {input_file}"
    maps = parse_maplist((dice / "MapList.d1").read_bytes())
    print(f"MapList: {len(maps)} maps")

    dmp_pak = read_pak(dice / "DMP.pak")
    map_ids = {m["id"] for m in maps}
    # 고아 DMP/DMO와 복제 .mve를 조용히 넘기지 않는다
    # (93회차). 항목명은 NNNN.dmp/dmo/mve 정규형만 받고,
    # MapList 맵은 세 자원이 다 있어야 하며, mve 없는
    # dmp/dmo는 오류다. 원본 0170.mve 같은 고아 mve는
    # 보고만 하고 파싱은 한다.
    import re as _re
    stems = {}
    for name in dmp_pak:
        match = _re.fullmatch(r"(\d{4})\.(dmp|dmo|mve)", name)
        assert match, f"DMP.pak 비정규 항목: {name}"
        stems.setdefault(int(match.group(1)), set()).add(
            match.group(2))
    for map_id in sorted(map_ids):
        assert stems.get(map_id) == {"dmp", "dmo", "mve"}, \
            f"맵 {map_id} 자원 누락: {stems.get(map_id)}"
    for stem, kinds in sorted(stems.items()):
        if stem not in map_ids:
            assert kinds == {"mve"}, \
                f"고아 맵 자원 {stem}: {sorted(kinds)}"
    for name in sorted(dmp_pak):
        if not name.endswith(".mve"):
            continue
        map_id = int(name[:4])
        routes = parse_mve(dmp_pak[name])
        node_total = sum(len(r["nodes"]) for r in routes)
        if map_id not in map_ids:
            print(f"{name}: routes={len(routes)} nodes={node_total} (MapList에 없는 고아 mve)")
            continue
        dmp = parse_dmp(dmp_pak[f"{map_id:04d}.dmp"])
        dmo = parse_dmo(dmp_pak[f"{map_id:04d}.dmo"],
                        dmp["width"], dmp["height"])
        w, cells = dmp["width"], dmp["cells"]
        coord_ok = sum(1 for r in routes for nd in r["nodes"]
                       if nd["x"] < w and nd["y"] < dmp["height"]
                       and cells[nd["y"] * w + nd["x"]])
        goals, reached, visited = reachable_goals(dmp, routes)
        # 종료 셀 0개·도달 불가·좌표 불일치 맵을 성공으로
        # 보고하지 않는다(122회차). 원본 25맵은 전부
        # coord_match 전수·종료 전부 도달이다.
        assert coord_ok == node_total, \
            f"{map_id:04d} coord_match {coord_ok}/{node_total}"
        assert goals and len(reached) == len(goals), \
            f"{map_id:04d} goals {len(reached)}/{len(goals)}"
        if args.verify:
            print(f"{map_id:04d}: {w}x{dmp['height']} tiles={len(dmp['tiles'])} "
                  f"objects={len(dmo)} routes={len(routes)} nodes={node_total} "
                  f"coord_match={coord_ok}/{node_total} "
                  f"goals={len(reached)}/{len(goals)} visited={visited}/{node_total} "
                  f"in_maplist={map_id in map_ids}")

    for pak_name, parser in [("CHR.pak", parse_chr), ("ABL.pak", parse_abl),
                             ("CRD.pak", parse_crd), ("TIS.pak", parse_tis)]:
        entries = read_pak(dice / pak_name)
        ext = "." + pak_name.split(".")[0].lower()
        # 여분·비정규 항목과 기대 항목 누락을 성공으로
        # 넘기지 않는다(102·106회차). 원본 실측 개수와
        # 정규형 이름만 허용한다.
        import re as _re
        expected_counts = {"CHR.pak": 119, "ABL.pak": 34,
                           "CRD.pak": 23, "TIS.pak": 32}
        patterns = {
            "CHR.pak": r"\d{4}\.chr",
            "ABL.pak": r"\d{4}\.abl",
            "CRD.pak": r"(\d{4}\.crd|CardList\.ini)",
            "TIS.pak": r"\d{4}\.tis",
        }
        assert len(entries) == expected_counts[pak_name], \
            f"{pak_name}: 항목 {len(entries)}개 != " \
            f"{expected_counts[pak_name]}개"
        for entry_name in entries:
            assert _re.fullmatch(patterns[pak_name],
                                 entry_name), \
                f"{pak_name} 비정규 항목: {entry_name}"
        parsed = {k: parser(v) for k, v in entries.items()
                  if k.lower().endswith(ext)}
        # 파싱 0개면 성공 종료하지 않는다(94회차).
        # 자원 누락·확장자 오타를 성공으로 오인하지 않게.
        assert parsed, f"{pak_name}: 파싱된 항목 0개"
        print(f"{pak_name}: {len(entries)} entries, parsed {len(parsed)}")
        for k in sorted(parsed)[:3]:
            print(f"  {k}: {parsed[k]}")
    if args.maplist_json:
        Path(args.maplist_json).write_text(
            json.dumps(maps, ensure_ascii=False, indent=2), encoding="utf-8")
        print(f"wrote {args.maplist_json}")


if __name__ == "__main__":
    main()
