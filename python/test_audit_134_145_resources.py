#!/usr/bin/env python3
"""134~145회차 자원/도구/문서/사운드 96건 확인.

repo/python과 ios-port/tools 양쪽에서 dice.pak·문서·Swift
소스를 찾는다. Swift는 컴파일러가 없어 정적 확인만 한다.
"""
import binascii
import hashlib
import io
import os
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from dice_parse import parse_abl, parse_chr, parse_crd, parse_dmp, parse_tis  # noqa: E402
from extract_pak import read_pak  # noqa: E402
from pack_dice import (  # noqa: E402
    _ItemDict, _validate_jpeg, assert_2x_matches_original,
    assert_preview_path_available, collect, read_4lpk,
    validate_bmp, validate_gif, validate_mp3, validate_png,
    validate_required_items, validate_resource_content,
    validate_snd_wav)
from add_veramod_awakened import validate_pcm_wav  # noqa: E402


def find(*candidates):
    for cand in candidates:
        if cand.exists():
            return cand
    raise AssertionError(f"파일 없음: {candidates}")


def pak_path():
    return find(HERE.parent / "dice.pak",
                HERE.parents[1] / "dice.pak")


def repo_file(name):
    return find(HERE.parent / name,
                HERE.parents[1] / "repo" / name)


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


def make_png(extra=(), width=2, height=1, color_type=6):
    import zlib
    ihdr = struct.pack(">IIBBBBB", width, height, 8,
                       color_type, 0, 0, 0)
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color_type]
    fill = b"\x01" if color_type == 3 else b"\x80"
    raw = b"".join(b"\0" + fill * (width * channels)
                   for _ in range(height))
    parts = [b"\x89PNG\r\n\x1a\n", png_chunk(b"IHDR", ihdr)]
    parts += [png_chunk(kind, body) for kind, body in extra]
    parts.append(png_chunk(b"IDAT", zlib.compress(raw)))
    parts.append(png_chunk(b"IEND", b""))
    return b"".join(parts)


def make_wav(chunks, fmt=(1, 1, 22050, 44100, 2, 16),
             data=b"\0\0" * 100):
    body = b"WAVE"
    for kind, payload in chunks:
        body += kind + struct.pack("<I", len(payload)) + payload
        if len(payload) & 1:
            body += b"\0"
    return b"RIFF" + struct.pack("<I", len(body)) + body


def fmt_chunk(fmt=(1, 1, 22050, 44100, 2, 16), extra=b""):
    return (b"fmt ", struct.pack("<HHIIHH", *fmt) + extra)


def mp3_frame(original=1, channel_mode=3, copyright=0,
              private=0, version_bits=3, layer_bits=1,
              rate_index=1, bitrate_index=5):
    header = (0x7FF << 21) | (version_bits << 19) \
        | (layer_bits << 17) | (1 << 16) \
        | (bitrate_index << 12) | (rate_index << 10) \
        | (private << 8) | (channel_mode << 6) \
        | (copyright << 3) | (original << 2)
    # MPEG1 L3 64kbps 48000Hz: 192바이트
    return struct.pack(">I", header) + b"\0" * 188


def main():
    items = read_4lpk(pak_path())
    assert len(items) == 1037
    raw_pak = pak_path().read_bytes()
    assert len(raw_pak) == 30_256_721
    assert hashlib.md5(raw_pak).hexdigest() == \
        "6e016e8526f54170fd10aefe6d1513f7"
    validate_required_items(items)
    for name, data in items.items():
        validate_resource_content(name, data)

    # 교차 검증 변이
    def mutated(key, fn):
        copy = dict(items)
        copy[key] = fn(copy[key])
        return copy

    expect_error(lambda: validate_required_items(
        {k: v for k, v in items.items()
         if k != "IMG/title.BMP"}), "고정 UI 누락")
    expect_error(lambda: validate_required_items(
        {k: v for k, v in items.items()
         if k != "SND/2137.snd"}), "고정 SND 누락")
    orphan = dict(items)
    orphan["DMP/9999.mve"] = items["DMP/0200.mve"]
    expect_error(lambda: validate_required_items(orphan),
                 "고아 맵 자원")
    dup_abl = dict(items)
    first = sorted(k for k in items if k.startswith("ABL/"))[0]
    second = sorted(k for k in items if k.startswith("ABL/"))[1]
    dup_abl[second] = items[first]
    expect_error(lambda: validate_required_items(dup_abl),
                 "ABL 이름 중복")
    bad_2x = mutated("CHM2X/chm_510.png",
                     lambda d: items["CHM2X/chm_1.png"]
                     if "CHM2X/chm_1.png" in items else d)
    # 같은 치수 다른 내용도 치수 검사는 통과하므로
    # 내용 대조 헬퍼로 잡는다.
    from PIL import Image
    portrait = Image.open(io.BytesIO(
        items["CardData/chm_510.gif"])).convert("RGBA")
    other = next(v for k, v in items.items()
                 if k.startswith("CHM2X/")
                 and k != "CHM2X/chm_510.png")
    expect_error(lambda: assert_2x_matches_original(
        other, portrait, "swap"), "2x 내용 교체")
    assert_2x_matches_original(
        items["CHM2X/chm_510.png"], portrait, "510")

    # 이름·버전·헤더
    chr_key = sorted(k for k in items
                     if k.startswith("CHR/"))[0]
    bad = bytearray(items[chr_key])
    bad[196] = 1
    expect_error(lambda: parse_chr(bytes(bad)), "CHR 제어문자")
    bad = bytearray(items[chr_key])
    bad[128:132] = b"9.9\0"
    expect_error(lambda: parse_chr(bytes(bad)), "CHR 버전")
    abl_key = sorted(k for k in items
                     if k.startswith("ABL/")
                     and len(items[k]) == 336)[0]
    bad = bytearray(items[abl_key])
    # 버전 필드 위치는 파서 기준을 따른다.
    from dice_parse import parse_abl as _pa
    assert _pa(items[abl_key])["version"] == "1.0"
    dmp = parse_dmp(items["DMP/0200.dmp"])
    assert dmp["author"] and dmp["date"] \
        and dmp["version"] == "1.0"
    tis_key = sorted(k for k in items
                     if k.startswith("TIS/"))[0]
    assert parse_tis(items[tis_key])["version"] == "1.0"
    crd_key = sorted(k for k in items
                     if k.startswith("CRD/"))[0]
    assert parse_crd(items[crd_key])["version"] == "1.0"

    # PNG
    validate_png(make_png())
    expect_error(lambda: validate_png(make_png(
        [(b"cICP", bytes([99, 13, 0, 1]))])), "cICP 열거값")
    expect_error(lambda: validate_png(make_png(
        [(b"cICP", bytes([9, 99, 0, 1]))])), "cICP 전이값")
    expect_error(lambda: validate_png(make_png(
        [(b"tEXt", b"Title\0a"), (b"tEXt", b"Title\0b")])),
        "텍스트 키워드 중복")
    expect_error(lambda: validate_png(make_png(
        [(b"pCAL", b"cal\0" + struct.pack(">iiBB", 10, 10, 0, 1)
          + b"1\0" + b"u")])), "pCAL x0>=x1")
    plte = bytes([0, 0, 0, 255, 255, 255])
    expect_error(lambda: validate_png(make_png(
        [(b"PLTE", plte), (b"tRNS", b"\0"),
         (b"hIST", struct.pack(">HH", 0, 0))],
        color_type=3)), "hIST 합")
    validate_png(make_png(
        [(b"PLTE", plte), (b"tRNS", b"\0"),
         (b"hIST", struct.pack(">HH", 1, 1))],
        color_type=3))
    expect_error(lambda: validate_png(make_png(
        [(b"mDCv", b"\0" * 24)])), "cICP 없는 mDCv")
    expect_error(lambda: validate_png(make_png(
        [(b"cLLI", struct.pack(">II", 100, 200))],
        )), "cICP 없는 cLLI")
    iccp = b"prof\0\0" + b"\0" * 200
    expect_error(lambda: validate_png(make_png(
        [(b"iCCP", iccp)])), "iCCP 태그")

    # GIF
    gif = items["Gif/Attribute.gif"]
    validate_gif(gif)
    gce = b"\x21\xf9\x04\x00\x00\x00\x00\x00"
    packed = gif[10]
    header_len = 13 + (3 * (1 << ((packed & 7) + 1))
                       if packed & 0x80 else 0)
    expect_error(lambda: validate_gif(
        b"GIF87a" + gif[6:header_len] + gce
        + gif[header_len:]), "87a 확장")
    expect_error(lambda: validate_gif(
        gif[:header_len] + gce + gce + gif[header_len:]),
        "이중 GCE")
    expect_error(lambda: validate_gif(
        gif[:-1] + gce + b"\x3b"), "마지막 GCE")
    app = b"\x21\xff\x0b" + b"\xff" * 11 + b"\x00"
    expect_error(lambda: validate_gif(
        gif[:header_len] + app + gif[header_len:]),
        "애플리케이션 식별자")

    # BMP 합성
    def make_bmp(bpp=24, compression=0, width=2, height=2,
                 colors_used=0, colors_important=0,
                 palette=b"", dib_extra=b"", masks=b""):
        dib_size = 40 + len(dib_extra)
        offset = 14 + dib_size + len(masks) + len(palette)
        row = ((bpp * width + 31) // 32) * 4
        pixels = b"\0" * (row * abs(height))
        header = b"BM" + struct.pack(
            "<IHHI", offset + len(pixels), 0, 0, offset)
        dib = struct.pack(
            "<IiiHHIIiiII", dib_size, width, height, 1, bpp,
            compression, len(pixels), 2835, 2835,
            colors_used, colors_important) + dib_extra
        return header + dib + masks + palette + pixels

    validate_bmp(make_bmp(), "x.bmp")
    validate_bmp(make_bmp(colors_used=2,
                          palette=b"\0" * 8), "x.bmp")
    expect_error(lambda: validate_bmp(
        make_bmp(colors_important=999), "x.bmp"),
        "colorsImportant")
    expect_error(lambda: validate_bmp(
        make_bmp(width=5000), "x.bmp"), "BMP 치수")
    expect_error(lambda: validate_bmp(
        make_bmp(bpp=32, compression=3, height=-2,
                 masks=struct.pack("<III", 0xFF0000, 0xFF00, 0xFF)),
        "x.bmp"), "top-down bitfields")
    expect_error(lambda: validate_bmp(
        make_bmp(bpp=32, compression=3,
                 masks=struct.pack("<III", 0, 0, 0)),
        "x.bmp"), "마스크 0")
    expect_error(lambda: validate_bmp(
        make_bmp(bpp=32, compression=3,
                 masks=struct.pack("<III", 0xF0F0, 0xFF00, 0xFF)),
        "x.bmp"), "마스크 비연속/겹침")
    v5_extra = b"\0" * 84
    bad_v5 = bytearray(make_bmp(dib_extra=v5_extra))
    bad_v5[70:74] = b"XXXX"
    expect_error(lambda: validate_bmp(bytes(bad_v5), "x.bmp"),
                 "V5 CSType")

    # JPEG
    _validate_jpeg(items["BNR/6001.bnr"], "6001")
    expect_error(lambda: _validate_jpeg(
        b"\xff\xd8\xff\xe0\x00\x10JFIF\0" + b"\0" * 9
        + b"\xff\xd9", "x"), "JPEG 본문 없음")

    # MP3
    validate_mp3(mp3_frame() * 2, "x.mp3")
    expect_error(lambda: validate_mp3(
        mp3_frame() + mp3_frame(channel_mode=0), "x"),
        "채널 모드 변경")
    expect_error(lambda: validate_mp3(
        mp3_frame(original=0) + mp3_frame(original=1), "x"),
        "original 비트 변경")
    expect_error(lambda: validate_mp3(
        mp3_frame(rate_index=1) + mp3_frame(rate_index=0), "x"),
        "샘플레이트 변경")
    id3 = b"ID3\x04\x00\xff" + bytes([0, 0, 0, 0])
    expect_error(lambda: validate_mp3(id3 + mp3_frame(), "x"),
                 "ID3 플래그")
    garbage_tag = b"ID3\x04\x00\x00" + bytes([0, 0, 0, 10]) \
        + b"\xff" * 10
    expect_error(lambda: validate_mp3(
        garbage_tag + mp3_frame(), "x"), "ID3 내부 쓰레기")
    footer_tag = b"ID3\x04\x00\x10" + bytes([0, 0, 0, 0]) \
        + b"XXXX" + b"\0" * 6
    expect_error(lambda: validate_mp3(
        footer_tag + mp3_frame(), "x"), "ID3 푸터")
    ape_footer = b"APETAGEX" + struct.pack(
        "<IIII", 2000, 32, 0, 0) + b"\0" * 8
    validate_mp3(mp3_frame() + ape_footer, "x")
    bad_ape = b"APETAGEX" + struct.pack(
        "<IIII", 9999, 32, 0, 0) + b"\0" * 8
    expect_error(lambda: validate_mp3(
        mp3_frame() + bad_ape, "x"), "APE 버전")

    # WAV
    data_chunk = (b"data", b"\0\0" * 100)
    validate_snd_wav(make_wav([fmt_chunk(), data_chunk]), "x")
    expect_error(lambda: validate_snd_wav(make_wav(
        [fmt_chunk(), (b"fact", b"\0" * 8), data_chunk]), "x"),
        "fact 크기")
    cue_entry = struct.pack("<II4sIII", 1, 0, b"data", 0, 0, 0)
    cue = struct.pack("<I", 1) + cue_entry
    validate_snd_wav(make_wav(
        [fmt_chunk(), (b"cue ", cue), data_chunk]), "x")
    expect_error(lambda: validate_snd_wav(make_wav(
        [fmt_chunk(), (b"cue ", cue), (b"cue ", cue),
         data_chunk]), "x"), "cue 중복 청크")
    dup_cue = struct.pack("<I", 2) + cue_entry + cue_entry
    expect_error(lambda: validate_snd_wav(make_wav(
        [fmt_chunk(), (b"cue ", dup_cue), data_chunk]), "x"),
        "cue 중복 ID")
    bad_cue = struct.pack("<I", 1) + struct.pack(
        "<II4sIII", 1, 5, b"junk", 1, 1, 0)
    expect_error(lambda: validate_snd_wav(make_wav(
        [fmt_chunk(), (b"cue ", bad_cue), data_chunk]), "x"),
        "cue 필드")
    smpl = struct.pack(
        "<IIIIIIIII", 0, 0, round(1e9 / 22050), 60, 0, 0, 0,
        1, 0) + struct.pack("<IIIIII", 1, 9, 0, 50, 0, 0)
    expect_error(lambda: validate_snd_wav(make_wav(
        [fmt_chunk(), (b"smpl", smpl), data_chunk]), "x"),
        "smpl 루프 종류")
    labl = b"adtl" + b"labl" + struct.pack("<I", 6) \
        + struct.pack("<I", 99) + b"a\0"
    expect_error(lambda: validate_snd_wav(make_wav(
        [fmt_chunk(), (b"cue ", cue), (b"LIST", labl),
         data_chunk]), "x"), "labl 없는 cue")
    expect_error(lambda: validate_snd_wav(make_wav(
        [fmt_chunk(), (b"slnt", struct.pack("<I", 99999)),
         data_chunk]), "x"), "slnt 범위")
    info = b"INFO" + b"INAM" + struct.pack("<I", 3) + b"ab\0\0"
    validate_snd_wav(make_wav(
        [fmt_chunk(), (b"LIST", info), data_chunk]), "x")
    expect_error(lambda: validate_snd_wav(make_wav(
        [fmt_chunk(), (b"bext", b"\0" * 100), data_chunk]),
        "x"), "bext 크기")
    # IMA ADPCM fmt
    ima_fmt = (0x11, 1, 22050, 11025, 256, 4)
    ima_extra = struct.pack("<HH", 2, 505)
    expect_error(lambda: validate_snd_wav(make_wav(
        [fmt_chunk(ima_fmt, ima_extra),
         (b"data", b"\0" * 256)]), "x"), "IMA spb")
    # EXTENSIBLE GUID 꼬리
    ext_extra = struct.pack("<HHI", 22, 16, 3) \
        + struct.pack("<H", 1) + b"\xff" * 14
    expect_error(lambda: validate_snd_wav(make_wav(
        [(b"fmt ", struct.pack(
            "<HHIIHH", 0xFFFE, 1, 22050, 44100, 2, 16)
          + ext_extra), data_chunk]), "x"), "GUID 꼬리")

    # INI / CardList
    validate_resource_content("Dice.ini", items["Dice.ini"])
    expect_error(lambda: validate_resource_content(
        "Dice.ini", b"musicOn 2\nmusicVolume 5\n"
        b"soundOn 1\nsoundVolume 8\n"), "Dice.ini 범위")
    expect_error(lambda: validate_resource_content(
        "Dice.ini", items["Dice.ini"] + b"musicOn 1\n"),
        "Dice.ini 중복 키")
    expect_error(lambda: validate_resource_content(
        "x.ini", b"[a]\nk=1\n[a]\nk=2\n"), "INI 중복 섹션")
    expect_error(lambda: validate_resource_content(
        "x.ini", b"k=\x7f\n"), "INI DEL")
    cardlist = items["CRD/CardList.ini"]
    validate_resource_content("CardList.ini", cardlist)
    bad = bytearray(cardlist)
    bad[15] = 0
    expect_error(lambda: validate_resource_content(
        "CardList.ini", bytes(bad)), "CardList 패딩")
    expect_error(lambda: validate_resource_content(
        "CardList.ini", struct.pack("<II", 0, 0)),
        "CardList 개수 0")
    banner = items["dice_banner.ini"]
    validate_resource_content("dice_banner.ini", banner)
    expect_error(lambda: validate_resource_content(
        "dice_banner.ini",
        banner.replace(b"255:255:255", b"999:255:255")),
        "배너 색상")

    # 도구: 미리보기·소리·_ItemDict·collect
    with tempfile.TemporaryDirectory() as tmp:
        preview = Path(tmp) / "preview.png"
        assert_preview_path_available(preview)
        preview.write_bytes(b"x")
        expect_error(
            lambda: assert_preview_path_available(preview),
            "미리보기 기존 파일")
        hidden = Path(tmp) / "src"
        (hidden / ".hidden").mkdir(parents=True)
        (hidden / "a.txt").write_bytes(b"x")
        expect_error(lambda: collect(hidden), "빈 숨김 폴더")
    sound = items["SND/309.snd"]
    validate_pcm_wav(sound, "309", expected_size=76804)
    expect_error(lambda: validate_pcm_wav(
        items["SND/310.snd"], "309", expected_size=76804),
        "소환/소멸 교체")
    stereo = make_wav([
        fmt_chunk((1, 2, 22050, 88200, 4, 16)),
        (b"data", b"\0" * 400)])
    expect_error(lambda: validate_pcm_wav(stereo, "x"),
                 "스테레오 검 소리")
    item_dict = _ItemDict({"A/a.txt": b"1"})
    item_dict.update({"B/b.txt": b"2"})
    assert "b/b.txt" in item_dict.folded_names
    item_dict.pop("B/b.txt")
    assert "b/b.txt" not in item_dict.folded_names
    item_dict.setdefault("C/c.txt", b"3")
    assert "c/c.txt" in item_dict.folded_names
    item_dict.clear()
    assert not item_dict.folded_names

    # extract_pak: .pak 디렉터리·크기 상한
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "x.pak").mkdir()
        (root / "x.pak" / "y.pak").write_bytes(b"junk")
        result = subprocess.run(
            [sys.executable, str(HERE / "extract_pak.py"),
             str(root)], capture_output=True, text=True,
            timeout=60)
        assert result.returncode != 0, result.stdout
        big = root / "big.pak"
        with open(big, "wb") as handle:
            handle.truncate(200_000_001)
        expect_error(lambda: read_pak(big), "PAK 크기 상한")

    # sprite_decode --frame 무관 모드
    obs = next(v for k, v in items.items()
               if k == "OBS/1000.obs") \
        if "OBS/1000.obs" in items else \
        next(v for k, v in items.items()
             if k.startswith("OBS/"))
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "x.obs"
        path.write_bytes(obs)
        result = subprocess.run(
            [sys.executable, str(HERE / "sprite_decode.py"),
             str(path), "--info", "--frame", "999"],
            capture_output=True, text=True, timeout=60)
        assert result.returncode == 0, result.stderr

    # 문서·Swift 정적 확인
    sprite_doc = repo_file("SPRITE_DATA.md").read_text(
        encoding="utf-8")
    assert "570,647바이트" in sprite_doc
    assert "570,055" not in sprite_doc
    dice_doc = repo_file("DICE_DATA.md").read_text(
        encoding="utf-8")
    assert "원본 119개 기준" in dice_doc
    assert "검수 134~145회차 자원 영역" in dice_doc
    rules = repo_file("RULES.md").read_text(encoding="utf-8")
    assert "컵 속성만 `SND/2137`" in rules
    ui_doc = repo_file("UI_RESOURCES.md").read_text(
        encoding="utf-8")
    assert "필수 검사·앱 로드 대상이 아니다" in ui_doc
    sound_swift = repo_file("SoundManager.swift").read_text(
        encoding="utf-8")
    for token in ("mp3Existed", "hatClosersByChannel",
                  "masterFineCents", "masterBalanceState",
                  "singleNoteTuning", "tuningProgram",
                  "trackChannelPrefix", "generalPurposeMSB",
                  "effect1MSB", "ds64SampleCount",
                  "count: 4096"):
        assert token in sound_swift, token
    app_swift = repo_file("FourLeafApp.swift").read_text(
        encoding="utf-8")
    for token in ("CONIN$", "isValidGIF", "isValidPNG",
                  "isValidBMP", "isValidMP3", "isValidMID"):
        assert token in app_swift, token
    card2x = (HERE / "add_card2x.py").read_text(
        encoding="utf-8")
    assert 'cid != "0032"' in card2x
    print("audit 134-145 resources OK")


if __name__ == "__main__":
    main()
