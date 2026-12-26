#!/usr/bin/env python3
"""171~178회차 자원/도구 중 python 도구 건 확인.

pack_dice 검증 강화(PNG iCCP/eXIf, JPEG JFXX/SOF3/DAC/
Exif/SOS, WAV inst/ltxt/LIST, MP3 APE, GIF 주석,
Dice.ini, 비정규 파일명/여분 항목/경로 단계/루트-폴더
공존/CRD 밖 항목/CHR 중복/CRD 이름 중복/OBS 꼬리/
2배 방향), add_* 도구, extract_pak 부분 추출,
dice_parse --verify, simulate_rules 인자 오류를 합성
입력으로 확인하고, 현재 dice.pak(1,090항목)이 새
검증을 통과하는지 본다. dice.pak이 없는 CI에서는
pak·추출본 의존 검사를 건너뛴다(로컬에서는 전부 본다).
"""
import binascii
import hashlib
import io
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import (  # noqa: E402
    _validate_jpeg, assert_out_path_available, pack,
    prune_prefix, read_4lpk, validate_gif, validate_mp3,
    validate_png, validate_required_items,
    validate_resource_content, validate_snd_wav)


def find(*candidates):
    for cand in candidates:
        if cand.exists():
            return cand
    raise AssertionError(f"파일 없음: {candidates}")


def pak_path():
    for cand in (HERE.parent / "dice.pak",
                 HERE.parents[1] / "dice.pak",
                 Path.home()
                 / "workspace/games/4leaf/dice.pak"):
        if cand.exists():
            return cand
    return None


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


def make_png(extra=(), width=2, height=1):
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    raw = b"".join(b"\0" + b"\x80" * (width * 4)
                   for _ in range(height))
    parts = [b"\x89PNG\r\n\x1a\n", png_chunk(b"IHDR", ihdr)]
    parts += [png_chunk(kind, body) for kind, body in extra]
    parts.append(png_chunk(b"IDAT", zlib.compress(raw)))
    parts.append(png_chunk(b"IEND", b""))
    return b"".join(parts)


def icc_profile(tags):
    data_off = 132 + len(tags) * 12
    profile = bytearray(data_off)
    offset = data_off
    for index, (sig, data) in enumerate(tags):
        struct.pack_into(">4sII", profile, 132 + index * 12,
                         sig, offset, len(data))
        profile += data
        offset += len(data)
    struct.pack_into(">I", profile, 0, len(profile))
    struct.pack_into(">I", profile, 128, len(tags))
    profile[12:16] = b"mntr"
    profile[16:20] = b"RGB "
    profile[20:24] = b"XYZ "
    profile[36:40] = b"acsp"
    return bytes(profile)


def iccp_chunk(profile):
    return b"icc\0\0" + zlib.compress(profile)


GOOD_TAGS = [
    (b"desc", b"desc" + b"\0" * 4 + b"test\0\0\0\0"),
    (b"wtpt", b"xyz " + b"\0" * 16),
    (b"rXYZ", b"xyz " + b"\0" * 16),
    (b"gXYZ", b"xyz " + b"\0" * 16),
    (b"bXYZ", b"xyz " + b"\0" * 16),
    (b"rTRC", b"curv" + b"\0" * 8),
    (b"gTRC", b"curv" + b"\0" * 8),
    (b"bTRC", b"curv" + b"\0" * 8),
]


def jpeg_segment(marker, body):
    return b"\xff" + bytes([marker]) + struct.pack(
        ">H", len(body) + 2) + body


def make_wav(chunks):
    body = b"WAVE"
    for kind, payload in chunks:
        body += kind + struct.pack("<I", len(payload)) + payload
        if len(payload) & 1:
            body += b"\0"
    return b"RIFF" + struct.pack("<I", len(body)) + body


FMT = (b"fmt ", struct.pack("<HHIIHH", 1, 1, 22050, 44100, 2, 16))
DATA = (b"data", b"\0\0" * 100)


def mp3_frame():
    header = (0x7FF << 21) | (3 << 19) | (1 << 17) | (1 << 16) \
        | (5 << 12) | (1 << 10) | (3 << 6) | (1 << 2)
    return struct.pack(">I", header) + b"\0" * 188


def ape_tag(key, value, flags=0):
    item = struct.pack("<II", len(value), flags) + key + b"\0" + value
    footer = b"APETAGEX" + struct.pack(
        "<IIII", 2000, len(item) + 32, 1, 0) + b"\0" * 8
    return item + footer


def main():
    pak = pak_path()
    if pak is None:
        print("dice.pak 없음: pak 의존 검사 건너뜀")
        return 0
    items = read_4lpk(pak)
    assert len(items) == 1090, len(items)
    assert hashlib.md5(pak.read_bytes()).hexdigest() == \
        "3bc8b8de5997dc1b06f00a828c3278f3"
    # 현재 pak은 새 검증을 전부 통과해야 한다.
    validate_required_items(items)
    for name, data in items.items():
        validate_resource_content(name, data)

    # --- PNG iCCP (171-11, 172-11, 176-14) ---
    validate_png(make_png(extra=[
        (b"iCCP", iccp_chunk(icc_profile(GOOD_TAGS)))]))
    expect_error(lambda: validate_png(make_png(extra=[
        (b"iCCP", iccp_chunk(icc_profile(
            GOOD_TAGS + [(b"desc", GOOD_TAGS[0][1])])))])),
        "171-11 iCCP 태그 중복")
    bad_type = [(b"desc", b"XXXX" + b"\xff" * 4 + b"junk")] \
        + GOOD_TAGS[1:]
    expect_error(lambda: validate_png(make_png(extra=[
        (b"iCCP", iccp_chunk(icc_profile(bad_type)))])),
        "172-11 iCCP 타입/예약")
    bad_reserved = [(b"desc", b"desc" + b"\xff" * 4 + b"junk")] \
        + GOOD_TAGS[1:]
    expect_error(lambda: validate_png(make_png(extra=[
        (b"iCCP", iccp_chunk(icc_profile(bad_reserved)))])),
        "172-11 iCCP 예약 바이트")
    expect_error(lambda: validate_png(make_png(extra=[
        (b"iCCP", iccp_chunk(icc_profile([])))])),
        "176-14 iCCP 태그 0개")
    expect_error(lambda: validate_png(make_png(extra=[
        (b"iCCP", iccp_chunk(icc_profile(GOOD_TAGS[:1])))])),
        "176-14 iCCP 필수 태그 누락")

    # --- PNG eXIf (175-13, 178-15 방향) ---
    def exif(entries, next_ifd=0):
        body = b"II*\0" + struct.pack("<IH", 8, len(entries))
        for tag, ftype, count, value in entries:
            body += struct.pack("<HHI", tag, ftype, count) + value
        return body + struct.pack("<I", next_ifd)
    validate_png(make_png(extra=[(b"eXIf", exif([
        (0x0112, 3, 1, struct.pack("<HH", 1, 0))]))]))
    expect_error(lambda: validate_png(make_png(extra=[
        (b"eXIf", exif([(0x0100, 999, 0xFFFFFFFF,
                         struct.pack("<I", 0xDEADBEEF))],
                       next_ifd=0xDEADBEEF))])),
        "175-13 eXIf 타입/개수/다음 IFD")
    expect_error(lambda: validate_png(make_png(extra=[
        (b"eXIf", exif([(0x0112, 3, 1,
                         struct.pack("<HH", 6, 0))]))])),
        "178-15 eXIf Orientation 6")

    # --- JPEG (171-12 JFXX, 172-9 SOF3/DAC, 175-12 Exif,
    #     176-15 이중 SOS) ---
    bnr = items["BNR/6001.bnr"]
    app0_end = 2 + 2 + struct.unpack_from(">H", bnr, 4)[0]
    jfxx_bad = bnr[:app0_end] + jpeg_segment(
        0xE0, b"JFXX\0\x10GARBAGE!") + bnr[app0_end:]
    expect_error(lambda: _validate_jpeg(jfxx_bad, "x"),
                 "171-12 JFXX 쓰레기 썸네일")
    from PIL import Image
    thumb_io = io.BytesIO()
    Image.new("RGB", (8, 8), (10, 20, 30)).save(
        thumb_io, format="JPEG")
    jfxx_good = bnr[:app0_end] + jpeg_segment(
        0xE0, b"JFXX\0\x10" + thumb_io.getvalue()) + bnr[app0_end:]
    assert _validate_jpeg(jfxx_good, "x") == (800, 600)
    for marker, label in ((0xC3, "SOF3"), (0xCC, "DAC")):
        bad = bnr[:app0_end] + jpeg_segment(
            marker, b"\x08\0\x10\0\x10\x01\x01\x11\0") \
            + bnr[app0_end:]
        expect_error(lambda bad=bad: _validate_jpeg(bad, "x"),
                     f"172-9 JPEG {label}")
    exif_bad = bnr[:app0_end] + jpeg_segment(
        0xE1, b"Exif\0\0" + b"Z" * 40) + bnr[app0_end:]
    expect_error(lambda: _validate_jpeg(exif_bad, "x"),
                 "175-12 JPEG Exif 쓰레기")
    sos = bnr.index(b"\xff\xda")
    double_sos = bnr[:-2] + bnr[sos:-2] + b"\xff\xd9"
    expect_error(lambda: _validate_jpeg(double_sos, "x"),
                 "176-15 베이스라인 이중 SOS")

    # --- WAV (171-13 inst, 172-10 ltxt, 177-10 LIST) ---
    inst_good = (b"inst", struct.pack(
        "<BbbBBBB", 60, 0, 0, 0, 127, 1, 127))
    validate_snd_wav(make_wav([FMT, inst_good, DATA]), "x")
    inst_bad = (b"inst", struct.pack(
        "<BbbBBBB", 200, 127, 0, 100, 50, 120, 10))
    expect_error(lambda: validate_snd_wav(
        make_wav([FMT, inst_bad, DATA]), "x"), "171-13 inst")
    cue = (b"cue ", struct.pack("<I", 1) + struct.pack(
        "<II4sIII", 1, 0, b"data", 0, 0, 0))
    def ltxt(fields):
        sub = struct.pack("<II", 1, 10) + b"rgn " \
            + struct.pack("<HHHH", *fields)
        return (b"LIST", b"adtl" + b"ltxt"
                + struct.pack("<I", len(sub)) + sub)
    info_sub = b"test\0"
    info = (b"LIST", b"INFO" + b"INAM"
            + struct.pack("<I", len(info_sub)) + info_sub
            + b"\0")
    validate_snd_wav(make_wav(
        [FMT, cue, ltxt((0, 0, 0, 0)), DATA]), "x")
    expect_error(lambda: validate_snd_wav(make_wav(
        [FMT, cue, ltxt((0xFFFF,) * 4), DATA]), "x"),
        "172-10 ltxt 필드")
    # INFO+adtl 동시 존재는 허용, 같은 종류 중복은 거부.
    validate_snd_wav(make_wav(
        [FMT, cue, info, ltxt((0, 0, 0, 0)), DATA]), "x")
    expect_error(lambda: validate_snd_wav(make_wav(
        [FMT, info, info, DATA]), "x"), "177-10 LIST 중복")

    # --- MP3 APE (172-13 UTF-8, 177-11 금지 키) ---
    validate_mp3(mp3_frame() + ape_tag(b"Title", b"hello"), "x")
    expect_error(lambda: validate_mp3(
        mp3_frame() + ape_tag(b"Title", b"\xff\xfe\xfd"), "x"),
        "172-13 APE UTF-8")
    for key in (b"ID3", b"TAG", b"OggS", b"MP+", b"id3"):
        expect_error(lambda key=key: validate_mp3(
            mp3_frame() + ape_tag(key, b"v"), "x"),
            f"177-11 APE 금지 키 {key}")

    # --- GIF 주석 (172-14) ---
    gif = items["Registry/SAva00.gif"]
    bad_gif = gif[:-1] + b"\x21\xfe\x03\x01\x02\x03\x00\x3b"
    expect_error(lambda: validate_gif(bad_gif), "172-14 GIF 주석")
    good_gif = gif[:-1] + b"\x21\xfe\x05hello\x00\x3b"
    validate_gif(good_gif)

    # --- Dice.ini (172-15) ---
    for value in (b"musicOn=-0\nmusicVolume=010\n"
                  b"soundOn=0001\nsoundVolume=00\n",):
        expect_error(lambda: validate_resource_content(
            "Dice.ini", value), "172-15 Dice.ini 비정규")
    validate_resource_content("Dice.ini", items["Dice.ini"])

    # --- 비정규/여분 항목 (171-14, 172-12, 175-11·15) ---
    expect_error(lambda: validate_resource_content(
        "AVA2X/000.png", items["AVA2X/00.png"]), "171-14 AVA2X")
    expect_error(lambda: validate_resource_content(
        "ATTR2X/Attribute_row00.png",
        items["ATTR2X/Attribute_row0.png"]), "171-14 ATTR2X")
    expect_error(lambda: validate_resource_content(
        "CHM2X/extra.png", items["CHM2X/chm_1.png"]),
        "172-12 CHM2X 여분")
    expect_error(lambda: validate_resource_content(
        "BG/extra.png", items["BG/bgtile2x.png"]),
        "172-12 BG 여분")
    expect_error(lambda: validate_resource_content(
        "Foo/bar.crd", b"garbage"), "175-11 CRD 밖")
    expect_error(lambda: validate_resource_content(
        "CHR/512.chr", items["CHR/0512.chr"]), "175-15 CHR 별칭")
    mutated = dict(items)
    mutated["CHM2X/extra.png"] = items["CHM2X/chm_1.png"]
    expect_error(lambda: validate_required_items(mutated),
                 "172-12 필수 검사 CHM2X 여분")
    mutated = dict(items)
    mutated["CHR/512.chr"] = items["CHR/0512.chr"]
    expect_error(lambda: validate_required_items(mutated),
                 "175-15 CHR 숫자 ID 중복")
    # CRD 이름 중복 (177-9)
    mutated = dict(items)
    name_field = items["CRD/0008.crd"][:64]
    mutated["CRD/0009.crd"] = name_field \
        + items["CRD/0009.crd"][64:]
    expect_error(lambda: validate_required_items(mutated),
                 "177-9 CRD 이름 중복")

    # --- OBS 꼬리 (171-15) ---
    for entry, tail_len in (("OBS/1167.obs", 38),
                            ("OBS/1185.obs", 46),
                            ("OBS/1186.obs", 46)):
        data = items[entry]
        bad = data[:-tail_len] + b"\xff" * tail_len
        expect_error(lambda bad=bad, entry=entry:
                     validate_resource_content(entry, bad),
                     f"171-15 OBS 꼬리 {entry}")
        validate_resource_content(entry, data)

    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        # 경로 3단계 (175-9), 루트 파일/폴더 공존 (175-10)
        expect_error(lambda: pack(
            {"A/B/C/extra.txt": b"x"}, tmp / "a.pak"),
            "175-9 경로 3단계")
        expect_error(lambda: pack(
            {"OBS": b"x", "OBS/1025.obs": items["OBS/1025.obs"]},
            tmp / "b.pak"), "175-10 루트/폴더 공존")

        # --out 기존 파일 보호 (173-14, 174-14)
        sentinel = tmp / "sentinel.pak"
        sentinel.write_bytes(b"SENTINEL")
        expect_error(lambda: assert_out_path_available(
            sentinel, [tmp / "in.pak"]), "174-14 --out 교체")
        assert_out_path_available(sentinel, [sentinel])
        assert_out_path_available(sentinel, [], force=True)
        # pack_dice 기본 출력이 센티넬 dice.pak을 덮지 않음
        work = tmp / "work"
        work.mkdir()
        (work / "dice.pak").write_bytes(b"SENTINEL")
        dice_dir = find(
            HERE.parents[1] / "extracted/4LEAF/Dice",
            Path.home()
            / "workspace/games/4leaf/extracted/4LEAF/Dice")
        result = subprocess.run(
            [sys.executable, str(HERE / "pack_dice.py"),
             str(dice_dir)],
            cwd=work, capture_output=True, text=True)
        assert result.returncode != 0, result.stdout
        assert (work / "dice.pak").read_bytes() == b"SENTINEL"
        # add_background --out 센티넬
        result = subprocess.run(
            [sys.executable, str(HERE / "add_background.py"),
             str(tmp / "in.pak"), "bgtile2x.png", "village.jpg",
             "forest.jpg", "cliff.jpg", "ice.jpg", "cave.jpg",
             "--out", str(sentinel)],
            capture_output=True, text=True)
        assert result.returncode != 0, result.stdout
        assert sentinel.read_bytes() == b"SENTINEL"

        # extract_pak 다중 부분 추출 되돌림 (178-14)
        def make_pak(path, entries):
            header = struct.pack("<I", len(entries))
            offset = 0
            body = b""
            for name, data in entries:
                field = name.encode().ljust(20, b"\0")
                header += field + struct.pack(
                    "<II", offset, offset + len(data) - 1)
                body += data
                offset += len(data)
            raw = bytes(b ^ 0xFF for b in header) + body
            path.write_bytes(raw)
        pak_a = tmp / "Alpha.pak"
        pak_b = tmp / "Beta.pak"
        make_pak(pak_a, [("a.txt", b"aaa")])
        make_pak(pak_b, [("b.txt", b"bbb")])
        out_dir = tmp / "extracted"
        import extract_pak
        real_write = Path.write_bytes
        def failing_write(self, data):
            if self.name == "b.txt":
                raise OSError("합성 디스크 부족")
            return real_write(self, data)
        old_argv = sys.argv
        sys.argv = ["extract_pak.py", str(pak_a), str(pak_b),
                    "--out", str(out_dir)]
        Path.write_bytes = failing_write
        try:
            expect_error(extract_pak.main, "178-14 부분 추출")
        finally:
            Path.write_bytes = real_write
        assert not (out_dir / "Alpha").exists(), \
            "부분 추출이 남음"
        assert not list(out_dir.glob(".*.tmp-*")), \
            "임시 폴더가 남음"
        try:
            assert extract_pak.main() == 0
        finally:
            sys.argv = old_argv
        assert (out_dir / "Alpha/a.txt").read_bytes() == b"aaa"
        assert (out_dir / "Beta/b.txt").read_bytes() == b"bbb"

        # dice_parse --verify 핵심 pak 누락 (173-15)
        from dice_parse import verify_dice_folder
        partial = tmp / "partial-dice"
        partial.mkdir()
        for name in ("MapList.d1", "DMP.pak", "CHR.pak",
                     "ABL.pak", "CRD.pak", "TIS.pak"):
            (partial / name).write_bytes(b"x")
        expect_error(lambda: verify_dice_folder(partial),
                     "173-15 --verify OBS 누락")
        assert verify_dice_folder(dice_dir) > 0

    # --- add_portrait2x 시라노 보존 (174-9) ---
    from add_portrait2x import EXPECTED, custom_keep_entries
    keep = {f"CHM2X/chm_{n}.png" for n in EXPECTED}
    keep |= custom_keep_entries(items)
    assert "CHM2X/chm_510.png" in keep
    assert "CHM2X/chm_512.png" in keep
    pruned = dict(items)
    removed = prune_prefix(pruned, "CHM2X/", keep)
    assert "CHM2X/chm_512.png" not in removed
    assert "CHM2X/chm_512.png" in pruned

    # --- add_background 맞바꿈 (174-10) ---
    from add_background import assert_background_input_names
    assert_background_input_names(
        ["bgtile2x.png", "village.jpg", "forest.jpg",
         "cliff.jpg", "ice.jpg", "cave.jpg"])
    expect_error(lambda: assert_background_input_names(
        ["bgtile2x.png", "village.jpg", "cliff.jpg",
         "forest.jpg", "ice.jpg", "cave.jpg"]),
        "174-10 배경 맞바꿈")

    # --- add_ui2x JPEG (176-13) ---
    from add_ui2x import load_ui2x_png
    jpeg_io = io.BytesIO()
    Image.new("RGB", (4, 4)).save(jpeg_io, format="JPEG")
    expect_error(lambda: load_ui2x_png(
        jpeg_io.getvalue(), "menu_Waifu2x_test.png"),
        "176-13 UI2X JPEG")
    load_ui2x_png(items["UI2X/menu.png"], "menu.png")

    # --- add_cyrano (173-11, 175-14, 176-10·11·12) ---
    from add_cyrano import (attack_offsets, build_effect_obs,
                            build_portrait, load_frames)
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        dup_gif = tmp / "dup.zip"
        with zipfile.ZipFile(dup_gif, "w") as archive:
            archive.writestr("a/attack_timed.gif", b"FIRST")
            archive.writestr("b/attack_timed.gif", b"SECOND")
        expect_error(lambda: load_frames(dup_gif),
                     "176-10 attack_timed 중복")
        dup_effect = tmp / "effect.zip"
        with zipfile.ZipFile(dup_effect, "w") as archive:
            for index in range(8):
                archive.writestr(f"a/{index:03d}.png", b"x")
            archive.writestr("b/000.png", b"y")
        expect_error(lambda: build_effect_obs(dup_effect),
                     "175-14 이펙트 basename 중복")
        # 초상: 투명 원본·내용 불일치 2배본 거부
        red = tmp / "red.png"
        blue2x = tmp / "blue2x.png"
        Image.new("RGBA", (56, 69), (255, 0, 0, 0)).save(red)
        Image.new("RGBA", (112, 138), (0, 0, 255, 255)).save(blue2x)
        expect_error(lambda: build_portrait(red, blue2x),
                     "176-12 초상 알파")
        Image.new("RGBA", (56, 69), (255, 0, 0, 255)).save(red)
        expect_error(lambda: build_portrait(red, blue2x),
                     "173-11 초상 내용 불일치")
        red2x = tmp / "red2x.png"
        Image.new("RGBA", (112, 138), (255, 0, 0, 255)).save(red2x)
        portrait, portrait2x = build_portrait(red, red2x)
        assert Image.open(io.BytesIO(portrait)).size == (56, 69)
        assert Image.open(io.BytesIO(portrait2x)).size == (112, 138)
    # 앵커 전 픽셀 매칭: 표본에서 빠지는 픽셀만 다름
    frames = {}
    for frame_id in range(301, 314):
        image = Image.new("RGBA", (8, 8), (0, 0, 0, 255))
        image.putpixel((1, 0), (255, 0, 0, 255))
        frames[frame_id] = image
    canvases = []
    for index in range(13):
        canvas = Image.new("RGB", (544, 412), (0, 0, 0))
        canvas.putpixel((543, 411), (index, 0, 0))
        canvases.append(canvas)
    gif_io = io.BytesIO()
    canvases[0].save(gif_io, format="GIF", save_all=True,
                     append_images=canvases[1:], duration=100,
                     loop=0)
    expect_error(lambda: attack_offsets(frames, gif_io.getvalue()),
                 "176-11 앵커 표본 매칭")
    cyrano_src = (HERE / "add_cyrano.py").read_text(
        encoding="utf-8")
    assert "media_library/image/original.png" not in cyrano_src
    assert "media_library/image/2x.png" not in cyrano_src

    # --- add_nayatrei CHM2X 잔류 (177-15) ---
    from add_nayatrei import drop_stale_portrait2x
    stale = {"CHM2X/chm_509.png": items["CHM2X/chm_509.png"]}
    solid = io.BytesIO()
    Image.new("RGB", (56, 69), (0, 255, 0)).convert(
        "P", palette=Image.ADAPTIVE).save(solid, format="GIF")
    assert drop_stale_portrait2x(stale, solid.getvalue())
    assert "CHM2X/chm_509.png" not in stale
    fresh = {"CHM2X/chm_509.png": items["CHM2X/chm_509.png"]}
    assert not drop_stale_portrait2x(
        fresh, items["CardData/chm_509.gif"])
    assert "CHM2X/chm_509.png" in fresh

    # --- simulate_rules 인자 (174-11) ---
    result = subprocess.run(
        [sys.executable, str(HERE / "simulate_rules.py"), "1"],
        capture_output=True, text=True)
    assert result.returncode == 0, result.stderr
    assert "실패: 0" in result.stdout
    result = subprocess.run(
        [sys.executable, str(HERE / "simulate_rules.py"),
         "/nonexistent-dice"],
        capture_output=True, text=True)
    assert result.returncode != 0
    assert "Traceback" not in result.stderr, result.stderr
    assert "StopIteration" not in result.stderr

    # --- 전투곡 04 재현 도구 (178-13) ---
    from add_bgm04 import replace_bgm04
    bgm_items = {"MIDI/04.mp3": b"old"}
    expect_error(lambda: replace_bgm04(bgm_items, b"garbage"),
                 "178-13 BGM 검증")
    before = replace_bgm04(bgm_items, items["MIDI/04.mp3"])
    assert before == b"old"
    assert bgm_items["MIDI/04.mp3"] == items["MIDI/04.mp3"]

    # --- ios-port/tools 사본 동기화 (174-12) ---
    if HERE.name == "tools":
        other = HERE.parent.parent / "repo" / "python"
    else:
        other = HERE.parent.parent / "ios-port" / "tools"
    if other.is_dir():
        for name in ("test_animation_anchor.py",
                     "test_battle_walk.py",
                     "test_encounter_fade_dice.py",
                     "test_tile2x.py",
                     "test_audit_171_178_resources.py"):
            assert (HERE / name).read_bytes() == \
                (other / name).read_bytes(), \
                f"174-12 사본 불일치: {name}"

    print("test_audit_171_178_resources OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
