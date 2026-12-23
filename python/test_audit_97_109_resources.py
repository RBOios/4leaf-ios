#!/usr/bin/env python3
"""97~109회차 검수 자원/도구/문서/사운드 104건 적용 확인.

repo/python과 ios-port/tools 양쪽 배치에서 Swift 원본·
dice.pak·원본 extracted를 찾으며, 못 찾으면 실패한다.
"""
import binascii
import hashlib
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from dice_parse import parse_chr, parse_mve  # noqa: E402
from pack_dice import (  # noqa: E402
    check_zip_limits, collect_client, read_4lpk,
    replacement_summary, validate_gif, validate_png,
    validate_resource_content)
from sprite_decode import (  # noqa: E402
    Animation, parse_animations, parse_sprites,
    read_pak_entry)
from simulate_rules import (  # noqa: E402
    build_graph, goal_distances, successors)
from add_saladin3 import EFFECT_VARIANTS, SLOTS  # noqa: E402
from add_veramod_awakened import (  # noqa: E402
    load_pc_frames, validate_pcm_wav)


def read(name):
    path = HERE / name
    if not path.exists():
        path = HERE.parents[1] / "repo" / name
    assert path.exists(), f"파일 없음: {name}"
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


def main():
    app = read("FourLeafApp.swift")
    sound = read("SoundManager.swift")
    path = pak_path()
    raw_pak = path.read_bytes()
    assert len(raw_pak) == 30257984, len(raw_pak)
    assert hashlib.md5(raw_pak).hexdigest() == \
        "7ed84b34118a522c28fc5868e8ab8af3"
    items = read_4lpk(path)
    assert len(items) == 1037
    assert sum(len(v) for v in items.values()) == 49519101
    extracted = extracted_path()

    # 현재 pak 전 항목 본문 검증 통과(107-9 포함).
    for name, data in items.items():
        validate_resource_content(name, data)

    # 97-9~11 살라딘 대기 3프레임·페이드 프레임.
    assert SLOTS[0][0] == [(0, 8), (1, 8), (2, 8)]
    assert SLOTS[2][0] == [(52, 8), (53, 8), (54, 8)]
    assert EFFECT_VARIANTS == [[13, 14, 15, 16, 17],
                               [19, 20, 21, 22],
                               [23, 24, 25]]
    animations = parse_animations(items["OBS/510.obs"])
    assert [s[2] for s in animations[0].frame_steps] == [0, 1, 2]
    assert [s[2] for s in animations[2].frame_steps] == [4, 5, 6]
    effect = parse_animations(items["OBS/511.obs"])
    assert [a.total_ticks for a in effect] == [15, 12, 9]
    # 100-11 sprite_decode가 4LPK 항목을 읽는다.
    assert read_pak_entry(path, "OBS/510.obs") == \
        items["OBS/510.obs"]

    # 98·101 MVE 분기 부모·연결11 역참조는 전 맵 통과.
    for name, data in items.items():
        if name.endswith(".mve"):
            parse_mve(data)
    # 107-12 CHR obs_id·field416, 109-12 성공 눈.
    chr_data = bytearray(items["CHR/0136.chr"])
    bad = bytearray(chr_data)
    bad[260:324] = b"0123" + b"\0" * 60
    expect_error(lambda: parse_chr(bytes(bad)), "obs_id 선행 0")
    bad = bytearray(chr_data)
    bad[416:448] = b"NOPE" + b"\0" * 28
    expect_error(lambda: parse_chr(bytes(bad)), "field416")
    assert "cString(data, at: 416, length: 32) == \"NULL\"" in app
    assert "[0, 1].contains(data.u32(at: 392 + $0 * 4))" in app
    # 109-16 CRD 스프라이트 파일명.
    assert 'sprite.hasSuffix(".spr")' in app
    # 99-9·109-9 접기, 109-10 경로 끝 구분자.
    for token in ('"ſ", with: "s"', '"ﬅ", with: "st"',
                  '"ﬆ", with: "st"', '"ς", with: "σ"',
                  "0x2028", "0x2029", "0x0085", "0x034F"):
        assert token in app, token

    # 99-16 PNG 복수 sPLT, 102-13 sCAL/pCAL, 103-10 tIME,
    # 103-12 iTXt 언어·번역, 108-16 번역 UTF-8, 107-11 치수.
    splt = lambda name: (  # noqa: E731
        b"sPLT", name + b"\0\x08" + b"\0" * 6)
    validate_png(make_png(extra=[splt(b"a"), splt(b"b")]))
    expect_error(
        lambda: validate_png(
            make_png(extra=[splt(b"a"), splt(b"a")])),
        "sPLT 이름 중복")
    expect_error(
        lambda: validate_png(make_png(extra=[
            (b"sCAL", b"1inf\0" b"1")])),
        "sCAL 무한대")
    expect_error(
        lambda: validate_png(make_png(extra=[
            (b"tIME", struct.pack(">HBBBBB", 2023, 2, 29,
                                  0, 0, 0))])),
        "tIME 2월 29일")
    expect_error(
        lambda: validate_png(make_png(extra=[
            (b"iTXt", b"k\0\0\0en_US\0t\0x")])),
        "iTXt 언어 태그")
    expect_error(
        lambda: validate_png(make_png(extra=[
            (b"iTXt", b"k\0\0\0en\0\xff\0x")])),
        "iTXt 번역 UTF-8")
    expect_error(
        lambda: validate_png(make_png(width=4097)),
        "PNG 치수 상한")

    # 101-11·103-9·107-10 GIF LZW·확장·배경색.
    gif = items["CardData/chm_1.gif"]
    validate_gif(gif)
    from pack_dice import _gif_lzw_decode
    expect_error(
        lambda: _gif_lzw_decode(b"\x00\x00", 2, 100),
        "GIF LZW 픽셀 수")
    expect_error(lambda: validate_gif(gif[:-10]),
                 "GIF 잘림")
    bad_bg = bytearray(gif)
    bad_bg[11] = 255
    # 전역 색상표가 256색이면 255는 유효할 수 있어
    # 작은 표 GIF로 따로 본다.
    small = (b"GIF89a" + struct.pack("<HHBBB", 1, 1, 0x80, 1, 0)
             + b"\0\0\0\xff\xff\xff"
             + b",\0\0\0\0\x01\0\x01\0\0\x02\x02D\x01\0;")
    validate_gif(small)
    bad_small = bytearray(small)
    bad_small[11] = 5
    expect_error(lambda: validate_gif(bytes(bad_small)),
                 "GIF 배경색 범위")

    # 98-12·103-11·104-14 BMP/MP3/SND 깊이.
    bmp = bytearray(items["IMG/selector.bmp"])
    struct.pack_into("<i", bmp, 18, -10)
    expect_error(
        lambda: validate_resource_content(
            "IMG/x.bmp", bytes(bmp)), "BMP 너비 음수")
    mp3 = items["MIDI/00.mp3"]
    expect_error(
        lambda: validate_resource_content(
            "MIDI/x.mp3", mp3[:-100]), "MP3 프레임 잘림")
    bad_mp3 = bytearray(mp3)
    bad_mp3[45] = 0
    expect_error(
        lambda: validate_resource_content(
            "MIDI/x.mp3", bytes(bad_mp3)), "MP3 프레임 동기")
    snd = items["SND/3000.snd"]
    expect_error(
        lambda: validate_resource_content(
            "SND/x.snd", snd + b"XYZ"), "SND 후행 쓰레기")
    # 109-15 패딩 없는 홀수 청크 허용.
    odd = bytearray(snd)
    # data 청크를 홀수로 만드는 대신 validate_pcm_wav에
    # riff 크기 오차 1인 합성 WAV를 준다.
    from pack_dice import validate_snd_wav
    payload = b"\x80" * 7
    body = (b"WAVEfmt "
            + struct.pack("<IHHIIHH", 16, 1, 1, 8000, 8000,
                          1, 8)
            + b"data" + struct.pack("<I", len(payload))
            + payload)
    wav = b"RIFF" + struct.pack("<I", len(body) + 1) + body
    validate_snd_wav(wav, "SND/odd.snd")

    # 107-15 zip 암호화·중복, 108-9 삭제 계수.
    with tempfile.TemporaryDirectory() as tmp:
        zpath = Path(tmp) / "a.zip"
        with zipfile.ZipFile(zpath, "w") as archive:
            archive.writestr("a.txt", "1")
            archive.writestr("a.txt", "2")
        with zipfile.ZipFile(zpath) as archive:
            expect_error(lambda: check_zip_limits(archive),
                         "zip 중복 이름")
    summary = replacement_summary(
        {"CHM2X/a.png": b"1", "CHM2X/b.png": b"2"},
        {"CHM2X/a.png": b"1"}, "CHM2X/")
    assert "삭제 1" in summary, summary

    # 108-14 collect_client 필수 축소(수집 수는 유지).
    client = collect_client(extracted)
    assert len(client) == 122, len(client)

    # 101-9·103-16·108-15 simulate 그래프.
    def node(x, y, link=0, route=0, target=0):
        return {"x": x, "y": y, "link_type": link,
                "link_route": route, "link_node": target,
                "raw_link_node": target, "dir": 0}
    routes = [
        {"nodes": [node(0, 0), node(1, 0, 14, 1, 0),
                   node(2, 0), node(3, 0)]},
        {"nodes": [node(1, 0), node(2, 0)]},
    ]
    # 중간 연결14와 같은 좌표 합류 후계자.
    succ = successors(routes, (0, 1))
    assert (0, 2) in succ and (1, 0) in succ, succ
    tiles = {(0, 0): "시작", (0, 1): "3칸전진",
             (0, 2): "", (0, 3): "종료",
             (1, 0): "", (1, 1): ""}
    dist = goal_distances(routes, tiles)
    assert dist[(0, 0)] <= 2, dist
    expect_error(
        lambda: build_graph(
            {"width": 2, "height": 1, "cells": ["", ""]},
            [{"nodes": [node(5, 0)]}]),
        "지도 밖 좌표")

    # 106-14 frame_at 비정렬, 108-11 구간 초과는 표 거부.
    anim = Animation(30, [(10, 5, 0, 0, 1, 0, 0, 0, 0),
                          (0, 5, 0, 0, 0, 0, 0, 0, 0),
                          (20, 5, 0, 0, 2, 0, 0, 0, 0)],
                     [3])
    assert anim.frame_at(17) == 1
    # 109-14 PC OBS 선언 스프라이트 수.
    custom = extracted.parent / "ios-port" / "custom"
    if not custom.exists():
        custom = HERE.parents[1] / "ios-port" / "custom"
    frames = load_pc_frames(
        custom / "saladin3" / "1185.obs", 124, 123)
    assert len(frames) == 124

    # Swift 쪽 핵심 문자열 대조.
    for token in (
            "Task.detached(priority: .userInitiated)",
            "loadGeneration", "pendingBGMEntry" ,
            "bookmarkWarning", "cardPoolCache",
            "Upscale2xSetting.isEnabled else { return nil }",
            "data.count <= 32_000_000",
            '%04d.obs'):
        assert token in app or token in sound, token
    assert '"Room/"' not in app.split(
        "requiredPrefixes = [")[1].split("]")[0]
    for token in (
            "mediaServicesWereResetNotification",
            "bgmCacheOrder.count > 8",
            "guard soundEnabled, !isInterrupted else",
            "case 69:", "holdHold2", "breathLSB",
            "guard data2 == 0 else { break }",
            "type < 0x80", "smpteOffsetSeen",
            "gsChecksumOK", "vibratoPhase",
            "previousMixed", "tone(845, second: true)",
            "isExtensible ? 40 : 18",
            "max(-1, min(1, value))"):
        assert token in sound, token

    # 문서 지문·도구 목록.
    for doc in ("APP_SKELETON.md", "DICE_DATA.md",
                "SPRITE_DATA.md", "UI_RESOURCES.md"):
        text = read(doc)
        assert "30,257,984" in text, doc
        assert "7ed84b34118a522c28fc5868e8ab8af3" in text, doc
    readme_path = HERE / "README.md"
    if not readme_path.exists():
        readme_path = HERE.parents[1] / "repo" / "README.md"
    if readme_path.exists():
        assert "add_saladin3.py" in readme_path.read_text(
            encoding="utf-8")

    # CLI: simulate --help, sprite --info 잘못된 옵션.
    result = subprocess.run(
        [sys.executable, str(HERE / "simulate_rules.py"),
         "--help"], capture_output=True, text=True)
    assert result.returncode == 0 and "usage" in result.stdout
    result = subprocess.run(
        [sys.executable, str(HERE / "sprite_decode.py"),
         str(path), "--entry", "OBS/510.obs", "--info",
         "--scale", "0"], capture_output=True, text=True)
    assert result.returncode != 0

    print("test_audit_97_109_resources: 전부 통과")


if __name__ == "__main__":
    main()
