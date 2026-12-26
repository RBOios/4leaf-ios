#!/usr/bin/env python3
"""122~133회차 검수 자원/도구/문서 96건 중 Python·문서 담당분 확인.

Swift 담당 건(122-15·16, 123-9·10, 124-15, 125-13·15·16,
126-14~16, 127-9·15, 128-13, 129-15·16, 130-11·12·16,
131-15·16, 132-10·13·14·16, 133-14)은 여기서 보지 않는다.
128-12는 Python RF64 부분만 본다.
repo/python과 ios-port/tools 양쪽 배치에서 dice.pak·문서·
원본 extracted를 찾으며, 못 찾으면 실패한다.
"""
import binascii
import hashlib
import io
import json
import os
import struct
import subprocess
import sys
import tempfile
import time
import zipfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from dice_parse import (  # noqa: E402
    cstr, parse_abl, parse_maplist, parse_mve, parse_tis,
    reachable_goals)
from extract_pak import read_pak  # noqa: E402
from pack_dice import (  # noqa: E402
    collect, pack, read_4lpk, validate_bmp, validate_gif,
    validate_mp3, validate_png, validate_required_items,
    validate_resource_content, validate_snd_wav)
from sprite_decode import parse_animations, parse_sprites  # noqa: E402
from add_avatar2x import parse_avatar2x_name  # noqa: E402
from add_card2x import parse_card2x_name  # noqa: E402
from add_portrait2x import parse_portrait2x_name  # noqa: E402
from add_attribute2x import parse_attribute2x_name  # noqa: E402


def find(*candidates):
    for cand in candidates:
        if cand.exists():
            return cand
    raise AssertionError(f"파일 없음: {candidates}")


def pak_path():
    return find(HERE.parent / "dice.pak",
                HERE.parents[1] / "dice.pak")


def doc_text(name):
    return find(HERE.parent / name,
                HERE.parents[1] / "repo" / name).read_text(
                    encoding="utf-8")


def source_text(name):
    return (HERE / name).read_text(encoding="utf-8")


def expect_error(fn, label):
    try:
        fn()
    except (AssertionError, ValueError, KeyError, OSError,
            SystemExit):
        return
    raise AssertionError(f"거부해야 함: {label}")


def png_chunk(kind, body):
    return (struct.pack(">I", len(body)) + kind + body
            + struct.pack(
                ">I", binascii.crc32(kind + body) & 0xFFFFFFFF))


def make_png(extra=(), width=1, height=1):
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    raw = b"".join(
        b"\0" + b"\xff\0\0\x80" * width for _ in range(height))
    data = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr)
    for kind, body in extra:
        data += png_chunk(kind, body)
    data += png_chunk(b"IDAT", zlib.compress(raw))
    data += png_chunk(b"IEND", b"")
    return data


def make_bmp(width=1, height=1, palette=256, gap=0,
             reserved=0, pad_byte=0, trailing=b"",
             ppm=(0, 0), important=0):
    row = ((8 * width + 31) // 32) * 4
    offset = 54 + palette * 4 + gap
    data = bytearray(offset + row * height + len(trailing))
    data[:2] = b"BM"
    struct.pack_into("<I", data, 2, len(data))
    struct.pack_into("<I", data, 10, offset)
    struct.pack_into("<I", data, 14, 40)
    struct.pack_into("<iiHHI", data, 18, width, height, 1, 8, 0)
    struct.pack_into("<iiII", data, 38, ppm[0], ppm[1],
                     palette, important)
    for i in range(palette):
        data[54 + i * 4 + 3] = reserved
    for y in range(height):
        for x in range(width, row):
            data[offset + y * row + x] = pad_byte
    if trailing:
        data[-len(trailing):] = trailing
    return bytes(data)


def make_wav(extra_chunks=(), fmt_code=1, channels=1, rate=22050,
             bits=16, data_size=8, fmt_extra=b"", rf64=False):
    block_align = channels * bits // 8 if fmt_code == 1 else 2048
    fmt = struct.pack(
        "<HHIIHH", fmt_code, channels, rate,
        rate * block_align, block_align, bits) + fmt_extra
    chunks = [(b"fmt ", fmt), *extra_chunks,
              (b"data", bytes(data_size))]
    body = b"WAVE"
    if rf64:
        riff_size = 4 + 8 + 28 + sum(
            8 + len(c) + (len(c) & 1) for _, c in chunks)
        body += b"ds64" + struct.pack(
            "<IQQQI", 28, riff_size, data_size,
            data_size // block_align, 0)
    for kind, payload in chunks:
        declared = 0xFFFFFFFF if rf64 and kind == b"data" \
            else len(payload)
        body += kind + struct.pack("<I", declared) + payload
        if len(payload) & 1:
            body += b"\0"
    magic = b"RF64" if rf64 else b"RIFF"
    size_field = 0xFFFFFFFF if rf64 else len(body)
    return magic + struct.pack("<I", size_field) + body


def make_original_pak(entries):
    header = bytearray(struct.pack("<I", len(entries)))
    body = bytearray()
    for name, data in entries:
        start = len(body)
        body += data
        header += name.encode().ljust(20, b"\0")
        header += struct.pack("<II", start, len(body) - 1)
    raw = bytes(header) + bytes(body)
    return bytes(b ^ 0xFF for b in raw[:len(header)]) \
        + raw[len(header):]


def main():
    path = pak_path()
    raw_pak = path.read_bytes()
    # 133-15 현재본 지문 실측.
    assert len(raw_pak) == 30256721, len(raw_pak)
    assert hashlib.md5(raw_pak).hexdigest() == \
        "6e016e8526f54170fd10aefe6d1513f7"
    items = read_4lpk(path)
    assert len(items) == 1037
    assert sum(len(v) for v in items.values()) == 49483131
    for name, data in items.items():
        validate_resource_content(name, data)
    validate_required_items(items)

    # --- dice_parse (122-9·10, 124-14, 126-10, 128-14·16,
    # 130-15, 131-9, 133-9·16) ---
    mve_name = next(k for k in items if k.endswith(".mve")
                    and len(parse_mve(items[k])) > 1)
    routes = parse_mve(items[mve_name])
    assert routes[1]["header"][2] == routes[
        routes[1]["parent_route"]]["nodes"][
            routes[1]["start_node"]]["dir"]
    ints = list(struct.unpack(
        f"<{len(items[mve_name]) // 4}I", items[mve_name]))
    # 첫 분기 헤더 위치: 3 + 본경로 노드*6.
    hdr_pos = 3 + len(routes[0]["nodes"]) * 6
    bad = list(ints)
    bad[hdr_pos + 2] = 99
    expect_error(
        lambda: parse_mve(struct.pack(f"<{len(bad)}I", *bad)),
        "122-10 분기 헤더[2]")
    bad = list(ints)
    bad[3 + 6] = 1 if ints[3 + 6] != 1 else 4  # 둘째 노드 방향
    expect_error(
        lambda: parse_mve(struct.pack(f"<{len(bad)}I", *bad)),
        "131-9 방향 델타")
    abl344 = next(v for k, v in items.items()
                  if k.startswith("ABL/") and len(v) == 344)
    assert parse_abl(abl344)["extra_tail"] == [100, 0]
    expect_error(lambda: parse_abl(abl344[:336] + b"\xff" * 8),
                 "124-14 ABL 꼬리")
    tis = next(v for k, v in items.items() if k.startswith("TIS/"))
    assert (parse_tis(tis)["field276"],
            parse_tis(tis)["field278"]) == (65, 17)
    bad_tis = bytearray(tis)
    struct.pack_into("<HH", bad_tis, 276, 9999, 8888)
    expect_error(lambda: parse_tis(bytes(bad_tis)), "126-10 TIS")
    expect_error(lambda: cstr(b"A" * 64), "128-14 cstr NUL")
    assert "507·509·510" in source_text("dice_parse.py")
    maplist = bytearray(items["MapList.d1"])
    maplist[8:24] = " x\n".encode().ljust(16, b"\0")
    expect_error(lambda: parse_maplist(bytes(maplist)),
                 "130-15 맵 이름 공백")
    big_maplist = bytes(1001 * 1048) + struct.pack("<I", 1001)
    expect_error(lambda: parse_maplist(big_maplist),
                 "133-16 맵 1001개")
    expect_error(
        lambda: reachable_goals(
            {"width": 2, "height": 1, "cells": ["일반", "종료"]},
            [{"nodes": [{"x": -1, "y": 0, "link_type": 0,
                         "link_route": 0, "link_node": 0}]}]),
        "133-9 음수 좌표")
    # 122-9 종료 셀 없는 맵은 dice_parse --verify가 거부한다
    # (원본 대조는 main의 assert, 여기서는 소스로 확인).
    dice_src = source_text("dice_parse.py")
    assert "goals and len(reached) == len(goals)" in dice_src
    assert "coord_ok == node_total" in dice_src

    # --- PNG (122-11, 124-11·12·13, 125-10·11, 131-12·13,
    # 132-11) ---
    validate_png(make_png(extra=[(
        b"tIME", struct.pack(">HBBBBB", 2016, 12, 31, 23, 59, 60))]))
    expect_error(lambda: validate_png(make_png(extra=[(
        b"tIME", struct.pack(">HBBBBB", 2023, 1, 1, 12, 0, 60))])),
        "122-11 윤초 아닌 60초")
    pcal = b"cal\0" + struct.pack(">iiB", 0, 255, 0) \
        + b"\0" + b"1_0\0 +2 "
    expect_error(lambda: validate_png(
        make_png(extra=[(b"pCAL", pcal)])), "124-11 pCAL 표기")
    validate_png(make_png(extra=[(
        b"pCAL", b"cal\0" + struct.pack(">iiB", 0, 255, 0)
        + b"\0" + b"1.0\0-2")]))
    # 필수 태그(desc·wtpt·원색·전송)를 갖춘 mntr
    # 프로필. 태그 0개 프로필은 176회차 14번으로
    # 거부되므로 정상 프로필 형태로 만든다.
    _tags = [(b"desc", b"desc" + b"\0" * 4 + b"test\0\0\0\0"),
             (b"wtpt", b"xyz " + b"\0" * 16),
             (b"rXYZ", b"xyz " + b"\0" * 16),
             (b"gXYZ", b"xyz " + b"\0" * 16),
             (b"bXYZ", b"xyz " + b"\0" * 16),
             (b"rTRC", b"curv" + b"\0" * 8),
             (b"gTRC", b"curv" + b"\0" * 8),
             (b"bTRC", b"curv" + b"\0" * 8)]
    _data_off = 132 + len(_tags) * 12
    profile = bytearray(_data_off)
    _offset = _data_off
    for _index, (_sig, _data) in enumerate(_tags):
        struct.pack_into(">4sII", profile,
                         132 + _index * 12, _sig,
                         _offset, len(_data))
        profile += _data
        _offset += len(_data)
    struct.pack_into(">I", profile, 0, len(profile))
    struct.pack_into(">I", profile, 128, len(_tags))
    profile[12:16] = b"mntr"
    profile[16:20] = b"RGB "
    profile[20:24] = b"XYZ "
    profile[36:40] = b"acsp"
    profile[64] = 0
    iccp = b"icc\0\0" + zlib.compress(bytes(profile))
    validate_png(make_png(extra=[(b"iCCP", iccp)]))
    for mutate in (
            lambda p: p.__setitem__(64, 99),
            lambda p: p.__setitem__(slice(12, 16), b"xxxx"),
            lambda p: p.__setitem__(slice(16, 20), b"CMYK"),
            lambda p: p.__setitem__(slice(20, 24), b"XXXX"),
            lambda p: struct.pack_into(">I", p, 128, 999999)):
        bad_profile = bytearray(profile)
        mutate(bad_profile)
        expect_error(lambda bp=bytes(bad_profile): validate_png(
            make_png(extra=[(
                b"iCCP", b"icc\0\0" + zlib.compress(bp))])),
            "124-12/125-10 iCCP")
    for lang in (b"123", b"en--US", b"-en", b"en-"):
        itxt = b"key\0\0\0" + lang + b"\0\0text"
        expect_error(lambda itxt=itxt: validate_png(
            make_png(extra=[(b"iTXt", itxt)])),
            "125-11 iTXt 언어 태그")
    validate_png(make_png(extra=[(
        b"iTXt", b"key\0\0\0en-US\0\0text")]))
    exif_odd = b"II*\0" + struct.pack("<I", 9) + b"\0" * 8
    expect_error(lambda: validate_png(
        make_png(extra=[(b"eXIf", exif_odd)])), "124-13 eXIf 홀수")
    def exif_orientation(value):
        return b"II*\0" + struct.pack("<IH", 8, 1) \
            + struct.pack("<HHIHH", 0x0112, 3, 1, value, 0) \
            + struct.pack("<I", 0)
    validate_png(make_png(extra=[(b"eXIf", exif_orientation(1))]))
    expect_error(lambda: validate_png(make_png(extra=[(
        b"eXIf", exif_orientation(6))])), "131-13 eXIf 방향")
    validate_png(make_png(extra=[(b"cICP", bytes([9, 13, 0, 1]))]))
    # mDCv/cLLI는 cICP 뒤에만 온다(144회차 11번).
    validate_png(make_png(extra=[
        (b"cICP", bytes([9, 16, 0, 1])),
        (b"mDCv", struct.pack(
            ">8HII", 15635, 16450, 32000, 16500,
            15000, 30000, 7500, 3000,
            10000000, 500))]))
    validate_png(make_png(extra=[
        (b"cICP", bytes([9, 16, 0, 1])),
        (b"cLLI", struct.pack(">II", 10000000, 4000000))]))
    assert "alpha_slice" in source_text("pack_dice.py")
    assert "현재 215장" in source_text("pack_dice.py")

    # --- MP3/BMP/GIF/WAV (122-12·13, 125-12, 126-9·13,
    # 128-11·12, 129-10·13, 130-9) ---
    mp3_frame = b"\xff\xfb\x90\0" + bytes(417 - 4)
    validate_mp3(mp3_frame, "x.mp3")
    ape_footer = b"APETAGEX" + struct.pack(
        "<IIII", 2000, 32, 0, 0) + bytes(8)
    validate_mp3(mp3_frame + ape_footer, "x.mp3")
    validate_mp3(mp3_frame + b"TAG+" + bytes(223)
                 + b"TAG" + bytes(125), "x.mp3")
    validate_bmp(make_bmp(), "x.bmp")
    expect_error(lambda: validate_bmp(
        make_bmp(reserved=0xFF), "x.bmp"), "122-13 팔레트 예약")
    expect_error(lambda: validate_bmp(
        make_bmp(width=1, palette=2, pad_byte=0xAA), "x.bmp"),
        "122-13 행 패딩")
    expect_error(lambda: validate_bmp(
        make_bmp(palette=2, gap=100), "x.bmp"), "126-13 BMP 간격")
    expect_error(lambda: validate_bmp(
        make_bmp(trailing=bytes(100)), "x.bmp"), "128-11 BMP 후행")
    validate_bmp(make_bmp(trailing=b"\0\0"), "x.bmp")
    expect_error(lambda: validate_bmp(
        make_bmp(palette=2, ppm=(-1, -9999), important=9999),
        "x.bmp"), "129-13 BMP ppm/important")
    gif = next(v for k, v in items.items()
               if k.lower().endswith(".gif"))
    validate_gif(gif)
    no_table = bytearray(gif)
    # 전역 색상표 없는 합성 GIF(126-9).
    synth_gif = (b"GIF89a" + struct.pack("<HHBBB", 1, 1, 0, 0, 0)
                 + b",\0\0\0\0\1\0\1\0\0\2\2D\1\0;")
    expect_error(lambda: validate_gif(synth_gif), "126-9 색상표 없음")
    huge_gif = bytearray(gif)
    struct.pack_into("<HH", huge_gif, 6, 65535, 65535)
    expect_error(lambda: validate_gif(bytes(huge_gif)),
                 "130-9 GIF 논리 화면")
    validate_snd_wav(make_wav(), "x.snd")
    validate_snd_wav(make_wav(rf64=True), "x.snd")
    cue = struct.pack("<I", 1) + struct.pack(
        "<II4sIII", 1, 999999, b"data", 0, 0, 999999)
    expect_error(lambda: validate_snd_wav(
        make_wav(extra_chunks=[(b"cue ", cue)]), "x.snd"),
        "125-12 cue 위치")
    smpl = bytes(28) + struct.pack("<II", 1, 0) + struct.pack(
        "<IIIIII", 1, 0, 999999, 999999, 0, 0)
    expect_error(lambda: validate_snd_wav(
        make_wav(extra_chunks=[(b"smpl", smpl)]), "x.snd"),
        "125-12 smpl 루프")
    adpcm_bad = make_wav(
        fmt_code=2, channels=1, rate=44100, bits=4,
        data_size=304, fmt_extra=struct.pack("<HH", 2, 0))
    # predictor 99·delta -1 블록을 data에 넣는다.
    adpcm_bad = bytearray(adpcm_bad)
    data_at = adpcm_bad.index(b"data") + 8
    adpcm_bad[data_at] = 99
    struct.pack_into("<h", adpcm_bad, data_at + 1, -1)
    expect_error(lambda: validate_snd_wav(
        bytes(adpcm_bad), "x.snd"), "129-10 ADPCM")

    # --- pack/collect/resource (123-12·13, 124-9·10, 125-9,
    # 129-11, 130-10·14, 131-10, 132-9·12) ---
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        out = tmp / "x.pak"
        for bad_name in ("CON.txt", "a?.txt", "trailing.",
                         "x<1>.txt", "OBS/CON.obs"):
            expect_error(
                lambda n=bad_name: pack({n: b"x"}, out),
                f"124-10 이름 {bad_name}")
        expect_error(lambda: pack(
            {"OBS/empty.xyz": b"", "MapList.d1": b"x"}, out),
            "123-13 0바이트")
        expect_error(lambda: pack(
            {"SND2/2187.snd": items["SND2/2187.snd"],
             "SND3/2187.snd": items["SND/0000.snd"]
             if "SND/0000.snd" in items else b"x"}, out),
            "129-11 SND 복사본")
        src = tmp / "src"
        (src / ".hidden").mkdir(parents=True)
        (src / "a.txt").write_bytes(b"x")
        os.mkfifo(src / ".hidden" / "pipe.obs")
        expect_error(lambda: collect(src), "123-12 숨김 FIFO")
        (src / ".hidden" / "pipe.obs").unlink()
        (src / ".hidden" / "broken.obs").symlink_to(
            src / "없음.obs")
        expect_error(lambda: collect(src), "123-12 숨김 깨진 심링크")
        (src / ".hidden" / "broken.obs").unlink()
        (src / ".hidden").rmdir()
        (src / "EMPTY").mkdir()
        expect_error(lambda: collect(src), "130-14 빈 폴더")
    garbage = b"\0\xffgarbage" * 10
    for name in ("BNR/4001.bnr", "BNR/6001.bnr", "Dice.ini",
                 "dice_banner.ini", "G3P1.crd",
                 "CRD/CardList.ini"):
        expect_error(
            lambda n=name: validate_resource_content(n, garbage),
            f"125-9 {name}")
    opaque = make_png()
    # make_png 픽셀 알파 0x80이라 투명 픽셀이 있다. 불투명본으로.
    opaque = make_png()
    raw = b"\0\xff\0\0\xff"
    opaque = (b"\x89PNG\r\n\x1a\n"
              + png_chunk(b"IHDR", struct.pack(
                  ">IIBBBBB", 1, 1, 8, 6, 0, 0, 0))
              + png_chunk(b"IDAT", zlib.compress(raw))
              + png_chunk(b"IEND", b""))
    expect_error(lambda: validate_resource_content(
        "crd2x/x.png", opaque), "130-10 접두사 대소문자")
    expect_error(lambda: validate_resource_content(
        "crd/0008.crd", garbage), "130-10 CRD 대소문자")
    obs = bytearray(items["OBS/510.obs"])
    # 첫 프레임 앵커 위치: u32 수 + 128 헤더 + 12 프레임 헤더.
    struct.pack_into("<hh", obs, 4 + 128 + 8, 32767, -32768)
    expect_error(lambda: validate_resource_content(
        "OBS/510.obs", bytes(obs)), "124-9 앵커 극단값")
    for removed in ("OBS/1085.obs", "CHR/0106.chr",
                    "OBS/510.obs", "ABL/0900.abl"):
        reduced = {k: v for k, v in items.items() if k != removed}
        expect_error(lambda r=reduced: validate_required_items(r),
                     f"131-10/132-9 참조 누락 {removed}")
    # 132-12 중복 검사는 집합 기반이다.
    many = make_original_pak(
        [(f"a{i:05d}.obs", b"x") for i in range(5000)])
    with tempfile.TemporaryDirectory() as tmp_name:
        many_path = Path(tmp_name) / "many.pak"
        many_path.write_bytes(many)
        started = time.time()
        assert len(read_pak(many_path)) == 5000
        assert time.time() - started < 2.0

    # --- extract_pak (123-15, 124-16, 126-12, 127-12,
    # 131-14, 132-15, 133-11) ---
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        pak_file = tmp / "ABL.pak"
        pak_file.write_bytes(make_original_pak(
            [("0019.abl", b"data")]))
        def run_extract(*args):
            return subprocess.run(
                [sys.executable, str(HERE / "extract_pak.py"),
                 *map(str, args)], capture_output=True, text=True,
                timeout=10)
        catalog = tmp / "catalog.json"
        catalog.write_text("sentinel", encoding="utf-8")
        result = run_extract(pak_file, "--catalog", catalog)
        assert result.returncode != 0
        assert catalog.read_text(encoding="utf-8") == "sentinel"
        catalog.unlink()
        target = tmp / "target.json"
        target.write_text("sentinel", encoding="utf-8")
        catalog.symlink_to(target)
        result = run_extract(pak_file, "--catalog", catalog)
        assert result.returncode != 0
        assert target.read_text(encoding="utf-8") == "sentinel"
        catalog.unlink()
        os.mkfifo(catalog)
        result = run_extract(pak_file, "--catalog", catalog)
        assert result.returncode != 0
        catalog.unlink()
        fifo_pak = tmp / "in.pak"
        os.mkfifo(fifo_pak)
        result = run_extract(fifo_pak, "--out", tmp / "out")
        assert result.returncode != 0
        fifo_pak.unlink()
        in_dir = tmp / "input"
        in_dir.mkdir()
        (in_dir / "BNR.pak").write_bytes(pak_file.read_bytes())
        os.mkfifo(in_dir / "ghost.pak")
        result = run_extract(in_dir, "--catalog", tmp / "c.json")
        assert result.returncode != 0, result.stdout
        (in_dir / "ghost.pak").unlink()
        result = run_extract(in_dir, "--out", in_dir / "out")
        assert result.returncode != 0
        colon_pak = tmp / "a:b.pak"
        colon_pak.write_bytes(pak_file.read_bytes())
        result = run_extract(colon_pak, "--out", tmp / "out2")
        assert result.returncode != 0
        # 정상 추출+catalog 원자 쓰기.
        result = run_extract(
            pak_file, "--out", tmp / "out3",
            "--catalog", tmp / "ok.json")
        assert result.returncode == 0, result.stderr
        assert (tmp / "out3" / "ABL" / "0019.abl").read_bytes() \
            == b"data"
        assert json.loads((tmp / "ok.json").read_text(
            encoding="utf-8"))

    # --- sprite_decode (123-16, 127-13, 133-12) ---
    sprite_src = source_text("sprite_decode.py")
    assert "8,150프레임" in sprite_src
    assert "2,591슬롯" in sprite_src
    assert "OBS 계열 252개" in sprite_src
    with tempfile.TemporaryDirectory() as tmp_name:
        single = Path(tmp_name) / "single.png"
        single.write_bytes(b"sentinel")
        result = subprocess.run(
            [sys.executable, str(HERE / "sprite_decode.py"),
             str(path), "--entry", "OBS/1187.obs",
             "-o", str(single)], capture_output=True, text=True)
        assert result.returncode != 0
        assert single.read_bytes() == b"sentinel"
    result = subprocess.run(
        [sys.executable, str(HERE / "sprite_decode.py"),
         str(path), "--entry", "OBS/1164.obs", "--animations"],
        capture_output=True, text=True)
    assert result.returncode == 0, result.stderr
    assert "(5, 2)" in result.stdout

    # --- add_*2x (122-14, 123-11, 126-11) ---
    assert parse_avatar2x_name(
        r"folder\OBS1187_frame00_75x70_2x.png") == (0, 75, 70)
    assert parse_card2x_name(
        r"folder\0008_x_frame1_2x.png") == ("0008", 1)
    assert parse_portrait2x_name(
        r"folder\chm_507_x_56x69_2x.png") == 507
    assert parse_attribute2x_name(
        r"folder\Attribute_row0_x_20x22_2x.png") == (0, 0, 20, 22)
    for fn, arg in (
            (parse_portrait2x_name, "chm_٥٠٧_x_56x69_2x.png"),
            (parse_avatar2x_name, "OBS1187_frame٠١_75x70_2x.png"),
            (parse_attribute2x_name,
             "Attribute_row١_x_20x22_2x.png"),
            (parse_avatar2x_name, "OBS1187_frame00_53x70_2x.pngJUNK"),
            (parse_card2x_name, "0008_JUNK_frame0_JUNK"),
            (parse_portrait2x_name, "chm_1_JUNK_56x69_JUNK"),
            (parse_attribute2x_name,
             "Attribute_row0_JUNK_20x22_JUNK")):
        expect_error(lambda fn=fn, arg=arg: fn(arg),
                     f"123-11/126-11 {arg}")

    # --- 커스텀 도구 (123-14, 127-10·11·16, 128-9·10·15,
    # 129-9·12, 133-10) ---
    from add_nayatrei import (  # noqa: E402
        build_abl as nayatrei_abl,
        build_fast_attack_sound, build_portrait,
        find_custom_file as nayatrei_find)
    from add_saladin3 import (  # noqa: E402
        build_effect_obs, find_custom_file as saladin_find)
    from add_veramod_awakened import (  # noqa: E402
        build_abl as veramod_abl, encode_obs,
        find_custom_file as veramod_find, load_frames,
        load_pc_frames)
    bad_rate = dict(items)
    snd = bytearray(items["SND2/2179.snd"])
    # fmt 샘플레이트를 8000으로 바꾼다.
    fmt_at = snd.index(b"fmt ") + 8
    struct.pack_into("<I", snd, fmt_at + 4, 8000)
    struct.pack_into("<I", snd, fmt_at + 8, 16000)
    bad_rate["SND2/2179.snd"] = bytes(snd)
    expect_error(lambda: build_fast_attack_sound(bad_rate),
                 "127-10 샘플레이트")
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        huge = tmp / "huge.png"
        huge.write_bytes(make_png(width=11000, height=11000))
        import warnings
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            expect_error(lambda: build_portrait(huge),
                         "127-11 초상 픽셀 상한")
        frames_zip = tmp / "frames.zip"
        with zipfile.ZipFile(frames_zip, "w") as archive:
            archive.writestr(
                "frames.json",
                '{"id": 999, "id": 0, "width": 2, "height": 2,'
                ' "offset_x": 0, "offset_y": 0}')
        expect_error(lambda: load_frames(frames_zip),
                     "123-14 JSON 중복 키")
        # APNG 첫 프레임만 채택하지 않는다.
        from PIL import Image
        apng = io.BytesIO()
        Image.new("RGBA", (2, 2), (255, 0, 0, 255)).save(
            apng, format="PNG", save_all=True,
            append_images=[
                Image.new("RGBA", (2, 2), (0, 0, 255, 255))])
        with zipfile.ZipFile(frames_zip, "w") as archive:
            archive.writestr("frames.json", json.dumps([{
                "id": 0, "width": 2, "height": 2,
                "offset_x": 0, "offset_y": 0}]))
            archive.writestr("frame_000.png", apng.getvalue())
        expect_error(lambda: load_frames(frames_zip),
                     "129-12 APNG")
        # 거대 PC 프레임.
        pc = bytearray(12 + 7 + 768 + 6 + 14 + 8)
        struct.pack_into("<HH", pc, 2, 1, 0)
        struct.pack_into("<HI", pc, 6, 1, 12)
        struct.pack_into("<HHH", pc, 12, 1, 0, 0)
        table = 12 + 7 + 768
        frame_at = table + 6
        struct.pack_into("<HI", pc, table, 0, frame_at)
        struct.pack_into("<HIhhhh", pc, frame_at,
                         0, 8, 8000, 8000, 0, 0)
        pc_path = tmp / "pc.obs"
        pc_path.write_bytes(bytes(pc))
        expect_error(lambda: load_pc_frames(pc_path, 1, 0),
                     "128-9 PC 프레임 치수")
        # 이펙트 zip 거대 PNG는 convert 전에 거부한다.
        effect_zip = tmp / "effect.zip"
        readme = "\n".join(
            f"{i:03d}: 60x60, 앵커 (0,0)" for i in range(60))
        with zipfile.ZipFile(effect_zip, "w") as archive:
            archive.writestr("README.txt", readme)
            archive.writestr(
                "frame_013.png",
                make_png(width=6000, height=6000))
        expect_error(lambda: build_effect_obs(effect_zip),
                     "128-10 이펙트 치수 선검사")
    for finder, arg in ((nayatrei_find, ".."),
                        (saladin_find, ".."),
                        (veramod_find, "..")):
        expect_error(lambda f=finder, a=arg: f(a),
                     "127-16 find_custom_file 디렉터리")
    image = Image.new("RGBA", (10, 2000), (255, 0, 0, 255))
    slots = [(None, None, 10, None, [], [])]
    expect_error(
        lambda: encode_obs([(image, 0, 0)], [[(0, 10, 0)]], slots),
        "128-15 encode_obs 치수")
    small = Image.new("RGBA", (2, 2), (255, 0, 0, 255))
    many_steps = [[(i, 1, 0) for i in range(1001)]]
    expect_error(
        lambda: encode_obs(
            [(small, 0, 0)], many_steps,
            [(None, None, 1001, None, [], [])]),
        "129-9 레코드 상한")
    expect_error(
        lambda: encode_obs(
            [(small, 0, 0)], [[(0, 10, 0)]] * 513, slots * 513),
        "129-9 슬롯 상한")
    for builder in (nayatrei_abl, veramod_abl):
        mutated = dict(items)
        gs = bytearray(items["ABL/0056.abl"])
        struct.pack_into("<H", gs, 324, 99)
        struct.pack_into("<H", gs, 328, 2)
        mutated["ABL/0056.abl"] = bytes(gs)
        built = builder(mutated)
        assert struct.unpack_from("<H", built, 324)[0] == 2
        assert struct.unpack_from("<H", built, 328)[0] == 0

    # --- simulate_rules (127-14, 129-14, 130-13, 133-13) ---
    sim_src = source_text("simulate_rules.py")
    assert 'info["id"] * 10' in sim_src
    assert "games <= 5000" in sim_src
    from simulate_rules import simulate_game  # noqa: E402
    nodes = [
        {"x": 0, "y": 0, "dir": 13, "link_type": 0,
         "link_route": 0, "link_node": 0},
        {"x": 1, "y": 0, "dir": 2, "link_type": 10,
         "link_route": 0, "link_node": 0},
        {"x": 2, "y": 0, "dir": 2, "link_type": 0,
         "link_route": 0, "link_node": 0},
    ]
    routes = [{"id": 0, "start_node": 0, "nodes": nodes}]
    tiles = {(0, 0): "시작", (0, 1): "일반", (0, 2): "종료"}
    dist = {(0, 0): 2, (0, 1): 1, (0, 2): 0}

    class StubRng:
        def __init__(self):
            self.calls = []

        def choice(self, seq):
            return 1

        def randint(self, low, high):
            self.calls.append((low, high))
            if len(self.calls) > 9:
                raise StopIteration
            if (low, high) == (1, 4):
                return 1
            # 이동 1, 공격 6, 방어 1을 번갈아 낸다.
            return 1 if len(self.calls) in (1, 4, 8) else 6

    stub = StubRng()
    try:
        simulate_game(tiles, routes, dist, stub, 3, max_rounds=1)
    except StopIteration:
        pass
    # 이동 1회+첫 전투 4회 뒤 6번째 호출이 두 번째 전투의
    # 주사위 개수(1,4)여야 한다. 한 명만 싸우면 다음
    # 플레이어 이동(1,6)이 먼저 온다.
    assert stub.calls[5] == (1, 4), stub.calls

    # --- 문서 (122-10, 125-14, 131-11, 133-15) ---
    dice_doc = doc_text("DICE_DATA.md")
    sprite_doc = doc_text("SPRITE_DATA.md")
    assert "부모 노드 방향" in dice_doc
    assert "미확정 1개" not in dice_doc
    assert "344바이트가\n  17개" in dice_doc
    assert "252개(OBS 173" in dice_doc
    assert "커스텀 OBS/507" in sprite_doc
    assert "팔레트[@17]" in sprite_doc
    for doc in (dice_doc, sprite_doc):
        assert "30,256,721바이트" in doc
        assert "5c79d1d9739fa791341edbe938c8b3f4" not in \
            doc.split("현재본은")[-1]

    print("test_audit_122_133_resources: 전부 통과")


if __name__ == "__main__":
    main()
