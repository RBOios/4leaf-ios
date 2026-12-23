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


def validate_required_items(items):
    """앱 load 필수 조건과 같은 기준으로 pak 집합을 본다.

    접두사 존재만으로는 맵별 자원·BGM이 빠져도 통과하던
    것을 막는다(83회차). 항목 100개 이상, MapList 맵별
    DMP/DMO/MVE, BGM 7곡(mp3 또는 mid)까지 요구한다.
    """
    assert len(items) >= 100, f"항목 {len(items)}개 < 100"
    for prefix in REQUIRED_PREFIXES:
        assert any(name.startswith(prefix) for name in items), \
            f"필수 자원 누락: {prefix}*"
    for entry in REQUIRED_ENTRIES:
        assert entry in items, f"필수 자원 누락: {entry}"
    for track in range(7):
        assert (f"MIDI/{track:02d}.mp3" in items
                or f"MIDI/{track:02d}.mid" in items), \
            f"필수 BGM 누락: MIDI/{track:02d}"
    from dice_parse import parse_chr, parse_dmo, parse_maplist
    for info in parse_maplist(items["MapList.d1"]):
        base = f"DMP/{info['id']:04d}"
        for ext in (".dmp", ".dmo", ".mve"):
            assert base + ext in items, \
                f"필수 맵 자원 누락: {base}{ext}"
    # DMO 오브젝트·키퍼 참조 대상이 실제로 있는지 본다
    # (131회차). 현재 pak DMO 737개는 전부 OBS 계열과
    # CHR가 있다.
    for name, data in items.items():
        if name.startswith("DMP/") and name.endswith(".dmo"):
            for obj in parse_dmo(data):
                assert any(
                    f"{prefix}/{obj['object_id']}.obs" in items
                    for prefix in ("OBS", "OBS2", "OBS3")), \
                    f"{name}: 오브젝트 OBS 누락 {obj}"
                if obj["value"]:
                    assert f"CHR/{obj['value']:04d}.chr" \
                        in items, f"{name}: 키퍼 CHR 누락 {obj}"
    # 선택 가능 CHR(소환 50 이상·이동 1 이상)의 OBS·
    # 어빌리티 참조를 본다(132회차). 원본 CHR 156·113은
    # 선택 풀 밖이라 OBS가 없어도 제외된다.
    for name, data in items.items():
        if name.startswith("CHR/") and name.endswith(".chr"):
            chr_info = parse_chr(data)
            stats = chr_info["stats"]
            if stats[8] >= 50 and stats[7] > 0:
                assert any(
                    f"{prefix}/{chr_info['obs_id']}.obs"
                    in items
                    for prefix in ("OBS", "OBS2", "OBS3")), \
                    f"{name}: OBS 누락 {chr_info['obs_id']}"
                if stats[4]:
                    assert f"ABL/{stats[4]:04d}.abl" in items, \
                        f"{name}: ABL 누락 {stats[4]}"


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
    for part in parts[:-1]:
        _validate_folder_name(part)
    _validate_entry_name(parts[-1])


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
            # 중첩 숨김 폴더 안 자원도 조용히 버리지
            # 않는다(105회차).
            if extra.is_dir() and any(
                    not path.is_dir()
                    for path in extra.rglob("*")):
                # 깨진 심링크·FIFO도 자원으로 본다(123회차).
                raise AssertionError(
                    f"숨김 폴더 안 자원은 수집하지 않음: {extra}")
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
        comp = zlib.compress(data, 6)[2:-4]  # raw deflate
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


# PNG 보조 청크 하나의 상한(89회차). 현재 172장 최대
# 청크는 IDAT 38,608바이트다.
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


def validate_png(data: bytes, expected_size=None,
                 require_transparent=False):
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
            elif kind == b"sBIT":
                expected = {0: 1, 2: 3, 3: 3, 4: 2, 6: 4}[
                    color_type]
                assert length == expected, "PNG sBIT 길이 오류"
                limit = 8 if color_type == 3 else bit_depth
                assert all(1 <= v <= limit for v in chunk), \
                    "PNG sBIT 값 범위 밖"
            elif kind == b"tEXt":
                _keyword, text = _png_keyword(chunk, "tEXt")
                assert b"\0" not in text and all(
                    32 <= c <= 126 or 161 <= c <= 255
                    or c == 10 for c in text), "PNG tEXt 내용 오류"
            elif kind == b"zTXt":
                _keyword, rest = _png_keyword(chunk, "zTXt")
                assert rest and rest[0] == 0, \
                    "PNG zTXt 압축 방식 오류"
                _png_decompress_capped(rest[1:], "zTXt")
            elif kind == b"iTXt":
                _keyword, rest = _png_keyword(chunk, "iTXt")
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
                assert length >= 8 and chunk[:4] in (
                    b"II*\0", b"MM\0*"), "PNG eXIf 헤더 오류"
                # IFD 오프셋·항목 수가 본문 안에 드는지
                # 본다(103회차).
                endian = "<" if chunk[:2] == b"II" else ">"
                ifd = struct.unpack_from(
                    endian + "I", chunk, 4)[0]
                # IFD는 워드 경계에 있어야 한다(124회차).
                assert 8 <= ifd and ifd % 2 == 0 \
                    and ifd + 2 <= length, \
                    "PNG eXIf IFD 오프셋 오류"
                count = struct.unpack_from(
                    endian + "H", chunk, ifd)[0]
                assert ifd + 2 + count * 12 + 4 <= length, \
                    "PNG eXIf IFD 잘림"
                # Orientation이 1이 아니면 표시 회전이
                # 치수 검사를 우회한다(131회차).
                for entry_index in range(count):
                    entry = ifd + 2 + entry_index * 12
                    tag, field_type, field_count = \
                        struct.unpack_from(
                            endian + "HHI", chunk, entry)
                    if tag == 0x0112:
                        assert field_type == 3 \
                            and field_count == 1, \
                            "PNG eXIf Orientation 형식 오류"
                        orientation = struct.unpack_from(
                            endian + "H", chunk, entry + 8)[0]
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
                # PNG 3판 색공간 청크(131회차).
                assert length == 4, "PNG cICP 길이 오류"
                assert chunk[2] == 0 and chunk[3] in (0, 1), \
                    "PNG cICP 값 오류"
            elif kind == b"mDCv":
                assert length == 24, "PNG mDCv 길이 오류"
                coords = struct.unpack(">8H", chunk[:16])
                assert all(v <= 50000 for v in coords), \
                    "PNG mDCv 좌표 오류"
                max_lum, min_lum = struct.unpack(
                    ">II", chunk[16:24])
                assert max_lum > min_lum, "PNG mDCv 휘도 오류"
            elif kind == b"cLLI":
                assert length == 8, "PNG cLLI 길이 오류"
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
    assert pos == len(data), "PNG 뒤에 쓰레기 바이트"
    assert seen_idat, "PNG IDAT 없음"
    if color_type == 3:
        assert plte is not None, "PNG 팔레트(PLTE) 없음"
    if expected_size is not None:
        assert (width, height) == expected_size, \
            ((width, height), expected_size)
    assert color_type in (4, 6) or trns is not None, "PNG 알파 없음"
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
                        if index < len(trns) else 255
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
                            if index < len(trns) else 255
                    elif color_type == 0:
                        transparent = struct.unpack(
                            ">H", trns)[0]
                        alpha = 0 if sample(line, pixel, 0) \
                            == transparent else 255
                    else:
                        transparent = struct.unpack(
                            ">HHH", trns)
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


def gif_frames(data: bytes):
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
            return (width, height), frames
        if marker == 0x21:  # 확장
            assert pos < len(data), "GIF 확장 잘림"
            label = data[pos]
            pos += 1
            # 라벨별 구조를 검증한다(103회차). 미지 라벨은
            # 디코더마다 처리가 갈려 거부한다.
            if label == 0xF9:  # 그래픽 제어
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
                pos += 12
                _payload, pos = sub_block_data(pos)
            elif label == 0x01:  # 플레인 텍스트
                assert pos < len(data) and data[pos] == 12, \
                    "GIF 플레인 텍스트 크기 오류"
                assert pos + 13 <= len(data), \
                    "GIF 플레인 텍스트 잘림"
                pos += 13
                _payload, pos = sub_block_data(pos)
            elif label == 0xFE:  # 주석
                _payload, pos = sub_block_data(pos)
            else:
                raise AssertionError(
                    f"GIF 미지 확장 라벨 {label:#x}")
        elif marker == 0x2C:  # 이미지 디스크립터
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
                 full_frame=False):
    size, frames = gif_frames(data)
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
    assert bpp in (1, 4, 8, 16, 24, 32), (name, bpp)
    assert compression in (0, 3), (name, compression)
    assert 14 + dib_size <= data_offset < len(data), \
        (name, data_offset)
    if dib_size >= 40:
        ppm_x, ppm_y, colors_used, colors_important = \
            struct.unpack_from("<iiII", data, 38)
        assert ppm_x >= 0 and ppm_y >= 0, \
            (name, ppm_x, ppm_y)
    else:
        colors_used = colors_important = 0
    palette_count = 0
    if bpp <= 8:
        assert colors_used <= 2 ** bpp, (name, colors_used)
        palette_count = colors_used or 2 ** bpp
    assert colors_important <= max(palette_count, 1) \
        or bpp > 8, (name, colors_important)
    palette_start = 14 + dib_size
    # BI_BITFIELDS(dib 40)면 마스크 12바이트가 팔레트 앞.
    if compression == 3 and dib_size == 40:
        palette_start += 12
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


def validate_mp3(data: bytes, name: str):
    """MPEG 오디오 프레임을 끝까지 걷는다(98회차)."""
    pos = 0
    if data[:3] == b"ID3":
        assert len(data) >= 10 and data[3] in (2, 3, 4), name
        size_bytes = data[6:10]
        assert all(b < 0x80 for b in size_bytes), name
        tag_size = ((size_bytes[0] << 21)
                    | (size_bytes[1] << 14)
                    | (size_bytes[2] << 7) | size_bytes[3])
        pos = 10 + tag_size
        if data[3] == 4 and data[5] & 0x10:
            pos += 10
        assert pos <= len(data), name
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
            end -= total
            continue
        break
    frames = 0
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
        if layer == 1:
            frame_size = (12 * bitrate // rate + padding) * 4
        elif layer == 3 and version != "1":
            frame_size = 72 * bitrate // rate + padding
        else:
            frame_size = 144 * bitrate // rate + padding
        assert frame_size >= 4 and pos + frame_size <= end, \
            f"MP3 프레임 잘림 @{pos}: {name}"
        pos += frame_size
        frames += 1
    assert frames > 0 and pos == end, name


def validate_snd_wav(data: bytes, name: str):
    """SND(WAV) fmt 필드와 청크 순회를 검증한다.

    fact가 fmt보다 앞선 파일도 받아들이고(99회차), 마지막
    패딩이 빠진 홀수 청크도 허용하며(109회차), 후행
    쓰레기는 거부한다(98·103·104회차). RF64/ds64(128회차),
    cue/smpl 위치(125회차), MS ADPCM 계수표·블록 헤더
    (129회차)까지 본다.
    """
    assert len(data) >= 44 and data[8:12] == b"WAVE" \
        and data[:4] in (b"RIFF", b"RF64"), \
        f"SND WAV 아님: {name}"
    riff_size = struct.unpack_from("<I", data, 4)[0]
    ds64_data_size = None
    if data[:4] == b"RF64":
        assert riff_size == 0xFFFFFFFF, name
        # ds64가 첫 청크여야 한다.
        assert data[12:16] == b"ds64", name
        ds64_size = struct.unpack_from("<I", data, 16)[0]
        assert ds64_size >= 28 and 20 + ds64_size <= len(data), \
            name
        ds64_riff, ds64_data_size, _samples = \
            struct.unpack_from("<QQQ", data, 20)
        assert ds64_riff + 8 in (len(data), len(data) + 1), name
    else:
        assert riff_size + 8 in (len(data), len(data) + 1), name
    # 청크를 먼저 모아 fmt/data 순서와 무관하게 위치
    # 청크를 대조할 수 있게 한다.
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
    fmt = None
    fmt_body = fmt_size = None
    data_body = data_size = None
    seen_fact = False
    for chunk, body, size in chunks:
        if chunk == b"fmt ":
            assert fmt is None and size >= 16, name
            fmt = struct.unpack_from("<HHIIHH", data, body)
            fmt_body, fmt_size = body, size
            code, channels, rate, byte_rate, block_align, \
                bits = fmt
            assert code in (1, 2, 3, 6, 7, 0x11, 0xFFFE), \
                f"SND 형식 코드 {code}: {name}"
            assert channels in (1, 2), f"SND 채널: {name}"
            assert 8000 <= rate <= 192000, \
                f"SND 샘플레이트: {name}"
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
            elif code in (0x11, 2):
                assert bits == 4, f"SND ADPCM 비트: {name}"
                assert block_align >= channels * 4, name
            elif code == 0xFFFE:
                assert size >= 40, name
                sub = struct.unpack_from(
                    "<H", data, body + 24)[0]
                assert sub in (1, 2, 3, 6, 7, 0x11), \
                    f"SND extensible SubFormat: {name}"
        elif chunk == b"fact":
            assert not seen_fact and size >= 4, name
            seen_fact = True
        elif chunk == b"data":
            assert data_body is None and size > 0, name
            data_body, data_size = body, size
    assert fmt is not None and data_body is not None, name
    assert fmt_body < data_body, f"SND fmt가 data 뒤: {name}"
    code, channels, rate, byte_rate, block_align, bits = fmt
    # MS ADPCM 계수표·블록 헤더(129회차). 앱 WavConverter와
    # 같은 기준이다.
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
        # ADPCM은 블록당 샘플 수 기준이 더 정확하다.
        spb = struct.unpack_from(
            "<H", data, fmt_body + 18)[0]
        full, rest = divmod(data_size, block_align)
        total_samples = full * spb + (
            (rest - 7 * channels) * 2 // channels + 2
            if rest >= 7 * channels else 0)
    for chunk, body, size in chunks:
        if chunk == b"cue ":
            assert size >= 4, name
            cue_count = struct.unpack_from(
                "<I", data, body)[0]
            assert size >= 4 + cue_count * 24, name
            for index in range(cue_count):
                sample_offset = struct.unpack_from(
                    "<I", data, body + 4 + index * 24 + 20)[0]
                assert sample_offset <= total_samples, \
                    f"SND cue 위치 데이터 밖: {name}"
        elif chunk == b"smpl":
            assert size >= 36, name
            loop_count = struct.unpack_from(
                "<I", data, body + 28)[0]
            assert size >= 36 + loop_count * 24, name
            for index in range(loop_count):
                loop_start, loop_end = struct.unpack_from(
                    "<II", data, body + 36 + index * 24 + 8)
                assert loop_start <= loop_end \
                    <= total_samples, \
                    f"SND smpl 루프 데이터 밖: {name}"


def _validate_jpeg(data: bytes, name: str):
    """BNR JPEG 최소 구조 검증(125회차)."""
    assert len(data) >= 4 and data[:3] == b"\xff\xd8\xff" \
        and data[-2:] == b"\xff\xd9", f"JPEG 아님: {name}"
    # 첫 세그먼트는 JFIF APP0 또는 Exif APP1이다.
    assert data[3] in (0xE0, 0xE1), f"JPEG 첫 세그먼트: {name}"
    seg_len = struct.unpack_from(">H", data, 4)[0]
    assert seg_len >= 2 and 4 + seg_len <= len(data), name
    marker_body = data[6:4 + seg_len]
    assert marker_body.startswith(b"JFIF\0") \
        or marker_body.startswith(b"Exif\0\0"), \
        f"JPEG JFIF/Exif 아님: {name}"


def validate_resource_content(name, data):
    """항목 확장자로 내용 형식을 검증한다(93회차).

    현재 pak GIF 182·BMP 17·MP3 7·SND 98·PNG 172장이
    전부 통과한다. BNR·INI·G3P1 같은 알려진 항목도
    내용을 본다(125회차). 모르는 확장자는 0바이트만
    거부한다(123회차).
    """
    assert data, f"0바이트 항목: {name}"
    lower = name.lower()
    if lower.endswith(".png"):
        # 투명 배경용 2x는 투명 픽셀이 실제로 있어야 한다
        # (96회차). CHM2X 초상은 불투명이 정상이다.
        # 접두사 대소문자로 검증을 우회하지 못한다
        # (130회차).
        require = lower.startswith(
            ("crd2x/", "ava2x/", "attr2x/"))
        validate_png(data, require_transparent=require)
    elif lower.endswith(".gif"):
        validate_gif(data)
    elif lower.endswith(".bmp"):
        validate_bmp(data, name)
    elif lower.endswith(".mp3"):
        validate_mp3(data, name)
    elif lower.endswith(".snd"):
        validate_snd_wav(data, name)
    elif lower.endswith(".bnr"):
        # BNR/4001은 GIF, 6001~6003은 JFIF JPEG다.
        if data[:6] in (b"GIF87a", b"GIF89a"):
            validate_gif(data)
        else:
            _validate_jpeg(data, name)
    elif lower.endswith(".ini"):
        if lower.endswith("cardlist.ini"):
            # CardList.ini는 텍스트가 아니라 u32 개수 +
            # 16바이트 파일명 목록 + 말미 u32 개수다.
            assert len(data) >= 8 and (len(data) - 8) % 16 == 0, \
                name
            count = struct.unpack_from("<I", data)[0]
            assert count == (len(data) - 8) // 16 \
                and struct.unpack_from(
                    "<I", data, len(data) - 4)[0] == count, name
            import re as _re
            for index in range(count):
                field = data[4 + index * 16:
                             4 + (index + 1) * 16]
                assert b"\0" in field, name
                entry = field.split(b"\0")[0].decode("ascii")
                assert _re.fullmatch(
                    r"[0-9]{4}\.crd", entry), (name, entry)
        else:
            # Dice.ini/dice_banner.ini는 CP949 텍스트다.
            try:
                text = data.decode("cp949")
            except UnicodeDecodeError as exc:
                raise AssertionError(
                    f"{name}: INI CP949 오류 {exc}") from exc
            assert text.strip() and all(
                ch in "\r\n\t" or ord(ch) >= 32
                for ch in text), f"{name}: INI 제어문자"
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
        from sprite_decode import parse_sprites
        try:
            if lower.endswith((".obs", ".spr")):
                parse_sprites(data)
            elif lower.endswith(".chr"):
                parse_chr(data)
            elif lower.endswith(".abl"):
                parse_abl(data)
            elif lower.endswith(".crd"):
                parse_crd(data)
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
        assert size <= MAX_ENTRY_BYTES, \
            f"4LPK 항목 과대: {name} {size}바이트"
        # 압축크기 0 항목은 앱과 같이 거부한다(88회차).
        assert csize > 0, f"4LPK 압축크기 0: {name}"
        entries.append((name, offset, csize, size, crc))
    assert sum(entry[3] for entry in entries) \
        <= MAX_TOTAL_BYTES, "4LPK 해제 총량 상한 초과"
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
    ap.add_argument("--out", default="dice.pak")
    args = ap.parse_args()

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
