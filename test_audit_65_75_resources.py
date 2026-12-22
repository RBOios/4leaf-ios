#!/usr/bin/env python3
"""65~75회차 검수 자원/도구/문서/사운드 적용 확인.

규칙·방 전용 항목은 넣지 않는다. repo/와 ios-port/tools/
양쪽 배치에서 Swift 원본과 dice.pak을 찾으며, 못 찾으면
조용히 건너뛰지 않고 실패한다.
"""
import binascii
import hashlib
import io
import json
import struct
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from dice_parse import (  # noqa: E402
    parse_abl, parse_crd, parse_dmp, parse_maplist, parse_mve,
    parse_tis, reachable_goals)
from extract_pak import read_pak  # noqa: E402
from pack_dice import (  # noqa: E402
    collect, pack, prune_prefix, read_4lpk, validate_png)
from sprite_decode import (  # noqa: E402
    Frame, decode_frame, parse_animations, parse_sprites,
    read_pak_entry)


def read(name):
    path = HERE / name
    if not path.exists():
        path = HERE.parents[1] / "repo" / name
    return path.read_text(encoding="utf-8")


def pak_path():
    candidates = [HERE.parent / "dice.pak",
                  HERE.parents[1] / "dice.pak"]
    found = next((c for c in candidates if c.exists()), None)
    assert found is not None, f"dice.pak 없음: {candidates}"
    return found


def expect_error(fn, label):
    try:
        fn()
    except (AssertionError, ValueError, KeyError, OSError):
        return
    raise AssertionError(f"거부해야 함: {label}")


def make_png(extra_chunks=(), color_type=6):
    def chunk(kind, body):
        return (struct.pack(">I", len(body)) + kind + body
                + struct.pack(
                    ">I",
                    binascii.crc32(kind + body) & 0xFFFFFFFF))
    ihdr = struct.pack(">IIBBBBB", 1, 1, 8, color_type, 0, 0, 0)
    raw = b"\0\xff\0\0\xff" if color_type == 6 else b"\0\xff"
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
    for kind, body in extra_chunks:
        data += chunk(kind, body)
    data += chunk(b"IDAT", zlib.compress(raw))
    data += chunk(b"IEND", b"")
    return data


def make_pak(entries):
    header = bytearray(struct.pack("<I", len(entries)))
    body = bytearray()
    for name, data in entries:
        raw_name = name if isinstance(name, bytes) \
            else name.encode()
        header += raw_name.ljust(20, b"\0")[:20]
        header += struct.pack(
            "<II", len(body), len(body) + len(data) - 1)
        body += data
    return bytes(b ^ 0xFF for b in header) + bytes(body)


def main():
    app = read("FourLeafApp.swift")
    sound = read("SoundManager.swift")
    multi = read("Multiplayer.swift")
    dice_doc = read("DICE_DATA.md")
    sprite_doc = read("SPRITE_DATA.md")
    ui_doc = read("UI_RESOURCES.md")
    rules_doc = read("RULES.md")
    skeleton_doc = read("APP_SKELETON.md")

    # dice.pak 현재본 고정. 재포장 없음.
    path = pak_path()
    raw_pak = path.read_bytes()
    assert len(raw_pak) == 30225858, len(raw_pak)
    assert hashlib.md5(raw_pak).hexdigest() == \
        "d0522beede237d6be6f44d3e838ff95a"
    items = read_4lpk(path)
    assert len(items) == 1037
    assert sum(1 for k in items if k.startswith("CHM2X/")) == 100
    assert sum(1 for k in items if k.startswith("CRD2X/")) == 44
    assert sum(1 for k in items if k.startswith("AVA2X/")) == 14
    assert sum(1 for k in items if k.startswith("ATTR2X/")) == 14

    # #107 이후 로컬 수정 2건 존재 확인(되돌리지 않음).
    assert "toggleLobbyChessman" in multi
    assert "crop: CGRect(x: 188, y: 0" in app
    assert "width: max(16, width - 390)" in app

    # 어빌리티 제단: winAbility 프레임 0 앵커 원점이
    # 마법진 중심이고, 멤버는 슬롯 14 포즈로 창 중심에
    # 고정돼 제단보다 앞에 있다.
    sprites, _ = parse_sprites(items["IMG/winAbility.spr"])
    altar = sprites[0].frames[0]
    assert (altar.width, altar.height) == (330, 284)
    assert (altar.anchor_x, altar.anchor_y) == (-165, -206)
    assert [sprites[0].frames[i].anchor_y
            for i in range(1, 6)] == [81, 120, 134, 120, 81]
    assert "abilityMemberFrame" in app
    assert "for slot in [14, 2]" in app
    assert "x: 190 + CGFloat(frame.anchorX)" in app
    assert "y: 190 + CGFloat(frame.anchorY)" in app
    assert ".zIndex(3)" in app

    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)

        # 65-9 PNG 보조 청크 규격.
        validate_png(make_png())
        expect_error(
            lambda: validate_png(make_png(
                [(b"gAMA", b"\0\0\0\1"),
                 (b"gAMA", b"\0\0\0\1")])),
            "gAMA 중복")
        expect_error(
            lambda: validate_png(make_png(
                [(b"ABCD", b"1234")])),
            "미지 critical")
        expect_error(
            lambda: validate_png(make_png(
                [(b"tRNS", b"\0\0")])),
            "RGBA tRNS")
        for name, data in items.items():
            if name.endswith(".png"):
                validate_png(data)

        # 65-10/66-13/68-15/73-9 extract_pak 이름 검증.
        for entries, label in [
                ([("A.gif", b"1"), ("a.gif", b"2")], "대소문자"),
                ([(b"\xff\xff.gif", b"1")], "깨진 CP949"),
                ([(".hidden.obs", b"1")], "숨김"),
                ([("a.obs ", b"1")], "끝 공백"),
                ([("a\x01.obs", b"1")], "제어문자")]:
            bad = tmp / "bad.pak"
            bad.write_bytes(make_pak(entries))
            expect_error(lambda: read_pak(bad), label)
        empty = tmp / "empty.pak"
        empty.write_bytes(make_pak([]))
        expect_error(lambda: read_pak(empty), "빈 PAK")

        # 71-9 sprite_decode PAK 조회 대소문자.
        dup = tmp / "dup.pak"
        dup.write_bytes(make_pak(
            [("A.spr", b"1"), ("a.spr", b"2")]))
        expect_error(
            lambda: read_pak_entry(dup, "a.spr"), "PAK 대소문자")

        # 66-11/69-8/70-8/71-8/74-11 collect 검증.
        dice_dir = tmp / "Dice"
        (dice_dir / " OBS").mkdir(parents=True)
        (dice_dir / " OBS" / "x.obs").write_bytes(b"x")
        expect_error(lambda: collect(dice_dir), "공백 폴더")
        (dice_dir / " OBS").rename(dice_dir / "obs")
        (dice_dir / "OBS").mkdir()
        (dice_dir / "OBS" / "x.obs").write_bytes(b"y")
        expect_error(lambda: collect(dice_dir), "폴더 대소문자")
        import shutil
        shutil.rmtree(dice_dir)
        (dice_dir / ".hidden").mkdir(parents=True)
        (dice_dir / ".hidden" / "x.mp3").write_bytes(b"x")
        (dice_dir / "MapList.d1").write_bytes(b"x")
        expect_error(lambda: collect(dice_dir), "숨김 폴더 자원")
        shutil.rmtree(dice_dir / ".hidden")
        outside = tmp / "outside"
        outside.mkdir()
        (outside / "evil.obs").write_bytes(b"x")
        (dice_dir / "OBS").symlink_to(outside)
        expect_error(lambda: collect(dice_dir), "하위 폴더 심링크")

        # 69-12 pack 출력 심링크는 대상에 쓴다.
        target = tmp / "target.pak"
        target.write_bytes(b"OLD")
        link = tmp / "link.pak"
        link.symlink_to(target)
        pack({"MapList.d1": b"x"}, link)
        assert link.is_symlink()
        assert read_4lpk(target) == {"MapList.d1": b"x"}

        # 66-12 read_4lpk 도달 불가 이름 거부.
        # pack()이 먼저 거부하므로(76회차) 수동으로 만든다.
        bad_items = tmp / "bad4lpk.pak"
        expect_error(
            lambda: pack({"../evil.obs": b"x"}, bad_items),
            "pack ../ 이름")
        assert not bad_items.exists()
        name = b"../evil.obs"
        comp = zlib.compress(b"x")[2:-4]
        index = struct.pack("<H", len(name)) + name + struct.pack(
            "<QQQI", 12 + 2 + len(name) + 28, len(comp), 1,
            binascii.crc32(b"x") & 0xFFFFFFFF)
        bad_items.write_bytes(
            b"4LPK" + struct.pack("<II", 1, 1) + index + comp)
        expect_error(lambda: read_4lpk(bad_items), "4LPK ../ 이름")

        # 72-8 잔류 2X 제거.
        sample = {"CHM2X/chm_1.png": b"a",
                  "CHM2X/chm_999.png": b"b"}
        removed = prune_prefix(
            sample, "CHM2X/", {"CHM2X/chm_1.png"})
        assert removed == ["CHM2X/chm_999.png"]
        assert sample == {"CHM2X/chm_1.png": b"a"}

    # 66-8/75-11 ABL 게이지·꼬리.
    abl = parse_abl(items["ABL/0056.abl"])
    assert abl["gauge_cap"] == 74
    assert abl["trigger"] == 16 and abl["effect_type"] == 56
    assert abl["correction"] == 6
    expect_error(lambda: parse_abl(b"\0" * 260), "ABL 크기")
    expect_error(lambda: parse_crd(b"\0" * 100), "CRD 짧은 입력")
    expect_error(lambda: parse_tis(b"\0" * 100), "TIS 짧은 입력")
    veramod = read("add_veramod_awakened.py")
    assert 'struct.pack_into("<H", data, 326, 0)' in veramod

    # 68-14/71-10/71-11/72-9 dice_parse.
    expect_error(
        lambda: reachable_goals(
            {"width": 2, "height": 2, "cells": [""] * 4},
            [{"nodes": [{"x": 9, "y": 0, "link_type": 0,
                         "link_route": 0, "link_node": 0}]}]),
        "reachable 범위 밖")
    expect_error(
        lambda: parse_dmp(
            struct.pack("<II", 16, 12) + b"\0" * 264
            + struct.pack("<I", 1_000_000)),
        "DMP 거대 N")
    maplist = bytearray(1048 * 2 + 4)
    struct.pack_into("<II", maplist, 0, 1, 99)
    struct.pack_into("<II", maplist, 1048, 1, 0)
    struct.pack_into("<I", maplist, len(maplist) - 4, 2)
    expect_error(
        lambda: parse_maplist(bytes(maplist)), "MapList 중복/분류")
    # 분기 총수 1(빈 분기) 거부.
    mve = struct.pack(
        "<14I", 2, 0, 1, 0, 0, 0, 0, 0, 0,
        1, 1, 0, 0, 0)
    expect_error(lambda: parse_mve(mve), "MVE 빈 분기")

    # 66-15/69-9/72-10/73-14/75-8/75-14 sprite.
    palette = bytes(768)
    bad_segment = Frame(
        6, 10, 2, 0, 0,
        struct.pack("<HH", 1, 0) + bytes([0, 4]) + b"1234")
    expect_error(
        lambda: decode_frame(bad_segment, palette), "구간 b>3")
    bad_declared = Frame(
        7, 10, 2, 0, 0,
        struct.pack("<HH", 99, 0) + bytes([0, 1]) + b"1")
    expect_error(
        lambda: decode_frame(bad_declared, palette), "선언 구간 수")
    out_frame = Frame(
        7, 10, 2, 0, 0,
        struct.pack("<HH", 1, 8) + bytes([0, 3]) + b"123")
    expect_error(
        lambda: decode_frame(out_frame, palette), "프레임 밖 픽셀")
    # 현재 pak OBS 애니메이션 전수 파싱.
    slot_total = 0
    for name, data in items.items():
        if name.split("/")[0] in ("OBS", "OBS2", "OBS3"):
            slot_total += len(parse_animations(data))
    assert slot_total == 2573, slot_total
    # 애니메이션 뒤 쓰레기 거부.
    obs = bytearray(items["OBS/1025.obs"])
    obs += b"GARBAGE!"
    assert parse_animations(bytes(obs)) == []

    # 70-11/70-12/72-11/74-9/74-10/75-10 커스텀 도구.
    veramod_src = veramod
    assert "set(frames) == set(range(expected_max + 1))" \
        in veramod_src
    assert "페이로드 꼬리" in veramod_src
    assert "runs[0][0] <= 0xFFFF" in veramod_src
    assert "투명 간격" in veramod_src
    assert "_preview_sheet.png" in veramod_src
    assert "isinstance(value, bool)" in veramod_src
    nayatrei_src = read("add_nayatrei.py")
    assert "validate_pcm_wav" in nayatrei_src
    assert "출력 경로가 입력 원본과 같음" in nayatrei_src
    assert "미리보기 경로가 pak과 같음" in veramod_src
    for tool in ("add_avatar2x.py", "add_card2x.py",
                 "add_attribute2x.py", "add_portrait2x.py"):
        src = read(tool)
        assert "len(sys.argv) != 3" in src, tool
        assert "prune_prefix" in src, tool
    assert "(gw, gh) == (56, 69)" in read("add_portrait2x.py")

    # Swift 정적 확인: 아카이브/파서/캐시/필수 자원.
    for needle in [
            "isValidEntryPath",
            "entry.offset == cursor",
            "frameCounts: frameCounts",
            "startTick < totalTicks",
            "zeroPadding || longPadding",
            "isOBSContainer",
            "guard b <= 3",
            "declared == actual",
            "mapResourcesComplete",
            "bgmComplete",
            "uiImageCacheBytes",
            "storeUIImageCache",
            "cgImage.width <= 4096"]:
        assert needle in app, needle

    # Swift 정적 확인: 사운드/MIDI.
    for needle in [
            "lastBattleDiceAt = nil",
            "sanitizedEffectVolume",
            "effectDataCacheBytes",
            "markFailedEffect",
            "seed.magnitude",
            "data.count <= 64 * 1024 * 1024",
            "원본 SND 92개",
            "cbSize",
            "data가 fmt보다 앞선",
            "events.sort",
            "rawNotes.count < 50_000",
            "events.count <= 200_000",
            "endHeld(channel: channel, tick: tick,",
            "channels[channel].parameterSelection = 2",
            "End of Track 뒤 이벤트는 읽지 않는다",
            "선언 트랙 뒤 미지 청크",
            "템포 메타는 정확히 3바이트",
            "wetBuffer",
            "min(max(note.start, 0), 300)"]:
        assert needle in sound, needle
    # CC121이 서스테인을 끝낸다.
    cc121 = sound[sound.index("case 121:"):]
    assert "endAllHeld" in cc121[:1200]  # 76회차 초기화 추가

    # 문서 정정.
    assert "30,225,858바이트" in dice_doc
    assert "139건 중 138건" in dice_doc
    assert "12,056바이트" in dice_doc
    assert "앞 u32 21" in dice_doc
    assert "dice.pak 현재본은 1,037항목, 30,225,858바이트" \
        in sprite_doc
    assert "커스텀 초상" in ui_doc and "507" in ui_doc
    assert "범위 안 ADPCM 예외는 `2126/2128`" in rules_doc
    assert "voice_mapping.csv`는 2118~2200" in rules_doc
    assert "65~75회차 검수 자원" in skeleton_doc
    assert "어빌리티 제단" in skeleton_doc

    print("test_audit_65_75_resources OK")


if __name__ == "__main__":
    main()
