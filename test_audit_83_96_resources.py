#!/usr/bin/env python3
"""83~96회차 검수 자원/도구/문서/사운드 111건 적용 확인.

repo/와 ios-port/tools/ 양쪽 배치에서 Swift 원본·dice.pak·
원본 extracted를 찾으며, 못 찾으면 실패한다. dice.pak은
SND/312.snd 안티앨리어싱 재포장본을 고정한다.
"""
import binascii
import hashlib
import io
import os
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from dice_parse import (  # noqa: E402
    cstr, parse_abl, parse_chr, parse_crd, parse_dmo,
    parse_dmp, parse_maplist, parse_mve)
from extract_pak import read_pak  # noqa: E402
from pack_dice import (  # noqa: E402
    check_zip_limits, collect, collect_client, pack, read_4lpk,
    validate_gif, validate_png, validate_required_items,
    validate_resource_content)
from sprite_decode import parse_animations, parse_sprites  # noqa: E402
from add_card2x import parse_card2x_name  # noqa: E402
from add_avatar2x import parse_avatar2x_name  # noqa: E402
from add_portrait2x import parse_portrait2x_name  # noqa: E402
from add_attribute2x import parse_attribute2x_name  # noqa: E402
from add_veramod_awakened import (  # noqa: E402
    assert_frame_pixels_equal, composite, encode_obs,
    load_frames)
from add_nayatrei import (  # noqa: E402
    build_fast_attack_sound, build_portrait)
from simulate_rules import goal_distances  # noqa: E402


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


def extracted_path():
    candidates = [HERE.parent / "extracted" / "4LEAF",
                  HERE.parents[1] / "extracted" / "4LEAF"]
    found = next((c for c in candidates if c.exists()), None)
    assert found is not None, f"extracted 없음: {candidates}"
    return found


def expect_error(fn, label):
    try:
        fn()
    except (AssertionError, ValueError, KeyError, OSError):
        return
    raise AssertionError(f"거부해야 함: {label}")


def png_chunk(kind, body):
    return (struct.pack(">I", len(body)) + kind + body
            + struct.pack(
                ">I", binascii.crc32(kind + body) & 0xFFFFFFFF))


def make_png(color_type=6, extra=(), raw=None, bit_depth=8,
             interlace=0, width=1, height=1):
    ihdr = struct.pack(">IIBBBBB", width, height, bit_depth,
                       color_type, 0, 0, interlace)
    if raw is None:
        raw = {6: b"\0\xff\0\0\x80", 2: b"\0\xff\xff\xff",
               0: b"\0\xff", 3: b"\0\0", 4: b"\0\xff\x80"}[color_type]
    data = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr)
    for kind, body in extra:
        data += png_chunk(kind, body)
    data += png_chunk(b"IDAT", zlib.compress(raw))
    data += png_chunk(b"IEND", b"")
    return data


def make_original_pak(entries):
    header = bytearray(struct.pack("<I", len(entries)))
    body = bytearray()
    for name, data in entries:
        raw_name = name if isinstance(name, bytes) \
            else name.encode("cp949")
        header += raw_name.ljust(20, b"\0")[:20]
        header += struct.pack(
            "<II", len(body), len(body) + len(data) - 1)
        body += data
    return bytes(b ^ 0xFF for b in header) + bytes(body)


def main():
    app = read("FourLeafApp.swift")
    sound = read("SoundManager.swift")
    path = pak_path()
    raw_pak = path.read_bytes()
    # 88-9 재포장본 고정.
    assert len(raw_pak) == 30225858, len(raw_pak)
    assert hashlib.md5(raw_pak).hexdigest() == \
        "d0522beede237d6be6f44d3e838ff95a"
    items = read_4lpk(path)
    assert len(items) == 1037
    extracted = extracted_path()

    # 현재 pak 전 항목 본문 검증·파싱 통과.
    for name, data in items.items():
        validate_resource_content(name, data)
        if name.startswith("CHR/"):
            parse_chr(data)
        elif name.startswith("ABL/"):
            parse_abl(data)
        elif name.startswith("CRD/") and name.endswith(".crd"):
            parse_crd(data)
        elif name.endswith(".dmp"):
            parse_dmp(data)
        elif name.endswith(".dmo"):
            parse_dmo(data)
        elif name.endswith(".mve"):
            parse_mve(data)
    validate_required_items(items)
    assert len(collect(extracted / "Dice")) == 724
    assert len(collect_client(extracted)) == 122
    maps = parse_maplist(items["MapList.d1"])
    assert len(maps) == 25
    # OBS 애니메이션 슬롯 총수 유지.
    slots = sum(len(parse_animations(data))
                for name, data in items.items()
                if name.split("/")[0] in ("OBS", "OBS2", "OBS3")
                and name.endswith(".obs"))
    assert slots == 2573, slots

    # 88-9: 원본 SND2/2179에서 다시 만든 공격음과 일치.
    assert build_fast_attack_sound(items) == items["SND/312.snd"]

    # --- PNG (83-13, 84-10/11, 85-11, 87-10, 88-13,
    # 89-11, 91-11, 92-12, 96-8) ---
    validate_png(make_png())
    validate_png(make_png(extra=[(b"tEXt", b"a\0b"),
                                 (b"tEXt", b"c\0d")]))
    expect_error(lambda: validate_png(make_png(extra=[
        (b"sRGB", b"\0"),
        (b"iCCP", b"p\0" + b"\0" + zlib.compress(b"x"))])),
        "sRGB+iCCP")
    expect_error(lambda: validate_png(make_png(
        extra=[(b"gAMA", struct.pack(">I", 0))])), "gAMA 0")
    expect_error(lambda: validate_png(make_png(
        extra=[(b"cHRM", b"\0" * 32)])), "cHRM 0")
    expect_error(lambda: validate_png(make_png(
        color_type=2, extra=[(b"bKGD", b"\0" * 6)])),
        "RGB bKGD PLTE 앞 순서/길이")
    expect_error(lambda: validate_png(make_png(
        color_type=3,
        extra=[(b"PLTE", b"\0\0\0"), (b"bKGD", b"\0" * 6)])),
        "팔레트 bKGD 6바이트")
    expect_error(lambda: validate_png(make_png(
        extra=[(b"hIST", b"\0\0")])), "PLTE 없는 hIST")
    expect_error(lambda: validate_png(make_png(
        extra=[(b"sBIT", b"\x08\x08")])), "sBIT 길이")
    expect_error(lambda: validate_png(make_png(
        extra=[(b"acTL", struct.pack(">II", 1, 0))])),
        "APNG acTL")
    expect_error(lambda: validate_png(make_png(
        extra=[(b"zzZZ", b"x")])), "미지 ancillary")
    expect_error(lambda: validate_png(make_png(
        extra=[(b"tEXt", b"k\0" + b"x" * 1_000_001)])),
        "거대 ancillary")
    expect_error(lambda: validate_png(make_png(
        extra=[(b"tIME", b"\x07\xe8\x0d\x01\0\0\0")])),
        "tIME 월 13")
    # Adam7 1x1과 16비트 허용.
    validate_png(make_png(interlace=1))
    validate_png(make_png(
        bit_depth=16, raw=b"\0" + b"\xff\xff\0\0\0\0\x80\0"))
    # 불투명 PNG는 투명 요구에서 거부, CHM2X는 허용.
    opaque = make_png(raw=b"\0\xff\0\0\xff")
    expect_error(lambda: validate_png(
        opaque, require_transparent=True), "불투명 2x")
    validate_resource_content("CHM2X/x.png", opaque)
    expect_error(lambda: validate_resource_content(
        "CRD2X/x.png", opaque), "CRD2X 불투명")

    # --- 항목 경로/지문/상한 (83-8, 87-11, 88-14,
    # 89-10/12, 90-15) ---
    bmp = next(v for k, v in items.items()
               if k.lower().endswith(".bmp"))
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "x.pak"
        expect_error(lambda: pack(
            {"IMG/ß.bmp": bmp, "IMG/ss.bmp": bmp}, out), "ß/ss 중복")
        expect_error(lambda: pack(
            {"IMG/a\u202eb.bmp": b"x"}, out), "bidi 이름")
        expect_error(lambda: pack(
            {"IMG/a:b.bmp": b"x"}, out), "콜론 이름")
        expect_error(lambda: pack(
            {"OBS/0001.OBS": b"x"}, out), "대문자 확장자")
        # 압축크기 0 항목 거부.
        pack({"IMG/a.bmp": bmp}, out)
        raw = bytearray(out.read_bytes())
        # 헤더: magic4 count4, 항목: 이름길이2 이름 압축4 해제4 crc4
        name_len = struct.unpack_from("<H", raw, 8)[0]
        struct.pack_into("<I", raw, 8 + 2 + name_len, 0)
        out.write_bytes(bytes(raw))
        expect_error(lambda: read_4lpk(out), "압축크기 0")

    # --- 파서 검증 (84-8, 85-7/8/9, 87-14, 92-14,
    # 93-11, 94-15, 95-12/13/14/15) ---
    expect_error(lambda: cstr(b"\xff\xff\0"), "깨진 CP949")
    chr_data = bytearray(next(v for k, v in items.items()
                              if k.startswith("CHR/")))
    struct.pack_into("<H", chr_data, 448 + 4, 99)
    expect_error(lambda: parse_chr(bytes(chr_data)), "CHR stat")
    abl = bytearray(next(v for k, v in items.items()
                         if k.startswith("ABL/")))
    struct.pack_into("<I", abl, 328, 1)
    expect_error(lambda: parse_abl(bytes(abl)), "ABL @328")
    crd = bytearray(next(v for k, v in items.items()
                         if k.startswith("CRD/")
                         and k.endswith(".crd")))
    crd[64:80] = b"x.png".ljust(16, b"\0")
    expect_error(lambda: parse_crd(bytes(crd)), "CRD .spr 아님")
    expect_error(lambda: parse_dmo(
        struct.pack("<IIIII", 1, 512, 512, 0, 0)), "DMO 512")
    maplist = bytearray(items["MapList.d1"])
    struct.pack_into("<I", maplist, 0, 0)
    expect_error(lambda: parse_maplist(bytes(maplist)),
                 "MapList ID 0")
    # FAST 스프라이트 뒤 쓰레기 거부.
    spr = next(v for k, v in items.items()
               if k.endswith(".spr"))
    expect_error(lambda: parse_sprites(spr + b"junk"),
                 "SPR 후행 쓰레기")
    # dice_parse 원본 전수: 고아 0170.mve 보고 포함.
    result = subprocess.run(
        [sys.executable, str(HERE / "dice_parse.py"),
         str(extracted / "Dice"), "--verify"],
        capture_output=True, text=True)
    assert result.returncode == 0, result.stderr
    assert "0170.mve" in result.stdout

    # --- extract/collect (85-14, 86-12/13, 87-12, 88-15/16,
    # 89-13, 91-12, 92-13/15, 93-9/12) ---
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        for bad in ("a.", "CON", "a:b", "a|b"):
            pak_file = tmp / "OBS.pak"
            pak_file.write_bytes(make_original_pak(
                [(bad, b"x")]))
            expect_error(
                lambda: read_pak(pak_file), f"항목명 {bad!r}")
        # 패딩 nonzero / 20바이트 비종료 거부.
        name = bytearray(b"a.obs".ljust(20, b"\0"))
        name[10] = 1
        pak_file = tmp / "OBS.pak"
        pak_file.write_bytes(make_original_pak(
            [(bytes(name), b"x")]))
        expect_error(lambda: read_pak(pak_file), "패딩 nonzero")
        pak_file.write_bytes(make_original_pak(
            [(b"a" * 20, b"x")]))
        expect_error(lambda: read_pak(pak_file), "비종료 이름")
        # 카탈로그 하드링크가 입력 PAK를 덮지 않는다.
        pak_file.write_bytes(make_original_pak(
            [("a.obs", b"x")]))
        catalog = tmp / "catalog.txt"
        os.link(pak_file, catalog)
        result = subprocess.run(
            [sys.executable, str(HERE / "extract_pak.py"),
             str(pak_file), "--out", str(tmp / "out"),
             "--catalog", str(catalog)],
            capture_output=True, text=True)
        assert result.returncode != 0, result.stdout
        # 숨김/심링크 PAK 폴더 모드 거부, .pak 폴더 거부,
        # 숨김 하위 파일, 대소문자 폴더 충돌, 하드링크.
        src = tmp / "src"
        src.mkdir()
        (src / ".hidden.pak").write_bytes(
            make_original_pak([("a.obs", b"x")]))
        expect_error(lambda: collect(src), "숨김 pak")
        (src / ".hidden.pak").unlink()
        (src / "OBS.pak").mkdir()
        expect_error(lambda: collect(src), ".pak 폴더")
        (src / "OBS.pak").rmdir()
        (src / "OBS").mkdir()
        (src / "obs").mkdir()
        expect_error(lambda: collect(src), "대소문자 폴더")
        (src / "obs").rmdir()
        (src / "OBS" / ".hidden").write_bytes(b"x")
        expect_error(lambda: collect(src), "숨김 하위 파일")
        (src / "OBS" / ".hidden").unlink()
        target = tmp / "outside.obs"
        target.write_bytes(b"x")
        os.link(target, src / "OBS" / "a.obs")
        expect_error(lambda: collect(src), "하드링크 수집")
        # GIF 디스크립터 검증.
        gif = next(v for k, v in items.items()
                   if k.lower().endswith(".gif"))
        validate_gif(gif)
        expect_error(lambda: validate_gif(gif + b"x"),
                     "GIF 후행 쓰레기")

    # --- add_*2x/커스텀 도구 (90-16, 91-15, 93-13/14,
    # 94-11/12/13/14, 96-11) ---
    assert parse_card2x_name(
        "frame0_folder/0008_x_frame1_y.png") == ("0008", 1)
    assert parse_avatar2x_name(
        "OBS1187_frame03_62x70_x.png") == (3, 62, 70)
    assert parse_portrait2x_name(
        "chm_507_x_56x69_y.png") == 507
    assert parse_attribute2x_name(
        "Attribute_row2_x_20x22_y.png") == (0, 2, 20, 22)
    expect_error(lambda: parse_avatar2x_name(
        "OBS1_frame03_62x70_10x10.png"), "토큰 2개")
    with zipfile.ZipFile(io.BytesIO(), "w") as archive:
        pass
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as archive:
        archive.writestr("a.png", b"x" * 100)
    buf.seek(0)
    with zipfile.ZipFile(buf) as archive:
        expect_error(lambda: check_zip_limits(
            archive, max_total_bytes=10), "zip 총량 상한")
    from PIL import Image
    image = Image.new("RGBA", (2, 2), (255, 0, 0, 255))
    expect_error(lambda: encode_obs(
        [(image, 0, 0)], [[(0, 1, 0)]],
        slots=[(0, 0, 10, 0, [(0, 1, 40000, 0, 0, 0)], [])]),
        "encode_obs i16")
    rgba = bytes([0, 255, 0, 255] * 4)
    expect_error(lambda: assert_frame_pixels_equal(
        rgba, image, "x"), "커스텀 OBS 색 비교")
    expect_error(lambda: composite(
        (Image.new("RGBA", (10, 10)), 0, 0),
        (Image.new("RGBA", (10, 10)), 3000, 0)),
        "composite 캔버스 상한")
    with tempfile.TemporaryDirectory() as tmp:
        face = Path(tmp) / "face.png"
        Image.new("RGBA", (4, 4), (255, 0, 0, 0)).save(face)
        portrait = build_portrait(face)
        assert portrait  # 투명 입력도 흰 배경 합성으로 생성
        frames_zip = Path(tmp) / "frames.zip"
        with zipfile.ZipFile(frames_zip, "w") as archive:
            buf2 = io.BytesIO()
            Image.new("RGBA", (2, 2)).save(buf2, "PNG")
            archive.writestr(
                "frame_000_x2000_y0.png", buf2.getvalue())
        expect_error(lambda: load_frames(frames_zip),
                     "load_frames 오프셋 상한")

    # 89-9: goal_distances가 워프 지름길을 반영한다.
    nodes = [{"x": i, "y": 0, "direction": 0,
              "link_type": 0, "link_route": 0,
              "link_node": 0} for i in range(6)]
    nodes[1]["link_type"] = 10
    nodes[1]["link_route"] = 0
    nodes[1]["link_node"] = 4
    routes = [{"nodes": nodes}]
    tiles = {(0, i): "" for i in range(6)}
    tiles[(0, 5)] = "종료"
    dist = goal_distances(routes, tiles)
    assert dist[(0, 0)] == 2, dist

    # --- Swift 정적 마커 ---
    for marker in [
        "foldedName", "256_000_000", "candidateIDs",
        "failedChessmanIDs", "markFailedSprite",
        "storeAnimationCache", "spriteLayoutsDetail",
        "isValidRecord", "frame == 0 || frame == 1",
        "cropped.width == Int(crop.width)",
        "2_000_000",
    ]:
        assert marker in app, marker
    assert '"Dialog/"' not in app.split(
        "requiredPrefixes")[1].split("]")[0]
    # 빌드 오류 회귀: 실패 키 기록은 자기 재귀 호출이 아니라
    # Set.insert의 inserted를 봐야 한다(Void에는 inserted 없음).
    assert "failedSpriteKeys.insert(key).inserted" in app
    assert "failedUIImageEntries.insert(key).inserted" in app
    assert "markFailedSprite(key).inserted" not in app
    assert "markFailedUIImage(key).inserted" not in app
    for marker in [
        "isInterrupted", "bgmWasPlayingBeforeInterruption",
        "configureSession() -> Bool", "decodeALaw",
        "decodeMuLaw", "0xFFFE", "1 << 20",
        "struct ChannelState", "isReset", "smpteOffsetSeconds",
        "sostenutoCaptured", "hatClosers", "kitDecay",
        "polyResets", "glideFromPitch",
    ]:
        assert marker in sound, marker
    # 문서 지문 갱신.
    for doc in ("DICE_DATA.md", "SPRITE_DATA.md",
                "APP_SKELETON.md", "UI_RESOURCES.md"):
        text = read(doc)
        assert "d0522beede237d6be6f44d3e838ff95a" in text, doc
        assert "30,225,858" in text, doc
    assert "빈 896바이트 블록을" in read("SPRITE_DATA.md")
    print("83~96회차 자원/도구/문서/사운드 111건 확인 통과")


if __name__ == "__main__":
    main()
