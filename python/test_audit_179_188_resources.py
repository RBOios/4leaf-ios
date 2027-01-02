#!/usr/bin/env python3
"""179~188회차 자원/도구/문서/사운드 적용 확인.

pack 필수·정체성 검사(맞바꾸기·통째 삭제), add_bgm04
수정본 정체성, PNG 무손실 정규화, 배경 과대 인코딩,
dice_parse --verify 내용 검사, SoundManager 게인·루프·
라우트 변경, 문서 수치, CI 테스트 목록을 확인한다.
dice.pak이 없는 CI에서는 pak 의존 부분을 건너뛰고
소스·문서·합성 입력만 본다.
"""
import io
import struct
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import (  # noqa: E402
    normalize_png_bytes, pack, read_4lpk, validate_png,
    validate_required_items, validate_resource_content)


def find(*candidates):
    for cand in candidates:
        if cand.exists():
            return cand
    return None


def read_repo(name):
    path = find(HERE.parent / name,
                HERE.parents[1] / "repo" / name)
    assert path is not None, f"파일 없음: {name}"
    return path.read_text(encoding="utf-8")


def expect_error(fn, label):
    try:
        fn()
    except (AssertionError, ValueError, KeyError, OSError,
            SystemExit):
        return
    raise AssertionError(f"거부해야 함: {label}")


def pak_items():
    path = find(HERE.parent / "dice.pak",
                HERE.parents[1] / "dice.pak",
                Path.home() / "workspace/games/4leaf/dice.pak")
    if path is None:
        return None
    return read_4lpk(path)


def test_source_and_docs():
    sound = read_repo("SoundManager.swift")
    # 182-11 빈 큐, 183-14 라우트 변경, 184-15 문구
    assert "소리 없는 행동(빈 큐·전부 무음 큐)" in sound
    assert "routeChangeNotification" in sound
    assert "oldDeviceUnavailable" in sound
    assert "원본 SND 92개 파형" in sound
    assert "전 SND 92개" not in sound
    # 186-9 전투곡 게인, 186-14 02 끝 무음, 187-10 00 페이드
    # 189-12·196-9로 게인 곡선·트림이 바뀌었다.
    assert "ratio * 1.314" in sound
    assert '"MIDI/02.mid": 156.95' in sound
    assert "scheduleBGMFadeOut" in sound
    assert "setVolume(0, fadeDuration: fadeDuration)" in sound  # 236회차 남은 시간 페이드
    # 187-9 카드, 188-13 칼 효과음 게인
    assert '"3001.snd": 3.0' in sound
    assert '"313.snd": 2.0' in sound
    assert "static func amplified" in sound
    # BGM 원본 규칙: 보드 진입 03, 전투 이탈 02/03,
    # 승리 05, 패배 06. 맵별 배정 배열은 없다.
    assert "func playBoardBGMAfterBattle" in sound
    assert "func playWinBGM" in sound
    assert '"MIDI/01.mid", "MIDI/02.mid"' not in sound

    workflow = read_repo(".github/workflows/build.yml")
    for name in (
            "test_audit_122_133_engine.py",
            "test_audit_83_96.py", "test_audit_97_109.py",
            "test_animation_anchor.py",
            "test_audit_171_178_resources.py",
            "test_battle_walk.py", "test_cyrano.py",
            "test_encounter_fade_dice.py",
            "test_pak_bookmark.py",
            "test_room_multiplayer.py",
            "test_audit_179_188_resources.py"):
        assert f"python/{name}" in workflow, name

    dice_doc = read_repo("DICE_DATA.md")
    assert "add_bgm04.py --pak" in dice_doc
    assert "전용 도구 스크립트는 없고" not in dice_doc
    assert "add_bgm04.py" in read_repo("README.md")
    skeleton = read_repo("APP_SKELETON.md")
    assert "216px" not in skeleton
    assert "동서 208px" in skeleton
    sprite_doc = read_repo("SPRITE_DATA.md")
    assert "커스텀 포함 252개" in sprite_doc
    assert "OBS/512(83개)·OBS/513(444개)" in sprite_doc
    ui_doc = read_repo("UI_RESOURCES.md")
    assert "커스텀 효과음 SND/309~314 6개" in ui_doc
    assert "원본 OBS 1167 숫자" in ui_doc
    assert "원본 1171.obs" in ui_doc
    assert "원본 SND 92개와" in read_repo("RULES.md")

    pack_src = (HERE / "pack_dice.py").read_text(
        encoding="utf-8")
    assert "PNG 215장" in pack_src
    assert "GIF 183·BMP 17" in pack_src
    assert "zlib.compress(data, 9)" in pack_src  # 188-10
    assert "REQUIRED_PRESERVED" in pack_src
    assert "REQUIRED_IDENTITIES" in pack_src
    sprite_src = (HERE / "sprite_decode.py").read_text(
        encoding="utf-8")
    for marker in ("8,150프레임", "2,591슬롯",
                   "OBS 계열 252개 24,234건"):
        assert marker in sprite_src, marker
    parse_src = (HERE / "dice_parse.py").read_text(
        encoding="utf-8")
    for marker in ("커스텀 507·509·510·512",
                   "현재 37개 전수", "현재 17개 전부",
                   "validate_mp3(mp3.read_bytes()"):
        assert marker in parse_src, marker
    bgm_src = (HERE / "add_bgm04.py").read_text(
        encoding="utf-8")
    assert "0036e87ae5f0166aa423f3e497206d4b" in bgm_src
    assert "validate_required_items(items)" in bgm_src
    cyrano_src = (HERE / "add_cyrano.py").read_text(
        encoding="utf-8")
    assert "validate_required_items(items)" in cyrano_src


def test_synthetic():
    # 179-10 배너 역할 맞바꾸기 거부.
    banner = (
        "; x\n[global]\n"
        "banner0 = 30,\tbnr/4001.bnr,\t255:255:255,\t"
        "15, 15, font,\tbnr/6001.bnr,19,103\n"
        "banner1 = 20,\tbnr/6002.bnr,\t255:255:255,\t"
        "15, 17, font,\tbnr/4001.bnr,19,103\n"
        "banner2 = 50,\tbnr/6003.bnr,\t255:255:255,\t"
        "15, 17, font,\tbnr/4001.bnr,19,101\n").encode("cp949")
    expect_error(
        lambda: validate_resource_content(
            "dice_banner.ini", banner), "179-10 배너 역할")

    # PNG 정규화: 투명 RGB 잔류 제거, sRGB 제거,
    # 불투명은 RGB로(187-11·13·14, 188-9·14).
    try:
        from PIL import Image
    except ImportError:
        Image = None
        print("PIL 없음: 이미지 합성 검사 건너뜀")
    if Image is not None:
        image = Image.new("RGBA", (8, 8), (200, 30, 30, 255))
        image.putpixel((0, 0), (3, 0, 0, 0))
        buffer = io.BytesIO()
        image.save(buffer, format="PNG")
        normalized = normalize_png_bytes(buffer.getvalue())
        with Image.open(io.BytesIO(normalized)) as opened:
            assert opened.convert("RGBA").getpixel((0, 0)) == \
                (0, 0, 0, 0)
        assert b"sRGB" not in normalized
        opaque = Image.new("RGBA", (16, 16), (10, 120, 200, 255))
        buffer = io.BytesIO()
        opaque.save(buffer, format="PNG")
        rgb = normalize_png_bytes(
            buffer.getvalue(), opaque_to_rgb=True)
        with Image.open(io.BytesIO(rgb)) as opened:
            assert opened.mode == "RGB"
        assert validate_png(rgb, (16, 16), allow_opaque=True) \
            == (16, 16)
        expect_error(lambda: validate_png(rgb), "알파 요구 유지")

        # 182-12 커스텀 초상 보존 KeyError 진단.
        from add_portrait2x import custom_keep_entries
        expect_error(
            lambda: custom_keep_entries(
                {"CHM2X/chm_510.png": rgb}),
            "182-12 CardData GIF 누락 진단")

        # 186-10 과대 JPEG 재인코딩, 작은 JPEG는 그대로.
        from add_background import _backdrop_bytes
        noise = Image.effect_noise((800, 900), 80).convert("RGB")
        buffer = io.BytesIO()
        noise.save(buffer, format="JPEG", quality=98)
        big = buffer.getvalue()
        if len(big) > 1_000_000:
            encoded = _backdrop_bytes(big)
            assert len(encoded) < len(big)
            with Image.open(io.BytesIO(encoded)) as opened:
                assert opened.size == (800, 900)
        small_buffer = io.BytesIO()
        Image.new("RGB", (64, 64), (1, 2, 3)).save(
            small_buffer, format="JPEG", quality=88)
        small = small_buffer.getvalue()
        assert _backdrop_bytes(small) == small


    # 180-15 verify가 쓰레기 설정을 거부한다.
    from dice_parse import verify_dice_folder
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        for name in ("MapList.d1", "Dice.ini", "G3P1.crd",
                     "dice_banner.ini"):
            (folder / name).write_bytes(b"garbage" * 16)
        expect_error(
            lambda: verify_dice_folder(folder),
            "180-15 쓰레기 Dice.ini")

    # 188-10 레벨 9 pack 왕복.
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "x.pak"
        items = {"Dice.ini": (
            b"musicOn 0\nmusicVolume 5\n"
            b"soundOn 1\nsoundVolume 8\n")}
        pack(items, out)
        assert read_4lpk(out) == items


def test_pak(items):
    if items is None:
        print("dice.pak 없음: pak 의존 검사 건너뜀")
        return
    assert len(items) == 1117, len(items)
    validate_required_items(items)

    def without(*names):
        copied = dict(items)
        for name in names:
            copied.pop(name, None)
        return copied

    def swapped(first, second):
        copied = dict(items)
        copied[first], copied[second] = \
            items[second], items[first]
        return copied

    # 통째 삭제 거부: BG 6(179-13), Dice.ini(180-12),
    # 배너 묶음(180-13), Gif 비고정(181-11),
    # 커스텀 초상(183-11), 커스텀 CHR(184-11).
    deletions = [
        tuple(n for n in items if n.startswith("BG/")),
        ("Dice.ini",),
        ("dice_banner.ini", "BNR/4001.bnr", "BNR/6001.bnr",
         "BNR/6002.bnr", "BNR/6003.bnr"),
        tuple(n for n in items if n.startswith("Gif/")
              and n not in ("Gif/Attribute.gif",
                            "Gif/D1BtnReady.gif",
                            "Gif/D1BtnStart.gif",
                            "Gif/D1CmbBtn.gif",
                            "Gif/Panel.bmp")),
        tuple(entry for custom in (507, 509, 510, 512)
              for entry in (f"CardData/chm_{custom}.gif",
                            f"CHM2X/chm_{custom}.png")),
        tuple(f"CHR/{custom:04d}.chr"
              for custom in (507, 509, 510, 512)),
    ]
    # Gif/Panel.bmp는 UI2X 원본이라 따로 지워도 거부.
    deletions.append(("Gif/Panel.bmp",))
    for names in deletions:
        expect_error(
            lambda names=names: validate_required_items(
                without(*names)), f"삭제 {names[:2]}")

    # 맞바꾸기 거부(181-9~15, 183-9·10, 184-9·10·12·13,
    # 185-9~15).
    swaps = [
        ("MainFrame/SnapLogo.gif", "MainFrame/Title.gif"),
        ("Gif/D1BtnReady.gif", "Gif/D1BtnStart.gif"),
        ("IMG/avatar.spr", "IMG/avatar3.spr"),
        ("IMG/title.BMP", "IMG/dialog.bmp"),
        ("IMG/winResult.spr", "IMG/winBattle.spr"),
        ("IMG/selector.spr", "IMG/minipanel.spr"),
        ("Setup/Dialog4.gif", "Setup/Dialog3.gif"),
        ("CardData/chm_1.gif", "CardData/chm_2.gif"),
        ("IMG/eventRoll1.spr", "IMG/winAbility.spr"),
        ("CHR/0507.chr", "CHR/0512.chr"),
        ("SND/309.snd", "SND/314.snd"),
        ("IMG/menu.spr", "IMG/selector.spr"),
        ("ABL/0900.abl", "ABL/0902.abl"),
        ("IMG/winBattle.spr", "IMG/winJail.spr"),
        ("IMG/avatar.spr", "IMG/minipanel.spr"),
        ("OBS/507.obs", "OBS/512.obs"),
        ("IMG/winDoa.spr", "IMG/winResult.spr"),
        ("SND/313.snd", "SND/314.snd"),
    ]
    for first, second in swaps:
        expect_error(
            lambda first=first, second=second:
            validate_required_items(swapped(first, second)),
            f"맞바꾸기 {first} {second}")
    # 커스텀 초상 쌍 동시 맞바꾸기(185-9).
    copied = dict(items)
    for first, second in (
            ("CardData/chm_507.gif", "CardData/chm_512.gif"),
            ("CHM2X/chm_507.png", "CHM2X/chm_512.png")):
        copied[first], copied[second] = \
            items[second], items[first]
    expect_error(
        lambda: validate_required_items(copied), "185-9 초상 쌍")

    # 179-9 add_bgm04 정체성: 현재 수정본만 통과.
    from add_bgm04 import replace_bgm04
    target = {"MIDI/04.mp3": b"old"}
    assert replace_bgm04(target, items["MIDI/04.mp3"]) == b"old"
    expect_error(
        lambda: replace_bgm04(
            {"MIDI/04.mp3": b"old"}, items["MIDI/00.mp3"]),
        "179-9 다른 곡")
    original = find(
        HERE.parents[1] / "extracted/4LEAF/Dice/MIDI/04.mp3",
        Path.home() / "workspace/games/4leaf/extracted"
        "/4LEAF/Dice/MIDI/04.mp3")
    if original is not None:
        expect_error(
            lambda: replace_bgm04(
                {"MIDI/04.mp3": b"old"},
                original.read_bytes()),
            "179-9 원본 전투곡")


def main():
    test_source_and_docs()
    test_synthetic()
    test_pak(pak_items())
    print("test_audit_179_188_resources OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
