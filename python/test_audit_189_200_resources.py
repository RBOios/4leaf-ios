#!/usr/bin/env python3
"""189~200회차 자원/도구/문서/사운드 적용 확인.

pack 정체성·보존 폴더·카드 풀·배너 글꼴·BNR 루프·
MP3 TSSE/길이·CRD 본문, 도구 재현(시라노 폴더 항목,
카드 0032 건너뜀, 아바타·속성 정규화, 나야트레이
레코드 순서·얼굴 경로, UI2X 선택 3종), SoundManager
게인·페이드·트림·큐 간격, 문서 정정을 확인한다.
dice.pak이 없는 CI에서는 pak 의존 부분을 건너뛴다.
"""
import io
import struct
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import (  # noqa: E402
    mp3_duration, read_4lpk, validate_mp3,
    validate_required_items, validate_resource_content)

REPO = HERE.parent


def read_repo(name):
    return (REPO / name).read_text(encoding="utf-8")


def expect_error(fn, label):
    try:
        fn()
    except (AssertionError, ValueError, KeyError, OSError,
            SystemExit):
        return
    raise AssertionError(f"거부해야 함: {label}")


def pak_items():
    for cand in (REPO / "dice.pak", REPO.parent / "dice.pak",
                 Path.home()
                 / "workspace/games/4leaf/dice.pak"):
        if cand.exists():
            return read_4lpk(cand)
    return None


def test_source_and_docs():
    sound = read_repo("SoundManager.swift")
    # 189-12 전투곡 게인 포화, 196-9 02 트림
    assert "ratio * 1.314" in sound
    assert '"MIDI/02.mid": 156.95' in sound
    assert "155.887" not in sound.split("156.95")[0][-200:] \
        or "옛 트림 155.887" in sound
    # 효과음 게인(190-12, 191-14, 197-9, 198-9·10)
    for marker in ('"2171.snd": 1.8', '"0059.snd": 1.6',
                   '"2185.snd": 2.5', '"2197.snd": 1.5',
                   '"2182.snd": 1.4'):
        assert marker in sound, marker
    # 192-14 어빌리티·패배 볼륨, 195-15 큐 간격
    assert "case .ability, .lose: return 0.82" in sound
    assert "min(1.5, duration * 0.6)" in sound
    # 페이드 일반화(193-14, 194-9·10·15, 195-12, 196-10)
    for marker in ('"MIDI/01.mid": 0', '"MIDI/05.mid": 0',
                   "bgmFadeTask", "bgmFadeEndsAt",
                   "end = 65.83"):
        assert marker in sound, marker
    # 머리·꼬리 트림(197-15, 199-11, 200-13)
    for marker in ('"314.snd": (0.036, 0)',
                   '"2163.snd": (0.032, 0)',
                   '"2157.snd": (0, 0.352)',
                   "trimmedSilence"):
        assert marker in sound, marker

    rules = read_repo("RULES.md")
    # BGM 원본 규칙(Dice.dll 분석): 맵별 배정 없음.
    assert "맵별 배정은 없다" in rules
    assert "`02`/`03` 중" in rules
    assert "승리 `05`, 패배 `06`" in rules
    assert "156.95초" in rules  # 194-11, 196-9
    assert "페이드아웃" in rules
    readme = read_repo("README.md")
    assert readme.count("add_nayatrei.py") == 1  # 189-14
    ui_doc = read_repo("UI_RESOURCES.md")
    assert "OBS 1182(YOU WIN/LOSE)" in ui_doc  # 189-15
    assert "현재본은\n  1,090항목 40,624,633바이트" in ui_doc \
        or "1,090항목 40,624,633바이트다(195-14" in ui_doc
    sprite_doc = read_repo("SPRITE_DATA.md")
    for marker in ("OBS3/1134.obs", "2161·2163은 OBS/1092",
                   "BG/village.jpg"):
        assert marker in sprite_doc, marker

    pack_src = (HERE / "pack_dice.py").read_text(
        encoding="utf-8")
    assert "65,536바이트" in pack_src  # 197-10
    assert "38,608" not in pack_src
    assert "Lavf63.16.100" in pack_src  # 199-15
    assert "NETSCAPE2.0" in pack_src  # 199-13
    assert 'fields[5] == "돋움체"' in pack_src  # 200-14
    assert "UI2X/dialog.png" in pack_src  # 199-9

    nayatrei = (HERE / "add_nayatrei.py").read_text(
        encoding="utf-8")
    assert "custom/nayatrei/face.png" in nayatrei  # 189-11
    assert "effect_last_slots={14}" in nayatrei  # 197-11
    cyrano = (HERE / "add_cyrano.py").read_text(
        encoding="utf-8")
    assert "info.is_dir()" in cyrano  # 194-12
    card2x = (HERE / "add_card2x.py").read_text(
        encoding="utf-8")
    assert 'if card_id == "0032":' in card2x  # 194-13
    for name in ("add_avatar2x.py", "add_attribute2x.py"):
        src = (HERE / name).read_text(encoding="utf-8")
        assert "normalize_png_bytes(data)" in src, name
    ui2x = (HERE / "add_ui2x.py").read_text(encoding="utf-8")
    assert "REQUIRED_UI2X" in ui2x
    assert '"dialog": ("IMG/dialog.bmp"' in ui2x

    workflow = read_repo(".github/workflows/build.yml")
    assert "python/test_audit_189_200_resources.py" \
        in workflow


def test_synthetic():
    # 200-14 배너 글꼴.
    def banner(font):
        return (
            "; x\n[global]\n"
            f"banner0 = 30,\tbnr/6001.bnr,\t255:255:255,\t"
            f"15, 15, {font},\tbnr/4001.bnr,19,103\n"
            f"banner1 = 20,\tbnr/6002.bnr,\t255:255:255,\t"
            f"15, 17, {font},\tbnr/4001.bnr,19,103\n"
            f"banner2 = 50,\tbnr/6003.bnr,\t255:255:255,\t"
            f"15, 17, {font},\tbnr/4001.bnr,19,101\n"
        ).encode("cp949")
    validate_resource_content(
        "dice_banner.ini", banner("돋움체"))
    expect_error(
        lambda: validate_resource_content(
            "dice_banner.ini", banner("없는글꼴XYZ")),
        "200-14 배너 글꼴")

    # 193-15 CRD 본문이 0인 카드 거부(AssertionError).
    crd = bytearray(12050)
    for offset, text in ((0, "카드"), (64, "x.spr"),
                         (128, "작가"), (192, "2001"),
                         (256, "1.0")):
        raw = text.encode("cp949")
        crd[offset:offset + len(raw)] = raw
    struct.pack_into("<3I", crd, 324, 1, 5, 3)
    try:
        validate_resource_content("CRD/0008.crd", bytes(crd))
    except AssertionError:
        pass
    except Exception as exc:  # noqa: BLE001
        raise AssertionError(
            f"CRD 거부는 AssertionError여야 함: {exc!r}")
    else:
        raise AssertionError("193-15 CRD 본문 거부 실패")

    # 199-15 TSSE, 197-12 MP3 길이.
    frame = b"\xff\xfb\x90\0" + bytes(417 - 4)

    def with_tsse(text):
        body = b"\x03" + text.encode() + b"\0"
        tag = b"TSSE" + bytes([0, 0, 0, len(body)]) \
            + b"\0\0" + body + bytes(10)
        header = b"ID3\x04\0\0" + bytes(
            [0, 0, 0, len(tag)])
        return header + tag + frame
    validate_mp3(with_tsse("Lavf62.12.102"), "MIDI/01.mp3")
    expect_error(
        lambda: validate_mp3(
            with_tsse("Lavf99.99.99"), "MIDI/01.mp3"),
        "199-15 TSSE")
    expect_error(
        lambda: validate_mp3(
            with_tsse("Lavf99.99.99"), "MIDI/04.mp3"),
        "199-15 04번 TSSE")
    assert 0 < mp3_duration(frame, "x.mp3") < 1

    # 199-10 MapList 후행 공백·탭 제거.
    from dice_parse import parse_maplist
    record = bytearray(1048)
    struct.pack_into("<II", record, 0, 205, 0)
    record[8:10] = "PK".encode()
    for index, text in enumerate(
            ("설명 ", "...\t", "둘째 ", "셋째")):
        raw = text.encode("cp949")
        start = 24 + index * 256
        record[start:start + len(raw)] = raw
    maps = parse_maplist(bytes(record) + struct.pack("<I", 1))
    assert maps[0]["description"] == [
        "설명", "...", "둘째", "셋째"], maps

    # 194-12 시라노 zip 폴더 항목 건너뜀.
    try:
        from add_cyrano import load_frames
    except SystemExit:
        print("PIL 없음: 시라노 프레임 검사 건너뜀")
        return
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr("공격 모션/", "")
        archive.writestr("공격 모션/메모.txt", "x")
    buffer.seek(0)
    import tempfile
    with tempfile.NamedTemporaryFile(
            suffix=".zip", delete=False) as tmp:
        tmp.write(buffer.getvalue())
        tmp_path = tmp.name
    # 폴더 항목 때문에 죽지 않고, 프레임 누락으로 거부.
    try:
        load_frames(tmp_path)
    except AssertionError as exc:
        assert str(exc).endswith("메모.txt"), exc

    # 197-11 레코드 순서: effect_last_slots.
    try:
        from PIL import Image
    except ImportError:
        print("PIL 없음: encode_obs 합성 건너뜀")
        return
    from add_veramod_awakened import encode_obs
    from sprite_decode import parse_animations
    image = Image.new("RGBA", (4, 4), (10, 20, 30, 255))
    steps = [[(0, 3, 0), (3, 3, 0), (6, 3, 0)]]
    slots = [(None, None, 9, None,
              [(3, 27, 1118, 0, -1, -110)], [])]
    obs, _ = encode_obs(
        [(image, 0, 0)], steps, slots,
        effect_last_slots={0})
    records = parse_animations(obs)[0].records
    assert records[-1][2] == 2, records
    obs2, _ = encode_obs([(image, 0, 0)], steps, slots)
    assert parse_animations(obs2)[0].records[-1][2] != 2


SWAP_PAIRS = [
    ("CHR/0040.chr", "CHR/0042.chr"),          # 190-9
    ("MIDI/05.mp3", "MIDI/06.mp3"),            # 190-10
    ("MIDI/01.mp3", "MIDI/05.mp3"),            # 195-9
    ("Gif/D1Lobby.gif", "Gif/D1WaitRoom.gif"),  # 190-14
    ("Room/roomback.gif", "Region/regionback.gif"),  # 190-15
    ("SND/2124.snd", "SND/2125.snd"),          # 191-9
    ("Registry/SAva00.gif", "Registry/SAva01.gif"),  # 191-10
    ("Gif/D1AttackBtn.gif", "Gif/D1DefendBtn.gif"),  # 191-11
    ("Setup/Dialog1.gif", "Setup/Dialog2.gif"),  # 191-12
    ("MainFrame/wallpaper.gif", "MainFrame/Pannel.gif"),  # 191-15
    ("OBS/1025.obs", "OBS/1026.obs"),          # 192-9
    ("SND/0001.snd", "SND/2126.snd"),          # 192-12
    ("Gif/D1CreateBtn.gif", "Gif/D1JoinBtn.gif"),  # 193-9
    ("Gif/D1OkBtn.gif", "Gif/D1CancelBtn.gif"),  # 193-10
    ("Gif/btnOwner.gif", "Gif/btnReady.gif"),  # 193-11
    ("SND/3000.snd", "SND/2171.snd"),          # 195-10
    ("Registry/SAva80.gif", "Registry/SAva81.gif"),  # 195-11
    ("SND2/2175.snd", "SND2/2176.snd"),        # 196-11
    ("AVA2X/07.png", "AVA2X/10.png"),          # 196-12
    ("Dialog/CButton1.gif", "Dialog/CButton2.gif"),  # 196-14
    ("Map/mapback.gif", "Map/maplist.gif"),    # 196-15
    ("Gif/D1PublicBtn.gif", "Gif/D1PrivateBtn.gif"),  # 198-11
    ("Gif/D1MoveBtn.gif", "Gif/D1SummonBtn.gif"),  # 198-12
    ("D1Region/D1RegionBack.gif",
     "D1Region/D1RegionBtn.gif"),              # 198-13
    ("Region/Combo.gif", "Region/1234.gif"),   # 198-14
    ("Room/roombutton.gif", "Map/mapbutton.gif"),  # 198-15
    ("Gif/D1AttrBtn.gif", "Gif/D1IntBtn.gif"),  # 200-10
    ("Registry/SAva06.gif", "Registry/SAva83.gif"),  # 200-11
    ("IMG/eventmsgbox.bmp", "IMG/groupButton.bmp"),  # 200-12
    ("Gif/D1NameBtn.gif", "Gif/D1SummonBtn.gif"),  # 200-15
]

QUAD_SWAPS = [
    # 190-11, 196-13 초상 쌍
    (("CardData/chm_3.gif", "CardData/chm_4.gif"),
     ("CHM2X/chm_3.png", "CHM2X/chm_4.png")),
    (("CardData/chm_509.gif", "CardData/chm_510.gif"),
     ("CHM2X/chm_509.png", "CHM2X/chm_510.png")),
    # 191-13, 192-13, 193-12·13 BMP+UI2X 쌍
    (("IMG/menu.bmp", "IMG/topbar.bmp"),
     ("UI2X/menu.png", "UI2X/topbar.png")),
    (("IMG/avatarBack.bmp", "IMG/chatwnd.bmp"),
     ("UI2X/avatarBack.png", "UI2X/chatwnd.png")),
    (("IMG/abilityBar.bmp", "IMG/columnTop.bmp"),
     ("UI2X/abilityBar.png", "UI2X/columnTop.png")),
    (("IMG/minimap.bmp", "IMG/selector.bmp"),
     ("UI2X/minimap.png", "UI2X/selector.png")),
    # 192-10 맵 세트, 192-11 카드+2배본
    (("DMP/0187.dmp", "DMP/0193.dmp"),
     ("DMP/0187.dmo", "DMP/0193.dmo"),
     ("DMP/0187.mve", "DMP/0193.mve")),
    (("CRD/0008.crd", "CRD/0009.crd"),
     ("CRD2X/0008_frame0.png", "CRD2X/0009_frame0.png"),
     ("CRD2X/0008_frame1.png", "CRD2X/0009_frame1.png")),
]


def test_pak(items):
    if items is None:
        print("dice.pak 없음: pak 의존 검사 건너뜀")
        return
    assert len(items) == 1117, len(items)
    validate_required_items(items)

    def swapped(pairs):
        copied = dict(items)
        for first, second in pairs:
            copied[first], copied[second] = \
                items[second], items[first]
        return copied

    for pair in SWAP_PAIRS:
        expect_error(
            lambda pair=pair: validate_required_items(
                swapped([pair])), f"맞바꾸기 {pair}")
    for pairs in QUAD_SWAPS:
        expect_error(
            lambda pairs=pairs: validate_required_items(
                swapped(pairs)), f"쌍 맞바꾸기 {pairs}")

    # 192-15 보존 폴더, 194-14 Setup 비고정 삭제.
    for prefix in ("Dialog/", "Map/", "Region/",
                   "D1Region/"):
        copied = {k: v for k, v in items.items()
                  if not k.startswith(prefix)}
        expect_error(
            lambda copied=copied:
            validate_required_items(copied),
            f"보존 폴더 삭제 {prefix}")
    copied = dict(items)
    for name in ("Setup/Btn.gif", "Setup/Btn2.gif",
                 "Setup/Dialog1.gif", "Setup/Dialog2.gif",
                 "Setup/ScrollBar.GIF"):
        copied.pop(name)
    expect_error(
        lambda: validate_required_items(copied),
        "194-14 Setup 삭제")

    # 200-9 CardList 첫 항목 오딘 교체.
    copied = dict(items)
    card_list = bytearray(items["CRD/CardList.ini"])
    card_list[4:12] = b"0032.crd"
    copied["CRD/CardList.ini"] = bytes(card_list)
    expect_error(
        lambda: validate_required_items(copied),
        "200-9 CardList 0032")

    # 199-13 BNR 루프 변경.
    bnr = items["BNR/4001.bnr"].replace(
        b"NETSCAPE2.0\x03\x01\x00\x7d\x00",
        b"NETSCAPE2.0\x03\x01\x01\x00\x00")
    assert bnr != items["BNR/4001.bnr"]
    expect_error(
        lambda: validate_resource_content("BNR/4001.bnr", bnr),
        "199-13 BNR 루프")

    # 197-12 짧은 BGM, 199-15 TSSE 변경.
    copied = dict(items)
    copied["MIDI/06.mp3"] = items["MIDI/06.mp3"][:2000]
    expect_error(
        lambda: validate_required_items(copied),
        "197-12 짧은 06번")
    changed = items["MIDI/01.mp3"].replace(
        b"Lavf62.12.102", b"Lavf99.99.99")
    expect_error(
        lambda: validate_mp3(changed, "MIDI/01.mp3"),
        "199-15 TSSE 변경")

    # 193-15 CRD 본문 0 채움.
    crd = items["CRD/0008.crd"][:400] \
        + bytes(len(items["CRD/0008.crd"]) - 400)
    expect_error(
        lambda: validate_resource_content("CRD/0008.crd", crd),
        "193-15 CRD 본문")


def main():
    test_source_and_docs()
    test_synthetic()
    test_pak(pak_items())
    print("test_audit_189_200_resources OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
