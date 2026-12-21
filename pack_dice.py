#!/usr/bin/env python3
"""Dice 자원과 메인 클라이언트 UI 자원 일부를 단일 PAK(4LPK)로 재포장한다.

4LPK 포맷 (리틀엔디언):
  magic '4LPK', u32 version=1, u32 count
  인덱스: 항목마다 u16 이름길이, 이름(UTF-8, '/' 경로), u64 오프셋, u64 압축크기, u64 원본크기, u32 CRC32(원본)
  데이터는 항목별 raw deflate 압축
  데이터: 인덱스 뒤에 항목 데이터가 순서대로 이어짐. 오프셋은 파일 시작 기준.
원본 PAK 안의 엔트리를 풀어 경로로 넣으므로 앱은 중첩 PAK를 해석할 필요가 없다.
"""
import argparse
import binascii
import os
import struct
import tempfile
import zlib
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from extract_pak import read_pak  # noqa: E402

MAGIC = b"4LPK"
VERSION = 1


# 메인 클라이언트 PAK에서 가져오는 UI 자원. Dice 밖 자원이라
# --client-dir를 줄 때만 들어간다. 없으면 앱이 기존 화면으로 폴백한다.
# CardData: 체스맨 초상 chm_*.gif 전부. MainFrame: 로고/벽지 일부.
# Registry: 치비 아바타 SAva 14종.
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


def _add_item(items, name, data):
    # 중복 이름 무음 덮어씀 방지(49회차).
    assert name not in items, f"중복 항목: {name}"
    items[name] = data


def collect_client(client_dir: Path):
    items = {}
    for pak_name, wanted in CLIENT_ENTRIES.items():
        pak = client_dir / pak_name
        if not pak.exists():
            print(f"경고: {pak} 없음, 건너뜀")
            continue
        for name, data in read_pak(pak):
            if wanted is None or name in wanted:
                _add_item(items, f"{pak.stem}/{name}", data)
    return items


def collect(dice_dir: Path):
    items = {}  # path -> bytes
    for pak in sorted(dice_dir.glob("*.pak")):
        for name, data in read_pak(pak):
            _add_item(items, f"{pak.stem}/{name}", data)
    for extra in sorted(dice_dir.iterdir()):
        if extra.is_file() and extra.suffix != ".pak":
            _add_item(items, extra.name, extra.read_bytes())
        elif extra.is_dir():
            for f in sorted(extra.iterdir()):
                if f.is_file():
                    _add_item(items, f"{extra.name}/{f.name}",
                              f.read_bytes())
    return dict(sorted(items.items()))


def pack(items, out: Path):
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
    # 제자리 덮어쓰기 중단으로 기존 정상 pak이 잘리지
    # 않게 같은 폴더 임시 파일에 쓰고 원자적으로
    # 교체한다(48회차).
    out.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(
        dir=out.parent, prefix=out.name + ".", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(payload)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp_name, out)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise
    return offset


def validate_png(data: bytes, expected_size=None):
    """2x PNG 전수 검증(48회차).

    청크 CRC, IHDR 치수, IDAT 실제 디코딩(언필터),
    알파 채널 존재까지 본다. 기대 치수를 주면 정확히
    그 크기여야 한다. 반환값은 (너비, 높이)다.
    """
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "PNG 아님"
    pos = 8
    width = height = None
    bit_depth = color_type = None
    idat = bytearray()
    seen_iend = False
    has_trns = False
    while pos + 8 <= len(data):
        length = struct.unpack_from(">I", data, pos)[0]
        kind = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + length]
        assert len(chunk) == length, "PNG 청크 잘림"
        crc = struct.unpack_from(
            ">I", data, pos + 8 + length)[0]
        assert binascii.crc32(kind + chunk) & 0xFFFFFFFF == crc, \
            f"PNG 청크 CRC 불일치 {kind!r}"
        if kind == b"IHDR":
            (width, height, bit_depth, color_type,
             comp, filt, interlace) = struct.unpack(
                ">IIBBBBB", chunk)
            assert comp == 0 and filt == 0 and interlace == 0, \
                "PNG 압축/필터/인터레이스 미지원"
        elif kind == b"IDAT":
            idat += chunk
        elif kind == b"tRNS":
            has_trns = True
        elif kind == b"IEND":
            seen_iend = True
            pos += 12 + length
            break
        pos += 12 + length
    assert seen_iend and width and height, "PNG 구조 깨짐"
    assert pos == len(data), "PNG 뒤에 쓰레기 바이트"
    if expected_size is not None:
        assert (width, height) == expected_size, \
            ((width, height), expected_size)
    # 알파 채널(컬러타입 4/6)이나 tRNS가 있어야 한다.
    assert color_type in (4, 6) or has_trns, "PNG 알파 없음"
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color_type]
    assert bit_depth == 8, f"PNG 비트깊이 {bit_depth}"
    raw = zlib.decompress(bytes(idat))
    stride = width * channels
    assert len(raw) == height * (stride + 1), "PNG 픽셀 크기 불일치"
    # 언필터까지 수행해 실제 디코딩 가능함을 확인하고
    # 알파가 전부 0인 투명 이미지를 거른다.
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
        else:
            alpha_max = 255
        prev = line
    assert alpha_max > 0, "PNG 전부 투명"
    return width, height


def read_4lpk(path: Path):
    raw = path.read_bytes()
    assert raw[:4] == MAGIC, "bad magic"
    version, count = struct.unpack_from("<II", raw, 4)
    assert version == VERSION
    pos = 12
    items = {}
    for _ in range(count):
        (nl,) = struct.unpack_from("<H", raw, pos)
        pos += 2
        name = raw[pos:pos + nl].decode()
        pos += nl
        offset, csize, size, crc = struct.unpack_from("<QQQI", raw, pos)
        pos += 28
        data = zlib.decompress(raw[offset:offset + csize], -15)
        assert len(data) == size, name
        assert binascii.crc32(data) & 0xFFFFFFFF == crc, name
        assert name not in items, f"중복 항목: {name}"
        items[name] = data
    return items


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dice_dir", help="extracted/4LEAF/Dice 폴더")
    ap.add_argument("--client-dir",
                    help="extracted/4LEAF 폴더 (메인 클라이언트 UI 자원)")
    ap.add_argument("--out", default="dice.pak")
    args = ap.parse_args()

    items = collect(Path(args.dice_dir))
    if args.client_dir:
        for name, data in collect_client(
                Path(args.client_dir)).items():
            _add_item(items, name, data)
        items = dict(sorted(items.items()))
    total = pack(items, Path(args.out))
    back = read_4lpk(Path(args.out))
    assert back == items, "round-trip mismatch"
    print(f"{args.out}: {len(items)} entries, {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
