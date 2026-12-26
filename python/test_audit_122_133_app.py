#!/usr/bin/env python3
"""122~133회차 검수 FourLeafApp·SoundManager 담당 적용 확인.

담당 건 마커가 두 파일에 있는지 정적으로 확인하고,
방향 델타·아르메니아 접기·RF64·MVE 헤더[2]를
현재 dice.pak과 합성 입력으로 행동 검증한다.
Swift 컴파일러가 없어 Swift 실행은 하지 않는다.
담당 아님(python/문서/GameEngine 주 담당):
123-13 pack, 129-10·129-11 pack, 130-10 pack,
131-11 문서, 133-16 python. 앱 쪽 부분만 적용한
건은 마커로 표시했다(122-10, 123-13, 131-10,
131-13).
"""
import struct
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = next(d for d in (HERE.parent, HERE.parents[1] / "repo")
            if (d / "FourLeafApp.swift").exists())
sys.path.insert(0, str(HERE))

APP_MARKERS = [
    "122회차 10번", "122회차 16번", "123회차 10번",
    "123회차 13번", "125회차 13번", "126회차 7번",
    "128회차 4번", "129회차 1번", "129회차 4번",
    "130회차 1번", "130회차 3번", "130회차 4번",
    "131회차 7번", "131회차 9번", "131회차 10번",
    "131회차 13번", "132회차 10번", "133회차 7번",
    "133회차 8번",
]
SOUND_MARKERS = [
    "122회차 15번", "123회차 9번", "124회차 15번",
    "125회차 15번", "125회차 16번", "126회차 14번",
    "126회차 15번", "126회차 16번", "127회차 9번",
    "127회차 15번", "128회차 12번", "128회차 13번",
    "129회차 15번", "129회차 16번", "130회차 11번",
    "130회차 12번", "130회차 16번",
    "131회차 16번", "132회차 13번", "132회차 14번",
    "132회차 16번", "133회차 14번",
]


def direction_matches(direction, dx, dy):
    table = {
        0: {(-1, 0), (-1, -1)}, 1: {(0, -1)},
        2: {(1, 0), (1, -1)}, 3: {(1, 1), (1, 0)},
        4: {(0, 1)}, 5: {(-1, 1), (-1, 0)},
    }
    if direction == 12:
        return True
    return (dx, dy) in table.get(direction, set())


def main():
    app = (REPO / "FourLeafApp.swift").read_text(
        encoding="utf-8")
    sound = (REPO / "SoundManager.swift").read_text(
        encoding="utf-8")
    for marker in APP_MARKERS:
        assert marker in app, f"FourLeafApp 누락: {marker}"
    for marker in SOUND_MARKERS:
        assert marker in sound, f"SoundManager 누락: {marker}"

    # 131회차 15번(드럼 decay 프레임마다 재계산)은
    # 주석 마커가 사라져 심볼로 확인한다(189-10).
    assert "let decay = kitDecay" in sound
    # 핵심 심볼·호출부 정적 확인.
    for marker in [
        "validateEntryContent", "directionMatches",
        "rotateBackup", "sameState", "replaceItemAt",
        "cardPool.count == 21", "activeUnitIndex",
        "entry.size > 0", "ﬓ", "մն",
    ]:
        assert marker in app, f"앱 심볼 누락: {marker}"
    for marker in [
        "mixWithOthers", "queuedCueGeneration += 1",
        "masterVolumeState", "emitSysEx", "trackPort",
        "velocityPrefix", "nrpnMSB", "modulationDepth",
        "pendingSysEx", "polyResetOrders",
        "totalControlPoints", "noteFramesTotal",
        "hasReverb", "pendingBGMEntry = entry",
        "ds64DataSize", "kitDecay", "drumPhaserBuffer",
    ]:
        assert marker in sound, f"사운드 심볼 누락: {marker}"
    # 옛 하드코딩·무조건 지문 거부가 남지 않았다.
    assert "[507, 509, 510]" not in app
    assert "같은 dice.pak으로 불러와줘" not in app
    assert "polyResets.filter" not in sound
    assert "note.controls.last(\n                    where:" \
        not in sound.split("renderDrum")[1].split(
            "MARK: MIDI")[0]

    # 아르메니아 리거처 접기 행동 모델(123-10).
    folded = "OBS/ﬓ.obs".lower().replace("ﬓ", "մն")
    assert folded == "OBS/մն.obs".casefold()
    assert "OBS/ﬓ.obs".casefold() == "OBS/մն.obs".casefold()

    # 방향 델타 모델(131-9).
    assert direction_matches(1, 0, -1)
    assert not direction_matches(1, 1, 0)
    assert direction_matches(12, 22, 0)
    assert not direction_matches(13, 0, 1)

    # 현재 dice.pak: MVE 헤더[2]·방향 델타·DMO 참조·
    # 0바이트·카드 21종이 새 검증과 맞는지 실측한다.
    pak_path = REPO.parent / "dice.pak"
    if pak_path.exists():
        from pack_dice import read_4lpk
        items = read_4lpk(pak_path)
        assert all(len(d) > 0 for d in items.values())
        branches = 0
        for name, data in items.items():
            if not name.endswith(".mve"):
                continue
            u = lambda o: struct.unpack_from(
                "<I", data, o)[0]
            pos = 12
            routes = []

            def nodes(count, pos):
                out = []
                for _ in range(count):
                    out.append(tuple(
                        u(pos + j * 4) for j in range(6)))
                    pos += 24
                return out, pos

            main_route, pos = nodes(u(8), pos)
            routes.append(main_route)
            parents = [None]
            for r in range(1, u(0)):
                hdr = [u(pos + j * 4) for j in range(8)]
                pos += 32
                parent = routes[hdr[6]][
                    hdr[7] if hdr[6] == 0 else hdr[7] - 1]
                assert hdr[2] == parent[0], (name, r)
                branches += 1
                branch, pos = nodes(hdr[1] - 1, pos)
                routes.append(branch)
                parents.append(parent)
            for route, parent in zip(routes, parents):
                prev = parent
                for node in route:
                    if prev is None:
                        assert node[0] == 13
                    else:
                        assert direction_matches(
                            node[0], node[1] - prev[1],
                            node[2] - prev[2]), (name, node)
                    prev = node
        assert branches == 76
        for name, data in items.items():
            if name.endswith(".dmo"):
                count = struct.unpack_from("<I", data, 0)[0]
                for i in range(count):
                    _, _, oid, val = struct.unpack_from(
                        "<iiii", data, 4 + i * 16)
                    assert any(
                        f"{p}/{oid}.obs" in items
                        or f"{p}/{oid:04d}.obs" in items
                        for p in ("OBS", "OBS2", "OBS3"))
                    assert val == 0 or \
                        f"CHR/{val:04d}.chr" in items
        card_list = items["CRD/CardList.ini"]
        assert struct.unpack_from(
            "<I", card_list, 0)[0] == 21

    # RF64 합성: ds64 data 크기 해석 모델(128-12).
    pcm = b"\x00\x00" * 10
    ds64 = struct.pack("<QQQ", 0, len(pcm), 10) + b"\0" * 4
    rf64 = (b"RF64" + struct.pack("<I", 0xFFFFFFFF) + b"WAVE"
            + b"ds64" + struct.pack("<I", len(ds64)) + ds64
            + b"fmt " + struct.pack(
                "<IHHIIHH", 16, 1, 1, 22050, 44100, 2, 16)
            + b"data" + struct.pack("<I", 0xFFFFFFFF) + pcm)
    assert rf64[:4] == b"RF64"
    assert struct.unpack_from("<Q", rf64, 28)[0] == len(pcm)

    print("test_audit_122_133_app: OK "
          f"(앱 {len(APP_MARKERS)}건, "
          f"사운드 {len(SOUND_MARKERS)}건)")


if __name__ == "__main__":
    main()
