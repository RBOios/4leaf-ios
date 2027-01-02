#!/usr/bin/env python3
"""Dice 자원과 메인 클라이언트 UI 자원 일부를 단일 PAK(4LPK)로 재포장한다.

4LPK 포맷 (리틀엔디언):
  magic '4LPK', u32 version=1, u32 count
  인덱스: 항목마다 u16 이름길이, 이름(UTF-8, '/' 경로), u64 오프셋, u64 압축크기, u64 원본크기, u32 CRC32(원본)
  데이터는 항목별 raw deflate 압축
  데이터: 인덱스 뒤에 항목 데이터가 순서대로 이어짐. 오프셋은 파일 시작 기준.
원본 PAK 안의 엔트리를 풀어 경로로 넣으므로 앱은 중첩 PAK를 해석할 필요가 없다.

입력 검증(52~64회차): 잘못된 경로·빈 입력·필수 자원 누락이면
불완전한 pak을 성공으로 덮어쓰지 않고 assert로 멈춘다. 숨김
파일은 건너뛰고, 2단계 이하 하위 폴더와 하위 폴더의 .pak은
조용히 버리거나 원본째 넣지 않고 오류로 알린다. read_4lpk는
인덱스 잘림·잘못된 UTF-8 이름·오프셋 겹침/간격·파일 끝 쓰레기·
압축 스트림 뒤 쓰레기·선언 크기 초과 해제를 전부 거부한다.
65~75회차: PNG 보조 청크 중복·미지 critical·tRNS 규격, 폴더명·
대소문자 중복·심링크·비정규 파일·숨김 폴더 자원, 출력이 입력
폴더 안인 경우를 거부한다. read_4lpk 이름도 같은 규칙으로 본다.
"""
import argparse
import binascii
import calendar
import math
import os
import struct
import tempfile
import zlib
import sys
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from extract_pak import is_same_file, read_pak  # noqa: E402,F401

MAGIC = b"4LPK"
VERSION = 1

# 앱 DiceArchive 상한과 같다(77회차). 이보다 큰 pak은
# Python 왕복이 돼도 앱이 열지 못한다.
MAX_ENTRIES = 10000
MAX_NAME_BYTES = 256
MAX_ENTRY_BYTES = 64_000_000
MAX_PAK_BYTES = 200_000_000
# 해제 총량 상한(89회차). 앱 DiceArchive와 같은 값이다.
# 현재 pak 해제 총량은 재포장 때마다 달라지므로 고정
# 수치를 적지 않는다(104회차).
MAX_TOTAL_BYTES = 256_000_000

_BIDI_OR_ZERO_WIDTH = (
    set(range(0x200B, 0x2010)) | set(range(0x202A, 0x202F))
    | set(range(0x2060, 0x2065)) | set(range(0x2066, 0x2070))
    # 결합 그래핌 조이너·몽골 모음 구분자·주석 문자·
    # 변이 선택자·줄/단락 구분자도 보이지 않는 이름
    # 차이를 만든다(105·109회차).
    | {0xFEFF, 0x00AD, 0x034F, 0x180E, 0x2028, 0x2029,
       0x0085}
    | set(range(0xFFF9, 0xFFFC))
    | set(range(0xFE00, 0xFE10))
    | set(range(0xE0100, 0xE01F0)))

_WINDOWS_RESERVED = (
    {"CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"}
    | {f"COM{i}" for i in range(1, 10)}
    | {f"LPT{i}" for i in range(1, 10)}
    | {f"COM{c}" for c in "¹²³"}
    | {f"LPT{c}" for c in "¹²³"})

# zip 항목 하나의 해제 상한. 2x PNG와 frames.json은 수 MB
# 수준이라 64MB면 충분하고, 조작된 zip의 무제한 해제를 막는다
# (63회차).
MAX_ZIP_ENTRY_BYTES = 64 * 1024 * 1024


def read_zip_entry(archive, name, max_bytes=MAX_ZIP_ENTRY_BYTES):
    """zip 항목을 크기 상한을 확인한 뒤에만 해제해 읽는다."""
    info = archive.getinfo(name)
    assert info.file_size <= max_bytes, (
        f"zip 항목이 너무 큼: {name} {info.file_size}바이트")
    data = archive.read(name)
    assert len(data) == info.file_size, name
    return data


def check_zip_limits(archive, max_entries=10000,
                     max_total_bytes=256_000_000):
    """zip 전체 항목 수·해제 총량 상한(91회차).

    항목당 상한만으로는 조작 zip이 수천 항목으로 해제
    총량을 부풀릴 수 있다. 2x PNG zip은 수십 항목·수 MB다.
    """
    infos = archive.infolist()
    # 암호화 항목은 읽을 때 RuntimeError로 죽고, 중복
    # 이름은 뒤 항목만 조용히 채택된다(107회차).
    names = [info.filename for info in infos]
    assert len(names) == len(set(names)), "zip 중복 항목 이름"
    assert not any(info.flag_bits & 0x1 for info in infos), \
        "zip 암호화 항목은 지원하지 않음"
    assert len(infos) <= max_entries, (
        f"zip 항목 수 {len(infos)} > {max_entries}")
    total = sum(info.file_size for info in infos)
    assert total <= max_total_bytes, (
        f"zip 해제 총량 {total} > {max_total_bytes}")
    return total


def replacement_summary(before, after, prefix):
    """add_*2x 재실행 보고용 신규/교체/동일 개수(59회차).

    항목 수가 안 늘어도 +N만 찍어 기존 항목 교체를 숨기지
    않는다.
    """
    new = replaced = same = 0
    deleted = sum(
        1 for name in before
        if name.startswith(prefix) and name not in after)
    for name, data in after.items():
        if not name.startswith(prefix):
            continue
        if name not in before:
            new += 1
        elif before[name] != data:
            replaced += 1
        else:
            same += 1
    return (f"신규 {new} 교체 {replaced} 동일 {same} "
            f"삭제 {deleted}")


def prune_prefix(items, prefix, expected_keys):
    """add_*2x가 소유한 접두사의 잔류 항목을 지운다(72회차).

    기대 집합 밖 항목이 pak에 남아 요약 개수까지 틀어지지
    않게, 지운 이름을 돌려준다.
    """
    removed = sorted(
        name for name in items
        if name.startswith(prefix) and name not in expected_keys)
    for name in removed:
        del items[name]
    return removed


def assert_preview_path_available(path):
    """미리보기 출력이 기존 파일을 덮지 않게 한다(134회차 14번)."""
    path = Path(path)
    assert not path.exists() and not path.is_symlink(), \
        f"미리보기 경로에 기존 파일이 있어 덮지 않음: {path}"


def assert_out_path_available(out, input_paths=(), force=False):
    """--out이 입력 pak이 아닌 기존 파일을 덮지 않게 한다.

    173회차 14번·174회차 14번: pack_dice 기본 출력과
    add_* --out이 센티넬 파일을 경고 없이 교체했다.
    입력 pak과 같은 경로(제자리 갱신)는 허용하고, 그 밖의
    기존 파일은 --force를 명시할 때만 교체한다.
    """
    if force:
        return
    out = Path(out)
    if not out.exists() and not out.is_symlink():
        return
    resolved = out.resolve()
    for input_path in input_paths:
        if input_path and resolved == Path(input_path).resolve():
            return
        if input_path and is_same_file(out, input_path):
            return
    raise AssertionError(
        f"출력 경로에 기존 파일이 있어 덮지 않음 "
        f"(--force로 교체): {out}")


def split_force_flag(argv):
    """수동 인자 파싱 도구용 --force 분리(174회차 14번)."""
    argv = list(argv)
    force = "--force" in argv
    return [arg for arg in argv if arg != "--force"], force


def assert_2x_matches_original(png_data, original, label):
    """2배 PNG 내용이 대응 원본을 키운 것인지 본다(135회차 13번).

    original은 PIL RGBA 이미지다. PNG를 원본 크기로 줄여
    알파 마스크 안 RGB 평균 오차와 마스크 면적비를 본다.
    현재 pak PNG 215장의 평균 오차는 최대 약 9.5,
    같은 치수끼리 내용을 바꾸면 대부분 18을 넘거나
    마스크 면적비가 크게 어긋난다.
    """
    import io as _io
    from PIL import Image
    with Image.open(_io.BytesIO(png_data)) as opened:
        image = opened.convert("RGBA")
    assert image.size == (original.width * 2,
                          original.height * 2), \
        f"{label}: 2배 치수 아님 {image.size} vs {original.size}"
    small = image.resize(original.size, Image.LANCZOS)
    total = count = 0
    png_mask = original_mask = 0
    for png_pixel, original_pixel in zip(
            small.getdata(), original.getdata()):
        if png_pixel[3] > 32:
            png_mask += 1
        if original_pixel[3] > 32:
            original_mask += 1
        if png_pixel[3] > 32 and original_pixel[3] > 32:
            total += sum(abs(png_pixel[i] - original_pixel[i])
                         for i in range(3))
            count += 3
    assert count, f"{label}: 비교할 불투명 픽셀 없음"
    mean_error = total / count
    assert mean_error <= 12, \
        f"{label}: 원본과 내용 불일치 평균 오차 {mean_error:.1f}"
    if original_mask and png_mask != original.width * original.height:
        ratio = png_mask / original_mask
        assert 0.5 <= ratio <= 2.0, \
            f"{label}: 알파 마스크 면적비 {ratio:.2f}"



def normalize_png_bytes(data, opaque_to_rgb=False):
    """2배 PNG를 무손실 정규화한다(187-11·13·14, 188-9·14).

    Pillow optimize 재인코딩으로 잉여 바이트를 줄이고,
    완전 투명 픽셀의 RGB 잔류를 0으로 지우며, sRGB 등
    보조 청크를 떼어 세트별 렌더링 의도 차이를 없앤다.
    opaque_to_rgb면 전부 불투명한 이미지를 RGB로 담아
    알파 채널 비용을 없앤다. 픽셀(투명 RGB 제외)은
    그대로다.
    """
    import io as _io
    from PIL import Image
    with Image.open(_io.BytesIO(data)) as opened:
        assert opened.format == "PNG", opened.format
        image = opened.convert("RGBA")
    raw = bytearray(image.tobytes())
    opaque = True
    for i in range(0, len(raw), 4):
        if raw[i + 3] == 0:
            raw[i] = raw[i + 1] = raw[i + 2] = 0
        elif raw[i + 3] != 255:
            opaque = False
    image = Image.frombytes("RGBA", image.size, bytes(raw))
    if opaque_to_rgb and opaque:
        image = image.convert("RGB")
    buffer = _io.BytesIO()
    image.save(buffer, format="PNG", optimize=True)
    return buffer.getvalue()

# 메인 클라이언트 PAK에서 가져오는 UI 자원. Dice 밖 자원이라
# --client-dir를 줄 때만 들어간다. 없으면 앱이 기존 화면으로 폴백한다.
# CardData: 체스맨 초상 chm_*.gif 전부. MainFrame: 로고/벽지 일부.
# Registry: 치비 아바타 SAva 14종.
# wanted=None인 CardData/Setup도 필수 항목을 검사한다
# (82회차). CardData 원본 97개(chm_1~63, 101~123,
# 125~135), Setup 원본 7개가 전부 있어야 한다.
CLIENT_REQUIRED = {
    "CardData.pak": {f"chm_{n}.gif" for n in
                     list(range(1, 64)) + list(range(101, 124))
                     + list(range(125, 136))},
    # 앱이 실제로 읽는 것만 필수다(108회차). 나머지
    # MainFrame/Setup 항목은 있으면 수집하되 없어도
    # 재포장을 막지 않는다.
    "MainFrame.pak": {"SnapLogo.gif"},
    "Setup.pak": {"Dialog4.gif"},
}
CLIENT_ENTRIES = {
    # CardData/Setup도 지정 집합만 수집한다(84회차).
    # 여분 항목이 그대로 들어가 pak 지문이 바뀌지 않게.
    # 원본 CardData 97개·Setup 7개가 정확히 이 집합이다.
    # 커스텀 chm_507/509/510은 add 도구가 따로 넣는다.
    "CardData.pak": CLIENT_REQUIRED["CardData.pak"],
    "MainFrame.pak": {"SnapLogo.gif", "Title.gif", "wallpaper.gif",
                      "Pannel.gif"},
    # Registry: 플레이어 치비 아바타 SAva 14종만.
    # 전신 일러스트 BAva는 양옆 패널 아바타가 아니라 넣지 않는다.
    "Registry.pak": {f"SAva{n:02d}.gif" for n in
                     list(range(7)) + list(range(80, 87))},
    # Setup: 설정 화면 원본(Dialog4 배경음/효과음 크기 등).
    # 수집은 기존 7종을 유지하고 필수 요구만 Dialog4로
    # 줄인다(108회차).
    "Setup.pak": {"Btn.gif", "Btn2.gif", "Dialog1.gif",
                  "Dialog2.gif", "Dialog3.gif", "Dialog4.gif",
                  "ScrollBar.GIF"},
}

# 재포장 결과에 반드시 있어야 하는 Dice 자원. 경로 오타로
# 빈 폴더를 읽으면 여기서 멈춰 기존 pak을 덮지 않는다(54회차).
# 앱 load가 실제로 읽는 접두사만 필수다(83·96회차).
# Dialog/BNR/Map/Region/D1Region/Room은 앱이 읽지 않아 필수에서
# 뺐고, pack도 같은 기준을 요구한다. MIDI는 접두사가
# 아니라 00~06번 곡(mp3/mid) 존재로 본다.
REQUIRED_PREFIXES = ("CHR/", "ABL/", "CRD/", "DMP/", "TIS/",
                     "OBS/", "OBS2/", "OBS3/", "IMG/",
                     "SND/", "SND2/", "SND3/", "Gif/")
REQUIRED_ENTRIES = ("MapList.d1", "CRD/CardList.ini")


# 앱이 고정 경로로 직접 읽는 UI 항목(141회차 9번).
# Gif 버튼 4·IMG 23·MainFrame 1·Registry SAva 14·
# Setup 1로 현재 pak에 전부 있다.
REQUIRED_FIXED_UI = (
    "Gif/Attribute.gif", "Gif/D1BtnReady.gif",
    "Gif/D1BtnStart.gif", "Gif/D1CmbBtn.gif",
    "IMG/abilityBar.bmp", "IMG/avatar.spr",
    "IMG/avatarBack.bmp", "IMG/bgtile.bmp",
    "IMG/chatwnd.bmp", "IMG/columnTop.bmp",
    "IMG/dialog.bmp", "IMG/eventRoll1.spr",
    "IMG/menu.bmp", "IMG/menu.spr", "IMG/minimap.bmp",
    "IMG/minipanel.spr", "IMG/okcancelbut.bmp",
    "IMG/selector.bmp", "IMG/selector.spr",
    "IMG/stats.bmp", "IMG/title.BMP", "IMG/topbar.bmp",
    "IMG/winAbility.spr", "IMG/winBattle.spr",
    "IMG/winDoa.spr", "IMG/winJail.spr",
    "IMG/winResult.spr", "MainFrame/SnapLogo.gif",
    "Setup/Dialog4.gif",
) + tuple(f"Registry/SAva{n:02d}.gif"
          for n in list(range(7)) + list(range(80, 87)))
# 효과음 큐·전투 주사위·컵 폴백 고정 SND(140회차 11번).
REQUIRED_FIXED_SND = tuple(
    f"SND/{n}.snd" for n in (
        "3000", "2171", "1878", "1841", "3001", "0059",
        "0001", "2126", "2124", "2125", "2137"))
# 179~188회차: 통째로 빠져도 통과하던 보존·커스텀 묶음.
# BG 배경 6장(179-13), Dice.ini(180-12), 배너 설정과
# BNR 4개(180-13), Gif 비고정 원본 36장(181-11),
# 커스텀 초상 gif·2배본 8개(183-11), 커스텀 CHR 4개
# (184-11)를 현재 pak 필수 집합으로 요구한다.
REQUIRED_PRESERVED = (
    "Dice.ini", "dice_banner.ini",
    "BNR/4001.bnr", "BNR/6001.bnr", "BNR/6002.bnr",
    "BNR/6003.bnr",
    "BG/village.jpg", "BG/forest.jpg", "BG/cliff.jpg",
    "BG/ice.jpg", "BG/cave.jpg", "BG/bgtile2x.png",
) + tuple(
    f"Gif/{name}" for name in (
        "D1AbilityBtn.gif", "D1AttackBtn.gif",
        "D1AttrBtn.gif", "D1CBack.gif", "D1CFindRoom.gif",
        "D1CancelBtn.gif", "D1CmbBtn1.gif",
        "D1CreateBtn.gif", "D1DefendBtn.gif",
        "D1ExitBtn.gif", "D1GameOption.gif",
        "D1IntBtn.gif", "D1JoinBtn.gif", "D1Lobby.gif",
        "D1LobbyBtn.gif", "D1MoveBtn.gif", "D1NameBtn.gif",
        "D1NormalBtn.gif", "D1OkBtn.gif",
        "D1PrivateBtn.gif", "D1PublicBtn.gif",
        "D1RBtn.gif", "D1RadioBtn.gif", "D1Region.gif",
        "D1RegionSelBtn.gif", "D1ScrollDown.gif",
        "D1ScrollThumb.gif", "D1ScrollUp.gif",
        "D1SelectBtn.gif", "D1SummonBtn.gif",
        "D1TeamBtn.gif", "D1WaitRoom.gif", "D1XBtn.gif",
        "Panel.bmp", "RoomCBtn.gif", "btnOwner.gif",
        "btnReady.gif")) + tuple(
    entry for custom in (507, 509, 510, 512, 514)
    for entry in (f"CHR/{custom:04d}.chr",
                  f"CardData/chm_{custom}.gif",
                  f"CHM2X/chm_{custom}.png")) + (
    # 189~200회차: 보존 폴더 통째 삭제·Setup 비고정
    # 삭제가 통과하던 묶음(192-15, 194-14, 198-13~15).
    "Dialog/CButton1.gif", "Dialog/CButton2.gif",
    "Dialog/CDeco.gif", "Dialog/CEdit.gif",
    "Dialog/CSBar.gif",
    "Map/mapback.gif", "Map/mapbutton.gif",
    "Map/maplist.gif",
    "Region/1234.gif", "Region/Combo.gif",
    "Region/character.gif", "Region/regionback.gif",
    "D1Region/D1RegionBack.gif",
    "D1Region/D1RegionBtn.gif",
    "Room/attribute1.gif", "Room/roomback.gif",
    "Room/roombutton.gif",
    "Setup/Btn.gif", "Setup/Btn2.gif",
    "Setup/Dialog1.gif", "Setup/Dialog2.gif",
    "Setup/ScrollBar.GIF",
    "MainFrame/wallpaper.gif", "MainFrame/Pannel.gif",
    "MainFrame/Title.gif",
)
# 맞바꿔도 형식 검사를 통과하던 고정·커스텀 항목의
# 정체성(크기, CRC32). 원본 항목은 extracted 원본과
# 바이트 동일함을, 커스텀 항목은 현재 pak 실측을
# 확인했다(181-9~15, 183-9·10, 184-9·12·13,
# 185-9·11~15). 내용을 의도적으로 바꾸면 이 표도
# 함께 갱신해야 한다.
REQUIRED_IDENTITIES = {
    "MainFrame/SnapLogo.gif": (4368, 0x7C3F28BB),
    "MainFrame/Title.gif": (9735, 0xDEDD613B),
    "Gif/D1BtnReady.gif": (12871, 0x874EF740),
    "Gif/D1BtnStart.gif": (13122, 0x7388FF14),
    "IMG/avatar.spr": (19595, 0x33CCF884),
    "IMG/avatar3.spr": (26566, 0xAD75D6FA),
    "IMG/title.BMP": (481078, 0xE5B1787B),
    "IMG/dialog.bmp": (33198, 0x4BB164FB),
    "IMG/winResult.spr": (12701, 0xEB4CB0B1),
    "IMG/winBattle.spr": (34695, 0xD2AA1004),
    "IMG/selector.spr": (49182, 0xCFEF8ED3),
    "IMG/minipanel.spr": (7208, 0x8531CB96),
    "Setup/Dialog4.gif": (6013, 0x78DE8629),
    "Setup/Dialog3.gif": (5804, 0xFFD2980A),
    "CardData/chm_1.gif": (5166, 0xEE80E59),
    "CardData/chm_2.gif": (4982, 0x8C139A48),
    "IMG/eventRoll1.spr": (53447, 0x3D8F29E),
    "IMG/winAbility.spr": (61487, 0x190D1083),
    "SND/309.snd": (76804, 0x8A4D29A8),
    "SND/313.snd": (33296, 0xE0CC3C37),
    "SND/314.snd": (33296, 0x66F2B5FD),
    "IMG/menu.spr": (5831, 0xB329602F),
    "CardData/chm_507.gif": (5268, 0xBA81C8AC),
    "CardData/chm_512.gif": (5142, 0xCF769E32),
    "CHM2X/chm_507.png": (34178, 0x9E0DC702),
    "CHM2X/chm_512.png": (37253, 0x782D4C94),
    "IMG/winJail.spr": (25172, 0x16A960D0),
    # 253회차: 정체성 검사 없던 OBS 잔여 전부
    # (현재 pak 실측 크기·CRC32).
    "OBS/0074.obs": (26045, 0x4F80DDFB),
    "OBS/1083.obs": (66945, 0x547CCF89),
    "OBS/1084.obs": (37216, 0xC17196ED),
    "OBS/1156.obs": (34805, 0x0AB073AC),
    "OBS/1187.obs": (50902, 0xDF350077),
    "OBS/1188.obs": (20498, 0xDA0CAB97),
    "OBS/1193.obs": (3104, 0x99AC629B),
    "OBS/1194.obs": (5848, 0xB3B40048),
    "OBS/1223.obs": (116521, 0xC8B7F3A1),
    "OBS/1224.obs": (4575, 0x30CC62BF),
    "OBS/508.obs": (36432, 0xE8410583),
    "OBS/509.obs": (79607, 0x317DC7DA),
    "OBS/510.obs": (134987, 0xE09B0BAE),
    "OBS/511.obs": (64930, 0xDC96AE11),
    "OBS/513.obs": (102742, 0xC571851C),
    "OBS/507.obs": (570647, 0xDD1944D0),
    "OBS/512.obs": (93565, 0x705BD314),
    "OBS/514.obs": (291248, 0xD705A482),
    "CardData/chm_514.gif": (4379, 0x3AFFC7B9),
    "CHM2X/chm_514.png": (30667, 0x85A3B4F9),
    "SND/315.snd": (4820, 0xD0AAB8C3),
    "SND/316.snd": (9972, 0xA67371FB),
    "SND/317.snd": (25330, 0xCE1A87D4),
    "SND/318.snd": (37090, 0xC85354FF),
    "SND/319.snd": (59380, 0x028BB57E),
    "IMG/winDoa.spr": (42572, 0xD92BD3D8),
    # 189~200회차 맞바꾸기 쌍(현재 pak 실측).
    # AVA2X·CHM2X는 PNG 정규화 재생성(195-13,
    # 197-14) 때 바이트가 바뀌므로 그때 이 표도
    # 함께 갱신한다.
    "CHR/0040.chr": (472, 0xA8B47EC1),
    "CHR/0042.chr": (472, 0x25FCB636),
    "MIDI/00.mp3": (1274733, 0xE132DE69),
    "MIDI/01.mp3": (715629, 0xF27FCFF4),
    "MIDI/02.mp3": (1256493, 0x0A6DD035),
    "MIDI/03.mp3": (1524141, 0x0E287B0B),
    "MIDI/04.mp3": (1883368, 0x1AB0A8C1),
    "MIDI/05.mp3": (483117, 0xF7AEE6C7),
    "MIDI/06.mp3": (820461, 0xBC9D7DA1),
    # 사용자 커스텀 BGM(2026-12-27): 07 타이틀/메뉴
    # (0019.mp3, mean -18.0dB를 +2.5dB+리미터로
    # -16.1dB), 08 맵/보드(0046.mp3, +0.5dB+리미터로
    # mean -16.1dB). 둘 다 48kHz 모노 64kbps다.
    "MIDI/07.mp3": (1093101, 0x191163FE),
    "MIDI/08.mp3": (1218861, 0x02BDF730),
    "CardData/chm_3.gif": (5214, 0xC2C406CF),
    "CardData/chm_4.gif": (5282, 0x74CEDCD5),
    "CHM2X/chm_3.png": (35857, 0xB62DEF04),
    "CHM2X/chm_4.png": (33179, 0xADAF6BE3),
    "Gif/D1Lobby.gif": (80540, 0x591F4D22),
    "Gif/D1WaitRoom.gif": (79697, 0xE23982E9),
    "Room/roomback.gif": (88041, 0x36FA14C6),
    "Region/regionback.gif": (114044, 0xB512975F),
    "SND/2124.snd": (45116, 0x40AACF33),
    "SND/2125.snd": (60094, 0xA4D750BE),
    "SND/0001.snd": (126994, 0xAD9BBEBC),
    "SND/2126.snd": (102222, 0xA6B92884),
    "SND/3000.snd": (6486, 0xE7A768A5),
    "SND/2171.snd": (7626, 0xF81EEF0D),
    "Registry/SAva00.gif": (3672, 0xDAB4CF9B),
    "Registry/SAva01.gif": (3220, 0xC5FD9C36),
    "Registry/SAva80.gif": (2561, 0x8666026D),
    "Registry/SAva81.gif": (3043, 0xAABC4E0B),
    "Registry/SAva06.gif": (2851, 0x20529158),
    "Registry/SAva83.gif": (2851, 0x0A0BEF87),
    "Gif/D1AttackBtn.gif": (1350, 0xEABE2C95),
    "Gif/D1DefendBtn.gif": (1374, 0x8949817C),
    "Gif/D1CreateBtn.gif": (34625, 0x1FD96AD4),
    "Gif/D1JoinBtn.gif": (31158, 0xEE394EA3),
    "Gif/D1OkBtn.gif": (2682, 0xDACEA730),
    "Gif/D1CancelBtn.gif": (2503, 0x0A454A2B),
    "Gif/D1PublicBtn.gif": (1786, 0x99871B27),
    "Gif/D1PrivateBtn.gif": (2254, 0xFF85F486),
    "Gif/D1MoveBtn.gif": (1310, 0xFE228647),
    "Gif/D1SummonBtn.gif": (1679, 0x8B412B24),
    "Gif/D1AttrBtn.gif": (1427, 0xFDA64492),
    "Gif/D1IntBtn.gif": (1322, 0x9B86CD1B),
    "Gif/D1NameBtn.gif": (1696, 0xA2445929),
    "Gif/btnOwner.gif": (1204, 0x74ACC81C),
    "Gif/btnReady.gif": (1045, 0x6F1BDE9F),
    "Setup/Dialog1.gif": (2570, 0x905E2F49),
    "Setup/Dialog2.gif": (1292, 0x69E1E294),
    "IMG/menu.bmp": (19320, 0x7ABD1497),
    "IMG/topbar.bmp": (26614, 0xD89A937D),
    "UI2X/menu.png": (41276, 0xE4512966),
    "UI2X/topbar.png": (24756, 0x8C36D44E),
    "MainFrame/wallpaper.gif": (9087, 0xE71248F8),
    "MainFrame/Pannel.gif": (4277, 0x7E4F1A1B),
    "OBS/1025.obs": (99596, 0x881F10D7),
    "OBS/1026.obs": (83424, 0x287F4E95),
    "DMP/0187.dmp": (12964, 0x77964425),
    "DMP/0187.dmo": (452, 0x6E60C33D),
    "DMP/0187.mve": (3492, 0x4E5A42AA),
    "DMP/0193.dmp": (13220, 0xE7C3CF9B),
    "DMP/0193.dmo": (980, 0x0AAED58E),
    "DMP/0193.mve": (4628, 0x8BF2DA1E),
    "CRD/0008.crd": (12056, 0x719EC359),
    "CRD/0009.crd": (12050, 0xD895BA08),
    "CRD2X/0008_frame0.png": (53740, 0xCD0092BF),
    "CRD2X/0008_frame1.png": (28782, 0x7EF8920D),
    "CRD2X/0009_frame0.png": (45824, 0x3E4AFFD8),
    "CRD2X/0009_frame1.png": (26424, 0x769BC53F),
    "IMG/avatarBack.bmp": (10294, 0xF1797009),
    "IMG/chatwnd.bmp": (63094, 0x708C31CB),
    "UI2X/avatarBack.png": (2786, 0x7AC1A2FE),
    "UI2X/chatwnd.png": (51757, 0xB5B01474),
    "IMG/abilityBar.bmp": (6968, 0x605A6C58),
    "IMG/columnTop.bmp": (7222, 0x574F7EDE),
    "UI2X/abilityBar.png": (38751, 0xB533ABC1),
    "UI2X/columnTop.png": (23050, 0xF147A63F),
    # 2027-01-02 사용자 2배본: 상단 합성본·menu.spr·
    # OBS1198 프레임. menu_spr_frame1은 검은 실루엣이라
    # 넣지 않고 원본 프레임으로 폴백한다.
    "IMG/topbar_composite.png": (25782, 0x505CB6F6),
    "UI2X/topbar_composite.png": (109324, 0xE001434A),
    "UI2X/menu_spr_frame0.png": (4238, 0xD8E29D3E),
    "UI2X/menu_spr_frame2.png": (4127, 0xB0257F82),
    "UI2X/menu_spr_frame3.png": (5718, 0x8A5B3FA5),
    "UI2X/menu_spr_frame4.png": (5868, 0xE690CABE),
    "UI2X/menu_spr_frame5.png": (5872, 0xEFFB101D),
    "UI2X/menu_spr_frame6.png": (4672, 0x3F80966A),
    "UI2X/menu_spr_frame7.png": (4512, 0xACA1FB60),
    "UI2X/menu_spr_frame8.png": (4801, 0xCFEC0A01),
    "UI2X/obs1198_frame0.png": (15761, 0x3C5F89BC),
    "UI2X/obs1198_frame1.png": (16569, 0x0F99AD0B),
    "UI2X/obs1198_frame2.png": (15693, 0x9726D9D8),
    "UI2X/obs1198_frame3.png": (14717, 0xA8C35640),
    "UI2X/obs1198_frame4.png": (1984, 0x4881FA0D),
    "IMG/minimap.bmp": (27222, 0x436C5512),
    "IMG/selector.bmp": (35126, 0x28212CAB),
    "UI2X/minimap.png": (46996, 0xEDAD1A48),
    "UI2X/selector.png": (51977, 0x89516CCF),
    "SND2/2175.snd": (28000, 0xA9F42FD1),
    "SND2/2176.snd": (14758, 0x325A3A9A),
    "AVA2X/07.png": (27299, 0xC4796951),
    "AVA2X/10.png": (32761, 0x54AD479F),
    "CardData/chm_509.gif": (4667, 0x65F1375B),
    "CardData/chm_510.gif": (5020, 0x511AA08C),
    "CHM2X/chm_509.png": (33603, 0x9D42481A),
    "CHM2X/chm_510.png": (32925, 0x49DBB201),
    "Dialog/CButton1.gif": (6393, 0x217B1DFE),
    "Dialog/CButton2.gif": (1036, 0x7E248F49),
    "Map/mapback.gif": (132239, 0x98EA8C44),
    "Map/maplist.gif": (2208, 0xB9C1D3BC),
    "D1Region/D1RegionBack.gif": (48175, 0x90C60911),
    "D1Region/D1RegionBtn.gif": (66051, 0x68B28E61),
    "Region/Combo.gif": (1701, 0xFDCA70DA),
    "Region/1234.gif": (5096, 0x7D48657C),
    "Room/roombutton.gif": (39591, 0x68E8E339),
    "Map/mapbutton.gif": (73706, 0xE4B09D55),
    "IMG/eventmsgbox.bmp": (13766, 0x1F0BAA79),
    "IMG/groupButton.bmp": (7350, 0x6DA13447),
    "BNR/4001.bnr": (5441, 0x64741020),
    # 201~212회차 맞바꾸기 쌍(현재 pak 실측, 84건·
    # 201항목). 아바타·스크롤·초상 gif/2배본·속성
    # 행·타일 2배본·카드 2배본·보존 Dialog·효과음
    # SND2·오브젝트 OBS2/OBS3·초상 2배본이 서로
    # 바뀌어도 형식 검사를 통과하던 것을 막는다.
    # 2배 PNG를 정규화 재생성하면 바이트가 바뀌므로
    # 그때 이 표도 함께 갱신한다.
    "Registry/SAva02.gif": (3335, 0x0CDDC840),
    "Registry/SAva03.gif": (3241, 0xBC978AD4),
    "Gif/D1ScrollUp.gif": (614, 0x19BAEE00),
    "Gif/D1ScrollDown.gif": (480, 0xEB474AC3),
    "CardData/chm_5.gif": (5066, 0x8B89EE3F),
    "CardData/chm_6.gif": (5134, 0x3D4093EA),
    "CHM2X/chm_5.png": (30252, 0x5E8DC152),
    "CHM2X/chm_6.png": (35057, 0x5E26EFFD),
    "ATTR2X/Attribute_row2.png": (2455, 0x1FEDBE6F),
    "ATTR2X/Attribute_row3.png": (3204, 0x6B7F201E),
    "TIS2X/0006.png": (62088, 0x3A2C4051),
    "TIS2X/0007.png": (69653, 0x047B2F1C),
    "CRD2X/0010_frame0.png": (52790, 0xBB72A869),
    "CRD2X/0011_frame0.png": (61927, 0xF3036B05),
    "CRD2X/0010_frame1.png": (28818, 0x6AC07D1C),
    "CRD2X/0011_frame1.png": (30838, 0xF95A69AD),
    "Dialog/CDeco.gif": (1634, 0xEEA10FEC),
    "Dialog/CEdit.gif": (12980, 0xFC5B5949),
    "Registry/SAva04.gif": (3284, 0x0499B6FD),
    "Registry/SAva05.gif": (3169, 0xB951A407),
    "ATTR2X/attribute1_row0.png": (4830, 0x2715DFC3),
    "ATTR2X/attribute1_row1.png": (3746, 0x5A38494F),
    "TIS2X/0008.png": (75480, 0x4374F5CC),
    "TIS2X/0009.png": (70977, 0x97205662),
    "CRD2X/0012_frame0.png": (52608, 0x5C8061F3),
    "CRD2X/0013_frame0.png": (50553, 0xE24BA090),
    "CRD2X/0012_frame1.png": (28176, 0x90F5FFC7),
    "CRD2X/0013_frame1.png": (28100, 0x69CE01D0),
    "CardData/chm_7.gif": (5330, 0x2D28F42B),
    "CardData/chm_8.gif": (5225, 0xCDCDCC20),
    "CHM2X/chm_7.png": (33016, 0x14CC1DD5),
    "CHM2X/chm_8.png": (31796, 0x5BA7F11C),
    "SND2/2177.snd": (27354, 0x8FA14335),
    "SND2/2178.snd": (50074, 0xAD94A678),
    "OBS3/1254.obs": (122497, 0x3C84CA33),
    "OBS3/1255.obs": (186899, 0xABB270AC),
    "TIS2X/0010.png": (55198, 0xCCCAECEA),
    "TIS2X/0011.png": (63587, 0x8B377B36),
    "CRD2X/0014_frame0.png": (57849, 0x0B0B837C),
    "CRD2X/0015_frame0.png": (55205, 0x15951974),
    "CRD2X/0014_frame1.png": (29956, 0x3462546E),
    "CRD2X/0015_frame1.png": (29963, 0x126285D2),
    "CardData/chm_9.gif": (5175, 0xA26EDB5D),
    "CardData/chm_10.gif": (5369, 0xC9AA73E9),
    "CHM2X/chm_9.png": (34487, 0x471C9ACD),
    "CHM2X/chm_10.png": (29965, 0xCC5E832D),
    "SND2/2180.snd": (29132, 0x78FA0C0D),
    "SND2/2181.snd": (45658, 0x51056670),
    "OBS3/1256.obs": (35311, 0x9965999E),
    "OBS3/1257.obs": (129959, 0xEEF2C67D),
    "ATTR2X/attribute1_row2.png": (3809, 0x3B0CACE2),
    "ATTR2X/attribute1_row3.png": (4328, 0x8DD9BABB),
    "ATTR2X/Attribute_row0.png": (3828, 0x876E5FD0),
    "ATTR2X/Attribute_row1.png": (2294, 0x5E91894C),
    "TIS2X/0012.png": (75326, 0x018D43C0),
    "TIS2X/0013.png": (63687, 0x85C124E6),
    "CRD2X/0016_frame0.png": (69259, 0x887250FA),
    "CRD2X/0017_frame0.png": (51965, 0x6D2A8432),
    "CRD2X/0016_frame1.png": (32890, 0xE5B36235),
    "CRD2X/0017_frame1.png": (28409, 0xADF15555),
    "CardData/chm_11.gif": (5313, 0xDFD708E0),
    "CardData/chm_12.gif": (5159, 0x2AD633CA),
    "CHM2X/chm_11.png": (36129, 0xCD6A15C5),
    "CHM2X/chm_12.png": (33752, 0x104A69B4),
    "SND2/2182.snd": (40522, 0x2AD1F59D),
    "SND2/2183.snd": (33228, 0x7795608D),
    "OBS3/1258.obs": (62426, 0x2912F70F),
    "OBS3/1259.obs": (64972, 0x60B5ED7A),
    "OBS2/1251.obs": (18268, 0xCAE1B552),
    "OBS2/1253.obs": (9634, 0xEC150F66),
    "TIS2X/0014.png": (72348, 0xA388068B),
    "TIS2X/0015.png": (62167, 0x54FB5523),
    "TIS2X/0016.png": (64956, 0x3E089103),
    "TIS2X/0017.png": (70336, 0xA18910C2),
    "CRD2X/0026_frame0.png": (57088, 0x5A474850),
    "CRD2X/0028_frame0.png": (61445, 0x725164C6),
    "CRD2X/0026_frame1.png": (30527, 0x9E6ED0D0),
    "CRD2X/0028_frame1.png": (31195, 0x0E956CC0),
    "CardData/chm_13.gif": (4937, 0xB30AD6BD),
    "CardData/chm_14.gif": (4976, 0x72C37A37),
    "CHM2X/chm_13.png": (30285, 0x35CDB276),
    "CHM2X/chm_14.png": (30683, 0x2C251A83),
    "SND2/2184.snd": (50248, 0x91CC7F48),
    "SND2/2185.snd": (20608, 0x4D930051),
    "OBS3/1260.obs": (111330, 0xDECF0B70),
    "OBS3/1261.obs": (84563, 0x6DE8A9C4),
    "OBS2/1250.obs": (27084, 0xB7B4FB31),
    "Registry/SAva84.gif": (3175, 0x442B15BD),
    "Registry/SAva85.gif": (2864, 0xE11DABB2),
    "TIS2X/0018.png": (72616, 0x9D654A67),
    "TIS2X/0019.png": (76115, 0xD4CB6053),
    "CRD2X/0030_frame0.png": (59948, 0xC58BB580),
    "CRD2X/0031_frame0.png": (52825, 0x2BCA3E8C),
    "CRD2X/0030_frame1.png": (30458, 0xA086CAAC),
    "CRD2X/0031_frame1.png": (29021, 0xBEA0CC9A),
    "CardData/chm_15.gif": (5090, 0xD862CAFD),
    "CardData/chm_16.gif": (4966, 0xC1AA4CAF),
    "CHM2X/chm_15.png": (32149, 0xDC92F00F),
    "CHM2X/chm_16.png": (32796, 0x3181B8AD),
    "SND2/2186.snd": (24852, 0x7C2644ED),
    "SND2/2187.snd": (25058, 0x51EB1EF0),
    "OBS3/1262.obs": (98698, 0xB016CADE),
    "OBS3/1263.obs": (182806, 0xE17951D2),
    "OBS2/1248.obs": (56311, 0x083D70BD),
    "OBS2/1249.obs": (40258, 0x35340CBA),
    "TIS2X/0020.png": (73695, 0xB90C9218),
    "TIS2X/0021.png": (65433, 0x4D57BA93),
    "TIS2X/0022.png": (75408, 0xD7B96E44),
    "TIS2X/0023.png": (65315, 0xD6CB6D3E),
    "CRD2X/0032_frame0.png": (64134, 0x5B0FB6E5),
    "CRD2X/0033_frame0.png": (60916, 0xB78C431F),
    "CRD2X/0032_frame1.png": (32457, 0xAC1C975F),
    "CRD2X/0033_frame1.png": (31912, 0x66833E96),
    "CardData/chm_17.gif": (5044, 0xA479702E),
    "CardData/chm_18.gif": (5204, 0x4610ACFE),
    "CHM2X/chm_17.png": (32053, 0xA9811A3E),
    "CHM2X/chm_18.png": (36986, 0x91B87D19),
    "SND2/2190.snd": (89634, 0x0BF04B49),
    "SND2/2191.snd": (78504, 0xE46059C0),
    "OBS3/1264.obs": (142325, 0x7071C9FA),
    "OBS3/1265.obs": (176578, 0xB09A070F),
    "OBS2/1246.obs": (12594, 0x197D737C),
    "OBS2/1247.obs": (71599, 0x31B03FC1),
    "TIS2X/0024.png": (65950, 0x79C0E5D4),
    "TIS2X/0025.png": (65297, 0xA51FDD8B),
    "TIS2X/0026.png": (77433, 0x0DFC2E9B),
    "TIS2X/0027.png": (65009, 0xF8CDBA50),
    "CRD2X/0034_frame0.png": (62315, 0x570866C5),
    "CRD2X/0035_frame0.png": (61345, 0xBBE701E5),
    "CRD2X/0034_frame1.png": (32236, 0x1FA666B1),
    "CRD2X/0035_frame1.png": (32111, 0xE9E8FC9F),
    "CardData/chm_19.gif": (4979, 0xC6B8B745),
    "CardData/chm_20.gif": (4955, 0xC5BC7C90),
    "CHM2X/chm_19.png": (30832, 0x25E45AE0),
    "CHM2X/chm_20.png": (30153, 0xCEADB214),
    "SND2/2192.snd": (44800, 0x82A4F087),
    "SND2/2193.snd": (50946, 0x7E66B29B),
    "OBS3/1266.obs": (61454, 0x7C1F7151),
    "OBS3/1267.obs": (258538, 0x7651803F),
    "OBS2/1244.obs": (19357, 0xA46E937B),
    "OBS2/1245.obs": (92854, 0x4D130B7D),
    "TIS2X/0030.png": (75692, 0xF6035D65),
    "TIS2X/0031.png": (71695, 0xA9E95547),
    "TIS2X/0041.png": (72348, 0xA388068B),
    "TIS2X/0043.png": (62631, 0x65F1EE17),
    "CRD2X/0038_frame0.png": (56431, 0x1973FFB1),
    "CRD2X/0039_frame0.png": (62038, 0x0DB01E42),
    "CRD2X/0038_frame1.png": (29502, 0x4CF6CE3D),
    "CRD2X/0039_frame1.png": (31412, 0x0E6CC400),
    "CardData/chm_21.gif": (4972, 0x636545B1),
    "CardData/chm_22.gif": (5240, 0xDAC219D4),
    "CHM2X/chm_21.png": (30455, 0xF0FE9DD1),
    "CHM2X/chm_22.png": (33578, 0xEA2DF44E),
    "SND2/2194.snd": (39774, 0x32796BD5),
    "SND2/2195.snd": (41244, 0xE9EA4E98),
    "OBS3/1268.obs": (11252, 0x053AC85C),
    "OBS3/1269.obs": (73670, 0x4B95F204),
    "OBS2/1242.obs": (53630, 0x986504B5),
    "OBS2/1243.obs": (17943, 0xA573AED7),
    "Registry/SAva86.gif": (2825, 0x49ACE742),
    "TIS2X/0035.png": (64929, 0xB2EDBF8A),
    "TIS2X/0046.png": (55198, 0xCCCAECEA),
    "CRD2X/0029_frame0.png": (64455, 0x4D0032C2),
    "CRD2X/0029_frame1.png": (32303, 0x2D0C0029),
    "CardData/chm_23.gif": (4954, 0xCB40776C),
    "CardData/chm_24.gif": (5288, 0x1A7E2F00),
    "CHM2X/chm_23.png": (31120, 0xBF5B3FCD),
    "CHM2X/chm_24.png": (35545, 0x9AE98CC3),
    "SND2/2188.snd": (61922, 0x8B0092B5),
    "OBS3/1270.obs": (14108, 0xA173C1AF),
    "OBS3/1271.obs": (34521, 0xBBA509CE),
    "OBS2/1240.obs": (41759, 0xCEFE3B8A),
    "OBS2/1241.obs": (9330, 0xDA56D539),
    "OBS3/1272.obs": (8853, 0x662AD7F8),
    "OBS3/1273.obs": (30295, 0xECCFCF9A),
    "CRD2X/0040_frame0.png": (54174, 0x59C3F4C7),
    "CRD2X/0040_frame1.png": (28911, 0x8EEF643D),
    "CardData/chm_25.gif": (5307, 0xE31B2DB5),
    "CardData/chm_26.gif": (5217, 0xE73C7866),
    "CHM2X/chm_25.png": (31846, 0x86013FFA),
    "CHM2X/chm_26.png": (32151, 0x31FC53A8),
    "OBS3/1274.obs": (93812, 0x64795657),
    "OBS3/1275.obs": (39984, 0xEF14FA85),
    "OBS2/1230.obs": (11174, 0x1983C384),
    "OBS2/1231.obs": (62663, 0x5789F2E8),
    "OBS2/1232.obs": (58619, 0xD2D7C14F),
    "OBS2/1233.obs": (34902, 0x81CDB715),
    "OBS2/1199.obs": (78306, 0xE74E4693),
    "OBS2/1200.obs": (95484, 0xE71AB2A7),
    "OBS2/1201.obs": (135837, 0xDDD2744C),
    "OBS2/1202.obs": (75522, 0x6618730F),
    "OBS2/1203.obs": (102150, 0x2618B7AA),
    "OBS2/1204.obs": (143987, 0xD5F93083),
    "OBS2/1205.obs": (81267, 0xE887A723),
    "OBS2/1206.obs": (92198, 0xCA43B846),
    "CHM2X/chm_27.png": (30613, 0x38EDF847),
    "CHM2X/chm_28.png": (26031, 0x47E6F826),
    "CHM2X/chm_29.png": (33236, 0x07D19CF2),
    "CHM2X/chm_30.png": (37089, 0x4177A78A),
    "CHM2X/chm_31.png": (29959, 0x424C2E9D),
    "CHM2X/chm_32.png": (32915, 0x031BC1FD),
    # 213~224회차 맞바꾸기 쌍(현재 pak 실측, 84건·
    # 168항목). 오브젝트 OBS/OBS2/OBS3와 초상 2배본
    # CHM2X가 서로 바뀌어도 형식 검사를 통과하던 것을
    # 막는다. 2배 PNG를 정규화 재생성하면 바이트가
    # 바뀌므로 그때 이 표도 함께 갱신한다.
    "OBS2/1207.obs": (121620, 0x6C492C29),
    "OBS2/1208.obs": (118456, 0xA74DDEB6),
    "OBS2/1209.obs": (91011, 0x808CC4A3),
    "OBS2/1210.obs": (126436, 0x709D4D44),
    "OBS2/1211.obs": (128738, 0x08108227),
    "OBS2/1212.obs": (37336, 0x9BE06858),
    "OBS2/1213.obs": (100842, 0x56A83FAE),
    "OBS2/1214.obs": (110923, 0xF8A47CD6),
    "CHM2X/chm_33.png": (36610, 0x7360E518),
    "CHM2X/chm_34.png": (28633, 0x07FE710A),
    "CHM2X/chm_35.png": (37153, 0xC144A6BF),
    "CHM2X/chm_36.png": (30978, 0xE92F8DCA),
    "CHM2X/chm_37.png": (36991, 0xAE23426C),
    "CHM2X/chm_38.png": (34693, 0xBBBC454B),
    "OBS2/1215.obs": (137240, 0x294C9395),
    "OBS2/1216.obs": (75220, 0x17166631),
    "OBS2/1217.obs": (124697, 0xBB3FE65A),
    "OBS2/1218.obs": (138080, 0x76CF6211),
    "OBS2/1219.obs": (63806, 0xA6B066D1),
    "OBS2/1220.obs": (121027, 0xA2E223FD),
    "OBS2/1225.obs": (27417, 0x678753A3),
    "OBS2/1226.obs": (37472, 0xB106E84B),
    "CHM2X/chm_39.png": (30872, 0xC8ACBA82),
    "CHM2X/chm_40.png": (33852, 0xBDAD4E72),
    "CHM2X/chm_41.png": (32179, 0x897FF5C0),
    "CHM2X/chm_42.png": (28621, 0xCBCF9065),
    "CHM2X/chm_43.png": (33854, 0x7D81D00C),
    "CHM2X/chm_44.png": (32683, 0xFFDF37C1),
    "OBS2/1227.obs": (59008, 0xF341005E),
    "OBS2/1228.obs": (15266, 0xFE47B1DF),
    "OBS2/1234.obs": (74424, 0xE3F88AEB),
    "OBS2/1235.obs": (26613, 0xBB9C8D4D),
    "OBS2/1236.obs": (75181, 0xD5B6F37F),
    "OBS2/1237.obs": (53568, 0xF5CADFE5),
    "OBS2/1238.obs": (9581, 0xC4CBE5CA),
    "OBS2/1239.obs": (8815, 0xD5CF3E63),
    "CHM2X/chm_45.png": (33405, 0x0F0997CF),
    "CHM2X/chm_46.png": (32758, 0x43A515FB),
    "CHM2X/chm_47.png": (30119, 0x2F5AB17E),
    "CHM2X/chm_48.png": (37185, 0x77C44263),
    "CHM2X/chm_49.png": (33263, 0x305705BC),
    "CHM2X/chm_50.png": (33166, 0x7982E087),
    "CHM2X/chm_51.png": (34257, 0x5CE2B668),
    "CHM2X/chm_52.png": (31558, 0x15866E1B),
    "CHM2X/chm_53.png": (30830, 0x8CDD8C14),
    "CHM2X/chm_54.png": (33389, 0x5ABFB888),
    "CHM2X/chm_55.png": (30570, 0xCD53097F),
    "CHM2X/chm_56.png": (29936, 0x85D9E6BC),
    "CHM2X/chm_57.png": (36012, 0x1A984814),
    "CHM2X/chm_58.png": (33704, 0x0ABBDF6D),
    "CHM2X/chm_59.png": (29314, 0x295657EA),
    "CHM2X/chm_60.png": (26633, 0x1846599D),
    "CHM2X/chm_61.png": (32415, 0xB6F00538),
    "CHM2X/chm_62.png": (30382, 0x907D9D43),
    "CHM2X/chm_63.png": (33770, 0x9472F9B4),
    "CHM2X/chm_101.png": (35959, 0xDE211CB2),
    "CHM2X/chm_102.png": (27547, 0x144D355B),
    "CHM2X/chm_103.png": (32829, 0xFF3AF04B),
    "CHM2X/chm_104.png": (31848, 0x55A097B4),
    "CHM2X/chm_105.png": (32698, 0x0CCF4A2E),
    "CHM2X/chm_106.png": (35945, 0x7267E644),
    "CHM2X/chm_107.png": (34311, 0xB9048920),
    "CHM2X/chm_108.png": (34697, 0x182395C7),
    "CHM2X/chm_109.png": (35568, 0xAC802737),
    "CHM2X/chm_110.png": (29851, 0x9B9C5111),
    "CHM2X/chm_111.png": (35080, 0xE8C1D471),
    "CHM2X/chm_112.png": (34178, 0x9E0DC702),
    "CHM2X/chm_113.png": (32925, 0x49DBB201),
    "CHM2X/chm_114.png": (31987, 0xCF234221),
    "CHM2X/chm_115.png": (31514, 0x5212B206),
    "CHM2X/chm_116.png": (31017, 0x26527D07),
    "CHM2X/chm_117.png": (37409, 0x80CB9298),
    "CHM2X/chm_118.png": (37574, 0xAD2835D3),
    "CHM2X/chm_119.png": (38694, 0x9726C0FA),
    "CHM2X/chm_120.png": (38119, 0x413BF97D),
    "CHM2X/chm_121.png": (33739, 0xA5F1C77F),
    "CHM2X/chm_122.png": (33685, 0x0D52702A),
    "CHM2X/chm_123.png": (34728, 0xAEF8E609),
    "CHM2X/chm_125.png": (26464, 0xF9C43815),
    "CHM2X/chm_126.png": (29292, 0x092FC272),
    "CHM2X/chm_127.png": (32977, 0xFD8F2309),
    "CHM2X/chm_128.png": (30872, 0x8AA720E9),
    "CHM2X/chm_129.png": (28248, 0xC78F68E1),
    "CHM2X/chm_130.png": (29999, 0xC68402D6),
    "CHM2X/chm_131.png": (33904, 0x85211E82),
    "CHM2X/chm_132.png": (27333, 0x66CCBA91),
    "CHM2X/chm_133.png": (28557, 0xE36D22B9),
    "CHM2X/chm_134.png": (28141, 0x52C41DCE),
    "OBS3/1133.obs": (613799, 0xA1C6CDA1),
    "OBS3/1134.obs": (752729, 0x2568683B),
    "OBS/1027.obs": (82817, 0x845A0902),
    "OBS/1028.obs": (86656, 0xAF08C4B4),
    "OBS/1029.obs": (60090, 0xAC58CB31),
    "OBS/1030.obs": (84354, 0x7DD7064B),
    "OBS/1031.obs": (78000, 0x849A7355),
    "OBS/1032.obs": (73325, 0xDE941398),
    "OBS/1033.obs": (67013, 0x569F171B),
    "OBS/1034.obs": (81473, 0x269EA621),
    "OBS/1035.obs": (63494, 0xE6E32B5A),
    "OBS/1036.obs": (69572, 0x461363A8),
    "OBS/1037.obs": (81119, 0xE9F0B4D5),
    "OBS/1038.obs": (103478, 0xCB9B28C8),
    "OBS/1039.obs": (57359, 0xAA087113),
    "OBS/1040.obs": (73620, 0xDAAF2814),
    "OBS/1041.obs": (79174, 0xFE46C965),
    "OBS/1042.obs": (69048, 0x9D4D678A),
    "OBS/1043.obs": (86298, 0x498FB2E4),
    "OBS/1044.obs": (64101, 0x4276CBB6),
    "OBS/1045.obs": (75536, 0xB95564AA),
    "OBS/1046.obs": (81409, 0x3C944A3D),
    "OBS/1047.obs": (90966, 0xE5FA3BF8),
    "OBS/1048.obs": (76193, 0x892880DB),
    "OBS/1049.obs": (71300, 0xD52FB42F),
    "OBS/1050.obs": (63535, 0x8A20F75C),
    "OBS/1051.obs": (66094, 0xF327D36C),
    "OBS/1052.obs": (74672, 0x511675CE),
    "OBS/1053.obs": (72060, 0x0A1F83EB),
    "OBS/1054.obs": (63113, 0x7443E5F0),
    "OBS/1055.obs": (63995, 0x55E1F829),
    "OBS/1056.obs": (68480, 0x8E19EF0C),
    "OBS/1057.obs": (90686, 0x28B0AF47),
    "OBS/1058.obs": (79115, 0x9CFD6A24),
    "OBS/1059.obs": (70211, 0x2EC38898),
    "OBS/1060.obs": (69958, 0xA3D043AF),
    "OBS/1061.obs": (60883, 0x9B3C325A),
    "OBS/1062.obs": (68603, 0x03A1D1F4),
    "OBS/1063.obs": (84424, 0x471E6AD7),
    "OBS/1064.obs": (81534, 0x3D4E616D),
    "OBS/1065.obs": (74869, 0x636EED44),
    "OBS/1066.obs": (77829, 0xFA7C728F),
    "OBS/1067.obs": (132787, 0xCE084022),
    "OBS/1068.obs": (128621, 0x88BF0973),
    "OBS/1069.obs": (86190, 0xA221DEC7),
    "OBS/1070.obs": (102960, 0x85B24513),
    "OBS/1071.obs": (81938, 0xCCCF4C4E),
    "OBS/1072.obs": (80703, 0x92A483E5),
    "OBS/1073.obs": (72594, 0x0AC200D1),
    "OBS/1074.obs": (132845, 0xCAB7B851),
    "OBS/1075.obs": (70168, 0x87631198),
    "OBS/1076.obs": (58681, 0x7CAF5EE5),
    "OBS/1077.obs": (66429, 0xDA855CD5),
    "OBS/1078.obs": (65769, 0xB3BE4B1F),
    "OBS/1079.obs": (67413, 0x32320B61),
    "OBS/1080.obs": (58752, 0x0339564B),
    "OBS/1081.obs": (73846, 0xE2413185),
    "OBS/1082.obs": (85379, 0x87330A1F),
    "OBS/1085.obs": (42119, 0x042F7FCF),
    "OBS/1086.obs": (80757, 0x732834B4),
    "OBS/1087.obs": (25730, 0xA78C9B79),
    "OBS/1088.obs": (181460, 0x024641E2),
    "OBS/1089.obs": (34366, 0x94D9B870),
    "OBS/1090.obs": (60092, 0x59B68361),
    "OBS/1092.obs": (76503, 0x9B6097D7),
    "OBS/1093.obs": (150460, 0x885BCE12),
    "OBS/1094.obs": (747434, 0x32F159F0),
    "OBS/1095.obs": (302282, 0x730CD7FD),
    "OBS/1096.obs": (10690, 0x4423250B),
    "OBS/1097.obs": (18098, 0x6536AE87),
    "OBS/1098.obs": (8671, 0x6CA7A2D8),
    "OBS/1099.obs": (98881, 0x575A3E1D),
    "OBS/1100.obs": (22970, 0x48BA5BFE),
    "OBS/1101.obs": (9446, 0x055D7FFC),
    "OBS/1102.obs": (99433, 0x598BAA84),
    "OBS/1103.obs": (23570, 0x68A261A3),
    "OBS/1104.obs": (24014, 0x4AF3ADF9),
    "OBS/1105.obs": (23903, 0x75E2A3CB),
    "OBS/1106.obs": (23706, 0x0509C8DD),
    "OBS/1107.obs": (24006, 0xA01F0172),
    # 225~232회차 맞바꾸기 쌍(현재 pak 실측, 51건·
    # 84항목). 오브젝트 OBS와 지형 배경 BG 5종,
    # Setup Btn·Btn2·ScrollBar가 서로 바뀌어도
    # 형식 검사를 통과하던 것을 막는다. BG·Setup은
    # 이미 REQUIRED_PRESERVED 필수라 없는 항목
    # 허용 범위가 줄지 않는다.
    "OBS/1108.obs": (23963, 0xD561321A),
    "OBS/1109.obs": (23762, 0x3BF59717),
    "OBS/1110.obs": (137064, 0x65797B42),
    "OBS/1111.obs": (24316, 0x0B8145FB),
    "OBS/1112.obs": (217158, 0x50031E9E),
    "OBS/1113.obs": (23524, 0x8CCD9260),
    "OBS/1114.obs": (602576, 0x8E0CBD6C),
    "OBS/1117.obs": (45142, 0xDA2EE789),
    "OBS/1118.obs": (201616, 0xE3417E6C),
    "OBS/1119.obs": (123063, 0x3181D3CC),
    "OBS/1121.obs": (74851, 0x7004ECDA),
    "OBS/1127.obs": (220496, 0x114DEAB7),
    "OBS/1124.obs": (352093, 0xB4E07E67),
    "OBS/1125.obs": (18997, 0x9EFF6139),
    "OBS/1128.obs": (6282, 0xDF846A3A),
    "OBS/1135.obs": (560132, 0x3BAB3413),
    "OBS/1130.obs": (220444, 0x52ED6676),
    "OBS/1131.obs": (194619, 0x11EFE48E),
    "OBS/1133.obs": (613759, 0xA59B956E),
    "OBS/1134.obs": (751793, 0xD748BED2),
    "OBS/1136.obs": (84687, 0x65245C3D),
    "OBS/1137.obs": (39908, 0x51EC68AB),
    "OBS/1138.obs": (46764, 0x3534729A),
    "OBS/1139.obs": (12159, 0xB76CF97E),
    "OBS/1140.obs": (99709, 0xA336BBA1),
    "OBS/1141.obs": (124625, 0x73B36778),
    "OBS/1142.obs": (102778, 0x6D3F5CD4),
    "OBS/1143.obs": (251331, 0xD86E8FEC),
    "OBS/1144.obs": (286277, 0x2D10C6DE),
    "OBS/1145.obs": (117016, 0xFFDE9CA4),
    "OBS/1146.obs": (72709, 0x6711E296),
    "OBS/1147.obs": (57318, 0x93E02E17),
    "OBS/1148.obs": (76366, 0x9EFC3DEB),
    "OBS/1149.obs": (324653, 0x3F1C399B),
    "OBS/1150.obs": (118746, 0xE4225C2A),
    "OBS/1151.obs": (56128, 0xF8AD022C),
    "OBS/1152.obs": (382781, 0x54A0F4F5),
    "OBS/1153.obs": (120228, 0x147BF000),
    "OBS/1154.obs": (58198, 0xE2AAE470),
    "OBS/1155.obs": (72842, 0xC928C949),
    "OBS/1158.obs": (288459, 0x327E6995),
    "OBS/1159.obs": (168757, 0x76E19ECD),
    "OBS/1160.obs": (35797, 0xC66C2C1D),
    "OBS/1161.obs": (72806, 0xA50FDB9B),
    "OBS/1162.obs": (358100, 0xD58FF51E),
    "OBS/1163.obs": (220473, 0xF83E5015),
    "OBS/1164.obs": (60195, 0x252B7257),
    "OBS/1165.obs": (120930, 0x4E6D77A1),
    "OBS/1166.obs": (60883, 0x9B3C325A),
    "OBS/1167.obs": (60522, 0x5DEB36EE),
    "OBS/1169.obs": (761668, 0x75F47A38),
    "OBS/1170.obs": (11888, 0x17557B79),
    "OBS/1171.obs": (206556, 0xF908E70D),
    "OBS/1172.obs": (27733, 0xF68EEE49),
    "OBS/1173.obs": (28179, 0xE47DB9F5),
    "OBS/1174.obs": (17540, 0x689DF771),
    "OBS/1175.obs": (658525, 0x0104EAA5),
    "OBS/1176.obs": (198511, 0x600ABD1E),
    "OBS/1177.obs": (28240, 0xF5893CC2),
    "OBS/1178.obs": (236203, 0xA051C5B8),
    "OBS/1179.obs": (237703, 0xE41B5F01),
    "OBS/1180.obs": (97352, 0xCBF17993),
    "OBS/1181.obs": (37120, 0x8E9ADC75),
    "OBS/1182.obs": (60111, 0x18E8D86F),
    "OBS/1183.obs": (17489, 0xB9AFD838),
    "OBS/1184.obs": (25163, 0xB55F3A34),
    "OBS/1185.obs": (18512, 0x8A420657),
    "OBS/1186.obs": (23336, 0x5911ABE3),
    "OBS/1189.obs": (11678, 0x65D891B8),
    "OBS/1190.obs": (8694, 0x6A090EE0),
    "OBS/1191.obs": (56314, 0xD84890C2),
    "OBS/1192.obs": (2020, 0xC2FA0EF8),
    "OBS/1195.obs": (17686, 0xD4B19AE1),
    "OBS/1196.obs": (2207, 0xF2058CD5),
    "OBS/1197.obs": (1965, 0xEA356B68),
    "OBS/1198.obs": (14448, 0x1A52C3A9),
    "BG/cave.jpg": (2050434, 0xDFA2BC32),
    "BG/cliff.jpg": (288796, 0x39CF56F4),
    "BG/forest.jpg": (563073, 0x42563555),
    "BG/ice.jpg": (438559, 0xD9F6A3BF),
    "BG/village.jpg": (431233, 0xF1F7A3F1),
    "Setup/Btn.gif": (23131, 0xBCF452FD),
    "Setup/Btn2.gif": (324, 0xFA026570),
    "Setup/ScrollBar.GIF": (1472, 0x75AE1150),
    # 251회차 맞바꾸기 쌍(현재 pak 실측). 콤보박스
    # 화살표와 팀/노멀 버튼 그림이 서로 바뀌어도
    # 형식 검사를 통과하던 것을 막는다.
    "Gif/D1CmbBtn.gif": (480, 0xEB474AC3),
    "Gif/D1CmbBtn1.gif": (1525, 0xF64C1408),
    "Gif/D1TeamBtn.gif": (1357, 0x67BB3EE2),
    "Gif/D1NormalBtn.gif": (1758, 0xDA7AEB21),
}
# 233회차: 정체성 검사가 없던 자원 범주(CHR·CRD·
# CardData·CHM2X·IMG·SND·SND3) 잔여 288항목의
# 범주 단위 목록(현재 pak 실측). 항목마다
# REQUIRED_IDENTITIES에 넣으면 표가 288줄 더
# 늘고, 없는 항목까지 필수가 돼 구 pak 폴백
# (없는 항목 허용)이 깨지므로, 범주별로 묶어
# 있는 항목만 크기·CRC32를 대조한다. 맞바꾸기는
# 양쪽 다 있어야 성립하므로 거부되고, 항목이
# 없는 구 pak은 이 검사를 그대로 통과한다.
# 이미 REQUIRED_IDENTITIES에 있는 항목과 의미
# 필드로 고정하는 커스텀 CHR 5개는 빼서 중복·
# 드리프트를 막았다. 내용을 의도적으로 바꾸면
# 이 표도 함께 갱신해야 한다. 2배 PNG(CHM2X)를
# 정규화 재생성할 때도 마찬가지다.
OPTIONAL_CATEGORY_IDENTITIES = {
    "CHR/": {
        "0043.chr": (472, 0x3F58EA88), "0044.chr": (472, 0xA16A694C),
        "0045.chr": (472, 0x43C0DB9B), "0046.chr": (472, 0xE5A2D4E8),
        "0047.chr": (472, 0x4393DE19), "0048.chr": (472, 0x29F16E5E),
        "0049.chr": (472, 0x30DC8D3B), "0050.chr": (472, 0xEE2816C7),
        "0051.chr": (472, 0xB0329BA2), "0052.chr": (472, 0xD3B64D77),
        "0053.chr": (472, 0x14106DCB), "0054.chr": (472, 0x70E1F097),
        "0055.chr": (472, 0xF7245951), "0056.chr": (472, 0xFA7D998F),
        "0058.chr": (472, 0xFABCC0CF), "0059.chr": (472, 0x89608440),
        "0060.chr": (472, 0x5DEE9205), "0061.chr": (472, 0x7235520E),
        "0062.chr": (472, 0xF5E7122F), "0063.chr": (472, 0x314F7708),
        "0064.chr": (472, 0x4FE160C1), "0065.chr": (472, 0x2A9815D2),
        "0066.chr": (472, 0x7F9D24DE), "0067.chr": (472, 0xCCB9ED0A),
        "0068.chr": (472, 0xC21D8381), "0069.chr": (472, 0xEA6BCE4B),
        "0070.chr": (472, 0x06ACFE9B), "0071.chr": (472, 0xDDE288CC),
        "0072.chr": (472, 0x79003C86), "0073.chr": (472, 0xF33C27D2),
        "0074.chr": (472, 0xE416A758), "0075.chr": (472, 0xEEE75E01),
        "0076.chr": (472, 0x6639F61D), "0077.chr": (472, 0x9CBCD704),
        "0078.chr": (472, 0x009A93D7), "0079.chr": (472, 0x29712B24),
        "0080.chr": (472, 0x60CADC4C), "0081.chr": (472, 0xF4DABD42),
        "0082.chr": (472, 0x6E89BC6D), "0083.chr": (472, 0xBC338C0E),
        "0084.chr": (472, 0x17FF0D59), "0085.chr": (472, 0x415DBB22),
        "0086.chr": (472, 0xE6CAAA8E), "0087.chr": (472, 0xB4E2D4C6),
        "0088.chr": (472, 0x326AD57D), "0089.chr": (472, 0xB8FB2C36),
        "0090.chr": (472, 0x430DB1BA), "0091.chr": (472, 0xBB45F462),
        "0092.chr": (472, 0xCDDDA425), "0093.chr": (472, 0xA7F19CEB),
        "0094.chr": (472, 0xC3F62F0A), "0095.chr": (472, 0xE02BB8B6),
        "0096.chr": (472, 0x497EFBD8), "0097.chr": (472, 0x3594DFA3),
        "0098.chr": (472, 0x7A2D6769), "0099.chr": (472, 0x46C1EC5D),
        "0100.chr": (472, 0x14AF7EA1), "0103.chr": (472, 0xB955A367),
        "0105.chr": (472, 0xED34280F), "0106.chr": (472, 0xC8B60435),
        "0107.chr": (472, 0x9314AA9D), "0108.chr": (472, 0x65C581D2),
        "0109.chr": (472, 0x72E3956D), "0110.chr": (472, 0xC5D81AD3),
        "0111.chr": (472, 0xFF746D30), "0113.chr": (472, 0xEABB859E),
        "0114.chr": (472, 0x989C0CBB), "0115.chr": (472, 0xB4E2DD86),
        "0120.chr": (472, 0xFC725C27), "0121.chr": (472, 0x53E0893B),
        "0122.chr": (472, 0x7C2FA75B), "0125.chr": (472, 0xA6ADA134),
        "0126.chr": (472, 0x9F0A3838), "0127.chr": (472, 0x2B7A2C24),
        "0128.chr": (472, 0xF79F4EF4), "0129.chr": (472, 0x636931EB),
        "0130.chr": (472, 0xC94A287F), "0131.chr": (472, 0x100C566A),
        "0132.chr": (472, 0xD09D0A1A), "0133.chr": (472, 0x53173BB1),
        "0134.chr": (472, 0x2010C9C8), "0135.chr": (472, 0xCD89B11E),
        "0136.chr": (472, 0xD16274C4), "0137.chr": (472, 0x6626F3D7),
        "0138.chr": (472, 0x4BA1E9C8), "0139.chr": (472, 0x10F02753),
        "0140.chr": (472, 0xF83B88C7), "0141.chr": (472, 0x038655FD),
        "0142.chr": (472, 0xB3210AB0), "0143.chr": (472, 0x8ADE833A),
        "0144.chr": (472, 0x63382465), "0145.chr": (472, 0xADA5E867),
        "0146.chr": (472, 0x37A8117B), "0147.chr": (472, 0xA54AFEE5),
        "0149.chr": (472, 0xB955A367), "0150.chr": (472, 0xB95BA861),
        "0151.chr": (472, 0x569B512B), "0152.chr": (472, 0xF5587078),
        "0153.chr": (472, 0x0DEB473A), "0154.chr": (472, 0xAEA0BDB3),
        "0155.chr": (472, 0x09EC1D3A), "0156.chr": (472, 0xD9B1F72B),
        "0157.chr": (472, 0x71E22484), "0158.chr": (472, 0x060BB41E),
        "0159.chr": (472, 0x87A98D50), "0160.chr": (472, 0x7417543D),
        "0161.chr": (472, 0x15B228DD), "0162.chr": (472, 0x1C06DB00),
        "0163.chr": (472, 0x6B1F5AA3), "0164.chr": (472, 0x10A83836),
        "0165.chr": (472, 0x84FA68DE), "0166.chr": (472, 0xD2A0433D),
        "0167.chr": (472, 0x99102192), "0168.chr": (472, 0x6D4F47DF),
        "0169.chr": (472, 0x8D3D192C), "0170.chr": (472, 0xE2257DCE),
        "0171.chr": (472, 0x4D862C40),
    },
    "CRD/": {
        "0010.crd": (12050, 0x348392E1), "0011.crd": (12050, 0x5C928184),
        "0012.crd": (12050, 0x64F307C7), "0013.crd": (12050, 0xB4043F40),
        "0014.crd": (12050, 0xF4A7F39A), "0015.crd": (12050, 0xD7582155),
        "0016.crd": (12050, 0xC3880FA1), "0017.crd": (12050, 0xEB99B2BF),
        "0026.crd": (12050, 0x0F72A7AF), "0028.crd": (12050, 0xFA5968A9),
        "0029.crd": (12050, 0x1672AF48), "0030.crd": (12050, 0x2582E3B5),
        "0031.crd": (12050, 0xF56720D4), "0032.crd": (12050, 0x7E8F57F0),
        "0033.crd": (12050, 0x3AC0376C), "0034.crd": (12050, 0xA666E41F),
        "0035.crd": (12050, 0x022E1576), "0038.crd": (12050, 0xBE2381CE),
        "0039.crd": (12050, 0x0217B549), "0040.crd": (12050, 0xF47951EA),
        "CardList.ini": (344, 0x24F5DCD5),
    },
    "CardData/": {
        "chm_101.gif": (5286, 0x06E99306), "chm_102.gif": (4373, 0x45DBD14C),
        "chm_103.gif": (5298, 0x0221BE26), "chm_104.gif": (4924, 0xBCE4227F),
        "chm_105.gif": (4821, 0x762930D9), "chm_106.gif": (5195, 0x7446B570),
        "chm_107.gif": (4812, 0xAC2068A5), "chm_108.gif": (5262, 0xBC6870ED),
        "chm_109.gif": (5199, 0xE2294806), "chm_110.gif": (4848, 0x45B123D2),
        "chm_111.gif": (5098, 0x87753BB9), "chm_112.gif": (5268, 0xBA81C8AC),
        "chm_113.gif": (5020, 0x511AA08C), "chm_114.gif": (5175, 0x1B6B5FB4),
        "chm_115.gif": (4954, 0xA345A574), "chm_116.gif": (5095, 0xFA99D7AA),
        "chm_117.gif": (5250, 0x72328347), "chm_118.gif": (5390, 0xA3C76488),
        "chm_119.gif": (5229, 0x61E796A4), "chm_120.gif": (5393, 0x8593A8C8),
        "chm_121.gif": (5081, 0xF618EDD1), "chm_122.gif": (4928, 0x6BA57100),
        "chm_123.gif": (4925, 0x541AF223), "chm_125.gif": (4136, 0x42E18303),
        "chm_126.gif": (4355, 0x3E46A428), "chm_127.gif": (4937, 0x89EA0CB9),
        "chm_128.gif": (4565, 0x2AA64E07), "chm_129.gif": (4244, 0x4B40EB51),
        "chm_130.gif": (3976, 0x8A90A6FE), "chm_131.gif": (4791, 0x0D5472E5),
        "chm_132.gif": (4384, 0xFE195176), "chm_133.gif": (4949, 0x6B872B51),
        "chm_134.gif": (5147, 0x85A131F5), "chm_135.gif": (4946, 0xFC32AB54),
        "chm_27.gif": (4948, 0x6277DADD), "chm_28.gif": (4800, 0xC3315B73),
        "chm_29.gif": (5228, 0x738F6F85), "chm_30.gif": (5376, 0x326FC021),
        "chm_31.gif": (4948, 0x9BDB9DC0), "chm_32.gif": (5187, 0x70F8F508),
        "chm_33.gif": (5428, 0xA03D0B5C), "chm_34.gif": (4830, 0x7E3A0201),
        "chm_35.gif": (5307, 0xDD7BFA5B), "chm_36.gif": (5026, 0x8152B0FF),
        "chm_37.gif": (5322, 0x29FFAB23), "chm_38.gif": (5144, 0x873847E2),
        "chm_39.gif": (5039, 0x487B819B), "chm_40.gif": (5078, 0x64FDF536),
        "chm_41.gif": (5277, 0xCFBD4B56), "chm_42.gif": (5051, 0x221107B5),
        "chm_43.gif": (5089, 0xC4107DA3), "chm_44.gif": (5054, 0xEAFA2452),
        "chm_45.gif": (5405, 0x4C8DF8D9), "chm_46.gif": (5240, 0xE837CC8F),
        "chm_47.gif": (5038, 0x673FA5EF), "chm_48.gif": (5328, 0x08A4E364),
        "chm_49.gif": (4896, 0xB9049B21), "chm_50.gif": (5074, 0x77465283),
        "chm_51.gif": (5431, 0xFA9A8D7A), "chm_52.gif": (5015, 0x8FF41C1A),
        "chm_53.gif": (4822, 0xCC2A4984), "chm_54.gif": (5054, 0x60893070),
        "chm_55.gif": (4945, 0x3B494883), "chm_56.gif": (4937, 0xCA371ACD),
        "chm_57.gif": (5406, 0x1F8AED8A), "chm_58.gif": (5472, 0xEBB56403),
        "chm_59.gif": (5044, 0xC02E11B2), "chm_60.gif": (4482, 0xD096C087),
        "chm_61.gif": (4030, 0xF8BE452D), "chm_62.gif": (4906, 0xA6121C79),
        "chm_63.gif": (4806, 0xFC8A48D2),
    },
    "CHM2X/": {
        "chm_1.png": (30027, 0x849EB59A), "chm_135.png": (28886, 0x678C5FE6),
        "chm_2.png": (28905, 0x92741076),
    },
    "IMG/": {
        "avatar2.spr": (8054, 0x25C1405B), "bgtile.bmp": (354158, 0xB9D396C0),
        "okcancelbut.bmp": (10294, 0x2F5FCB2D), "roll.spr": (24138, 0xAB1E9B54),
        "scrollButton.bmp": (2358, 0x4F6DF515), "stats.bmp": (21580, 0xDD58F0A2),
        "teamIcon.spr": (2182, 0x25573CEB),
    },
    "SND/": {
        "0000.snd": (37104, 0xB5052FB7), "0059.snd": (40846, 0x87E023CA),
        "1841.snd": (50196, 0xB8279D44), "1878.snd": (63654, 0xA38791E0),
        "2118.snd": (21330, 0x5393F892), "2119.snd": (21850, 0x952C67D6),
        "2120.snd": (44188, 0x9072B7F0), "2121.snd": (42716, 0xFE7358BF),
        "2122.snd": (34386, 0xE33A9A80), "2123.snd": (31630, 0x23B50765),
        "2128.snd": (115700, 0x6CBA1CD0), "2129.snd": (50606, 0x5D9C4469),
        "2130.snd": (32498, 0x8FD09D0F), "2131.snd": (26406, 0x1E4969A5),
        "2132.snd": (27098, 0x7B89C8A9), "2133.snd": (19734, 0xC9EF3F2C),
        "2134.snd": (26130, 0x61BCFFCF), "2135.snd": (70772, 0x9EB24B7A),
        "2136.snd": (42716, 0x84DA4200), "2137.snd": (79746, 0x44C0B03C),
        "2138.snd": (97160, 0x6226B27D), "2141.snd": (56864, 0x082AF1F4),
        "2142.snd": (66260, 0x8F94FAE9), "2143.snd": (47130, 0x128E06F9),
        "2144.snd": (30522, 0x37B97142), "2146.snd": (106314, 0x1CDF7103),
        "2147.snd": (61788, 0x6F4A1CF3), "2148.snd": (66260, 0xC0AAE41B),
        "2149.snd": (60374, 0x32ADF60E), "2150.snd": (97368, 0x946B7386),
        "2151.snd": (92746, 0x463A7237), "2152.snd": (163376, 0xCEB46E94),
        "2153.snd": (78278, 0xB66F8AC6), "2154.snd": (95688, 0x01E74A94),
        "2155.snd": (55958, 0xE5DBD068), "2156.snd": (57430, 0x6AF6CF82),
        "2157.snd": (110328, 0x5697E2D6), "2158.snd": (35360, 0x7F1D4F06),
        "2159.snd": (24560, 0x4C462D79), "2160.snd": (13614, 0x9B8B1324),
        "2161.snd": (46300, 0x107E6010), "2162.snd": (41652, 0x8370D8B4),
        "2163.snd": (28574, 0xBAD5E78B), "2164.snd": (13112, 0xB151BD95),
        "2165.snd": (39942, 0x8A8EB77F), "2166.snd": (36830, 0x699F59DD),
        "2167.snd": (36830, 0xDE6623B9), "2168.snd": (29474, 0x8CB7E11E),
        "2169.snd": (39774, 0x32796BD5), "2170.snd": (37680, 0x41FA4D8C),
        "2172.snd": (29474, 0xE119C651), "2173.snd": (31078, 0x5FB506F2),
        "3001.snd": (26256, 0x0543C25F), "310.snd": (37972, 0x53C59666),
        "311.snd": (50074, 0x2E4CF649), "312.snd": (19928, 0xA1CEC405),
    },
    "SND3/": {
        "2187.snd": (25058, 0x51EB1EF0), "2188.snd": (61922, 0x8B0092B5),
        "2189.snd": (44898, 0xC1D945FA), "2190.snd": (89634, 0x0BF04B49),
        "2191.snd": (78504, 0xE46059C0), "2192.snd": (44800, 0x82A4F087),
        "2194.snd": (39774, 0x32796BD5), "2195.snd": (41244, 0xE9EA4E98),
        "2196.snd": (52956, 0x8D56624F), "2197.snd": (34710, 0x0C7232E5),
        "2198.snd": (31838, 0x84A74DDF), "2199.snd": (51962, 0x504223FE),
        "2200.snd": (50746, 0x2386DD69),
    },
}


def validate_optional_category_identities(items):
    """233회차 범주 목록을 있는 항목에만 적용한다.

    없는 항목은 구 pak 폴백으로 허용하고, 있는
    항목의 크기·CRC32가 다르면 맞바꾸기로 본다.
    """
    for prefix, table in \
            OPTIONAL_CATEGORY_IDENTITIES.items():
        for suffix, (size, crc) in table.items():
            data = items.get(prefix + suffix)
            if data is None:
                continue
            assert len(data) == size and \
                binascii.crc32(data) & 0xFFFFFFFF == crc, \
                "자원 정체성 불일치(맞바꾸기 의심): " \
                f"{prefix}{suffix}"


# 커스텀 CHR·ABL은 크기·CRC 대신 의미 필드로 고정한다
# (184-10, 185-10). ABL 내부 ID와 파일명 대조는
# validate_required_items가 전 ABL에 적용한다.
CUSTOM_CHR_IDENTITIES = {
    507: ("베라모드(각성)", "507", 900, 205),
    509: ("나야트레이", "509", 901, 160),
    510: ("살라딘2(C)", "510", 30, 205),
    512: ("시라노", "512", 902, 190),
    514: ("제로", "514", 903, 185),
}
CUSTOM_ABL_IDENTITIES = {
    900: ("Destroy+Block", 74),
    901: ("재굴림", 50),
    902: ("상대 주사위-6", 50),
    903: ("주사위+6", 55),
}
# OBS 애니메이션 소리 이벤트 중 원본부터 없는 ID
# (137회차 10번, 현재 pak 전수). 이 밖의 없는 대상은
# 교체 pak 손상으로 본다.
_MISSING_SOUND_EVENT_IDS = (
    {0, 16, 26, 90, 92, 2093}
    | set(range(2095, 2118)))


def _obs_entry(items, obs_id):
    for prefix in ("OBS", "OBS2", "OBS3"):
        name = f"{prefix}/{obs_id}.obs"
        if name in items:
            return name
    return None


def validate_required_items(items):
    """앱 load 필수 조건과 같은 기준으로 pak 집합을 본다.

    접두사 존재만으로는 맵별 자원·BGM이 빠져도 통과하던
    것을 막는다(83회차). 항목 100개 이상, MapList 맵별
    DMP/DMO/MVE, BGM 9곡(원본 7+커스텀 2, mp3 또는
    mid)까지 요구한다.
    134~145회차: 고정 UI·SND, G3P1·키퍼·OBS 이벤트
    참조, 맵 시작/종료·도달, DMO 좌표, 타일 이름,
    2배 PNG 치수, ABL 이름·CardList·효과 ID 중복,
    배너 참조, OBS 동일 복사본까지 교차 검증한다.
    """
    assert len(items) >= 100, f"항목 {len(items)}개 < 100"
    for prefix in REQUIRED_PREFIXES:
        assert any(name.startswith(prefix) for name in items), \
            f"필수 자원 누락: {prefix}*"
    for entry in REQUIRED_ENTRIES + REQUIRED_FIXED_UI \
            + REQUIRED_FIXED_SND + REQUIRED_PRESERVED:
        assert entry in items, f"필수 자원 누락: {entry}"
    # 고정·커스텀 항목 정체성(179~188회차 맞바꾸기 건).
    for entry, (size, crc) in REQUIRED_IDENTITIES.items():
        data = items.get(entry)
        assert data is not None, f"필수 자원 누락: {entry}"
        assert len(data) == size and \
            binascii.crc32(data) & 0xFFFFFFFF == crc, \
            f"자원 정체성 불일치(맞바꾸기 의심): {entry}"
    # 233회차 범주 잔여(있는 항목만, 구 pak 폴백 유지).
    validate_optional_category_identities(items)
    for track in range(9):
        assert (f"MIDI/{track:02d}.mp3" in items
                or f"MIDI/{track:02d}.mid" in items), \
            f"필수 BGM 누락: MIDI/{track:02d}"
    # 트림 지점보다 짧은 BGM은 반복 예약이 조용히
    # 사라진다(197-12). MP3 프레임 길이 합으로 본다.
    for track, trim in ((2, 156.95), (6, 65.83)):
        mp3 = items.get(f"MIDI/{track:02d}.mp3")
        if mp3 is not None:
            duration = mp3_duration(mp3, f"MIDI/{track:02d}.mp3")
            assert duration > trim, \
                f"MIDI/{track:02d}.mp3 길이 {duration:.2f}초" \
                f" <= 트림 {trim}초"
    from dice_parse import (parse_abl, parse_chr, parse_crd,
                            parse_dmo, parse_dmp, parse_maplist,
                            parse_mve, parse_tis,
                            reachable_goals)
    from sprite_decode import parse_animations, parse_sprites
    maps = parse_maplist(items["MapList.d1"])
    map_ids = {info["id"] for info in maps}
    # MapList에 없는 고아 맵 자원 세트 거부(135회차 15번).
    # 원본 고아 DMP/0170.mve 하나만 보존 허용이다.
    for name in items:
        if name.startswith("DMP/") and name[4:8].isdigit() \
                and name[8:] in (".dmp", ".dmo", ".mve"):
            assert int(name[4:8]) in map_ids \
                or name == "DMP/0170.mve", \
                f"고아 맵 자원: {name}"
    keeper_ids = set()
    for info in maps:
        base = f"DMP/{info['id']:04d}"
        for ext in (".dmp", ".dmo", ".mve"):
            assert base + ext in items, \
                f"필수 맵 자원 누락: {base}{ext}"
        dmp = parse_dmp(items[base + ".dmp"])
        # 시작 1개·종료 1개 이상·전부 도달 가능
        # (140회차 9번). 현재 25맵 시작 각 1·종료 합계
        # 35·도달 35/35다.
        assert dmp["cells"].count("시작") == 1, \
            f"{base}: 시작 셀 {dmp['cells'].count('시작')}개"
        assert dmp["cells"].count("종료") >= 1, \
            f"{base}: 종료 셀 없음"
        routes = parse_mve(items[base + ".mve"])
        # MVE 노드 좌표가 실제 지도 안인지 본다
        # (136회차 9번). 앱 parseRoutes와 같은 기준이다.
        for route in routes:
            for node in route["nodes"]:
                assert 0 <= node["x"] < dmp["width"] \
                    and 0 <= node["y"] < dmp["height"], \
                    f"{base}.mve: 노드 좌표 지도 밖 {node}"
        goals, reachable, _seen = reachable_goals(dmp, routes)
        assert goals and len(reachable) == len(goals), \
            f"{base}: 도달 불가 종료 {len(goals) - len(reachable)}개"
        # DMO 좌표를 실제 지도 크기와 대조하고 중복·빈 셀
        # 배치를 거부한다(135회차 14번, 140회차 10번).
        objects = parse_dmo(items[base + ".dmo"],
                            dmp["width"], dmp["height"])
        coords = [(obj["x"], obj["y"]) for obj in objects]
        assert len(set(coords)) == len(coords), \
            f"{base}.dmo: 오브젝트 중복 좌표"
        for obj in objects:
            cell = dmp["cells"][obj["y"] * dmp["width"]
                                 + obj["x"]]
            assert cell, f"{base}.dmo: 빈 셀 배치 {obj}"
            assert _obs_entry(items, obj["object_id"]), \
                f"{base}.dmo: 오브젝트 OBS 누락 {obj}"
            if obj["value"]:
                keeper_ids.add(obj["value"])
                assert f"CHR/{obj['value']:04d}.chr" in items, \
                    f"{base}.dmo: 키퍼 CHR 누락 {obj}"
        # DMP 타일표 이름과 TIS 타일 이름 대조
        # (140회차 12번). 0020.tis 표기 차이만 원본
        # 전수에서 확인된 예외다.
        for tile in dmp["tiles"]:
            tis_name = "TIS/" + tile["file"]
            assert tis_name in items, \
                f"{base}: TIS 누락 {tile['file']}"
            tis = parse_tis(items[tis_name])
            assert tis["tile_name"] == tile["name"] or (
                tile["file"] == "0020.tis"
                and tile["name"] == "바뀌는랜덤"
                and tis["tile_name"] == "계속 바뀌는 랜덤"), \
                f"{base}: 타일 이름 불일치 {tile} vs {tis['tile_name']}"
    # G3P1 목록이 가리키는 CHR 존재(134회차 10번).
    if "G3P1.crd" in items:
        data = items["G3P1.crd"]
        validate_resource_content("G3P1.crd", data)
        count = struct.unpack_from("<I", data)[0]
        for value in struct.unpack_from(f"<{count}I", data, 4):
            assert f"CHR/{value:04d}.chr" in items, \
                f"G3P1 CHR 누락: {value}"
    # CardList 중복·CRD 효과 ID 중복(137회차 11번).
    card_data = items["CRD/CardList.ini"]
    validate_resource_content("CRD/CardList.ini", card_data)
    card_count = struct.unpack_from("<I", card_data)[0]
    card_files = [
        card_data[4 + i * 16:].split(b"\0")[0].decode("ascii")
        for i in range(card_count)]
    assert len(set(card_files)) == len(card_files), \
        f"CardList 중복 항목: {card_files}"
    # 카드 풀은 원본 21종 고정이다(200-9). 미출시
    # 오딘 0032로 바꾸면 앱 효과 스위치에 없는
    # 카드가 들어간다.
    assert card_files == [
        f"{card_id:04d}.crd" for card_id in (
            8, 9, 10, 11, 12, 13, 14, 15, 16, 17,
            26, 28, 29, 30, 31, 33, 34, 35, 38, 39,
            40)], f"CardList 카드 풀 불일치: {card_files}"
    effect_ids = []
    crd_names = []
    for name, data in items.items():
        if name.startswith("CRD/") and name.endswith(".crd"):
            card = parse_crd(data)
            effect_ids.append(card["effect_id"])
            crd_names.append(card["name"])
    assert len(set(effect_ids)) == len(effect_ids), \
        f"CRD 효과 ID 중복: {sorted(effect_ids)}"
    # CRD 카드 이름 중복(177회차 9번). 이름으로 구분하는
    # 화면·로그에서 서로 다른 효과가 같은 이름으로 보인다.
    assert len(set(crd_names)) == len(crd_names), \
        f"CRD 카드 이름 중복: {sorted(crd_names)}"
    # CHR 파일명 정규형·숫자 ID 중복(175회차 15번).
    # CHR/512.chr 같은 비정규 별칭이 CHR/0512.chr와 함께
    # 있어도 앱은 4자리 정규명만 찾는다.
    import re as _re_chr
    chr_ids = []
    for name in items:
        if name.startswith("CHR/"):
            match = _re_chr.fullmatch(r"CHR/([0-9]{4})\.chr", name)
            assert match, f"CHR 비정규 항목명: {name}"
            chr_ids.append(int(match.group(1)))
    assert len(set(chr_ids)) == len(chr_ids), \
        f"CHR 숫자 ID 중복: {sorted(chr_ids)}"
    # ABL 이름 중복(141회차 10번)과 내부 ID·파일명
    # 대조(185-10). 0900/0902 내용을 맞바꾸면 내부
    # ID가 파일명과 어긋나 여기서 걸린다.
    abl_names = []
    for name, data in items.items():
        if name.startswith("ABL/") and name.endswith(".abl"):
            abl = parse_abl(data)
            abl_names.append(abl["name"])
            stem = name[4:-4]
            assert stem.isdigit() and int(stem) == abl["id"], \
                f"{name}: ABL 내부 ID {abl['id']} 불일치"
            custom = CUSTOM_ABL_IDENTITIES.get(abl["id"])
            if custom is not None:
                assert (abl["name"], abl["gauge_cap"]) \
                    == custom, f"{name}: 커스텀 ABL 정체성 불일치"
    assert len(set(abl_names)) == len(abl_names), \
        f"ABL 이름 중복: {sorted(abl_names)}"
    # 커스텀 CHR 의미 필드 고정(184-10).
    for custom_id, expected in CUSTOM_CHR_IDENTITIES.items():
        chr_info = parse_chr(items[f"CHR/{custom_id:04d}.chr"])
        actual = (chr_info["name"], chr_info["obs_id"],
                  chr_info["stats"][4], chr_info["stats"][8])
        assert actual == expected, \
            f"CHR/{custom_id:04d}.chr: 커스텀 CHR 정체성 {actual}"
    # 선택 가능 CHR와 DMO 키퍼 CHR의 OBS·어빌리티 참조
    # (132·137회차). 선택 가능 OBS 슬롯은 현재 15/17개다
    # (140회차 13번).
    for name, data in items.items():
        if not (name.startswith("CHR/")
                and name.endswith(".chr")):
            continue
        chr_info = parse_chr(data)
        stats = chr_info["stats"]
        selectable = stats[8] >= 50 and stats[7] > 0
        chr_id = int(name[4:8]) if name[4:8].isdigit() else None
        if not selectable and chr_id not in keeper_ids:
            continue
        obs_name = _obs_entry(items, chr_info["obs_id"])
        assert obs_name, f"{name}: OBS 누락 {chr_info['obs_id']}"
        if stats[4]:
            assert f"ABL/{stats[4]:04d}.abl" in items, \
                f"{name}: ABL 누락 {stats[4]}"
        if selectable:
            slots = parse_animations(items[obs_name])
            # 제로(514)는 dash 슬롯 17까지 18개다.
            assert len(slots) in (15, 17) \
                or (chr_id == 514 and len(slots) == 18), \
                f"{name}: OBS 애니메이션 슬롯 {len(slots)}개"
    # OBS 애니메이션 종류 1·2 이벤트 대상 존재
    # (137회차 10번). 원본부터 없는 대상만 허용 목록이다.
    for name, data in items.items():
        if name.split("/")[0] not in ("OBS", "OBS2", "OBS3"):
            continue
        for animation in parse_animations(data):
            for record in animation.records:
                if record[2] == 2:
                    assert record[3] == 230 or _obs_entry(
                        items, record[3]), \
                        f"{name}: 효과 OBS 누락 {record[3]}"
                elif record[2] == 1:
                    target = record[3]
                    assert target in _MISSING_SOUND_EVENT_IDS or any(
                        f"{prefix}/{target}.snd" in items
                        or f"{prefix}/{target:04d}.snd" in items
                        for prefix in ("SND", "SND2", "SND3")), \
                        f"{name}: 소리 SND 누락 {target}"
    # 원래 동일한 OBS 복사본 쌍 divergence 거부
    # (136회차 15번). 1133·1134처럼 의도적으로 다른
    # 복사본은 건드리지 않는다.
    for obs_id in (1223, 1224):
        copies = [items[f"{prefix}/{obs_id}.obs"]
                  for prefix in ("OBS", "OBS2")
                  if f"{prefix}/{obs_id}.obs" in items]
        assert len(copies) < 2 or copies[0] == copies[1], \
            f"OBS/{obs_id}.obs 복사본 불일치"
    # 배너 참조 BNR 존재(142회차 11번).
    if "dice_banner.ini" in items:
        validate_resource_content(
            "dice_banner.ini", items["dice_banner.ini"])
        text = items["dice_banner.ini"].decode("cp949")
        for ref in _re_banner_refs(text):
            assert ref in items, f"배너 BNR 누락: {ref}"
    _validate_2x_dimensions(items)


def _re_banner_refs(text):
    import re as _re
    refs = []
    for match in _re.finditer(r"(?i)\bbnr/([0-9]+\.bnr)\b", text):
        refs.append("BNR/" + match.group(1))
    return refs


def _validate_2x_item_name(name):
    """2배·배경 폴더 항목명이 앱이 읽는 정규명인지 본다.

    171회차 14번·172회차 12번: AVA2X/000.png,
    ATTR2X/Attribute_row00.png, CHM2X/extra.png,
    BG/extra.png 같은 비정규·여분 항목은 앱이 읽지 않아
    pak 지문만 바꾼다. 해당 폴더 밖 항목은 건드리지 않는다.
    """
    import re as _re
    patterns = (
        (r"CHM2X/", r"CHM2X/chm_(0|[1-9][0-9]*)\.png"),
        (r"CRD2X/", r"CRD2X/[0-9]{4}_frame[01]\.png"),
        (r"AVA2X/", r"AVA2X/[0-9]{2}\.png"),
        (r"ATTR2X/",
         r"ATTR2X/(Attribute_row[0-4]|attribute1_row[0-4]"
         r"|OBS1194_frame(0|[1-9][0-9]*))\.png"),
        (r"TIS2X/", r"TIS2X/[0-9]{4}\.png"),
    )
    lower = name.lower()
    for prefix, pattern in patterns:
        if lower.startswith(prefix.lower()):
            assert _re.fullmatch(pattern, name), \
                f"2배 비정규/여분 항목: {name}"
            return
    if lower.startswith("ui2x/"):
        assert name in UI2X_ORIGINALS, \
            f"UI2X 여분 항목: {name}"
    elif lower.startswith("bg/"):
        assert name == "BG/bgtile2x.png" \
            or name in BG_BACKDROPS, f"BG 여분 항목: {name}"


def _validate_2x_dimensions(items):
    """2배 PNG 치수를 원본 자원과 대조한다(137회차 12번)."""
    from sprite_decode import parse_sprites
    expected = {}
    for name in items:
        _validate_2x_item_name(name)
        if name.startswith("CHM2X/chm_") \
                and name.endswith(".png"):
            number = name[len("CHM2X/chm_"):-4]
            gif = items.get(f"CardData/chm_{number}.gif")
            assert gif is not None, f"{name}: 원본 초상 누락"
            width, height = gif_frames(gif)[0]
            expected[name] = (width * 2, height * 2)
        elif name.startswith("CRD2X/") \
                and name.endswith(".png"):
            stem = name[len("CRD2X/"):-4]
            card_id, _, frame = stem.partition("_frame")
            crd = items.get(f"CRD/{card_id}.crd")
            assert crd is not None and frame in ("0", "1"), \
                f"{name}: 원본 카드 누락"
            try:
                sprites, _ = parse_sprites(crd)
                original = sprites[0].frames[int(frame)]
            except (ValueError, IndexError,
                    struct.error) as exc:
                raise AssertionError(
                    f"{name}: CRD 스프라이트 파싱 실패"
                    f" {exc}") from exc
            expected[name] = (original.width * 2,
                              original.height * 2)
        elif name.startswith("AVA2X/") \
                and name.endswith(".png"):
            frame = name[len("AVA2X/"):-4]
            assert frame.isdigit() and "OBS/1187.obs" in items, \
                f"{name}: 원본 아바타 누락"
            sprites, _ = parse_sprites(items["OBS/1187.obs"])
            assert int(frame) < len(sprites[0].frames), name
            original = sprites[0].frames[int(frame)]
            expected[name] = (original.width * 2,
                              original.height * 2)
        elif name.startswith("ATTR2X/") \
                and name.endswith(".png"):
            expected[name] = _attribute2x_expected(items, name)
        elif name.startswith("UI2X/") \
                and name.endswith(".png"):
            expected[name] = _ui2x_expected(items, name)
        elif name == "BG/bgtile2x.png":
            expected[name] = _ui2x_expected(items, name)
        elif name.startswith("TIS2X/") \
                and name.endswith(".png"):
            stem = name[len("TIS2X/"):-4]
            tis = items.get(f"TIS/{stem}.tis")
            assert stem.isdigit() and tis is not None, \
                f"{name}: 원본 타일 누락"
            sprites, _ = parse_sprites(tis)
            original = sprites[0].frames[0]
            expected[name] = (original.width * 2,
                              original.height * 2)
    for name, size in expected.items():
        actual = validate_png(
            items[name],
            allow_opaque=name.startswith(
                ("CHM2X/", "UI2X/", "BG/")))
        assert actual == size, \
            f"{name}: 2배 치수 {actual} != 원본 2배 {size}"



# 보드 UI 2배 PNG(UI2X)와 대응 원본 BMP.
UI2X_ORIGINALS = {
    "UI2X/abilityBar.png": "IMG/abilityBar.bmp",
    "UI2X/avatarBack.png": "IMG/avatarBack.bmp",
    "UI2X/chatwnd.png": "IMG/chatwnd.bmp",
    "UI2X/columnTop.png": "IMG/columnTop.bmp",
    "UI2X/menu.png": "IMG/menu.bmp",
    "UI2X/minimap.png": "IMG/minimap.bmp",
    "UI2X/Panel.png": "Gif/Panel.bmp",
    "UI2X/selector.png": "IMG/selector.bmp",
    "UI2X/topbar.png": "IMG/topbar.bmp",
    "UI2X/topbar_composite.png": "IMG/topbar_composite.png",
    # menu.spr 프레임 2배본. frame1(메모 눌림)은 검은
    # 실루엣으로 와서 제외하고 원본으로 폴백한다.
    "UI2X/menu_spr_frame0.png": "IMG/menu.spr",
    "UI2X/menu_spr_frame2.png": "IMG/menu.spr",
    "UI2X/menu_spr_frame3.png": "IMG/menu.spr",
    "UI2X/menu_spr_frame4.png": "IMG/menu.spr",
    "UI2X/menu_spr_frame5.png": "IMG/menu.spr",
    "UI2X/menu_spr_frame6.png": "IMG/menu.spr",
    "UI2X/menu_spr_frame7.png": "IMG/menu.spr",
    "UI2X/menu_spr_frame8.png": "IMG/menu.spr",
    "UI2X/obs1198_frame0.png": "OBS/1198.obs",
    "UI2X/obs1198_frame1.png": "OBS/1198.obs",
    "UI2X/obs1198_frame2.png": "OBS/1198.obs",
    "UI2X/obs1198_frame3.png": "OBS/1198.obs",
    "UI2X/obs1198_frame4.png": "OBS/1198.obs",
    # 실사용인데 2배본이 없던 3종(199-9). 입력 PNG가
    # 들어오면 같은 치수 검증을 받는다. 현재 pak에는
    # 아직 없어 pak 재생성·앱 대응표가 필요하다.
    "UI2X/dialog.png": "IMG/dialog.bmp",
    "UI2X/okcancelbut.png": "IMG/okcancelbut.bmp",
    "UI2X/stats.png": "IMG/stats.bmp",
    # 맵 바닥 배경 2배본도 같은 치수 검증을 쓴다.
    "BG/bgtile2x.png": "IMG/bgtile.bmp",
}

# 새 맵 바닥 배경 JPEG와 기대 치수. 가로 1920을 넘는
# 원본은 add_background.py가 비율을 유지해 1920으로
# 줄여 넣는다. 자동 배정은 분류·맵 ID별로 마을·숲·
# 절벽·얼음 동굴·어두운 동굴을 번갈아 쓴다.
BG_BACKDROPS = {
    "BG/village.jpg": (1920, 823),
    "BG/forest.jpg": (1920, 1080),
    "BG/cliff.jpg": (1920, 1080),
    "BG/ice.jpg": (1920, 1080),
    "BG/cave.jpg": (1600, 1792),
}


def _ui2x_expected(items, name):
    original_name = UI2X_ORIGINALS.get(name)
    assert original_name is not None, \
        f"알 수 없는 UI2X 항목: {name}"
    original = items.get(original_name)
    assert original is not None, f"{name}: 원본 UI 누락"
    if original_name.endswith((".spr", ".obs")):
        # menu.spr·OBS1198 프레임별 2배본은 대응 프레임
        # 치수의 정확히 2배여야 한다.
        from sprite_decode import parse_sprites
        frame = int(name.rsplit("frame", 1)[1].split(".")[0])
        sprites, _ = parse_sprites(original)
        assert frame < len(sprites[0].frames), name
        original_frame = sprites[0].frames[frame]
        return (original_frame.width * 2,
                original_frame.height * 2)
    if original_name.endswith(".png"):
        # 상단 합성본 원본(800x72 PNG)의 2배본이다.
        width, height = validate_png(
            original, allow_opaque=True)
        return (width * 2, height * 2)
    validate_bmp(original, original_name)
    width, height = struct.unpack_from("<ii", original, 18)
    return (width * 2, abs(height) * 2)

def _attribute2x_expected(items, name):
    from sprite_decode import parse_sprites
    _validate_2x_item_name(name)
    stem = name[len("ATTR2X/"):-4]
    if stem.startswith("Attribute_row"):
        row = int(stem[len("Attribute_row"):])
        assert 0 <= row < 5 and "Gif/Attribute.gif" in items, name
        width, height = gif_frames(items["Gif/Attribute.gif"])[0]
        return (width * 2, height // 5 * 2)
    if stem.startswith("attribute1_row"):
        row = int(stem[len("attribute1_row"):])
        assert 0 <= row < 5 and "Room/attribute1.gif" in items, name
        width, height = gif_frames(
            items["Room/attribute1.gif"])[0]
        return (width * 2, height // 5 * 2)
    if stem.startswith("OBS1194_frame"):
        frame = int(stem[len("OBS1194_frame"):])
        assert "OBS/1194.obs" in items, name
        sprites, _ = parse_sprites(items["OBS/1194.obs"])
        assert 0 <= frame < len(sprites[0].frames), name
        original = sprites[0].frames[frame]
        return (original.width * 2, original.height * 2)
    raise AssertionError(f"알 수 없는 ATTR2X 항목: {name}")


class _ItemDict(dict):
    """접은 이름 집합을 유지하는 항목 dict(132회차).

    _add_item 중복 검사가 항목마다 전체를 다시 접어
    O(n²)이던 것을 막는다. 일반 dict와 같게 비교된다.
    """

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.folded_names = {
            unicodedata.normalize("NFC", name).casefold()
            for name in self}

    def __setitem__(self, name, data):
        self.folded_names.add(
            unicodedata.normalize("NFC", name).casefold())
        super().__setitem__(name, data)

    def __delitem__(self, name):
        self.folded_names.discard(
            unicodedata.normalize("NFC", name).casefold())
        super().__delitem__(name)

    # update/pop/setdefault/clear도 접은 이름 집합을
    # 동기화한다(145회차 13번).
    def update(self, *args, **kwargs):
        for name, data in dict(*args, **kwargs).items():
            self[name] = data

    def pop(self, name, *default):
        if name in self:
            data = self[name]
            del self[name]
            return data
        if default:
            return default[0]
        raise KeyError(name)

    def popitem(self):
        name, data = super().popitem()
        self.folded_names.discard(
            unicodedata.normalize("NFC", name).casefold())
        return name, data

    def setdefault(self, name, default=None):
        if name not in self:
            self[name] = default
        return self[name]

    def clear(self):
        super().clear()
        self.folded_names.clear()


def _add_item(items, name, data):
    # 중복 이름 무음 덮어씀 방지(49회차). 대소문자만 다른
    # 이름/폴더도 앱이 한쪽만 찾아 도달 불가 항목이 되므로
    # 함께 거부한다(70회차).
    assert name not in items, f"중복 항목: {name}"
    # NFC/NFD로만 다른 이름도 Swift String 정규화 동등성
    # 때문에 앱이 중복으로 거부한다(77회차).
    folded = unicodedata.normalize("NFC", name).casefold()
    if isinstance(items, _ItemDict):
        assert folded not in items.folded_names, \
            f"대소문자/정규화만 다른 중복 항목: {name}"
    else:
        assert all(
            unicodedata.normalize("NFC", existing).casefold()
            != folded for existing in items), \
            f"대소문자/정규화만 다른 중복 항목: {name}"
    items[name] = data


def _validate_entry_name(name):
    """PAK 엔트리 이름이 앱이 찾을 수 있는 평면 이름인지 본다.

    ../·선행 /·역슬래시 이름은 OBS/../evil.obs 같은 도달
    불가 항목이 되므로 거부한다(60회차). 대문자
    확장자(UPPER.OBS 류)도 앱이 소문자 키로만 찾아 거부한다.
    원본의 .GIF/.BMP/.Dat 같은 일반 대문자 확장자는 그대로 둔다.
    """
    assert name and name == name.strip(), f"잘못된 엔트리 이름: {name!r}"
    assert unicodedata.is_normalized("NFC", name), \
        f"NFC가 아닌 엔트리 이름: {name!r}"
    assert all(ord(ch) >= 32 and ord(ch) != 127 for ch in name), \
        f"제어문자가 든 엔트리 이름: {name!r}"
    # 양방향 제어·제로폭 문자와 지문 구분자(:|)는 거부한다
    # (87·89회차). 현재 pak 항목명은 전부 ASCII다.
    assert not any(ord(ch) in _BIDI_OR_ZERO_WIDTH
                   or ch in ':|<>"?*' for ch in name), \
        f"양방향/구분자 문자가 든 엔트리 이름: {name!r}"
    # Windows 예약 이름·끝 점은 추출할 수 없는 이름이다
    # (124회차).
    assert not name.endswith("."), \
        f"끝 점 엔트리 이름: {name!r}"
    assert name.split(".")[0].upper() not in \
        _WINDOWS_RESERVED, f"Windows 예약 이름: {name!r}"
    assert "/" not in name and "\\" not in name, \
        f"경로가 든 엔트리 이름: {name!r}"
    assert name not in (".", "..") and not name.startswith("."), \
        f"숨김/상위 엔트리 이름: {name!r}"
    stem, dot, ext = name.rpartition(".")
    if dot and ext != ext.lower() and ext.lower() in (
            "obs", "snd", "chr", "abl", "crd", "tis", "spr",
            "mve", "dmo", "dmp"):
        raise AssertionError(
            f"대문자 확장자(앱이 소문자 키로 못 찾음): {name!r}")


def _validate_folder_name(name):
    """최상위 폴더 이름이 앱이 찾을 수 있는 이름인지 본다.

    앞뒤 공백·숨김·제어문자 폴더는 도달 불가 항목을 만든다
    (69회차). 원본 폴더(OBS·Gif·Room·MIDI 등)는 전부 통과한다.
    """
    assert name and name == name.strip(), \
        f"잘못된 폴더 이름: {name!r}"
    assert unicodedata.is_normalized("NFC", name), \
        f"NFC가 아닌 폴더 이름: {name!r}"
    assert name not in (".", "..") and not name.startswith("."), \
        f"숨김/상위 폴더 이름: {name!r}"
    assert "/" not in name and "\\" not in name, \
        f"경로가 든 폴더 이름: {name!r}"
    assert all(ord(ch) >= 32 and ord(ch) != 127 for ch in name), \
        f"제어문자가 든 폴더 이름: {name!r}"
    assert not any(ord(ch) in _BIDI_OR_ZERO_WIDTH
                   or ch in ':|<>"?*' for ch in name), \
        f"양방향/구분자 문자가 든 폴더 이름: {name!r}"
    assert not name.endswith("."), \
        f"끝 점 폴더 이름: {name!r}"
    assert name.split(".")[0].upper() not in \
        _WINDOWS_RESERVED, f"Windows 예약 폴더 이름: {name!r}"


def _validate_item_path(name):
    """4LPK 항목 경로 전체를 검증한다(66회차).

    폴더/파일 구성 요소마다 수집 때와 같은 규칙을 적용해
    ../·//·역슬래시·NUL·숨김·끝 공백 이름을 거부한다.
    """
    assert name and "\\" not in name, f"잘못된 항목 경로: {name!r}"
    parts = name.split("/")
    assert all(parts), f"잘못된 항목 경로: {name!r}"
    # 원본 자원은 루트 파일 또는 폴더/파일 2단계뿐이다.
    # 3단계 이상은 수집·앱 고정 경로가 만들거나 읽지 않는
    # 도달 불가 항목이다(175회차 9번).
    assert len(parts) <= 2, f"항목 경로 3단계 이상: {name!r}"
    for part in parts[:-1]:
        _validate_folder_name(part)
    _validate_entry_name(parts[-1])


def _validate_no_root_folder_conflict(names):
    """루트 파일과 같은 이름 폴더 항목의 공존을 거부한다.

    175회차 10번: 파일 항목 OBS와 OBS/1025.obs가 함께
    있으면 파일시스템으로 풀 때 충돌한다. 대소문자·NFC만
    다른 경우도 같은 충돌이다.
    """
    roots = {}
    folders = {}
    for name in names:
        folded = unicodedata.normalize("NFC", name).casefold()
        if "/" in name:
            folders.setdefault(folded.split("/", 1)[0], name)
        else:
            roots[folded] = name
    for folded, root_name in roots.items():
        assert folded not in folders, \
            f"루트 파일과 폴더 항목 공존: {root_name} / {folders[folded]}"


def _read_capped(path):
    # 크기 상한을 먼저 보고 읽는다(105회차). 거대 파일을
    # 전부 메모리에 올린 뒤에야 pack 상한에 닿지 않는다.
    size = path.stat().st_size
    assert size <= MAX_ENTRY_BYTES, \
        f"항목이 너무 큼: {path} {size}바이트"
    return path.read_bytes()


def _assert_not_hardlink(path):
    # 하드링크는 심링크 검사를 통과해 입력 폴더 밖 파일을
    # 수집하게 한다(88회차). 원본 자원은 전부 링크 수 1이다.
    assert path.stat().st_nlink <= 1, \
        f"하드링크 파일은 수집하지 않음: {path}"


def collect_client(client_dir: Path):
    assert client_dir.is_dir(), f"client-dir 없음: {client_dir}"
    items = _ItemDict()
    for pak_name, wanted in CLIENT_ENTRIES.items():
        pak = client_dir / pak_name
        # 지정한 client-dir에 PAK가 없으면 경고만 하고 빠진
        # pak을 만들지 않는다(54·57회차).
        assert pak.is_file() and not pak.is_symlink(), \
            f"클라이언트 PAK 없음/심링크: {pak}"
        _assert_not_hardlink(pak)
        found = set()
        for name, data in read_pak(pak):
            _validate_entry_name(name)
            if wanted is None or name in wanted:
                found.add(name)
                _add_item(items, f"{pak.stem}/{name}", data)
        required = CLIENT_REQUIRED.get(pak_name, wanted or set())
        missing = sorted(required - found)
        assert not missing, \
            f"{pak_name} 지정 항목 누락: {missing}"
    return items


def collect(dice_dir: Path):
    assert dice_dir.is_dir(), f"dice 폴더 없음: {dice_dir}"
    items = _ItemDict()  # path -> bytes
    # 대문자 .PAK도 풀어 넣는다(55회차). 원본 파일째 항목으로
    # 들어가는 일이 없어야 한다.
    # 심링크를 따라가 입력 폴더 밖 자원을 수집하지 않는다
    # (66·71회차). dice_dir 자체를 심링크로 준 경우는 의도다.
    for entry in dice_dir.iterdir():
        assert not entry.is_symlink(), \
            f"심링크는 수집하지 않음: {entry}"
    paks = sorted(
        p for p in dice_dir.iterdir()
        if p.is_file() and p.suffix.lower() == ".pak"
        and not p.name.startswith("."))
    # 대소문자·NFC만 다른 폴더(OBS.pak/obs.pak, OBS/obs/)는
    # 앱이 한쪽만 찾아 도달 불가 항목이 되므로 거부한다
    # (92회차).
    seen_folders = {}

    def register_folder(name):
        folded = unicodedata.normalize("NFC", name).casefold()
        assert seen_folders.get(folded, name) == name, \
            f"대소문자만 다른 폴더: {seen_folders.get(folded)} / {name}"
        seen_folders[folded] = name

    for pak in paks:
        # stem이 폴더명이 되므로 ' OBS.pak'처럼 거부될
        # pak을 먼저 교체하지 않게 여기서 본다(80회차).
        _validate_folder_name(pak.stem)
        register_folder(pak.stem)
        _assert_not_hardlink(pak)
        for name, data in read_pak(pak):
            _validate_entry_name(name)
            _add_item(items, f"{pak.stem}/{name}", data)
    for extra in sorted(dice_dir.iterdir()):
        # .DS_Store 같은 숨김 파일은 항목으로 넣지 않는다.
        # Finder로 폴더를 열어 재포장해도 지문이 바뀌지
        # 않게 한다(57회차). 숨김 폴더 안 자원은 조용히
        # 버리지 않고 오류로 알린다(74회차).
        if extra.name.startswith("."):
            # 빈 숨김 폴더 트리도 빈 일반 폴더와 같이
            # 거부한다(145회차 12번). 숨김 폴더 안 자원도
            # 조용히 버리지 않는다(105회차).
            if extra.is_dir():
                raise AssertionError(
                    f"숨김 폴더는 수집하지 않음: {extra}")
            # 숨김 .pak은 조용히 건너뛰지 않는다(86회차).
            # .DS_Store 같은 숨김 일반 파일만 건너뛴다.
            if extra.is_file() \
                    and extra.suffix.lower() == ".pak":
                raise AssertionError(
                    f"숨김 PAK은 수집하지 않음: {extra}")
            continue
        if extra.is_file():
            if extra.suffix.lower() == ".pak":
                continue  # 위에서 이미 풀었다
            _validate_entry_name(extra.name)
            _assert_not_hardlink(extra)
            _add_item(items, extra.name, _read_capped(extra))
        elif extra.is_dir():
            # .pak 이름 폴더를 자원 폴더로 수집하지 않는다
            # (86회차). Fake.pak/2.obs 같은 도달 불가 항목 방지.
            assert extra.suffix.lower() != ".pak", \
                f".pak 이름 폴더는 수집하지 않음: {extra}"
            _validate_folder_name(extra.name)
            register_folder(extra.name)
            # 빈 하위 폴더를 조용히 무시하지 않는다
            # (130회차).
            assert any(extra.iterdir()), \
                f"빈 하위 폴더는 수집하지 않음: {extra}"
            for f in sorted(extra.iterdir()):
                assert not f.is_symlink(), \
                    f"심링크는 수집하지 않음: {f}"
                # 하위 폴더 숨김 파일도 조용히 건너뛰지
                # 않는다(89회차).
                assert not f.name.startswith("."), \
                    f"숨김 파일은 수집하지 않음: {f}"
                # 2단계 이하 파일과 하위 폴더의 .pak은 조용히
                # 버리거나 원본째 넣지 않고 알린다(58회차).
                assert f.is_file(), \
                    f"2단계 이하 하위 폴더는 지원하지 않음: {f}"
                assert f.suffix.lower() != ".pak", \
                    f"하위 폴더의 PAK은 지원하지 않음: {f}"
                _validate_entry_name(f.name)
                _assert_not_hardlink(f)
                _add_item(items, f"{extra.name}/{f.name}",
                          _read_capped(f))
        else:
            # FIFO 등 비정규 파일은 조용히 버리지 않는다
            # (66회차).
            raise AssertionError(
                f"비정규 파일은 수집하지 않음: {extra}")
    assert items, f"수집한 항목이 없음: {dice_dir}"
    return _ItemDict(sorted(items.items()))


def pack(items, out: Path):
    # 쓰기 전에 전부 검증한다(76·77회차). 예전에는
    # read_4lpk가 거부할 pak(빈 집합·../evil·대소문자
    # 중복·앱 상한 초과)을 먼저 써서 기존 pak을 교체했다.
    assert items, "빈 항목 집합은 pack하지 않음"
    assert len(items) <= MAX_ENTRIES, len(items)
    _validate_no_root_folder_conflict(items)
    seen = set()
    for name, data in items.items():
        _validate_item_path(name)
        assert len(name.encode()) <= MAX_NAME_BYTES, name
        folded = unicodedata.normalize("NFC", name).casefold()
        assert folded not in seen, f"중복 항목: {name}"
        seen.add(folded)
        assert isinstance(data, (bytes, bytearray)), name
        assert len(data) <= MAX_ENTRY_BYTES, \
            f"항목이 너무 큼: {name} {len(data)}바이트"
    assert sum(len(data) for data in items.values()) \
        <= MAX_TOTAL_BYTES, "해제 총량 상한 초과"
    # SND/SND2/SND3 중복 복사본은 내용이 같아야 한다
    # (129회차). 앱은 첫 성공본을 쓰므로 다르면 접두사에
    # 따라 다른 소리가 난다.
    _snd_copies = {}
    for name, data in items.items():
        prefix, sep, base = name.partition("/")
        if sep and prefix in ("SND", "SND2", "SND3"):
            assert _snd_copies.setdefault(base, bytes(data)) \
                == bytes(data), f"SND 복사본 불일치: {name}"
    # 원래 동일한 OBS 복사본 쌍도 같아야 한다
    # (136회차 15번).
    for obs_id in (1223, 1224):
        copies = [bytes(items[f"{prefix}/{obs_id}.obs"])
                  for prefix in ("OBS", "OBS2")
                  if f"{prefix}/{obs_id}.obs" in items]
        assert len(copies) < 2 or copies[0] == copies[1], \
            f"OBS/{obs_id}.obs 복사본 불일치"
    # GIF/BMP/MP3/SND/PNG 내용은 이름만으로 통과시키지
    # 않는다(93회차). 깨진 자원이 pak에 들어가 UI 누락·
    # 무음으로 조용히 폴백하는 것을 막는다.
    for name, data in items.items():
        validate_resource_content(name, bytes(data))
    # 항목 순서를 여기서 정규화한다. 호출자가 정렬을 빠뜨려도
    # 같은 내용이면 같은 바이트 지문이 된다(59회차).
    items = dict(sorted(items.items()))
    index_size = sum(2 + len(n.encode()) + 8 + 8 + 8 + 4 for n in items)
    offset = 4 + 4 + 4 + index_size
    index = bytearray()
    body = bytearray()
    for name, data in items.items():
        nb = name.encode()
        index += struct.pack("<H", len(nb)) + nb
        # 레벨 9로 약 50KB를 줄인다(188-10). 해제
        # 결과는 레벨과 무관하게 같다.
        comp = zlib.compress(data, 9)[2:-4]  # raw deflate
        index += struct.pack("<QQQI", offset, len(comp), len(data),
                             binascii.crc32(data) & 0xFFFFFFFF)
        body += comp
        offset += len(comp)
    payload = MAGIC + struct.pack("<II", VERSION, len(items)) \
        + index + body
    assert len(payload) <= MAX_PAK_BYTES, len(payload)
    # 제자리 덮어쓰기 중단으로 기존 정상 pak이 잘리지
    # 않게 같은 폴더 임시 파일에 쓰고 원자적으로
    # 교체한다(48회차).
    # 출력이 심링크면 링크를 일반 파일로 교체해 대상이
    # 옛 본으로 남지 않게 대상에 쓴다(69회차).
    if out.is_symlink():
        out = out.resolve()
    # 기존 파일 권한을 승계한다(80회차). mkstemp 기본
    # 0600으로 공유 환경의 0644/0660이 조용히 바뀌지 않게.
    existing_mode = (out.stat().st_mode & 0o7777
                     if out.exists() else None)
    out.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(
        dir=out.parent, prefix=out.name + ".", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(payload)
            f.flush()
            os.fsync(f.fileno())
        if existing_mode is not None:
            os.chmod(tmp_name, existing_mode)
        os.replace(tmp_name, out)
        # 교체 뒤 부모 디렉터리도 fsync해 전원 손실 시
        # 새 이름이 남게 한다(91회차).
        dir_fd = os.open(out.parent, os.O_RDONLY)
        try:
            os.fsync(dir_fd)
        finally:
            os.close(dir_fd)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise
    return offset


# PNG 보조 청크 하나의 상한(89회차). 현재 215장 최대
# 청크는 BG/bgtile2x.png IDAT 65,536바이트다
# (197-10 정정).
MAX_PNG_ANCILLARY_BYTES = 1_000_000


def _png_keyword(chunk, label):
    """tEXt류 키워드를 검증하고 (키워드, 나머지)를 돌려준다."""
    nul = chunk.find(b"\0")
    assert 1 <= nul <= 79, f"PNG {label} 키워드 길이 오류"
    keyword = chunk[:nul]
    assert all(32 <= c <= 126 or 161 <= c <= 255
               for c in keyword), f"PNG {label} 키워드 오류"
    assert not keyword.startswith(b" ") \
        and not keyword.endswith(b" ") \
        and b"  " not in keyword, f"PNG {label} 키워드 공백 오류"
    return keyword, chunk[nul + 1:]


def _png_decompress_capped(data, label, cap=4_000_000):
    inflater = zlib.decompressobj()
    try:
        out = inflater.decompress(data, cap + 1)
    except zlib.error as exc:
        raise AssertionError(
            f"PNG {label} 압축 해제 실패: {exc}") from exc
    assert len(out) <= cap and inflater.eof \
        and not inflater.unused_data, f"PNG {label} 압축 오류"
    return out


def _png_float(value: bytes, label: str):
    """PNG 숫자 표기를 엄격히 읽는다(124회차).

    float()는 밑줄·공백·선행 +를 받아 규격 밖 표기를
    통과시켰다. 부호는 -만, 지수 부호는 +-를 허용한다.
    """
    import re as _re
    text = value.decode("ascii", errors="strict") \
        if all(c < 128 for c in value) else ""
    assert _re.fullmatch(
        r"-?([0-9]+(\.[0-9]*)?|\.[0-9]+)"
        r"([eE][+-]?[0-9]+)?", text), \
        f"PNG {label} 숫자 표기 오류: {value!r}"
    result = float(text)
    assert math.isfinite(result), f"PNG {label} 유한값 아님"
    return result


_TIFF_TYPE_SIZES = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1,
                    7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8,
                    13: 4}
# 하위 IFD를 가리키는 태그(Exif·GPS·Interop).
_TIFF_SUBIFD_TAGS = {0x8769, 0x8825, 0xA005}


def _validate_tiff(data, label):
    """TIFF 헤더·IFD 체인·항목 형식을 검증한다.

    PNG eXIf(175회차 13번)와 JPEG Exif(175회차 12번)가
    함께 쓴다. 항목 타입·개수·값 오프셋 범위, 다음 IFD
    체인(순환 포함), 하위 IFD 포인터까지 본다.
    반환값은 첫 IFD의 {태그: (타입, 개수, 값 바이트)}다.
    """
    assert len(data) >= 8 and data[:4] in (
        b"II*\0", b"MM\0*"), f"{label} TIFF 헤더 오류"
    endian = "<" if data[:2] == b"II" else ">"

    def read_ifd(offset, seen_offsets):
        assert 8 <= offset and offset % 2 == 0 \
            and offset + 2 <= len(data), \
            f"{label} IFD 오프셋 오류 {offset}"
        assert offset not in seen_offsets, \
            f"{label} IFD 순환 {offset}"
        seen_offsets.add(offset)
        count = struct.unpack_from(
            endian + "H", data, offset)[0]
        assert offset + 2 + count * 12 + 4 <= len(data), \
            f"{label} IFD 잘림"
        entries = {}
        for index in range(count):
            entry = offset + 2 + index * 12
            tag, field_type, field_count = \
                struct.unpack_from(endian + "HHI", data, entry)
            assert field_type in _TIFF_TYPE_SIZES, \
                f"{label} 항목 타입 {field_type} (태그 {tag:#x})"
            assert field_count > 0, \
                f"{label} 항목 개수 0 (태그 {tag:#x})"
            assert tag not in entries, \
                f"{label} 태그 중복 {tag:#x}"
            total = _TIFF_TYPE_SIZES[field_type] * field_count
            if total <= 4:
                value = data[entry + 8:entry + 8 + total]
            else:
                value_offset = struct.unpack_from(
                    endian + "I", data, entry + 8)[0]
                assert 8 <= value_offset \
                    and value_offset % 2 == 0 \
                    and value_offset + total <= len(data), \
                    f"{label} 항목 값 범위 밖 (태그 {tag:#x})"
                value = data[value_offset:value_offset + total]
            entries[tag] = (field_type, field_count, value)
            if tag in _TIFF_SUBIFD_TAGS:
                assert field_type == 4 and field_count == 1, \
                    f"{label} 하위 IFD 포인터 형식 (태그 {tag:#x})"
                sub_offset = struct.unpack(
                    endian + "I", value)[0]
                read_ifd(sub_offset, seen_offsets)
        next_offset = struct.unpack_from(
            endian + "I", data, offset + 2 + count * 12)[0]
        if next_offset:
            read_ifd(next_offset, seen_offsets)
        return entries

    first_ifd = struct.unpack_from(endian + "I", data, 4)[0]
    return read_ifd(first_ifd, set())


def validate_png(data: bytes, expected_size=None,
                 require_transparent=False,
                 allow_opaque=False):
    """2x PNG 전수 검증(48회차, 53~96회차 강화).

    청크 CRC와 순서, IHDR 치수·컬러타입·비트깊이 조합,
    Adam7 인터레이스·16비트 포함 실제 디코딩(언필터),
    보조 청크 내용(sRGB/iCCP 배제, gAMA/cHRM 값, bKGD/
    hIST/sBIT 규격, 텍스트 청크 복수 허용과 내용, APNG·
    미지 ancillary 거부, 보조 청크 크기 상한), 알파 존재와
    전부 투명 여부를 본다. require_transparent면 투명
    픽셀이 실제로 있어야 한다(96회차, 투명 배경용 2x).
    기대 치수를 주면 정확히 그 크기여야 한다.
    반환값은 (너비, 높이)다. 구조 오류는 전부 AssertionError다.
    """
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "PNG 아님"
    pos = 8
    width = height = None
    bit_depth = color_type = interlace = None
    idat = bytearray()
    seen_iend = False
    seen_idat = False
    idat_ended = False
    plte = None
    trns = None
    chunk_index = 0
    seen_singletons = set()
    splt_names = set()
    text_keywords = set()
    hist_values = None
    singletons = {
        b"PLTE", b"tRNS", b"gAMA", b"cHRM", b"sRGB", b"pHYs",
        b"iCCP", b"bKGD", b"hIST", b"sBIT", b"tIME",
        b"eXIf", b"sTER", b"oFFs", b"pCAL", b"sCAL",
        b"cICP", b"mDCv", b"cLLI",
    }
    # PLTE 앞에 와야 하는 청크와 뒤에 와야 하는 청크.
    before_plte = {b"gAMA", b"cHRM", b"sRGB", b"iCCP", b"sBIT",
                   b"cICP"}
    after_plte = {b"bKGD", b"hIST", b"tRNS"}
    before_idat = before_plte | after_plte | {
        b"PLTE", b"pHYs", b"sPLT", b"sTER", b"oFFs", b"pCAL",
        b"sCAL", b"mDCv", b"cLLI"}
    while pos + 8 <= len(data):
        length = struct.unpack_from(">I", data, pos)[0]
        kind = data[pos + 4:pos + 8]
        assert pos + 12 + length <= len(data), "PNG 청크 잘림"
        chunk = data[pos + 8:pos + 8 + length]
        crc = struct.unpack_from(
            ">I", data, pos + 8 + length)[0]
        assert binascii.crc32(kind + chunk) & 0xFFFFFFFF == crc, \
            f"PNG 청크 CRC 불일치 {kind!r}"
        if chunk_index == 0:
            assert kind == b"IHDR", "PNG 첫 청크가 IHDR 아님"
        assert all(65 <= c <= 90 or 97 <= c <= 122
                   for c in kind) and 65 <= kind[2] <= 90, \
            f"PNG 청크 타입 규격 위반 {kind!r}"
        # APNG 청크는 정적 2x 자원에 허용하지 않는다(87회차).
        assert kind not in (b"acTL", b"fcTL", b"fdAT"), \
            f"PNG APNG 청크 {kind!r}"
        if kind not in (b"IHDR", b"IDAT", b"IEND", b"PLTE"):
            # 보조 청크 크기 상한(89회차).
            assert length <= MAX_PNG_ANCILLARY_BYTES, \
                f"PNG {kind!r} 청크 과대 {length}"
            if 65 <= kind[0] <= 90:
                raise AssertionError(
                    f"PNG 미지 critical 청크 {kind!r}")
            # 텍스트 청크는 복수 허용이다(84회차). 그 밖의
            # 알려진 보조 청크와 미지 ancillary는 중복을
            # 거부한다(65·87회차).
            if kind not in (b"tEXt", b"zTXt", b"iTXt", b"sPLT"):
                assert kind not in seen_singletons, \
                    f"PNG {kind!r} 중복"
                seen_singletons.add(kind)
        if kind in before_idat:
            assert not seen_idat, f"PNG {kind!r}가 IDAT 뒤에 있음"
        if kind in before_plte:
            assert plte is None, f"PNG {kind!r}가 PLTE 뒤에 있음"
        if kind in after_plte and plte is not None:
            pass  # PLTE 뒤인 것이 규격이다(92회차).
        if kind == b"IHDR":
            assert width is None, "PNG IHDR 중복"
            assert length == 13, "PNG IHDR 길이 오류"
            (width, height, bit_depth, color_type,
             comp, filt, interlace) = struct.unpack(
                ">IIBBBBB", chunk)
            assert comp == 0 and filt == 0, \
                "PNG 압축/필터 미지원"
            # Adam7 인터레이스와 16비트를 받는다(88회차).
            assert interlace in (0, 1), \
                f"PNG 인터레이스 {interlace}"
            valid_depths = {
                0: (1, 2, 4, 8, 16), 2: (8, 16),
                3: (1, 2, 4, 8), 4: (8, 16), 6: (8, 16)}
            assert color_type in valid_depths, \
                f"PNG 컬러타입 {color_type}"
            assert bit_depth in valid_depths[color_type], \
                f"PNG 비트깊이 {bit_depth} 컬러타입 {color_type}"
            # 현재 2x PNG 최대 150x206이다. 거대 치수는
            # 해제·픽셀 루프 비용 상한을 사실상 없애므로
            # 4096/800만 픽셀로 제한한다(107회차).
            assert 0 < width <= 4096 and 0 < height <= 4096 \
                and width * height <= 8_000_000, \
                f"PNG 치수 과대 {(width, height)}"
        elif kind == b"PLTE":
            assert color_type in (2, 3, 6), \
                "PNG PLTE 허용 컬러타입 아님"
            assert plte is None, "PNG PLTE 중복"
            assert length % 3 == 0 and 0 < length <= 768, \
                "PNG PLTE 길이 오류"
            assert length // 3 <= 2 ** bit_depth \
                if color_type == 3 else True, \
                "PNG PLTE 항목 수 오류"
            plte = chunk
        elif kind == b"tRNS":
            assert color_type in (0, 2, 3), \
                "PNG tRNS 허용 컬러타입 아님"
            assert trns is None, "PNG tRNS 중복"
            if color_type == 3:
                assert plte is not None, "PNG tRNS가 PLTE 앞에 있음"
                assert 1 <= length <= len(plte) // 3, \
                    "PNG tRNS 길이 오류"
            elif color_type == 0:
                assert length == 2 and struct.unpack(
                    ">H", chunk)[0] < 2 ** bit_depth, \
                    "PNG tRNS 투명값 오류"
            else:
                assert length == 6 and all(
                    value < 2 ** bit_depth for value in
                    struct.unpack(">HHH", chunk)), \
                    "PNG tRNS 투명값 오류"
            trns = chunk
        elif kind == b"IDAT":
            assert not idat_ended, "PNG IDAT가 연속이 아님"
            seen_idat = True
            idat += chunk
        elif kind == b"IEND":
            assert length == 0, "PNG IEND 길이 오류"
            seen_iend = True
            pos += 12 + length
            break
        else:
            max_sample = 2 ** bit_depth - 1
            if kind == b"pHYs":
                assert length == 9, "PNG pHYs 길이 오류"
                assert chunk[8] in (0, 1), "PNG pHYs 단위 오류"
                ppux, ppuy = struct.unpack(">II", chunk[:8])
                # 사용자 2x PNG가 pHYs(0,1,0)을 실제로 쓰므로 한쪽
                # 0은 종횡비 표기로 허용한다(103회차 부분).
                assert ppux or ppuy, "PNG pHYs 값 0"
            elif kind == b"sRGB":
                assert length == 1 and chunk[0] <= 3, \
                    "PNG sRGB 오류"
                # sRGB와 iCCP는 함께 둘 수 없다(83회차).
                assert b"iCCP" not in seen_singletons, \
                    "PNG sRGB+iCCP 동시 존재"
            elif kind == b"iCCP":
                assert b"sRGB" not in seen_singletons, \
                    "PNG sRGB+iCCP 동시 존재"
                _keyword, rest = _png_keyword(chunk, "iCCP")
                assert rest and rest[0] == 0, \
                    "PNG iCCP 압축 방식 오류"
                profile = _png_decompress_capped(
                    rest[1:], "iCCP")
                # ICC 헤더 선언 크기가 실제 길이와 같아야
                # 한다(103회차).
                assert len(profile) >= 128, "PNG iCCP 프로필 없음"
                declared = struct.unpack_from(
                    ">I", profile, 0)[0]
                assert declared == len(profile), \
                    f"PNG iCCP 선언 크기 {declared} != {len(profile)}"
                # 렌더링 의도·클래스·색공간·PCS·태그 표를
                # 본다(124·125회차).
                assert profile[64] <= 3, \
                    f"PNG iCCP 렌더링 의도 {profile[64]}"
                assert profile[36:40] == b"acsp", \
                    "PNG iCCP acsp 서명 오류"
                assert profile[12:16] in (
                    b"mntr", b"prtr", b"scnr", b"link",
                    b"spac", b"abst", b"nmcl"), \
                    f"PNG iCCP 프로필 클래스 {profile[12:16]!r}"
                expected_space = b"GRAY" if color_type in (
                    0, 4) else b"RGB "
                assert profile[16:20] == expected_space, \
                    f"PNG iCCP 색공간 {profile[16:20]!r}"
                assert profile[20:24] in (b"XYZ ", b"Lab "), \
                    f"PNG iCCP PCS {profile[20:24]!r}"
                assert len(profile) >= 132, \
                    "PNG iCCP 태그 표 없음"
                tag_count = struct.unpack_from(
                    ">I", profile, 128)[0]
                assert 132 + tag_count * 12 <= len(profile), \
                    f"PNG iCCP 태그 개수 {tag_count}"
                # 태그가 하나도 없는 프로필은 색 변환에
                # 쓸 수 없다(176회차 14번).
                assert tag_count > 0, "PNG iCCP 태그 없음"
                # 각 태그 데이터 오프셋·크기가 프로필
                # 안인지 본다(136회차 11번). 같은 서명
                # 중복(171회차 11번), 데이터 타입 서명·
                # 예약 바이트(172회차 11번)도 본다.
                known_types = {
                    b"XYZ ", b"bfd ", b"chad", b"chrm",
                    b"cicp", b"clro", b"clrt", b"crdi",
                    b"curv", b"data", b"desc", b"devs",
                    b"dict", b"dtim", b"gbd ", b"meas",
                    b"mluc", b"mmod", b"ncl2", b"ncol",
                    b"ndin", b"para", b"pseq", b"psid",
                    b"resp", b"rig0", b"sf32", b"sig ",
                    b"text", b"uf16", b"uf32", b"uf64",
                    b"ui08", b"ui16", b"ui32", b"ui64",
                    b"vcgt", b"view", b"xyz "}
                signatures = set()
                for tag_index in range(tag_count):
                    tag_off = 132 + tag_index * 12
                    signature = profile[tag_off:tag_off + 4]
                    assert all(32 <= c <= 126
                               for c in signature), \
                        f"PNG iCCP 태그 서명 {signature!r}"
                    assert signature not in signatures, \
                        f"PNG iCCP 태그 중복 {signature!r}"
                    signatures.add(signature)
                    data_off, data_size = struct.unpack_from(
                        ">II", profile, tag_off + 4)
                    assert data_size >= 8 \
                        and 128 <= data_off \
                        and data_off + data_size <= len(profile), \
                        f"PNG iCCP 태그 범위 {signature!r} {data_off}+{data_size}"
                    tag_type = profile[data_off:data_off + 4]
                    assert tag_type in known_types, \
                        f"PNG iCCP 태그 타입 {tag_type!r}"
                    assert profile[data_off + 4:data_off + 8] \
                        == b"\0\0\0\0", \
                        f"PNG iCCP 태그 예약 바이트 {signature!r}"
                # 표시(mntr) 프로필 필수 태그(176회차
                # 14번). 행렬/TRC 방식과 LUT(A2B0) 방식
                # 중 하나는 있어야 한다.
                if profile[12:16] == b"mntr":
                    assert b"desc" in signatures \
                        and b"wtpt" in signatures, \
                        f"PNG iCCP 필수 태그 누락 {sorted(signatures)}"
                    if expected_space == b"GRAY":
                        assert b"kTRC" in signatures \
                            or b"A2B0" in signatures, \
                            "PNG iCCP kTRC/A2B0 없음"
                    else:
                        matrix = {b"rXYZ", b"gXYZ", b"bXYZ",
                                  b"rTRC", b"gTRC", b"bTRC"}
                        assert matrix <= signatures \
                            or b"A2B0" in signatures, \
                            "PNG iCCP 원색·전송 태그 없음"
            elif kind == b"gAMA":
                assert length == 4, "PNG gAMA 길이 오류"
                gamma = struct.unpack(">I", chunk)[0]
                assert 0 < gamma <= 1_000_000, \
                    f"PNG gAMA 값 {gamma}"
            elif kind == b"cHRM":
                assert length == 32, "PNG cHRM 길이 오류"
                values = struct.unpack(">8I", chunk)
                # 전부 0인 cHRM은 거부한다(83회차). 색도
                # 좌표는 0~100000(1.0) 범위다.
                assert any(values) and values[0] and values[1] \
                    and all(v <= 100000 for v in values), \
                    f"PNG cHRM 값 {values}"
            elif kind == b"bKGD":
                # 길이는 컬러타입으로 정해진다(84·91회차).
                expected = {3: 1, 0: 2, 4: 2, 2: 6, 6: 6}[
                    color_type]
                assert length == expected, \
                    f"PNG bKGD 길이 {length} 컬러타입 {color_type}"
                if color_type == 3:
                    assert plte is not None, \
                        "PNG bKGD가 PLTE 앞에 있음"
                    assert chunk[0] < len(plte) // 3, \
                        "PNG bKGD 팔레트 인덱스 범위 밖"
                elif color_type in (0, 4):
                    assert struct.unpack(">H", chunk)[0] \
                        <= max_sample, "PNG bKGD 값 범위 밖"
                else:
                    assert all(v <= max_sample for v in
                               struct.unpack(">HHH", chunk)), \
                        "PNG bKGD 값 범위 밖"
            elif kind == b"hIST":
                assert plte is not None, "PNG hIST에 PLTE 없음"
                assert length == 2 * (len(plte) // 3), \
                    "PNG hIST 길이 오류"
                hist_values = struct.unpack(
                    f">{length // 2}H", chunk)
            elif kind == b"sBIT":
                expected = {0: 1, 2: 3, 3: 3, 4: 2, 6: 4}[
                    color_type]
                assert length == expected, "PNG sBIT 길이 오류"
                limit = 8 if color_type == 3 else bit_depth
                assert all(1 <= v <= limit for v in chunk), \
                    "PNG sBIT 값 범위 밖"
            elif kind == b"tEXt":
                _keyword, text = _png_keyword(chunk, "tEXt")
                # 같은 키워드 텍스트 청크 중복 거부
                # (145회차 16번).
                assert _keyword not in text_keywords, \
                    f"PNG 텍스트 키워드 중복 {_keyword!r}"
                text_keywords.add(_keyword)
                assert b"\0" not in text and all(
                    32 <= c <= 126 or 161 <= c <= 255
                    or c == 10 for c in text), "PNG tEXt 내용 오류"
            elif kind == b"zTXt":
                _keyword, rest = _png_keyword(chunk, "zTXt")
                # 같은 키워드 텍스트 청크 중복 거부
                # (145회차 16번).
                assert _keyword not in text_keywords, \
                    f"PNG 텍스트 키워드 중복 {_keyword!r}"
                text_keywords.add(_keyword)
                assert rest and rest[0] == 0, \
                    "PNG zTXt 압축 방식 오류"
                _png_decompress_capped(rest[1:], "zTXt")
            elif kind == b"iTXt":
                _keyword, rest = _png_keyword(chunk, "iTXt")
                # 같은 키워드 텍스트 청크 중복 거부
                # (145회차 16번).
                assert _keyword not in text_keywords, \
                    f"PNG 텍스트 키워드 중복 {_keyword!r}"
                text_keywords.add(_keyword)
                assert len(rest) >= 2 and rest[0] in (0, 1) \
                    and rest[1] == 0, "PNG iTXt 압축 오류"
                rest = rest[2:]
                nul = rest.find(b"\0")
                assert nul >= 0, "PNG iTXt 언어 태그 오류"
                language = rest[:nul]
                # 언어 태그는 RFC 3066 형식이어야 한다
                # (125회차). 빈 태그는 규격상 허용한다.
                import re as _re
                assert not language or _re.fullmatch(
                    rb"[A-Za-z]{1,8}(-[A-Za-z0-9]{1,8})*",
                    language), "PNG iTXt 언어 태그 오류"
                rest = rest[nul + 1:]
                nul = rest.find(b"\0")
                assert nul >= 0, "PNG iTXt 번역 키워드 오류"
                try:
                    rest[:nul].decode("utf-8")
                except UnicodeDecodeError as exc:
                    raise AssertionError(
                        f"PNG iTXt 번역 키워드 UTF-8 오류: {exc}"
                    ) from exc
                text = rest[nul + 1:]
                if chunk[chunk.find(b"\0") + 1] == 1:
                    text = _png_decompress_capped(text, "iTXt")
                try:
                    text.decode("utf-8")
                except UnicodeDecodeError as exc:
                    raise AssertionError(
                        f"PNG iTXt UTF-8 오류: {exc}") from exc
            elif kind == b"sPLT":
                # 이름이 다르면 복수 sPLT를 허용한다(99회차).
                _keyword, rest = _png_keyword(chunk, "sPLT")
                assert _keyword not in splt_names, \
                    "PNG sPLT 이름 중복"
                splt_names.add(_keyword)
                assert rest and rest[0] in (8, 16), \
                    "PNG sPLT 깊이 오류"
                entry_size = 6 if rest[0] == 8 else 10
                assert len(rest) > 1 and \
                    (len(rest) - 1) % entry_size == 0, \
                    "PNG sPLT 길이 오류"
            elif kind == b"tIME":
                assert length == 7, "PNG tIME 길이 오류"
                year, month, day, hour, minute, second = \
                    struct.unpack(">HBBBBB", chunk)
                assert year >= 1 and 1 <= month <= 12 \
                    and 1 <= day <= calendar.monthrange(
                        year, month)[1] \
                    and hour <= 23 and minute <= 59 \
                    and second <= 60, "PNG tIME 값 오류"
                # 60초는 윤초 시점(6/30·12/31 23:59:60)만
                # 허용한다(122회차).
                assert second < 60 or (
                    (month, day, hour, minute)
                    in ((6, 30, 23, 59), (12, 31, 23, 59))), \
                    "PNG tIME 윤초 아닌 60초"
            elif kind == b"eXIf":
                # TIFF 전체 구조(항목 타입·개수·값 범위·
                # 다음 IFD)를 본다(175회차 13번).
                entries = _validate_tiff(chunk, "PNG eXIf")
                # Orientation이 1이 아니면 표시 회전이
                # 치수 검사를 우회한다(131회차). 아바타·
                # 카드·속성·UI 2배본도 validate_png를
                # 거치므로 방향 검사가 전부 적용된다
                # (178회차 15번).
                if 0x0112 in entries:
                    field_type, field_count, value = \
                        entries[0x0112]
                    assert field_type == 3 \
                        and field_count == 1, \
                        "PNG eXIf Orientation 형식 오류"
                    endian = "<" if chunk[:2] == b"II" else ">"
                    orientation = struct.unpack(
                        endian + "H", value)[0]
                    assert orientation == 1, \
                        f"PNG eXIf Orientation {orientation}"
            elif kind == b"sTER":
                assert length == 1 and chunk[0] in (0, 1), \
                    "PNG sTER 오류"
            elif kind == b"oFFs":
                assert length == 9 and chunk[8] in (0, 1), \
                    "PNG oFFs 오류"
            elif kind == b"pCAL":
                _keyword, rest = _png_keyword(chunk, "pCAL")
                assert len(rest) >= 10, "PNG pCAL 길이 오류"
                equation = rest[8]
                assert equation <= 3, "PNG pCAL 방정식 오류"
                # 교정 범위 x0<x1(139회차 11번).
                x0, x1 = struct.unpack_from(">ii", rest)
                assert x0 < x1, f"PNG pCAL 범위 {x0}..{x1}"
                params = rest[10:].split(b"\0")
                assert len(params) == equation + 2, \
                    "PNG pCAL 매개변수 수 오류"
                for param in params:
                    _png_float(param, "pCAL 매개변수")
            elif kind == b"sCAL":
                assert length >= 4 and chunk[0] in (1, 2), \
                    "PNG sCAL 오류"
                parts = chunk[1:].split(b"\0")
                assert len(parts) == 2, "PNG sCAL 길이 오류"
                for part in parts:
                    assert _png_float(part, "sCAL 값") > 0, \
                        "PNG sCAL 값 오류"
            elif kind == b"cICP":
                # PNG 3판 색공간 청크(131회차). 색 원색·
                # 전송 특성 열거값도 본다(135회차 10번,
                # ITU H.273 허용값).
                assert length == 4, "PNG cICP 길이 오류"
                assert chunk[0] in (0, 1, 4, 5, 6, 7, 8, 9,
                                    10, 11, 12, 22), \
                    f"PNG cICP 색 원색 {chunk[0]}"
                assert chunk[1] in (0, 1, 4, 5, 6, 7, 8, 9,
                                    10, 11, 12, 13, 14, 15,
                                    16, 17, 18), \
                    f"PNG cICP 전송 특성 {chunk[1]}"
                assert chunk[2] == 0 and chunk[3] in (0, 1), \
                    "PNG cICP 값 오류"
            elif kind == b"mDCv":
                # cICP 선행 필수(144회차 11번).
                assert b"cICP" in seen_singletons, \
                    "PNG mDCv에 cICP 없음"
                assert length == 24, "PNG mDCv 길이 오류"
                coords = struct.unpack(">8H", chunk[:16])
                assert all(v <= 50000 for v in coords), \
                    "PNG mDCv 좌표 오류"
                # 원색·백색점 물리 정합성(138회차 12번):
                # 각 점 0<x, 0<y, x+y<=1.0, 네 점 서로 다름.
                points = [(coords[i], coords[i + 1])
                          for i in range(0, 8, 2)]
                assert all(0 < x and 0 < y
                           and x + y <= 50000
                           for x, y in points), \
                    f"PNG mDCv 좌표 {points}"
                assert len(set(points)) == 4, \
                    f"PNG mDCv 중복 점 {points}"
                max_lum, min_lum = struct.unpack(
                    ">II", chunk[16:24])
                assert max_lum > min_lum, "PNG mDCv 휘도 오류"
            elif kind == b"cLLI":
                assert b"cICP" in seen_singletons, \
                    "PNG cLLI에 cICP 없음"
                assert length == 8, "PNG cLLI 길이 오류"
                max_cll, max_fall = struct.unpack(">II", chunk)
                # 프레임 평균이 최대를 넘을 수 없다
                # (138회차 12번).
                assert max_cll > 0 and 0 < max_fall <= max_cll, \
                    f"PNG cLLI 값 {(max_cll, max_fall)}"
            elif kind in singletons:
                pass
            else:
                # 미지 ancillary는 내용 검증을 할 수 없어
                # 거부한다(87회차). 현재 PNG에는 없다.
                raise AssertionError(
                    f"PNG 미지 ancillary 청크 {kind!r}")
            if seen_idat:
                idat_ended = True
        chunk_index += 1
        pos += 12 + length
    assert seen_iend and width and height, "PNG 구조 깨짐"
    if hist_values is not None:
        # 빈도 합이 픽셀 수와 맞아야 한다(141회차 16번).
        assert sum(hist_values) == width * height, \
            f"PNG hIST 합계 {sum(hist_values)} != {width * height}"
    assert pos == len(data), "PNG 뒤에 쓰레기 바이트"
    assert seen_idat, "PNG IDAT 없음"
    if color_type == 3:
        assert plte is not None, "PNG 팔레트(PLTE) 없음"
    if expected_size is not None:
        assert (width, height) == expected_size, \
            ((width, height), expected_size)
    # 불투명 초상·UI 2배본(CHM2X·UI2X)은 알파 채널이
    # 없어도 된다(188-9). 그 밖은 기존대로 알파를 요구한다.
    assert allow_opaque or color_type in (4, 6) \
        or trns is not None, "PNG 알파 없음"
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color_type]
    bits_per_pixel = channels * bit_depth
    filter_bpp = max(1, (bits_per_pixel + 7) // 8)

    def pass_size(pass_width, pass_height):
        if pass_width == 0 or pass_height == 0:
            return 0, 0
        row_bytes = (pass_width * bits_per_pixel + 7) // 8
        return pass_height * (row_bytes + 1), row_bytes

    # Adam7 패스 (x시작, y시작, x간격, y간격).
    passes = [(0, 0, 1, 1)] if interlace == 0 else [
        (0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8),
        (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2),
        (0, 1, 1, 2)]
    pass_dims = []
    expected_raw = 0
    for x0, y0, dx, dy in passes:
        pw = max(0, (width - x0 + dx - 1) // dx) \
            if width > x0 else 0
        ph = max(0, (height - y0 + dy - 1) // dy) \
            if height > y0 else 0
        size, row_bytes = pass_size(pw, ph)
        pass_dims.append((pw, ph, row_bytes))
        expected_raw += size
    inflater = zlib.decompressobj()
    try:
        raw = inflater.decompress(bytes(idat), expected_raw + 1)
    except zlib.error as exc:
        raise AssertionError(f"PNG IDAT 디코딩 실패: {exc}") from exc
    assert len(raw) == expected_raw and inflater.eof \
        and not inflater.unused_data, "PNG 픽셀 크기 불일치"

    def sample(line, pixel, channel):
        """픽셀 샘플 값을 비트깊이 원값으로 읽는다."""
        bit_pos = (pixel * channels + channel) * bit_depth
        byte_pos = bit_pos // 8
        if bit_depth == 8:
            return line[byte_pos]
        if bit_depth == 16:
            return (line[byte_pos] << 8) | line[byte_pos + 1]
        shift = 8 - bit_depth - (bit_pos % 8)
        return (line[byte_pos] >> shift) & ((1 << bit_depth) - 1)

    alpha_max = 0
    alpha_min = 255
    offset = 0
    max_sample = 2 ** bit_depth - 1
    # 8비트 RGBA/회색+알파는 알파 바이트 슬라이스로
    # 한 번에 본다(132회차). 픽셀마다 sample()을 부르는
    # 루프가 상한 크기에서 지배적이었다.
    alpha_slice = None
    if bit_depth == 8 and color_type == 6:
        alpha_slice = slice(3, None, 4)
    elif bit_depth == 8 and color_type == 4:
        alpha_slice = slice(1, None, 2)
    for pw, ph, row_bytes in pass_dims:
        if pw == 0 or ph == 0:
            continue
        prev = bytearray(row_bytes)
        for _y in range(ph):
            ftype = raw[offset]
            line = bytearray(
                raw[offset + 1:offset + 1 + row_bytes])
            offset += row_bytes + 1
            assert ftype <= 4, f"PNG 필터 {ftype}"
            if ftype == 2:
                # Up 필터는 바이트별 덧셈이라 SWAR로 한 번에.
                if row_bytes:
                    mask = int.from_bytes(
                        b"\x7f" * row_bytes, "little")
                    high = int.from_bytes(
                        b"\x80" * row_bytes, "little")
                    a = int.from_bytes(line, "little")
                    b = int.from_bytes(prev, "little")
                    line = bytearray((
                        ((a & mask) + (b & mask))
                        ^ ((a ^ b) & high)).to_bytes(
                            row_bytes, "little"))
            elif ftype:
                for i in range(row_bytes):
                    left = line[i - filter_bpp] \
                        if i >= filter_bpp else 0
                    up = prev[i]
                    up_left = prev[i - filter_bpp] \
                        if i >= filter_bpp else 0
                    if ftype == 1:
                        line[i] = (line[i] + left) & 0xFF
                    elif ftype == 3:
                        line[i] = (line[i]
                                   + (left + up) // 2) & 0xFF
                    else:
                        pa = abs(up - up_left)
                        pb = abs(left - up_left)
                        pc = abs(left + up - 2 * up_left)
                        pred = left if pa <= pb \
                            and pa <= pc else \
                            up if pb <= pc else up_left
                        line[i] = (line[i] + pred) & 0xFF
            if alpha_slice is not None:
                alphas = line[alpha_slice]
                if alphas:
                    alpha_max = max(alpha_max, max(alphas))
                    alpha_min = min(alpha_min, min(alphas))
            elif bit_depth == 8 and color_type == 3:
                assert not line or max(line) < len(plte) // 3, \
                    "PNG 팔레트 인덱스 범위 밖"
                for index in set(line):
                    alpha = trns[index] \
                        if trns and index < len(trns) else 255
                    alpha_max = max(alpha_max, alpha)
                    alpha_min = min(alpha_min, alpha)
            else:
                for pixel in range(pw):
                    if color_type == 6:
                        alpha = sample(line, pixel, 3) * 255 \
                            // max_sample
                    elif color_type == 4:
                        alpha = sample(line, pixel, 1) * 255 \
                            // max_sample
                    elif color_type == 3:
                        index = sample(line, pixel, 0)
                        assert index < len(plte) // 3, \
                            "PNG 팔레트 인덱스 범위 밖"
                        alpha = trns[index] \
                            if trns and index < len(trns) \
                            else 255
                    elif color_type == 0:
                        # tRNS 없는 불투명 그레이(188-9).
                        transparent = struct.unpack(
                            ">H", trns)[0] if trns else None
                        alpha = 0 if sample(line, pixel, 0) \
                            == transparent else 255
                    else:
                        transparent = struct.unpack(
                            ">HHH", trns) if trns else None
                        alpha = 0 if tuple(
                            sample(line, pixel, c)
                            for c in range(3)) == transparent \
                            else 255
                    alpha_max = max(alpha_max, alpha)
                    alpha_min = min(alpha_min, alpha)
            prev = line
    assert alpha_max > 0, "PNG 전부 투명"
    if require_transparent:
        assert alpha_min < 255, "PNG 투명 픽셀 없음"
    return width, height


def _gif_lzw_decode(payload, min_code, expected_pixels):
    """GIF LZW를 실제로 디코딩해 픽셀 수를 검증한다.

    서브블록만 건너뛰면 깨진 LZW가 통과한다(101회차).
    """
    clear = 1 << min_code
    eoi = clear + 1
    bit_pos = 0
    total_bits = len(payload) * 8

    def read_code(size):
        nonlocal bit_pos
        if bit_pos + size > total_bits:
            return None
        value = 0
        for i in range(size):
            byte = payload[(bit_pos + i) // 8]
            value |= ((byte >> ((bit_pos + i) % 8)) & 1) << i
        bit_pos += size
        return value

    table = None
    code_size = min_code + 1
    previous = None
    pixels = 0
    while True:
        code = read_code(code_size)
        assert code is not None, "GIF LZW 잘림"
        if code == clear:
            table = [[i] for i in range(clear)] + [[], []]
            code_size = min_code + 1
            previous = None
            continue
        assert table is not None, "GIF LZW 클리어 코드 없음"
        if code == eoi:
            break
        if previous is None:
            assert code < clear, "GIF LZW 첫 코드 오류"
            entry = table[code]
            pixels += len(entry)
            previous = entry
            continue
        if code < len(table) and table[code]:
            entry = table[code]
        elif code == len(table):
            entry = previous + [previous[0]]
        else:
            raise AssertionError(f"GIF LZW 코드 범위 밖 {code}")
        pixels += len(entry)
        assert pixels <= expected_pixels, "GIF LZW 픽셀 초과"
        if len(table) < 4096:
            table.append(previous + [entry[0]])
            if len(table) == (1 << code_size) \
                    and code_size < 12:
                code_size += 1
        previous = entry
    assert pixels == expected_pixels, \
        f"GIF LZW 픽셀 수 {pixels} != {expected_pixels}"


def gif_frames(data: bytes, allow_87a_extensions=False):
    """GIF 논리 화면 크기와 이미지 디스크립터 목록을 읽는다.

    헤더·논리 화면·전역 색상표·확장/이미지 블록·트레일러를
    끝까지 파싱하고 LZW 픽셀까지 디코딩한다(90·93·101·
    103·107회차). 반환: ((너비, 높이),
    [(left, top, 너비, 높이), ...]).
    """
    assert len(data) >= 14 and data[:6] in (
        b"GIF87a", b"GIF89a"), "GIF 아님"
    width, height = struct.unpack_from("<HH", data, 6)
    # 논리 화면 상한(130회차). 현재 GIF 최대 800x540이다.
    assert 0 < width <= 4096 and 0 < height <= 4096 \
        and width * height <= 8_000_000, (width, height)
    packed = data[10]
    background = data[11]
    aspect = data[12]
    # 배경색 인덱스는 전역 색상표 안, 종횡비는 규격
    # 범위(0 또는 1~255 중 실제 비율값)여야 한다.
    # 현재 GIF는 전부 배경 인덱스가 표 안·종횡비 0이다
    # (107회차).
    if packed & 0x80:
        assert background < 2 ** ((packed & 0x07) + 1), \
            "GIF 배경색 인덱스 범위 밖"
    else:
        assert background == 0, "GIF 배경색 인덱스 오류"
    assert aspect == 0 or 1 <= aspect <= 255
    pos = 13
    if packed & 0x80:
        pos += 3 * (2 ** ((packed & 0x07) + 1))
        assert pos <= len(data), "GIF 전역 색상표 잘림"
    frames = []
    is_89a = data[:6] == b"GIF89a"
    pending_gce = False

    def sub_block_data(pos):
        chunks = []
        while True:
            assert pos < len(data), "GIF 서브블록 잘림"
            size = data[pos]
            pos += 1
            if size == 0:
                return b"".join(chunks), pos
            assert pos + size <= len(data), "GIF 서브블록 잘림"
            chunks.append(data[pos:pos + size])
            pos += size

    while pos < len(data):
        marker = data[pos]
        pos += 1
        if marker == 0x3B:  # 트레일러
            assert pos == len(data), "GIF 뒤 쓰레기 바이트"
            assert frames, "GIF 이미지 없음"
            # 적용 대상 없는 GCE가 마지막에 남으면 거부
            # (141회차 12번).
            assert not pending_gce, "GIF 마지막 이미지 뒤 GCE"
            return (width, height), frames
        if marker == 0x21:  # 확장
            # 확장 블록은 GIF89a 전용이다(138회차 13번).
            # 단 원본 Dialog/Map/Region/Room/D1Region
            # 묶음은 헤더만 87a이고 확장이 실제로 있어
            # 그 묶음만 예외다(현재 pak 전수).
            assert is_89a or allow_87a_extensions, \
                "GIF87a에 89a 확장 블록"
            assert pos < len(data), "GIF 확장 잘림"
            label = data[pos]
            pos += 1
            # 라벨별 구조를 검증한다(103회차). 미지 라벨은
            # 디코더마다 처리가 갈려 거부한다.
            if label == 0xF9:  # 그래픽 제어
                # 이중 GCE 거부(141회차 12번).
                assert not pending_gce, "GIF 이중 GCE"
                pending_gce = True
                assert pos < len(data) and data[pos] == 4, \
                    "GIF GCE 크기 오류"
                assert pos + 6 <= len(data), "GIF GCE 잘림"
                gce_packed = data[pos + 1]
                assert gce_packed & 0xE0 == 0, \
                    "GIF GCE 예약 비트"
                assert (gce_packed >> 2) & 0x07 <= 3, \
                    "GIF GCE disposal 범위 밖"
                if gce_packed & 0x01:
                    # 투명 인덱스는 색상표 범위 안이어야
                    # 한다(전역 표가 있을 때).
                    if packed & 0x80:
                        assert data[pos + 4] < 2 ** (
                            (packed & 0x07) + 1), \
                            "GIF 투명 인덱스 범위 밖"
                assert data[pos + 5] == 0, "GIF GCE 종료 오류"
                pos += 6
            elif label == 0xFF:  # 애플리케이션
                assert pos < len(data) and data[pos] == 11, \
                    "GIF 애플리케이션 확장 크기 오류"
                assert pos + 12 <= len(data), \
                    "GIF 애플리케이션 확장 잘림"
                # 식별자 8+인증 코드 3은 인쇄 가능 ASCII
                # (143회차 14번).
                assert all(32 <= c <= 126
                           for c in data[pos + 1:pos + 12]), \
                    "GIF 애플리케이션 식별자 비ASCII"
                pos += 12
                _payload, pos = sub_block_data(pos)
            elif label == 0x01:  # 플레인 텍스트
                pending_gce = False
                assert pos < len(data) and data[pos] == 12, \
                    "GIF 플레인 텍스트 크기 오류"
                assert pos + 13 <= len(data), \
                    "GIF 플레인 텍스트 잘림"
                pos += 13
                _payload, pos = sub_block_data(pos)
            elif label == 0xFE:  # 주석
                _payload, pos = sub_block_data(pos)
                # 주석은 ASCII 텍스트다. 제어문자가 든
                # 주석은 디코더마다 처리가 갈린다
                # (172회차 14번). 현재 BNR/4001 주석은
                # ASCII 문구다.
                assert all(c in (9, 10, 13)
                           or 32 <= c <= 126
                           for c in _payload), \
                    "GIF 주석 제어문자"
            else:
                raise AssertionError(
                    f"GIF 미지 확장 라벨 {label:#x}")
        elif marker == 0x2C:  # 이미지 디스크립터
            pending_gce = False
            assert pos + 9 <= len(data), "GIF 디스크립터 잘림"
            left, top, frame_w, frame_h = struct.unpack_from(
                "<HHHH", data, pos)
            frame_packed = data[pos + 8]
            pos += 9
            # 예약 비트(0x18)는 0이어야 한다(107회차).
            assert frame_packed & 0x18 == 0, \
                "GIF 디스크립터 예약 비트"
            assert frame_w > 0 and frame_h > 0, (frame_w, frame_h)
            assert left + frame_w <= width \
                and top + frame_h <= height, \
                (left, top, frame_w, frame_h, width, height)
            frames.append((left, top, frame_w, frame_h))
            # 전역·지역 색상표가 둘 다 없으면 색을 정할 수
            # 없다(126회차).
            assert packed & 0x80 or frame_packed & 0x80, \
                "GIF 색상표 없음"
            if frame_packed & 0x80:
                pos += 3 * (2 ** ((frame_packed & 0x07) + 1))
                assert pos <= len(data), "GIF 지역 색상표 잘림"
            assert pos < len(data), "GIF LZW 잘림"
            min_code = data[pos]
            assert 2 <= min_code <= 8, "GIF LZW 최소 코드 오류"
            payload, pos = sub_block_data(pos + 1)
            _gif_lzw_decode(payload, min_code,
                            frame_w * frame_h)
        else:
            raise AssertionError(f"GIF 블록 마커 {marker:#x}")
    raise AssertionError("GIF 트레일러 없음")


def validate_gif(data: bytes, expected_size=None,
                 full_frame=False,
                 allow_87a_extensions=False):
    size, frames = gif_frames(
        data, allow_87a_extensions=allow_87a_extensions)
    if expected_size is not None:
        assert size == expected_size, (size, expected_size)
    if full_frame:
        # 논리 화면 크기만 보고 부분 영역 디스크립터를
        # 통과시키지 않는다(90회차).
        assert frames == [(0, 0, size[0], size[1])], frames
    return size



def validate_bmp(data: bytes, name: str):
    """BMP 헤더와 픽셀 데이터 범위를 검증한다(98회차).

    팔레트 예약 바이트·행 패딩·팔레트와 픽셀 사이 간격·
    후행 바이트·biClrImportant·픽셀/미터까지 본다
    (122·126·128·129회차). 현재 BMP 17장은 전부 8bpp,
    간격 0, 후행은 0 또는 2바이트(0)뿐이다.
    134~145회차: 치수 상한, top-down+BI_BITFIELDS,
    마스크 겹침·비연속, 24bpp 선택 팔레트·
    colorsImportant, V4/V5 CSType·프로필 범위.
    """
    assert len(data) >= 54 and data[:2] == b"BM", \
        f"BMP 아님: {name}"
    # 파일 크기 필드는 원본 scrollButton.bmp처럼 실제와
    # 다를 수 있어 강제하지 않는다.
    data_offset = struct.unpack_from("<I", data, 10)[0]
    dib_size = struct.unpack_from("<I", data, 14)[0]
    assert dib_size >= 40, (name, dib_size)
    width, height, planes, bpp, compression = \
        struct.unpack_from("<iiHHI", data, 18)
    assert width > 0 and height != 0 and planes == 1, \
        (name, width, height, planes)
    # 치수 상한(139회차 10번). 앱 uiImage 4096 상한과
    # PNG·GIF 800만 픽셀 상한에 맞춘다.
    assert width <= 4096 and abs(height) <= 4096 \
        and width * abs(height) <= 8_000_000, \
        (name, width, height)
    assert bpp in (1, 4, 8, 16, 24, 32), (name, bpp)
    assert compression in (0, 3), (name, compression)
    if compression == 3:
        # BI_BITFIELDS는 16/32bpp, top-down 불가
        # (143회차 11번).
        assert bpp in (16, 32), (name, bpp, compression)
        assert height > 0, (name, height, compression)
    assert 14 + dib_size <= data_offset < len(data), \
        (name, data_offset)
    ppm_x, ppm_y, colors_used, colors_important = \
        struct.unpack_from("<iiII", data, 38)
    assert ppm_x >= 0 and ppm_y >= 0, (name, ppm_x, ppm_y)
    if bpp <= 8:
        assert colors_used <= 2 ** bpp, (name, colors_used)
        palette_count = colors_used or 2 ** bpp
    else:
        # 24bpp 등 선택 팔레트 허용(138회차 14번).
        assert colors_used <= 256, (name, colors_used)
        palette_count = colors_used
    # colorsImportant는 팔레트 항목 수를 넘을 수 없고
    # 팔레트 없으면 0이어야 한다(142회차 13번).
    assert colors_important <= palette_count, \
        (name, colors_important, palette_count)
    palette_start = 14 + dib_size
    # BI_BITFIELDS(dib 40)면 마스크 12바이트가 팔레트 앞.
    if compression == 3 and dib_size == 40:
        palette_start += 12
    if compression == 3:
        # 마스크 값 검증(136·144회차): 0 아님, 연속 비트,
        # 서로 겹치지 않음, bpp 안에 듦. dib>=52면
        # 헤더 안(@54), dib 40이면 헤더 뒤(@54)라 같은
        # 위치다. 알파 마스크(dib>=56)는 있으면 같은 검사.
        mask_count = 4 if dib_size >= 56 else 3
        assert 54 + mask_count * 4 <= len(data), name
        masks = struct.unpack_from(
            f"<{mask_count}I", data, 54)
        seen_bits = 0
        for index, mask in enumerate(masks):
            if index == 3 and mask == 0:
                continue
            assert mask, (name, masks)
            assert mask >> bpp == 0, (name, masks, bpp)
            shifted = mask >> ((mask & -mask).bit_length() - 1)
            assert shifted & (shifted + 1) == 0, \
                (name, masks)
            assert not seen_bits & mask, (name, masks)
            seen_bits |= mask
    # V4/V5 색공간 필드(138·144회차).
    if dib_size >= 108:
        cs_type = data[70:74]
        assert cs_type in (b"sRGB", b"Win ", b"LINK",
                           b"MBED", b"\0\0\0\0"), \
            (name, cs_type)
    if dib_size >= 124:
        intent = struct.unpack_from("<I", data, 118)[0]
        assert intent in (1, 2, 3, 4), (name, intent)
        profile_offset, profile_size = \
            struct.unpack_from("<II", data, 126)
        if profile_size == 0:
            assert profile_offset == 0, \
                (name, profile_offset, profile_size)
        else:
            # 프로필은 LINK/MBED에서만, DIB 시작 기준
            # 오프셋이 파일 안이어야 한다.
            assert data[70:74] in (b"LINK", b"MBED"), \
                (name, data[70:74])
            assert profile_offset >= dib_size \
                and 14 + profile_offset + profile_size \
                <= len(data), \
                (name, profile_offset, profile_size)
    assert data_offset == palette_start + palette_count * 4, \
        (name, data_offset, palette_start, palette_count)
    for index in range(palette_count):
        assert data[palette_start + index * 4 + 3] == 0, \
            f"BMP 팔레트 예약 바이트 비0: {name}"
    row_bytes = ((bpp * width + 31) // 32) * 4
    pixel_bytes = (bpp * width + 7) // 8
    assert data_offset + row_bytes * abs(height) <= len(data), \
        f"BMP 픽셀 데이터 잘림: {name}"
    for row in range(abs(height)):
        start = data_offset + row * row_bytes + pixel_bytes
        assert not any(data[start:start + row_bytes
                            - pixel_bytes]), \
            f"BMP 행 패딩 비0: {name}"
    trailing = data[data_offset + row_bytes * abs(height):]
    assert len(trailing) <= 2 and not any(trailing), \
        f"BMP 후행 바이트 {len(trailing)}: {name}"


_MP3_BITRATES = {
    ("1", 1): [32, 64, 96, 128, 160, 192, 224, 256, 288,
               320, 352, 384, 416, 448],
    ("1", 2): [32, 48, 56, 64, 80, 96, 112, 128, 160, 192,
               224, 256, 320, 384],
    ("1", 3): [32, 40, 48, 56, 64, 80, 96, 112, 128, 160,
               192, 224, 256, 320],
    ("2", 1): [32, 48, 56, 64, 80, 96, 112, 128, 144, 160,
               176, 192, 224, 256],
    ("2", 2): [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112,
               128, 144, 160],
    ("2", 3): [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112,
               128, 144, 160],
}
_MP3_RATES = {"1": [44100, 48000, 32000],
              "2": [22050, 24000, 16000],
              "2.5": [11025, 12000, 8000]}


def _validate_id3v2(data, name):
    """ID3v2 헤더·플래그·프레임·푸터를 검증하고 본문 끝 반환.

    141회차 13번(플래그), 143회차 10번(태그 내부),
    145회차 10번(푸터 3DI).
    """
    assert len(data) >= 10 and data[3] in (2, 3, 4), name
    version = data[3]
    assert data[4] == 0, f"MP3 ID3 부버전: {name}"
    flags = data[5]
    allowed_flags = {2: 0xC0, 3: 0xE0, 4: 0xF0}[version]
    assert not flags & ~allowed_flags, \
        f"MP3 ID3 예약 플래그 {flags:#x}: {name}"
    size_bytes = data[6:10]
    assert all(b < 0x80 for b in size_bytes), name
    tag_size = ((size_bytes[0] << 21)
                | (size_bytes[1] << 14)
                | (size_bytes[2] << 7) | size_bytes[3])
    body_start = 10
    body_end = 10 + tag_size
    assert body_end <= len(data), name
    pos = body_start
    # 확장 헤더 플래그가 서면 실제 확장 헤더가 있어야 한다.
    if flags & 0x40 and version >= 3:
        if version == 3:
            assert pos + 4 <= body_end, name
            ext_size = struct.unpack_from(">I", data, pos)[0]
            assert ext_size in (6, 10) \
                and pos + 4 + ext_size <= body_end, \
                f"MP3 ID3 확장 헤더: {name}"
            pos += 4 + ext_size
        else:
            assert pos + 4 <= body_end, name
            ext_bytes = data[pos:pos + 4]
            assert all(b < 0x80 for b in ext_bytes), name
            ext_size = ((ext_bytes[0] << 21)
                        | (ext_bytes[1] << 14)
                        | (ext_bytes[2] << 7) | ext_bytes[3])
            assert ext_size >= 6 \
                and pos + ext_size <= body_end, \
                f"MP3 ID3 확장 헤더: {name}"
            pos += ext_size
    tsse = None
    # 프레임 영역 파싱. 0 패딩은 끝까지 허용한다.
    while pos < body_end:
        if not any(data[pos:body_end]):
            pos = body_end
            break
        if version == 2:
            assert pos + 6 <= body_end, name
            frame_id = data[pos:pos + 3]
            assert all(65 <= c <= 90 or 48 <= c <= 57
                       for c in frame_id), \
                f"MP3 ID3 프레임 ID {frame_id!r}: {name}"
            frame_size = (data[pos + 3] << 16) \
                | (data[pos + 4] << 8) | data[pos + 5]
            header_size = 6
        else:
            assert pos + 10 <= body_end, name
            frame_id = data[pos:pos + 4]
            assert all(65 <= c <= 90 or 48 <= c <= 57
                       for c in frame_id), \
                f"MP3 ID3 프레임 ID {frame_id!r}: {name}"
            if version == 4:
                size_field = data[pos + 4:pos + 8]
                assert all(b < 0x80 for b in size_field), name
                frame_size = ((size_field[0] << 21)
                              | (size_field[1] << 14)
                              | (size_field[2] << 7)
                              | size_field[3])
            else:
                frame_size = struct.unpack_from(
                    ">I", data, pos + 4)[0]
            flag_a, flag_b = data[pos + 8], data[pos + 9]
            if version == 3:
                assert not flag_a & 0x1F \
                    and not flag_b & 0x1F, \
                    f"MP3 ID3 프레임 플래그: {name}"
            else:
                assert not flag_a & 0x8F \
                    and not flag_b & 0xB0, \
                    f"MP3 ID3 프레임 플래그: {name}"
            header_size = 10
        assert pos + header_size + frame_size <= body_end, \
            f"MP3 ID3 프레임 잘림 {frame_id!r}: {name}"
        if frame_id == b"TSSE":
            body = data[pos + header_size:
                        pos + header_size + frame_size]
            # 인코딩 바이트 3(UTF-8) + 문자열(199-15).
            assert body[:1] == b"\x03", \
                f"MP3 TSSE 인코딩: {name}"
            try:
                tsse = body[1:].rstrip(b"\0").decode("utf-8")
            except UnicodeDecodeError as exc:
                raise AssertionError(
                    f"MP3 TSSE UTF-8 오류: {name}") from exc
        pos += header_size + frame_size
    assert pos == body_end, name
    if version == 4 and flags & 0x10:
        # 푸터는 헤더 복사본(식별자만 3DI)이어야 한다.
        footer = data[body_end:body_end + 10]
        assert len(footer) == 10 and footer[:3] == b"3DI" \
            and footer[3:] == data[3:10], \
            f"MP3 ID3 푸터 오류: {name}"
        return body_end + 10, tsse
    return body_end, tsse


def _validate_ape_tag(data, start, end, name):
    """APE 태그 항목 영역을 파싱한다(144회차 12번).

    start~end는 헤더(있으면)+항목+푸터 전체다.
    """
    assert end - start >= 32, name
    footer = data[end - 32:end]
    assert footer[:8] == b"APETAGEX", name
    version, tag_size, item_count, flags = \
        struct.unpack_from("<IIII", footer, 8)
    assert version in (1000, 2000), \
        f"MP3 APE 버전 {version}: {name}"
    assert not any(footer[24:32]), f"MP3 APE 예약 필드: {name}"
    # 플래그: 헤더 있음/푸터 없음/이것이 헤더/읽기전용·
    # 태그 종류 하위 비트만 허용한다.
    assert not flags & ~0xE0000007, \
        f"MP3 APE 플래그 {flags:#x}: {name}"
    assert not flags & (1 << 30), \
        f"MP3 APE 푸터 없음 플래그: {name}"
    assert not flags & (1 << 29), \
        f"MP3 APE 푸터가 헤더로 표시됨: {name}"
    has_header = bool(flags & (1 << 31))
    assert tag_size == end - start - (32 if has_header else 0), \
        f"MP3 APE 크기: {name}"
    pos = start
    if has_header:
        header = data[start:start + 32]
        assert header[:8] == b"APETAGEX", name
        h_version, h_size, h_count, h_flags = \
            struct.unpack_from("<IIII", header, 8)
        assert (h_version, h_size, h_count) == \
            (version, tag_size, item_count), \
            f"MP3 APE 헤더 불일치: {name}"
        assert h_flags == flags | (1 << 29), \
            f"MP3 APE 헤더 플래그: {name}"
        assert not any(header[24:32]), name
        pos += 32
    items_end = end - 32
    seen_keys = set()
    for _ in range(item_count):
        assert pos + 8 <= items_end, name
        value_size, item_flags = struct.unpack_from(
            "<II", data, pos)
        pos += 8
        # 항목 플래그: 읽기전용(0), 종류(1-2), 이것이
        # 헤더/푸터 비트는 항목에 오면 안 된다.
        assert not item_flags & ~0x7, \
            f"MP3 APE 항목 플래그 {item_flags:#x}: {name}"
        nul = data.find(b"\0", pos, items_end)
        assert nul > pos, f"MP3 APE 항목 키 없음: {name}"
        key = data[pos:nul]
        assert 2 <= len(key) <= 255 and all(
            32 <= c <= 126 for c in key), \
            f"MP3 APE 항목 키 {key!r}: {name}"
        # 다른 태그 형식과 혼동되는 금지 키(177회차
        # 11번)와 대소문자만 다른 중복 키를 거부한다.
        assert key.lower() not in (
            b"id3", b"tag", b"oggs", b"mp+"), \
            f"MP3 APE 금지 키 {key!r}: {name}"
        assert key.lower() not in seen_keys, \
            f"MP3 APE 항목 키 중복 {key!r}: {name}"
        seen_keys.add(key.lower())
        pos = nul + 1
        assert pos + value_size <= items_end, \
            f"MP3 APE 항목 값 잘림: {name}"
        # 항목 종류: 0 텍스트, 1 바이너리, 2 외부 링크.
        # 3은 예약이다. 텍스트 값은 UTF-8이어야 한다
        # (172회차 13번).
        item_type = (item_flags >> 1) & 0x3
        assert item_type in (0, 1, 2), \
            f"MP3 APE 항목 종류 {item_type}: {name}"
        if item_type == 0:
            try:
                data[pos:pos + value_size].decode("utf-8")
            except UnicodeDecodeError as exc:
                raise AssertionError(
                    f"MP3 APE 텍스트 값 UTF-8 오류: {name}"
                ) from exc
        pos += value_size
    assert pos == items_end, \
        f"MP3 APE 항목 영역 쓰레기: {name}"


def validate_mp3(data: bytes, name: str):
    """MPEG 오디오 프레임을 끝까지 걷는다(98회차).

    프레임 간 버전·레이어·샘플레이트(134회차 12번),
    채널 모드(142회차 14번), copyright·original·
    private 비트(143회차 9번) 일관성도 본다.
    비트레이트 변경(VBR)은 허용한다.
    """
    pos = 0
    tsse = None
    if data[:3] == b"ID3":
        pos, tsse = _validate_id3v2(data, name)
    # BGM 인코더 표기 고정(199-15). 원본 곡은
    # Lavf62.12.102, 04번 수정본과 커스텀 07·08번은
    # Lavf63.16.100이다.
    if name.startswith("MIDI/") and name.endswith(".mp3"):
        # 04번은 원본 추출본 Lavf62.12.102와 수정본
        # Lavf63.16.100 둘 다 알려진 표기다.
        allowed_tsse = (
            {"Lavf62.12.102", "Lavf63.16.100"}
            if name in ("MIDI/04.mp3", "MIDI/07.mp3",
                        "MIDI/08.mp3")
            else {"Lavf62.12.102"})
        assert tsse in allowed_tsse, \
            f"MP3 TSSE 불일치 {tsse!r}: {name}"
    end = len(data)
    # APEv2·ID3v1 확장 태그를 건너뛴다(122회차). 태그가
    # 겹쳐 붙을 수 있어 반복해서 벗긴다.
    while True:
        if end - pos > 128 \
                and data[end - 128:end - 125] == b"TAG":
            end -= 128
            # ID3v1 확장 블록(TAG+ 227바이트).
            if end - pos >= 227 \
                    and data[end - 227:end - 223] == b"TAG+":
                end -= 227
            continue
        if end - pos >= 32 \
                and data[end - 32:end - 24] == b"APETAGEX":
            tag_size = struct.unpack_from(
                "<I", data, end - 32 + 12)[0]
            flags = struct.unpack_from(
                "<I", data, end - 32 + 20)[0]
            # tag_size는 푸터 포함, 헤더 제외 크기다.
            total = tag_size + (32 if flags >> 31 else 0)
            assert 32 <= tag_size and total <= end - pos, \
                f"MP3 APE 태그 크기 오류: {name}"
            _validate_ape_tag(data, end - total, end, name)
            end -= total
            continue
        break
    frames = 0
    duration = 0.0
    stream_params = None
    frame_start = pos
    while pos < end:
        assert pos + 4 <= end, f"MP3 프레임 헤더 잘림: {name}"
        header = struct.unpack_from(">I", data, pos)[0]
        assert header >> 21 == 0x7FF, \
            f"MP3 프레임 동기 없음 @{pos}: {name}"
        version_bits = (header >> 19) & 0x3
        assert version_bits != 1, name
        version = {3: "1", 2: "2", 0: "2.5"}[version_bits]
        layer_bits = (header >> 17) & 0x3
        assert layer_bits != 0, name
        layer = 4 - layer_bits
        bitrate_index = (header >> 12) & 0xF
        assert 1 <= bitrate_index <= 14, name
        rate_index = (header >> 10) & 0x3
        assert rate_index < 3, name
        padding = (header >> 9) & 0x1
        group = "1" if version == "1" else "2"
        bitrate = _MP3_BITRATES[(group, layer)][
            bitrate_index - 1] * 1000
        rate = _MP3_RATES[version][rate_index]
        # 채널 모드·private·copyright·original 포함
        # 스트림 파라미터 일관성.
        params = (version, layer, rate,
                  (header >> 6) & 0x3,   # 채널 모드
                  (header >> 8) & 0x1,   # private
                  (header >> 3) & 0x1,   # copyright
                  (header >> 2) & 0x1)   # original
        if stream_params is None:
            stream_params = params
        elif frames == 1 and stream_params[:4] == params[:4] \
                and (b"Xing" in data[frame_start:pos]
                     or b"Info" in data[frame_start:pos]):
            # Xing/Info 첫 프레임은 현재 MP3 7곡 전부
            # original 비트만 뒤 프레임과 다르다. 그
            # 프레임에 한해 메타 비트 기준을 다시 잡는다.
            stream_params = params
        else:
            assert params == stream_params, \
                f"MP3 프레임 파라미터 변경 @{pos}: {name}"
        if layer == 1:
            frame_size = (12 * bitrate // rate + padding) * 4
        elif layer == 3 and version != "1":
            frame_size = 72 * bitrate // rate + padding
        else:
            frame_size = 144 * bitrate // rate + padding
        assert frame_size >= 4 and pos + frame_size <= end, \
            f"MP3 프레임 잘림 @{pos}: {name}"
        if frames == 0:
            frame_start = pos
        samples = (384 if layer == 1 else
                   576 if layer == 3 and version != "1"
                   else 1152)
        duration += samples / rate
        pos += frame_size
        frames += 1
    assert frames > 0 and pos == end, name
    return duration


def mp3_duration(data: bytes, name: str) -> float:
    """MP3 검증과 함께 프레임 길이 합(초)을 돌려준다."""
    return validate_mp3(data, name)


def validate_snd_wav(data: bytes, name: str):
    """SND(WAV) fmt 필드와 청크 순회를 검증한다.

    fact가 fmt보다 앞선 파일도 받아들이고(99회차), 마지막
    패딩이 빠진 홀수 청크도 허용하며(109회차), 후행
    쓰레기는 거부한다(98·103·104회차). RF64/ds64(128회차),
    cue/smpl 위치(125회차), MS ADPCM 계수표·블록 헤더
    (129회차)까지 본다.
    134~145회차: 보조 청크 정확한 크기, cue/smpl 필드와
    중복, LIST/INFO·adtl, slnt, bext, ds64 chunk table,
    IMA ADPCM fmt, EXTENSIBLE GUID 꼬리.
    """
    assert len(data) >= 44 and data[8:12] == b"WAVE" \
        and data[:4] in (b"RIFF", b"RF64"), \
        f"SND WAV 아님: {name}"
    riff_size = struct.unpack_from("<I", data, 4)[0]
    ds64_data_size = None
    ds64_samples = None
    if data[:4] == b"RF64":
        assert riff_size == 0xFFFFFFFF, name
        assert data[12:16] == b"ds64", name
        ds64_size = struct.unpack_from("<I", data, 16)[0]
        assert ds64_size >= 28 and 20 + ds64_size <= len(data), \
            name
        ds64_riff, ds64_data_size, ds64_samples = \
            struct.unpack_from("<QQQ", data, 20)
        assert ds64_riff + 8 in (len(data), len(data) + 1), name
        # chunk table 길이 정합성(140회차 16번).
        table_length = struct.unpack_from("<I", data, 44)[0]
        assert ds64_size == 28 + 12 * table_length, \
            f"SND ds64 chunk table 크기: {name}"
        for index in range(table_length):
            entry = 48 + index * 12
            assert all(32 <= c <= 126
                       for c in data[entry:entry + 4]), name
    else:
        assert riff_size + 8 in (len(data), len(data) + 1), name
    chunks = []
    pos = 12
    while pos + 8 <= len(data):
        chunk = data[pos:pos + 4]
        size = struct.unpack_from("<I", data, pos + 4)[0]
        body = pos + 8
        if chunk == b"data" and size == 0xFFFFFFFF \
                and ds64_data_size is not None:
            size = ds64_data_size
        assert body + size <= len(data) + 1, name
        chunks.append((chunk, body, size))
        pos = body + size + (size & 1)
    assert pos in (len(data), len(data) + 1), \
        f"SND 후행 쓰레기: {name}"
    # 중복 청크 거부(cue/smpl 포함, 142회차 10번).
    # LIST는 INFO와 adtl이 함께 있는 구성이 허용되므로
    # (177회차 10번) 종류별 중복만 아래에서 본다.
    for singleton in (b"fmt ", b"fact", b"data", b"cue ",
                      b"smpl", b"ds64", b"bext", b"slnt",
                      b"inst"):
        assert sum(1 for chunk, _, _ in chunks
                   if chunk == singleton) <= 1, \
            f"SND {singleton!r} 청크 중복: {name}"
    list_types = [data[body:body + 4]
                  for chunk, body, size in chunks
                  if chunk == b"LIST" and size >= 4]
    assert len(list_types) == len(set(list_types)), \
        f"SND LIST 종류 중복 {list_types}: {name}"
    fmt = None
    fmt_body = fmt_size = None
    data_body = data_size = None
    for chunk, body, size in chunks:
        if chunk == b"fmt ":
            assert size >= 16, name
            fmt = struct.unpack_from("<HHIIHH", data, body)
            fmt_body, fmt_size = body, size
            code, channels, rate, byte_rate, block_align, \
                bits = fmt
            assert code in (1, 2, 3, 6, 7, 0x11, 0xFFFE), \
                f"SND 형식 코드 {code}: {name}"
            assert channels in (1, 2), f"SND 채널: {name}"
            assert 8000 <= rate <= 192000, \
                f"SND 샘플레이트: {name}"
            # cbSize 정합성. PCM fmt 18(cbSize 0)도 표준.
            if size > 16:
                assert size >= 18 and struct.unpack_from(
                    "<H", data, body + 16)[0] == size - 18, \
                    f"SND fmt cbSize: {name}"
            if code in (1, 3, 6, 7):
                expected_bits = {1: (8, 16, 24, 32),
                                 3: (32, 64),
                                 6: (8,), 7: (8,)}[code]
                assert bits in expected_bits, \
                    f"SND 비트: {name}"
                assert block_align == channels * bits // 8, \
                    f"SND blockAlign: {name}"
                assert byte_rate == rate * block_align, \
                    f"SND byteRate: {name}"
            elif code == 0x11:
                # IMA ADPCM fmt 필드(143회차 13번).
                assert bits == 4, f"SND ADPCM 비트: {name}"
                assert size >= 20, f"SND IMA fmt 크기: {name}"
                assert block_align >= channels * 4 \
                    and block_align % (channels * 4) == 0, \
                    f"SND IMA blockAlign: {name}"
                samples_per_block = struct.unpack_from(
                    "<H", data, body + 18)[0]
                expected_spb = ((block_align
                                 - 4 * channels) * 8) \
                    // (bits * channels) + 1
                assert samples_per_block == expected_spb, \
                    (name, samples_per_block, expected_spb)
                expected_rate = rate * block_align \
                    // samples_per_block
                assert abs(byte_rate - expected_rate) <= 1, \
                    (name, byte_rate, expected_rate)
            elif code == 2:
                assert bits == 4, f"SND ADPCM 비트: {name}"
                assert block_align >= channels * 4, name
            elif code == 0xFFFE:
                assert size >= 40, name
                sub = struct.unpack_from(
                    "<H", data, body + 24)[0]
                assert sub in (1, 2, 3, 6, 7, 0x11), \
                    f"SND extensible SubFormat: {name}"
                # GUID 꼬리까지 앱과 같이 본다(136회차 13번).
                assert data[body + 26:body + 40] == bytes([
                    0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
                    0x80, 0x00, 0x00, 0xAA, 0x00, 0x38,
                    0x9B, 0x71]), \
                    f"SND extensible GUID 꼬리: {name}"
        elif chunk == b"fact":
            # fact는 샘플 수 u32 하나뿐이다(139회차 9번).
            assert size == 4, f"SND fact 크기 {size}: {name}"
        elif chunk == b"data":
            assert size > 0, name
            data_body, data_size = body, size
    assert fmt is not None and data_body is not None, name
    assert fmt_body < data_body, f"SND fmt가 data 뒤: {name}"
    code, channels, rate, byte_rate, block_align, bits = fmt
    if code == 2:
        assert fmt_size >= 50, f"SND ADPCM fmt 크기: {name}"
        cb_size = struct.unpack_from(
            "<H", data, fmt_body + 16)[0]
        assert cb_size == fmt_size - 18, name
        samples_per_block, num_coef = struct.unpack_from(
            "<HH", data, fmt_body + 18)
        assert num_coef >= 7, f"SND ADPCM 계수 개수: {name}"
        assert fmt_size >= 22 + num_coef * 4, \
            f"SND ADPCM 계수표 잘림: {name}"
        header_size = 7 * channels
        expected_spb = (block_align - header_size) * 2 \
            // channels + 2
        assert samples_per_block == expected_spb, \
            (name, samples_per_block, expected_spb)
        offset = 0
        while offset < data_size:
            block = data[data_body + offset:
                         data_body + offset + block_align]
            assert len(block) >= header_size, \
                f"SND ADPCM 블록 헤더 잘림: {name}"
            predictors = block[:channels]
            assert all(p < num_coef for p in predictors), \
                f"SND ADPCM predictor 범위 밖: {name}"
            deltas = struct.unpack_from(
                f"<{channels}h", block, channels)
            assert all(d > 0 for d in deltas), \
                f"SND ADPCM delta 오류: {name}"
            offset += block_align
    total_samples = data_size // block_align \
        if block_align else 0
    if code == 2:
        spb = struct.unpack_from(
            "<H", data, fmt_body + 18)[0]
        full, rest = divmod(data_size, block_align)
        total_samples = full * spb + (
            (rest - 7 * channels) * 2 // channels + 2
            if rest >= 7 * channels else 0)
    elif code == 0x11:
        spb = struct.unpack_from(
            "<H", data, fmt_body + 18)[0]
        full, rest = divmod(data_size, block_align)
        total_samples = full * spb + (
            ((rest - 4 * channels) * 8) // (4 * channels) + 1
            if rest >= 4 * channels else 0)
    if ds64_samples is not None:
        assert ds64_samples == total_samples, \
            f"SND ds64 샘플 수 {ds64_samples} != {total_samples}: {name}"
        assert ds64_data_size == data_size, name
    # cue를 먼저 모아 LIST/adtl 참조를 대조한다.
    cue_ids = set()
    cue_offsets = {}
    for chunk, body, size in chunks:
        if chunk != b"cue ":
            continue
        assert size >= 4, name
        cue_count = struct.unpack_from("<I", data, body)[0]
        # 정확한 크기, 후행 쓰레기 거부(139회차 9번).
        assert size == 4 + cue_count * 24, \
            f"SND cue 크기: {name}"
        for index in range(cue_count):
            entry = body + 4 + index * 24
            cue_id, position = struct.unpack_from(
                "<II", data, entry)
            chunk_id = data[entry + 8:entry + 12]
            chunk_start, block_start, sample_offset = \
                struct.unpack_from("<III", data, entry + 12)
            assert cue_id not in cue_ids, \
                f"SND cue 중복 ID {cue_id}: {name}"
            cue_ids.add(cue_id)
            cue_offsets[cue_id] = sample_offset
            # 필드 정합성(141회차 14번). data 청크 큐는
            # chunkStart/blockStart 0, position=offset이다.
            assert chunk_id == b"data", \
                f"SND cue chunkID {chunk_id!r}: {name}"
            assert chunk_start == 0 and block_start == 0, \
                f"SND cue 시작 오프셋: {name}"
            assert position == sample_offset, \
                f"SND cue position 불일치: {name}"
            assert sample_offset <= total_samples, \
                f"SND cue 위치 데이터 밖: {name}"
    for chunk, body, size in chunks:
        if chunk == b"smpl":
            assert size >= 36, name
            (manufacturer, product, sample_period,
             unity_note, pitch_fraction, smpte_format,
             smpte_offset, loop_count,
             sampler_data) = struct.unpack_from(
                "<IIIIIIIII", data, body)
            # 헤더 필드(142회차 9번).
            assert abs(sample_period
                       - round(1_000_000_000 / rate)) <= 1, \
                f"SND smpl samplePeriod {sample_period}: {name}"
            assert unity_note <= 127, \
                f"SND smpl unity note {unity_note}: {name}"
            assert smpte_format in (0, 24, 25, 29, 30), \
                f"SND smpl SMPTE format {smpte_format}: {name}"
            if smpte_format:
                hours = smpte_offset >> 24
                minutes = (smpte_offset >> 16) & 0xFF
                seconds = (smpte_offset >> 8) & 0xFF
                frames = smpte_offset & 0xFF
                assert hours < 24 and minutes < 60 \
                    and seconds < 60 \
                    and frames < smpte_format, \
                    f"SND smpl SMPTE offset: {name}"
            assert sampler_data == 0, \
                f"SND smpl samplerData: {name}"
            assert size == 36 + loop_count * 24, \
                f"SND smpl 크기: {name}"
            loop_ids = set()
            for index in range(loop_count):
                entry = body + 36 + index * 24
                loop_id, loop_type, loop_start, loop_end = \
                    struct.unpack_from("<IIII", data, entry)
                assert loop_id not in loop_ids, \
                    f"SND smpl 루프 중복 ID: {name}"
                loop_ids.add(loop_id)
                # 예약 루프 종류 거부(136회차 10번).
                assert loop_type in (0, 1, 2), \
                    f"SND smpl 루프 종류 {loop_type}: {name}"
                assert loop_start <= loop_end \
                    <= total_samples, \
                    f"SND smpl 루프 데이터 밖: {name}"
        elif chunk == b"slnt":
            # 무음 샘플 수 u32 하나(143회차 15번).
            assert size == 4, f"SND slnt 크기: {name}"
            silence = struct.unpack_from("<I", data, body)[0]
            assert 0 < silence <= total_samples, \
                f"SND slnt 샘플 수 {silence}: {name}"
        elif chunk == b"bext":
            _validate_bext(data[body:body + size], name)
        elif chunk == b"inst":
            # inst 필드 규격(171회차 13번): 기준 음표
            # 0~127, 미세조정 -50~50센트, 게인 -64~63,
            # 음표·벨로시티 범위는 아래<=위여야 한다.
            assert size == 7, f"SND inst 크기 {size}: {name}"
            (note, fine_tune, gain, low_note, high_note,
             low_vel, high_vel) = struct.unpack_from(
                "<BbbBBBB", data, body)
            assert note <= 127, \
                f"SND inst 기준 음표 {note}: {name}"
            assert -50 <= fine_tune <= 50, \
                f"SND inst 미세조정 {fine_tune}: {name}"
            assert -64 <= gain <= 63, \
                f"SND inst 게인 {gain}: {name}"
            assert low_note <= high_note <= 127, \
                f"SND inst 음표 범위 {low_note}~{high_note}: {name}"
            assert 1 <= low_vel <= high_vel <= 127, \
                f"SND inst 벨로시티 범위 {low_vel}~{high_vel}: {name}"
        elif chunk == b"LIST":
            _validate_wav_list(
                data[body:body + size], name,
                cue_offsets, total_samples)


def _validate_bext(chunk, name):
    """Broadcast Wave bext 최소 구조(145회차 11번)."""
    assert len(chunk) >= 602, f"SND bext 크기 {len(chunk)}: {name}"
    # 설명·원작자·참조는 NUL 패딩 ASCII다.
    for start, length in ((0, 256), (256, 32), (288, 32)):
        field = chunk[start:start + length]
        text = field.split(b"\0")[0]
        assert all(32 <= c <= 126 for c in text), \
            f"SND bext 텍스트: {name}"
        assert not any(field[len(text) + 1:]) \
            if b"\0" in field else True, name
    date = chunk[320:330]
    time = chunk[330:338]
    import re as _re
    assert _re.fullmatch(
        rb"\d{4}-\d{2}-\d{2}", date), \
        f"SND bext 날짜 {date!r}: {name}"
    assert _re.fullmatch(
        rb"\d{2}:\d{2}:\d{2}", time), \
        f"SND bext 시각 {time!r}: {name}"
    version = struct.unpack_from("<H", chunk, 346)[0]
    assert version in (0, 1, 2), \
        f"SND bext 버전 {version}: {name}"
    coding = chunk[602:]
    assert all(c in (13, 10) or 32 <= c <= 126
               for c in coding), \
        f"SND bext 코딩 이력: {name}"


def _validate_wav_list(chunk, name, cue_offsets, total_samples):
    """LIST/INFO·adtl 서브청크 구조(141·143·144회차)."""
    assert len(chunk) >= 4, f"SND LIST 크기: {name}"
    list_type = chunk[:4]
    assert list_type in (b"INFO", b"adtl"), \
        f"SND LIST 종류 {list_type!r}: {name}"
    pos = 4
    while pos < len(chunk):
        assert pos + 8 <= len(chunk), \
            f"SND LIST 서브청크 잘림: {name}"
        sub_id = chunk[pos:pos + 4]
        assert all(32 <= c <= 126 for c in sub_id), \
            f"SND LIST 서브청크 ID {sub_id!r}: {name}"
        sub_size = struct.unpack_from("<I", chunk, pos + 4)[0]
        body = pos + 8
        assert body + sub_size <= len(chunk), \
            f"SND LIST 서브청크 범위: {name}"
        sub = chunk[body:body + sub_size]
        if list_type == b"INFO":
            # INFO 텍스트는 NUL 종료 ASCII다.
            assert sub and sub[-1] == 0 \
                and b"\0" not in sub[:-1] \
                and all(32 <= c <= 126 for c in sub[:-1]), \
                f"SND LIST/INFO 텍스트 {sub_id!r}: {name}"
        elif sub_id in (b"labl", b"note"):
            assert sub_size >= 5, name
            cue_id = struct.unpack_from("<I", sub)[0]
            assert cue_id in cue_offsets, \
                f"SND LIST/adtl 없는 cue {cue_id}: {name}"
            text = sub[4:]
            assert text[-1] == 0 and b"\0" not in text[:-1] \
                and all(32 <= c <= 126 for c in text[:-1]), \
                f"SND LIST/adtl 텍스트: {name}"
        elif sub_id == b"ltxt":
            assert sub_size >= 20, name
            cue_id, sample_length = struct.unpack_from(
                "<II", sub)
            assert cue_id in cue_offsets, \
                f"SND ltxt 없는 cue {cue_id}: {name}"
            assert cue_offsets[cue_id] + sample_length \
                <= total_samples, \
                f"SND ltxt 구간 데이터 밖: {name}"
            purpose = sub[8:12]
            assert all(32 <= c <= 126 for c in purpose), name
            # 국가·언어·방언·코드페이지(172회차 10번).
            # 0은 미지정으로 허용하되 규격 밖 값
            # (전부 0xFFFF 등)은 거부한다.
            country, language, dialect, codepage = \
                struct.unpack_from("<HHHH", sub, 12)
            assert country <= 999, \
                f"SND ltxt 국가 {country}: {name}"
            assert language == 0 or (
                language & 0x3FF) not in (0, 0x3FF), \
                f"SND ltxt 언어 {language:#x}: {name}"
            assert dialect <= 255, \
                f"SND ltxt 방언 {dialect}: {name}"
            assert codepage <= 65001, \
                f"SND ltxt 코드페이지 {codepage}: {name}"
            text = sub[20:]
            assert not text or (
                text[-1] == 0 and b"\0" not in text[:-1]
                and all(32 <= c <= 126 for c in text[:-1])), \
                f"SND ltxt 텍스트: {name}"
        else:
            raise AssertionError(
                f"SND LIST/adtl 미지 서브청크 {sub_id!r}: {name}")
        pos = body + sub_size + (sub_size & 1)
        # 홀수 크기 패딩 바이트는 0이어야 하고, 패딩이
        # 없으면 다음 서브청크 해석이 어긋나 여기서 걸린다.
        if sub_size & 1 and body + sub_size < len(chunk):
            assert chunk[body + sub_size] == 0, \
                f"SND LIST 패딩 비0: {name}"
    assert pos in (len(chunk), len(chunk) + 1), \
        f"SND LIST 후행 쓰레기: {name}"


def _validate_jpeg(data: bytes, name: str, _depth=0):
    """BNR JPEG 구조 검증(125·134회차).

    첫 JFIF/Exif 세그먼트만이 아니라 DQT·DHT·SOF·SOS와
    엔트로피 스캔 끝 EOI까지 걷는다. 현재 BNR 6001~6003은
    800x600 베이스라인이다.
    """
    assert len(data) >= 4 and data[:2] == b"\xff\xd8" \
        and data[-2:] == b"\xff\xd9", f"JPEG 아님: {name}"
    pos = 2
    seen = set()
    sof_components = None
    sof_marker = None
    dimensions = None
    seen_sos = False
    seen_jfif = False
    while pos < len(data):
        assert data[pos] == 0xFF, \
            f"JPEG 마커 없음 @{pos}: {name}"
        # 패딩 FF를 건너뛴다.
        while pos < len(data) and data[pos] == 0xFF:
            pos += 1
        assert pos < len(data), name
        marker = data[pos]
        pos += 1
        assert marker not in (0x00, 0xD8), \
            f"JPEG 잘못된 마커 {marker:#x}: {name}"
        if marker == 0xD9:  # EOI
            assert pos == len(data), \
                f"JPEG EOI 뒤 쓰레기: {name}"
            assert seen_sos, f"JPEG SOS 없음: {name}"
            return dimensions
        if marker == 0x01 or 0xD0 <= marker <= 0xD7:
            continue  # 길이 없는 마커
        assert pos + 2 <= len(data), name
        seg_len = struct.unpack_from(">H", data, pos)[0]
        assert seg_len >= 2 and pos + seg_len <= len(data), \
            f"JPEG 세그먼트 잘림 {marker:#x}: {name}"
        body = data[pos + 2:pos + seg_len]
        if marker in (0xE0, 0xE1) and not seen:
            assert body.startswith(b"JFIF\0") \
                or body.startswith(b"Exif\0\0"), \
                f"JPEG JFIF/Exif 아님: {name}"
        # JFXX 확장 썸네일 본문까지 본다(171회차 12번).
        # APP0는 JFIF 또는 JFXX만 허용한다.
        if marker == 0xE0:
            if body.startswith(b"JFIF\0"):
                assert not seen_jfif, \
                    f"JPEG JFIF 중복: {name}"
                seen_jfif = True
                # JFIF 헤더: 버전·단위·밀도·썸네일 크기.
                assert len(body) >= 14, \
                    f"JPEG JFIF 헤더 잘림: {name}"
                thumb_w, thumb_h = body[12], body[13]
                assert len(body) == 14 + thumb_w * thumb_h * 3, \
                    f"JPEG JFIF 썸네일 크기 오류: {name}"
            elif body.startswith(b"JFXX\0"):
                assert len(body) >= 6, \
                    f"JPEG JFXX 헤더 잘림: {name}"
                extension = body[5]
                thumb = body[6:]
                if extension == 0x10:
                    # JPEG 썸네일 자체를 재귀 검증한다.
                    assert _depth == 0, \
                        f"JPEG JFXX 중첩: {name}"
                    _validate_jpeg(
                        thumb, name + " (JFXX 썸네일)",
                        _depth + 1)
                elif extension in (0x11, 0x13):
                    assert len(thumb) >= 2 \
                        and thumb[0] and thumb[1], \
                        f"JPEG JFXX 썸네일 치수 오류: {name}"
                    pixels = thumb[0] * thumb[1]
                    expected = 2 + (
                        768 + pixels if extension == 0x11
                        else pixels * 3)
                    assert len(thumb) == expected, \
                        f"JPEG JFXX 썸네일 크기 오류: {name}"
                else:
                    raise AssertionError(
                        f"JPEG JFXX 확장 코드 {extension:#x}: {name}")
            else:
                raise AssertionError(
                    f"JPEG APP0 JFIF/JFXX 아님: {name}")
        # Exif 본문은 TIFF 구조여야 한다(175회차 12번).
        # XMP 등 다른 APP1은 건드리지 않는다.
        if marker == 0xE1 and body.startswith(b"Exif\0\0"):
            _validate_tiff(body[6:], f"JPEG Exif {name}")
        # SOF3(손실 없음)·그 밖 SOF와 DAC(산술 부호화)는
        # 앱 디코더가 받는 베이스라인/프로그레시브가
        # 아니다(172회차 9번).
        assert marker not in (
            0xC3, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA,
            0xCB, 0xCC, 0xCD, 0xCE, 0xCF), \
            f"JPEG 미지원 SOF/DAC 마커 {marker:#x}: {name}"
        seen.add(marker)
        if marker in (0xC0, 0xC1, 0xC2):
            sof_marker = marker
            assert sof_components is None, \
                f"JPEG SOF 중복: {name}"
            assert len(body) >= 6, name
            precision = body[0]
            height, width = struct.unpack_from(">HH", body, 1)
            count = body[5]
            assert precision == 8, \
                f"JPEG 정밀도 {precision}: {name}"
            assert 0 < width <= 4096 and 0 < height <= 4096, \
                (name, width, height)
            assert count in (1, 3, 4) \
                and len(body) == 6 + count * 3, name
            sof_components = {}
            for index in range(count):
                comp_id = body[6 + index * 3]
                sampling = body[7 + index * 3]
                quant = body[8 + index * 3]
                assert comp_id not in sof_components, name
                assert 1 <= sampling >> 4 <= 4 \
                    and 1 <= sampling & 0xF <= 4, name
                assert quant <= 3, name
                sof_components[comp_id] = quant
            dimensions = (width, height)
        elif marker == 0xDB:  # DQT
            offset = 0
            while offset < len(body):
                pq_tq = body[offset]
                offset += 1
                assert pq_tq >> 4 in (0, 1) \
                    and pq_tq & 0xF <= 3, name
                table_size = 64 * (2 if pq_tq >> 4 else 1)
                assert offset + table_size <= len(body), name
                offset += table_size
            assert offset == len(body), name
        elif marker == 0xC4:  # DHT
            offset = 0
            while offset < len(body):
                tc_th = body[offset]
                offset += 1
                assert tc_th >> 4 in (0, 1) \
                    and tc_th & 0xF <= 3, name
                assert offset + 16 <= len(body), name
                symbol_count = sum(body[offset:offset + 16])
                assert symbol_count <= 256, name
                offset += 16
                assert offset + symbol_count <= len(body), name
                offset += symbol_count
            assert offset == len(body), name
        elif marker == 0xDA:  # SOS
            # 베이스라인(SOF0/1)은 스캔이 하나뿐이다.
            # 두 번째 SOS는 프로그레시브(SOF2)만 허용한다
            # (176회차 15번).
            assert not seen_sos or sof_marker == 0xC2, \
                f"JPEG 베이스라인 다중 SOS: {name}"
            assert sof_components is not None, \
                f"JPEG SOF 없는 SOS: {name}"
            assert 0xDB in seen and 0xC4 in seen, \
                f"JPEG DQT/DHT 없는 SOS: {name}"
            # 프로그레시브 JPEG는 스캔마다 일부 성분만
            # 담을 수 있다(동굴 배경).
            assert body and 1 <= body[0] \
                <= len(sof_components) \
                and len(body) == 1 + body[0] * 2 + 3, name
            scan_components = [
                body[1 + index * 2]
                for index in range(body[0])]
            assert len(set(scan_components)) \
                == len(scan_components), name
            for index in range(body[0]):
                assert body[1 + index * 2] in sof_components, \
                    name
                tables = body[2 + index * 2]
                assert tables >> 4 <= 3 and tables & 0xF <= 3, \
                    name
            if sof_marker != 0xC2:
                assert body[0] == len(sof_components), \
                    f"JPEG 베이스라인 스캔 성분 누락: {name}"
            seen_sos = True
            pos += seg_len
            # 엔트로피 스캔: FF00 스터핑과 RST를 건너뛰고,
            # 다음 마커(DHT·SOS·EOI 등)에서 멈춘다.
            # 프로그레시브 JPEG는 스캔이 여러 개다.
            scan_start = pos
            while pos < len(data):
                if data[pos] != 0xFF:
                    pos += 1
                    continue
                assert pos + 1 < len(data), name
                following = data[pos + 1]
                if following == 0x00:
                    pos += 2
                elif 0xD0 <= following <= 0xD7:
                    pos += 2
                elif following == 0xFF:
                    pos += 1
                else:
                    break
            else:
                raise AssertionError(f"JPEG EOI 없음: {name}")
            assert pos > scan_start, \
                f"JPEG 빈 스캔: {name}"
            continue
        pos += seg_len
    raise AssertionError(f"JPEG SOS 없음: {name}")


def _validate_ini(name, data):
    """Dice.ini·dice_banner.ini 구조 검증.

    중복 섹션·키와 DEL(145회차 9번), Dice.ini 키·범위
    (142회차 12번), 배너 필드(142회차 11번)를 본다.
    참조 BNR 존재는 validate_required_items가 본다.
    """
    try:
        text = data.decode("cp949")
    except UnicodeDecodeError as exc:
        raise AssertionError(
            f"{name}: INI CP949 오류 {exc}") from exc
    assert text.strip() and all(
        ch in "\r\n\t" or 32 <= ord(ch) != 127
        for ch in text), f"{name}: INI 제어문자"
    import re as _re
    sections = {}
    current = ""
    sections[current] = {}
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith(";"):
            continue
        if line.startswith("["):
            assert _re.fullmatch(r"\[[^\[\]]+\]", line), \
                f"{name}: INI 섹션 오류 {line!r}"
            current = line[1:-1].strip()
            assert current and current not in sections, \
                f"{name}: INI 중복 섹션 {current!r}"
            sections[current] = {}
            continue
        if "=" in line:
            key, _, value = line.partition("=")
        else:
            parts = line.split(None, 1)
            assert len(parts) == 2, \
                f"{name}: INI 줄 오류 {line!r}"
            key, value = parts
        key = key.strip()
        value = value.strip()
        assert key and key not in sections[current], \
            f"{name}: INI 중복 키 {key!r}"
        sections[current][key] = value
    lower = name.lower()
    if lower.endswith("dice.ini"):
        assert set(sections) == {""}, \
            f"{name}: Dice.ini 섹션 {sorted(sections)}"
        values = sections[""]
        assert set(values) == {
            "musicOn", "musicVolume",
            "soundOn", "soundVolume"}, \
            f"{name}: Dice.ini 키 {sorted(values)}"
        for key, value in values.items():
            # -0·선행 0 비정규 표기 거부(172회차 15번).
            assert _re.fullmatch(r"0|[1-9][0-9]*", value), \
                f"{name}: {key} 값 {value!r}"
            number = int(value)
            if key.endswith("On"):
                assert number in (0, 1), \
                    f"{name}: {key}={number}"
            else:
                assert 0 <= number <= 10, \
                    f"{name}: {key}={number}"
    elif lower.endswith("dice_banner.ini"):
        assert set(sections) == {"", "global"} \
            and not sections[""], \
            f"{name}: 배너 섹션 {sorted(sections)}"
        banners = sections["global"]
        assert set(banners) == {
            "banner0", "banner1", "banner2"}, \
            f"{name}: 배너 키 {sorted(banners)}"
        for key, value in banners.items():
            fields = [field.strip()
                      for field in value.split(",")]
            assert len(fields) == 9, \
                f"{name}: {key} 필드 {fields}"
            duration = fields[0]
            assert _re.fullmatch(r"[0-9]+", duration) \
                and int(duration) > 0, \
                f"{name}: {key} 노출 {duration!r}"
            for ref in (fields[1], fields[6]):
                assert _re.fullmatch(
                    r"(?i)bnr/[0-9]+\.bnr", ref), \
                    f"{name}: {key} BNR 참조 {ref!r}"
            # 본배너는 800x600 JPEG 6001~6003, 겹침은
            # 95x10 GIF 4001이다. 역할을 맞바꾸면 거부
            # 한다(179-10).
            banner_index = int(key[-1])
            assert fields[1].lower() == \
                f"bnr/{6001 + banner_index}.bnr", \
                f"{name}: {key} 본배너 역할 {fields[1]!r}"
            assert fields[6].lower() == "bnr/4001.bnr", \
                f"{name}: {key} 겹침 BNR 역할 {fields[6]!r}"
            color = fields[2].split(":")
            assert len(color) == 3 and all(
                _re.fullmatch(r"[0-9]+", part)
                and int(part) <= 255 for part in color), \
                f"{name}: {key} 색상 {fields[2]!r}"
            for field in fields[3:5] + fields[7:9]:
                assert _re.fullmatch(r"[0-9]+", field), \
                    f"{name}: {key} 좌표 {field!r}"
            # 원본 글꼴은 돋움체 고정이다(200-14).
            assert fields[5] == "돋움체", \
                f"{name}: {key} 글꼴 {fields[5]!r}"


def validate_resource_content(name, data):
    """항목 확장자로 내용 형식을 검증한다(93회차).

    현재 pak GIF 183·BMP 17·MP3 7·SND 98·PNG 215장이
    전부 통과한다. BNR·INI·G3P1 같은 알려진 항목도
    내용을 본다(125회차). 모르는 확장자는 0바이트만
    거부한다(123회차).
    """
    assert data, f"0바이트 항목: {name}"
    lower = name.lower()
    # 2배·배경 폴더 비정규/여분 항목은 내용 검사
    # 단계에서도 거부한다(171·172회차).
    _validate_2x_item_name(name)
    # CRD/ 밖 .crd는 규격이 다른 루트 G3P1.crd뿐이다.
    # 그 밖은 카드로 오인될 깨진 여분 항목이다
    # (175회차 11번).
    if lower.endswith(".crd") and lower != "g3p1.crd":
        assert lower.startswith("crd/"), \
            f"CRD/ 밖 .crd 항목: {name}"
    if lower.endswith(".png"):
        # 투명 배경용 2x는 투명 픽셀이 실제로 있어야 한다
        # (96회차). CHM2X 초상은 불투명이 정상이다.
        # 접두사 대소문자로 검증을 우회하지 못한다
        # (130회차).
        require = lower.startswith(
            ("crd2x/", "ava2x/", "attr2x/"))
        validate_png(
            data, require_transparent=require,
            allow_opaque=lower.startswith(
                ("chm2x/", "ui2x/", "bg/")))
    elif lower.endswith((".jpg", ".jpeg")):
        dimensions = _validate_jpeg(data, name)
        expected = BG_BACKDROPS.get(name)
        assert expected is not None, \
            f"알 수 없는 배경 JPEG: {name}"
        assert dimensions == expected, \
            f"{name}: 배경 치수 {dimensions} != {expected}"
    elif lower.endswith(".gif"):
        validate_gif(
            data,
            allow_87a_extensions=lower.startswith(
                ("dialog/", "map/", "region/", "room/",
                 "d1region/")))
    elif lower.endswith(".bmp"):
        validate_bmp(data, name)
    elif lower.endswith(".mp3"):
        validate_mp3(data, name)
    elif lower.endswith(".snd"):
        validate_snd_wav(data, name)
    elif lower.endswith(".bnr"):
        # BNR/4001은 95x10 GIF, 6001~6003은 800x600
        # JFIF JPEG다(179-10). 이름과 형식이 어긋난
        # 맞바꾸기를 거부한다.
        if lower == "bnr/4001.bnr":
            assert data[:6] in (b"GIF87a", b"GIF89a"), name
            assert gif_frames(data)[0] == (95, 10), name
            validate_gif(data)
            # 유일한 애니메이션 GIF의 루프 32,000회
            # (199-13). NETSCAPE2.0 확장 바이트 고정.
            assert b"NETSCAPE2.0\x03\x01\x00\x7d\x00" \
                in data, f"{name}: 루프 횟수 불일치"
        elif lower in ("bnr/6001.bnr", "bnr/6002.bnr",
                       "bnr/6003.bnr"):
            assert _validate_jpeg(data, name) == (800, 600), name
        elif data[:6] in (b"GIF87a", b"GIF89a"):
            validate_gif(data)
        else:
            _validate_jpeg(data, name)
    elif lower.endswith(".ini"):
        if lower.endswith("cardlist.ini"):
            # CardList.ini는 텍스트가 아니라 u32 개수 +
            # 16바이트 파일명 목록 + 말미 u32 개수다.
            # 개수 0(143회차 12번), 중복(137회차 11번),
            # NUL 뒤 0xCC 패딩(138회차 10번)까지 본다.
            assert len(data) >= 8 and (len(data) - 8) % 16 == 0, \
                name
            count = struct.unpack_from("<I", data)[0]
            assert count > 0, f"{name}: 빈 카드 풀"
            assert count == (len(data) - 8) // 16 \
                and struct.unpack_from(
                    "<I", data, len(data) - 4)[0] == count, name
            import re as _re
            entries = []
            for index in range(count):
                field = data[4 + index * 16:
                             4 + (index + 1) * 16]
                assert b"\0" in field, name
                raw_entry, _, padding = field.partition(b"\0")
                assert padding == b"\xcc" * len(padding), \
                    f"{name}: 파일명 패딩 오류 {field!r}"
                entry = raw_entry.decode("ascii")
                assert _re.fullmatch(
                    r"[0-9]{4}\.crd", entry), (name, entry)
                entries.append(entry)
            assert len(set(entries)) == len(entries), \
                f"{name}: 중복 항목 {entries}"
        else:
            _validate_ini(name, data)
    elif lower == "g3p1.crd":
        # 루트 G3P1.crd는 u32 개수 + u32 ID 목록이다.
        # 현재 59개(40~100, 오름차순·중복 없음).
        assert len(data) >= 8 and len(data) % 4 == 0, name
        count = struct.unpack_from("<I", data)[0]
        assert count == len(data) // 4 - 1, name
        values = struct.unpack_from(f"<{count}I", data, 4)
        assert values and all(1 <= v <= 10000 for v in values) \
            and list(values) == sorted(set(values)), \
            f"{name}: G3P1 목록 오류"
    elif lower.endswith((".obs", ".spr", ".chr", ".abl",
                         ".tis", ".dmp", ".dmo", ".mve")) \
            or (lower.endswith(".crd")
                and lower.startswith("crd/")):
        # 핵심 게임 자원도 내용 구조를 검증한다(107회차).
        from dice_parse import (parse_abl, parse_chr,
                                parse_crd, parse_dmo,
                                parse_dmp, parse_mve,
                                parse_tis)
        from sprite_decode import parse_animations, parse_sprites
        try:
            if lower.endswith((".obs", ".spr")):
                _sprites, _tail = parse_sprites(data)
                if lower.endswith(".obs"):
                    # 애니메이션 테이블이 깨지면 파서가 빈
                    # 목록을 돌려줘 미사용 필드 오염
                    # (138회차 9번)이 통과하던 것을 막는다.
                    # 원래 애니메이션 없는 UI 시트 10종만
                    # 예외다(현재 pak 전수).
                    animationless = {
                        "obs/1167.obs", "obs/1170.obs",
                        "obs/1183.obs", "obs/1185.obs",
                        "obs/1186.obs", "obs/1187.obs",
                        "obs/1192.obs", "obs/1193.obs",
                        "obs/1197.obs", "obs/1198.obs"}
                    if lower in animationless:
                        # 애니메이션 없는 10종의 꼬리는
                        # 38바이트 0, 살라딘 칼/이펙트
                        # 1185·1186만 01 00 00 00 FF FF FF
                        # FF 뒤 38바이트 0이다(현재 pak
                        # 전수). 꼬리 쓰레기를 예외로
                        # 통과시키지 않는다(171회차 15번).
                        tail = data[_tail:]
                        expected_tail = (
                            b"\x01\0\0\0\xff\xff\xff\xff"
                            + b"\0" * 38
                            if lower in ("obs/1185.obs",
                                         "obs/1186.obs")
                            else b"\0" * 38)
                        assert tail == expected_tail, \
                            "OBS 애니메이션 없는 꼬리 오류"
                    else:
                        assert parse_animations(data), \
                            "OBS 애니메이션 테이블 파싱 실패"
            elif lower.endswith(".chr"):
                # CHR/512.chr 비정규 별칭 거부
                # (175회차 15번).
                import re as _re_chr
                assert _re_chr.fullmatch(
                    r"CHR/[0-9]{4}\.chr", name), \
                    f"CHR 비정규 항목명: {name}"
                parse_chr(data)
            elif lower.endswith(".abl"):
                parse_abl(data)
            elif lower.endswith(".crd"):
                parse_crd(data)
                # 스프라이트 본문까지 파싱한다(193-15).
                # 헤더만 멀쩡하고 본문이 0으로 채워진
                # 카드를 통과시키지 않는다.
                sprites, _tail = parse_sprites(data)
                assert sprites and sprites[0].frames, \
                    "CRD 스프라이트 없음"
            elif lower.endswith(".tis"):
                parse_tis(data)
            elif lower.endswith(".dmp"):
                parse_dmp(data)
            elif lower.endswith(".dmo"):
                parse_dmo(data)
            elif lower.endswith(".mve"):
                parse_mve(data)
        except AssertionError as exc:
            raise AssertionError(f"{name}: {exc}") from exc
        except (ValueError, IndexError, struct.error) as exc:
            # 파서 내부 오류도 트레이스백이 아니라
            # 항목명 붙은 거부로 돌린다(193-15).
            raise AssertionError(
                f"{name}: 자원 파싱 실패 {exc}") from exc


def read_4lpk(path: Path):
    # 파일 크기를 먼저 보고 읽는다(105회차).
    assert path.stat().st_size <= MAX_PAK_BYTES, \
        f"4LPK가 너무 큼: {path}"
    raw = path.read_bytes()
    assert len(raw) >= 12 and raw[:4] == MAGIC, "bad magic"
    version, count = struct.unpack_from("<II", raw, 4)
    assert version == VERSION, f"4LPK 버전 {version}"
    assert 1 <= count <= MAX_ENTRIES, f"4LPK 항목 수 {count}"
    assert len(raw) <= MAX_PAK_BYTES, len(raw)
    pos = 12
    entries = []
    seen = set()
    for _ in range(count):
        assert pos + 2 <= len(raw), "4LPK 인덱스 잘림"
        (nl,) = struct.unpack_from("<H", raw, pos)
        pos += 2
        assert 0 < nl <= MAX_NAME_BYTES \
            and pos + nl + 28 <= len(raw), \
            "4LPK 인덱스 잘림/이름 과대"
        try:
            name = raw[pos:pos + nl].decode("utf-8")
        except UnicodeDecodeError as exc:
            raise AssertionError(
                f"4LPK 이름 UTF-8 오류: {exc}") from exc
        pos += nl
        offset, csize, size, crc = struct.unpack_from(
            "<QQQI", raw, pos)
        pos += 28
        _validate_item_path(name)
        folded = unicodedata.normalize("NFC", name).casefold()
        assert folded not in seen, f"중복 항목: {name}"
        seen.add(folded)
        # 원본 크기 0 항목은 앱과 같이 거부한다
        # (144회차 14번).
        assert 0 < size <= MAX_ENTRY_BYTES, \
            f"4LPK 항목 크기 오류: {name} {size}바이트"
        # 압축크기 0 항목은 앱과 같이 거부한다(88회차).
        assert csize > 0, f"4LPK 압축크기 0: {name}"
        entries.append((name, offset, csize, size, crc))
    assert sum(entry[3] for entry in entries) \
        <= MAX_TOTAL_BYTES, "4LPK 해제 총량 상한 초과"
    _validate_no_root_folder_conflict(
        entry[0] for entry in entries)
    index_end = pos
    # 데이터 구간은 인덱스 뒤부터 파일 끝까지 겹침·간격·
    # 쓰레기 없이 이어져야 한다(56회차).
    cursor = index_end
    items = {}
    for name, offset, csize, size, crc in sorted(
            entries, key=lambda entry: entry[1]):
        assert offset == cursor, (
            f"4LPK 데이터 구간 겹침/간격: {name} "
            f"오프셋 {offset}, 기대 {cursor}")
        assert offset + csize <= len(raw), f"4LPK 데이터 잘림: {name}"
        cursor = offset + csize
        # 선언 원본 크기를 넘는 해제는 상한에서 끊고, 압축
        # 스트림 뒤 쓰레기(csize 안)도 거부한다(57·61회차).
        inflater = zlib.decompressobj(-15)
        try:
            data = inflater.decompress(
                raw[offset:offset + csize], size + 1)
        except zlib.error as exc:
            raise AssertionError(
                f"4LPK 압축 해제 실패 {name}: {exc}") from exc
        assert len(data) == size, name
        assert inflater.eof and not inflater.unused_data, \
            f"4LPK 압축 스트림 뒤 쓰레기: {name}"
        assert binascii.crc32(data) & 0xFFFFFFFF == crc, name
        items[name] = data
    assert cursor == len(raw), "4LPK 파일 끝 쓰레기 바이트"
    return dict(sorted(items.items()))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dice_dir", help="extracted/4LEAF/Dice 폴더")
    ap.add_argument("--client-dir",
                    help="extracted/4LEAF 폴더 (메인 클라이언트 UI 자원)")
    ap.add_argument("--out", default="dice.pak",
                    help="출력 pak (기본 dice.pak, 기존 파일은 "
                         "--force 없이 덮지 않음)")
    ap.add_argument("--force", action="store_true",
                    help="기존 출력 파일을 교체한다")
    args = ap.parse_args()
    # 기본 출력 dice.pak이 현재본을 기초본으로 조용히
    # 교체하지 않게 한다(173회차 14번).
    assert_out_path_available(args.out, force=args.force)

    # 출력이 입력 폴더 안이면 원본 파일(MapList.d1 등)을
    # 덮거나 다음 재포장 때 자기 자신을 수집한다
    # (66·75회차).
    out_path = Path(args.out)
    for input_dir in (args.dice_dir, args.client_dir):
        if not input_dir:
            continue
        input_resolved = Path(input_dir).resolve()
        out_resolved = out_path.resolve()
        assert out_resolved != input_resolved \
            and input_resolved not in out_resolved.parents, \
            f"출력 경로가 입력 폴더 안임: {args.out}"
    items = collect(Path(args.dice_dir))
    if args.client_dir:
        for name, data in collect_client(
                Path(args.client_dir)).items():
            _add_item(items, name, data)
        items = dict(sorted(items.items()))
    # 필수 자원이 빠진 불완전한 pak은 만들지 않는다(54회차).
    # 앱 load와 같은 기준으로 본다(83·96회차).
    validate_required_items(items)
    total = pack(items, out_path)
    back = read_4lpk(out_path)
    assert back == items, "round-trip mismatch"
    print(f"{args.out}: {len(items)} entries, {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
