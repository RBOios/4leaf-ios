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
import os
import struct
import tempfile
import zlib
import sys
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from extract_pak import read_pak  # noqa: E402

MAGIC = b"4LPK"
VERSION = 1

# 앱 DiceArchive 상한과 같다(77회차). 이보다 큰 pak은
# Python 왕복이 돼도 앱이 열지 못한다.
MAX_ENTRIES = 10000
MAX_NAME_BYTES = 256
MAX_ENTRY_BYTES = 64_000_000
MAX_PAK_BYTES = 200_000_000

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


def replacement_summary(before, after, prefix):
    """add_*2x 재실행 보고용 신규/교체/동일 개수(59회차).

    항목 수가 안 늘어도 +N만 찍어 기존 항목 교체를 숨기지
    않는다.
    """
    new = replaced = same = 0
    for name, data in after.items():
        if not name.startswith(prefix):
            continue
        if name not in before:
            new += 1
        elif before[name] != data:
            replaced += 1
        else:
            same += 1
    return f"신규 {new} 교체 {replaced} 동일 {same}"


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
    "Setup.pak": {"Btn.gif", "Btn2.gif", "Dialog1.gif",
                  "Dialog2.gif", "Dialog3.gif", "Dialog4.gif",
                  "ScrollBar.GIF"},
}
CLIENT_ENTRIES = {
    "CardData.pak": None,  # 전부
    "MainFrame.pak": {"SnapLogo.gif", "Title.gif", "wallpaper.gif",
                      "Pannel.gif"},
    # Registry: 플레이어 치비 아바타 SAva 14종만.
    # 전신 일러스트 BAva는 양옆 패널 아바타가 아니라 넣지 않는다.
    "Registry.pak": {f"SAva{n:02d}.gif" for n in
                     list(range(7)) + list(range(80, 87))},
    # Setup: 설정 화면 원본(Dialog4 배경음/효과음 크기 등) 전부.
    "Setup.pak": None,
}

# 재포장 결과에 반드시 있어야 하는 Dice 자원. 경로 오타로
# 빈 폴더를 읽으면 여기서 멈춰 기존 pak을 덮지 않는다(54회차).
REQUIRED_PREFIXES = ("CHR/", "ABL/", "CRD/", "TIS/", "DMP/",
                     "OBS/", "SND/", "MIDI/")
REQUIRED_ENTRIES = ("MapList.d1",)


def _add_item(items, name, data):
    # 중복 이름 무음 덮어씀 방지(49회차). 대소문자만 다른
    # 이름/폴더도 앱이 한쪽만 찾아 도달 불가 항목이 되므로
    # 함께 거부한다(70회차).
    assert name not in items, f"중복 항목: {name}"
    # NFC/NFD로만 다른 이름도 Swift String 정규화 동등성
    # 때문에 앱이 중복으로 거부한다(77회차).
    folded = unicodedata.normalize("NFC", name).casefold()
    assert all(unicodedata.normalize("NFC", existing).casefold()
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


def collect_client(client_dir: Path):
    assert client_dir.is_dir(), f"client-dir 없음: {client_dir}"
    items = {}
    for pak_name, wanted in CLIENT_ENTRIES.items():
        pak = client_dir / pak_name
        # 지정한 client-dir에 PAK가 없으면 경고만 하고 빠진
        # pak을 만들지 않는다(54·57회차).
        assert pak.is_file() and not pak.is_symlink(), \
            f"클라이언트 PAK 없음/심링크: {pak}"
        found = set()
        for name, data in read_pak(pak):
            _validate_entry_name(name)
            if wanted is None or name in wanted:
                found.add(name)
                _add_item(items, f"{pak.stem}/{name}", data)
        required = wanted if wanted is not None \
            else CLIENT_REQUIRED.get(pak_name, set())
        missing = sorted(required - found)
        assert not missing, \
            f"{pak_name} 지정 항목 누락: {missing}"
    return items


def collect(dice_dir: Path):
    assert dice_dir.is_dir(), f"dice 폴더 없음: {dice_dir}"
    items = {}  # path -> bytes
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
    for pak in paks:
        # stem이 폴더명이 되므로 ' OBS.pak'처럼 거부될
        # pak을 먼저 교체하지 않게 여기서 본다(80회차).
        _validate_folder_name(pak.stem)
        for name, data in read_pak(pak):
            _validate_entry_name(name)
            _add_item(items, f"{pak.stem}/{name}", data)
    for extra in sorted(dice_dir.iterdir()):
        # .DS_Store 같은 숨김 파일은 항목으로 넣지 않는다.
        # Finder로 폴더를 열어 재포장해도 지문이 바뀌지
        # 않게 한다(57회차). 숨김 폴더 안 자원은 조용히
        # 버리지 않고 오류로 알린다(74회차).
        if extra.name.startswith("."):
            if extra.is_dir() and any(
                    not child.name.startswith(".")
                    for child in extra.iterdir()):
                raise AssertionError(
                    f"숨김 폴더 안 자원은 수집하지 않음: {extra}")
            continue
        if extra.is_file():
            if extra.suffix.lower() == ".pak":
                continue  # 위에서 이미 풀었다
            _validate_entry_name(extra.name)
            _add_item(items, extra.name, extra.read_bytes())
        elif extra.is_dir():
            _validate_folder_name(extra.name)
            for f in sorted(extra.iterdir()):
                assert not f.is_symlink(), \
                    f"심링크는 수집하지 않음: {f}"
                if f.name.startswith("."):
                    continue
                # 2단계 이하 파일과 하위 폴더의 .pak은 조용히
                # 버리거나 원본째 넣지 않고 알린다(58회차).
                assert f.is_file(), \
                    f"2단계 이하 하위 폴더는 지원하지 않음: {f}"
                assert f.suffix.lower() != ".pak", \
                    f"하위 폴더의 PAK은 지원하지 않음: {f}"
                _validate_entry_name(f.name)
                _add_item(items, f"{extra.name}/{f.name}",
                          f.read_bytes())
        else:
            # FIFO 등 비정규 파일은 조용히 버리지 않는다
            # (66회차).
            raise AssertionError(
                f"비정규 파일은 수집하지 않음: {extra}")
    assert items, f"수집한 항목이 없음: {dice_dir}"
    return dict(sorted(items.items()))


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
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise
    return offset


def validate_png(data: bytes, expected_size=None):
    """2x PNG 전수 검증(48회차, 53~61회차 강화).

    청크 CRC와 순서(IHDR 첫 청크·중복 금지, PLTE/tRNS는
    IDAT 앞, IDAT 연속, IEND 마지막), IHDR 치수·컬러타입,
    팔레트 PNG의 PLTE 필수, 보조 청크(pHYs/sRGB/gAMA/cHRM)
    길이, IDAT 실제 디코딩(언필터, 선언 크기 상한 해제),
    알파 존재와 전부 투명 여부(tRNS 값까지)까지 본다.
    기대 치수를 주면 정확히 그 크기여야 한다.
    반환값은 (너비, 높이)다. 구조 오류는 전부 AssertionError다.
    """
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "PNG 아님"
    pos = 8
    width = height = None
    bit_depth = color_type = None
    idat = bytearray()
    seen_iend = False
    seen_idat = False
    idat_ended = False
    plte = None
    trns = None
    chunk_index = 0
    seen_singletons = set()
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
        # 보조 청크 중복·미지 critical 청크는 PNG 규격
        # 위반이라 통과시키지 않는다(65회차). 현재 2x PNG
        # 171장은 IHDR/pHYs/sRGB/cHRM/gAMA/IDAT/IEND뿐이다.
        # 청크 타입은 영문자 4개, 셋째 글자는 대문자
        # (예약 비트)여야 한다(78회차).
        assert all(65 <= c <= 90 or 97 <= c <= 122
                   for c in kind) and 65 <= kind[2] <= 90, \
            f"PNG 청크 타입 규격 위반 {kind!r}"
        if kind in (b"PLTE", b"tRNS", b"gAMA", b"cHRM",
                    b"sRGB", b"pHYs", b"iCCP", b"bKGD",
                    b"tEXt", b"zTXt", b"iTXt"):
            assert kind not in seen_singletons, \
                f"PNG {kind!r} 중복"
            seen_singletons.add(kind)
        elif kind not in (b"IHDR", b"IDAT", b"IEND") \
                and 65 <= kind[0] <= 90:
            raise AssertionError(
                f"PNG 미지 critical 청크 {kind!r}")
        if kind == b"IHDR":
            assert width is None, "PNG IHDR 중복"
            assert length == 13, "PNG IHDR 길이 오류"
            (width, height, bit_depth, color_type,
             comp, filt, interlace) = struct.unpack(
                ">IIBBBBB", chunk)
            assert comp == 0 and filt == 0 and interlace == 0, \
                "PNG 압축/필터/인터레이스 미지원"
            assert color_type in (0, 2, 3, 4, 6), \
                f"PNG 컬러타입 {color_type}"
            assert bit_depth == 8, f"PNG 비트깊이 {bit_depth}"
            assert 0 < width <= 20000 and 0 < height <= 20000 \
                and width * height <= 64_000_000, \
                f"PNG 치수 과대 {(width, height)}"
        elif kind == b"PLTE":
            assert not seen_idat, "PNG PLTE가 IDAT 뒤에 있음"
            assert color_type in (2, 3, 6), \
                "PNG PLTE 허용 컬러타입 아님"
            assert plte is None, "PNG PLTE 중복"
            assert length % 3 == 0 and 0 < length <= 768, \
                "PNG PLTE 길이 오류"
            plte = chunk
        elif kind == b"tRNS":
            assert not seen_idat, "PNG tRNS가 IDAT 뒤에 있음"
            # 알파 채널(4/6)에는 tRNS를 둘 수 없다(65회차).
            assert color_type in (0, 2, 3), \
                "PNG tRNS 허용 컬러타입 아님"
            assert trns is None, "PNG tRNS 중복"
            # PLTE가 tRNS보다 앞이어야 한다(79회차).
            if color_type == 3:
                assert plte is not None, "PNG tRNS가 PLTE 앞에 있음"
                assert 1 <= length <= len(plte) // 3, \
                    "PNG tRNS 길이 오류"
            elif color_type == 0:
                # 빈 tRNS·비트깊이(8) 밖 투명값 거부(76회차).
                assert length == 2 \
                    and struct.unpack(">H", chunk)[0] <= 255, \
                    "PNG tRNS 투명값 오류"
            else:
                assert length == 6 and all(
                    value <= 255 for value in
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
            # 보조 청크는 구조만 본다. 현재 2x PNG는 묶음마다
            # pHYs/sRGB 메타데이터가 다르지만(CHM2X는 pHYs
            # 없음·sRGB 의도 0, 나머지는 pHYs(0,1,0)·의도 1)
            # 표시에는 영향이 없어 통일 강제는 하지 않는다
            # (56회차, pak 재포장 없음).
            assert not seen_idat or kind not in (
                b"gAMA", b"cHRM", b"sRGB", b"pHYs",
                b"iCCP", b"bKGD"), \
                f"PNG {kind!r}가 IDAT 뒤에 있음"
            # gAMA/cHRM/sRGB/iCCP는 PLTE보다 앞, bKGD는
            # PLTE 뒤여야 한다(79·80회차).
            if kind in (b"gAMA", b"cHRM", b"sRGB", b"iCCP"):
                assert plte is None, \
                    f"PNG {kind!r}가 PLTE 뒤에 있음"
            if kind == b"bKGD" and color_type == 3:
                assert plte is not None, "PNG bKGD가 PLTE 앞에 있음"
            if kind == b"pHYs":
                assert length == 9, "PNG pHYs 길이 오류"
                assert chunk[8] in (0, 1), "PNG pHYs 단위 오류"
                # 둘 다 0인 pHYs는 거부한다(80회차). 현재
                # pak 72장은 (0,1,0)이라 한쪽 0은 허용한다.
                ppux, ppuy = struct.unpack(">II", chunk[:8])
                assert ppux or ppuy, "PNG pHYs 값 0"
            elif kind == b"iCCP":
                assert length >= 2, "PNG iCCP 길이 오류"
            elif kind == b"bKGD":
                assert length in (1, 2, 6), "PNG bKGD 길이 오류"
            elif kind == b"sRGB":
                assert length == 1 and chunk[0] <= 3, \
                    "PNG sRGB 오류"
            elif kind == b"gAMA":
                assert length == 4, "PNG gAMA 길이 오류"
            elif kind == b"cHRM":
                assert length == 32, "PNG cHRM 길이 오류"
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
    # 알파 채널(컬러타입 4/6)이나 tRNS가 있어야 한다.
    assert color_type in (4, 6) or trns is not None, "PNG 알파 없음"
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color_type]
    stride = width * channels
    expected_raw = height * (stride + 1)
    # 선언 픽셀 크기를 넘는 해제는 상한에서 끊는다(61회차).
    inflater = zlib.decompressobj()
    try:
        raw = inflater.decompress(bytes(idat), expected_raw + 1)
    except zlib.error as exc:
        raise AssertionError(f"PNG IDAT 디코딩 실패: {exc}") from exc
    assert len(raw) == expected_raw and inflater.eof \
        and not inflater.unused_data, "PNG 픽셀 크기 불일치"
    # 언필터까지 수행해 실제 디코딩 가능함을 확인하고
    # 알파가 전부 0인 투명 이미지를 거른다. tRNS는 존재만이
    # 아니라 실제 알파값으로 판정한다(53회차).
    if trns is not None and color_type == 3:
        assert len(trns) <= len(plte) // 3, "PNG tRNS 길이 오류"
    if trns is not None and color_type == 0:
        assert len(trns) == 2, "PNG tRNS 길이 오류"
    if trns is not None and color_type == 2:
        assert len(trns) == 6, "PNG tRNS 길이 오류"
    prev = bytearray(stride)
    alpha_max = 0
    offset = 0
    bpp = channels
    for _y in range(height):
        ftype = raw[offset]
        line = bytearray(raw[offset + 1:offset + 1 + stride])
        offset += stride + 1
        assert ftype <= 4, f"PNG 필터 {ftype}"
        for i in range(stride):
            left = line[i - bpp] if i >= bpp else 0
            up = prev[i]
            up_left = prev[i - bpp] if i >= bpp else 0
            if ftype == 1:
                line[i] = (line[i] + left) & 0xFF
            elif ftype == 2:
                line[i] = (line[i] + up) & 0xFF
            elif ftype == 3:
                line[i] = (line[i] + (left + up) // 2) & 0xFF
            elif ftype == 4:
                pa = abs(up - up_left)
                pb = abs(left - up_left)
                pc = abs(left + up - 2 * up_left)
                pred = left if pa <= pb and pa <= pc else \
                    up if pb <= pc else up_left
                line[i] = (line[i] + pred) & 0xFF
        if color_type == 6:
            alpha_max = max(alpha_max, max(line[3::4]))
        elif color_type == 4:
            alpha_max = max(alpha_max, max(line[1::2]))
        elif color_type == 3:
            for index in line:
                assert index < len(plte) // 3, \
                    "PNG 팔레트 인덱스 범위 밖"
                alpha = trns[index] if index < len(trns) else 255
                if alpha > alpha_max:
                    alpha_max = alpha
        elif color_type == 0:
            transparent = struct.unpack(">H", trns)[0]
            if any(value != transparent for value in line):
                alpha_max = 255
        elif color_type == 2:
            transparent = struct.unpack(">HHH", trns)
            for i in range(0, stride, 3):
                if tuple(line[i:i + 3]) != transparent:
                    alpha_max = 255
                    break
        prev = line
    assert alpha_max > 0, "PNG 전부 투명"
    return width, height


def read_4lpk(path: Path):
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
        entries.append((name, offset, csize, size, crc))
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
    for prefix in REQUIRED_PREFIXES:
        assert any(name.startswith(prefix) for name in items), \
            f"필수 자원 누락: {prefix}*"
    for entry in REQUIRED_ENTRIES:
        assert entry in items, f"필수 자원 누락: {entry}"
    total = pack(items, out_path)
    back = read_4lpk(out_path)
    assert back == items, "round-trip mismatch"
    print(f"{args.out}: {len(items)} entries, {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
