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
import struct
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


def collect_client(client_dir: Path):
    items = {}
    for pak_name, wanted in CLIENT_ENTRIES.items():
        pak = client_dir / pak_name
        if not pak.exists():
            print(f"경고: {pak} 없음, 건너뜀")
            continue
        for name, data in read_pak(pak):
            if wanted is None or name in wanted:
                items[f"{pak.stem}/{name}"] = data
    return items


def collect(dice_dir: Path):
    items = {}  # path -> bytes
    for pak in sorted(dice_dir.glob("*.pak")):
        for name, data in read_pak(pak):
            items[f"{pak.stem}/{name}"] = data
    for extra in sorted(dice_dir.iterdir()):
        if extra.is_file() and extra.suffix != ".pak":
            items[extra.name] = extra.read_bytes()
        elif extra.is_dir():
            for f in sorted(extra.iterdir()):
                if f.is_file():
                    items[f"{extra.name}/{f.name}"] = f.read_bytes()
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
    out.write_bytes(MAGIC + struct.pack("<II", VERSION, len(items)) + index + body)
    return offset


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
        items.update(collect_client(Path(args.client_dir)))
        items = dict(sorted(items.items()))
    total = pack(items, Path(args.out))
    back = read_4lpk(Path(args.out))
    assert back == items, "round-trip mismatch"
    print(f"{args.out}: {len(items)} entries, {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
