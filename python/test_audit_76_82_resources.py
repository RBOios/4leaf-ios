#!/usr/bin/env python3
"""76~82회차 검수 자원/도구/문서/사운드 56건 적용 확인.

규칙/AI/세이브와 방 대전 항목은 넣지 않는다. repo/와
ios-port/tools/ 양쪽 배치에서 Swift 원본·dice.pak·원본
extracted를 찾으며, 못 찾으면 조용히 건너뛰지 않고
실패한다. dice.pak은 재포장하지 않고 현재본을 고정한다.
"""
import binascii
import hashlib
import io
import json
import random
import struct
import subprocess
import sys
import tempfile
import unicodedata
import zipfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from dice_parse import (  # noqa: E402
    parse_abl, parse_chr, parse_crd, parse_dmo, parse_dmp,
    parse_mve, parse_tis)
from extract_pak import read_pak  # noqa: E402
from pack_dice import (  # noqa: E402
    collect, collect_client, pack, read_4lpk, validate_png)
from sprite_decode import (  # noqa: E402
    Frame, decode_frame, parse_animations, write_png)
from add_card2x import parse_card2x_name  # noqa: E402
from simulate_rules import goal_distances, simulate_game  # noqa: E402


def read(name):
    path = HERE / name
    if not path.exists():
        path = HERE.parents[1] / "repo" / name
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
                ">I",
                binascii.crc32(kind + body) & 0xFFFFFFFF))


def make_png(color_type=6, extra=(), raw=None):
    ihdr = struct.pack(">IIBBBBB", 1, 1, 8, color_type, 0, 0, 0)
    if raw is None:
        raw = {6: b"\0\xff\0\0\xff", 2: b"\0\xff\xff\xff",
               0: b"\0\xff", 3: b"\0\0"}[color_type]
    data = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr)
    for kind, body in extra:
        data += png_chunk(kind, body)
    data += png_chunk(b"IDAT", zlib.compress(raw))
    data += png_chunk(b"IEND", b"")
    return data


def make_original_pak(entries):
    header = bytearray(struct.pack("<I", len(entries)))
    body = bytearray()
    for name, data in entries:
        raw_name = name if isinstance(name, bytes) \
            else name.encode("cp949")
        header += raw_name.ljust(20, b"\0")[:20]
        header += struct.pack(
            "<II", len(body), len(body) + len(data) - 1)
        body += data
    return bytes(b ^ 0xFF for b in header) + bytes(body)


def main():
    app = read("FourLeafApp.swift")
    sound = read("SoundManager.swift")

    # dice.pak 현재본 고정. 재포장 없음.
    path = pak_path()
    raw_pak = path.read_bytes()
    assert len(raw_pak) == 30256721, len(raw_pak)
    assert hashlib.md5(raw_pak).hexdigest() == \
        "6e016e8526f54170fd10aefe6d1513f7"
    items = read_4lpk(path)
    assert len(items) == 1037
    extracted = extracted_path()

    # 원본·현재본 전수 파싱이 새 검증에 걸리지 않는다.
    for name, data in items.items():
        if name.startswith("CHR/"):
            assert parse_chr(data)["version"] == "1.0"  # 76-8
        elif name.startswith("ABL/"):
            parse_abl(data)
        elif name.startswith("TIS/"):
            parse_tis(data)
        elif name.startswith("CRD/") and name.endswith(".crd"):
            parse_crd(data)
        elif name.endswith(".dmp"):
            parse_dmp(data)
        elif name.endswith(".dmo"):
            parse_dmo(data)
        elif name.endswith(".mve"):
            parse_mve(data)
        elif name.endswith(".png"):
            validate_png(data)
    slot_total = sum(
        len(parse_animations(data)) for name, data in items.items()
        if name.split("/")[0] in ("OBS", "OBS2", "OBS3"))
    assert slot_total == 2573, slot_total
    assert len(collect(extracted / "Dice")) == 724
    assert len(collect_client(extracted)) == 122

    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)

        # 76-9 parse_mve 둘째 u32·dir/link 범위.
        def mve(second=0, direction=13, link=0):
            return struct.pack(
                "<9I", 1, second, 1, direction, 0, 0, link, 0, 0)
        parse_mve(mve())
        expect_error(lambda: parse_mve(mve(second=999)), "MVE 둘째 u32")
        expect_error(lambda: parse_mve(mve(direction=99)), "MVE dir")
        expect_error(lambda: parse_mve(mve(link=99)), "MVE link")

        # 77-8 parse_dmo.
        expect_error(lambda: parse_dmo(struct.pack("<I", 0)), "DMO 0개")
        for obj in [(-999, 0, 1100, 100), (0, -999, 1100, 100),
                    (0, 0, 999999, 100), (0, 0, 1100, -1)]:
            data = struct.pack("<Iiiii", 1, *obj)
            expect_error(lambda data=data: parse_dmo(data),
                         f"DMO {obj}")

        # 78-13 parse_dmp 타일표 0·미등록 셀.
        def dmp(tile_name, cell):
            data = bytearray(272 + 128 + 4 + 16)
            struct.pack_into("<II", data, 0, 1, 1)
            # DMP 헤더 작성자·날짜·버전(141회차 11번).
            data[78:86] = b"hangyu10"
            date = "01-02-08 오후 5:06:44".encode("cp949")
            data[142:142 + len(date)] = date
            data[206:209] = b"1.0"
            struct.pack_into("<I", data, 272, 1)
            data[276:276 + 8] = b"0000.tis"
            name = tile_name.encode("cp949")
            data[340:340 + len(name)] = name
            cell_bytes = cell.encode("cp949")
            data[404:404 + len(cell_bytes)] = cell_bytes
            return bytes(data)
        parse_dmp(dmp("시작", "시작"))
        expect_error(lambda: parse_dmp(dmp("시작", "종료")),
                     "DMP 미등록 셀")
        zero_tiles = bytearray(276 + 16)
        struct.pack_into("<II", zero_tiles, 0, 1, 1)
        expect_error(lambda: parse_dmp(bytes(zero_tiles)),
                     "DMP 타일표 0")

        # 82-9/10/11 parse_abl/tis/crd 범위.
        expect_error(lambda: parse_abl(bytes(336)), "ABL 전부 0")
        abl = bytearray(items["ABL/0019.abl"])
        struct.pack_into("<I", abl, 252, 999999)
        expect_error(lambda: parse_abl(bytes(abl)), "ABL gauge")
        abl = bytearray(items["ABL/0019.abl"])
        abl[260:324] = bytes(64)
        expect_error(lambda: parse_abl(bytes(abl)), "ABL 빈 이름")
        tis = bytearray(items["TIS/0000.tis"])
        struct.pack_into("<HH", tis, 272, 65535, 65535)
        struct.pack_into("<H", tis, 282, 65535)
        expect_error(lambda: parse_tis(bytes(tis)), "TIS 범위")
        expect_error(lambda: parse_tis(bytes(284)), "TIS 크기")
        for offset, value in [(324, 999), (328, 888), (332, 0)]:
            crd = bytearray(items["CRD/0008.crd"])
            struct.pack_into("<I", crd, offset, value)
            expect_error(lambda crd=crd: parse_crd(bytes(crd)),
                         f"CRD @{offset}={value}")
        crd = bytearray(items["CRD/0008.crd"])
        crd[0:64] = bytes(64)
        expect_error(lambda: parse_crd(bytes(crd)), "CRD 빈 이름")
        expect_error(lambda: parse_crd(bytes(336)), "CRD 크기")

        # 76-10/77-9/77-10/80-15 pack 사전 검증·권한.
        out = tmp / "out.pak"
        out.write_bytes(b"OLD")
        for bad, label in [
                ({}, "빈 집합"),
                ({"../evil.obs": b"x"}, "../ 이름"),
                ({"OBS/A.obs": b"1", "obs/a.obs": b"2"},
                 "대소문자 중복"),
                ({"OBS/UPPER.OBS": b"x"}, "대문자 확장자"),
                ({"a" * 304 + ".txt": b"x"}, "이름 308바이트"),
                ({f"f{i}.txt": b"x" for i in range(10001)},
                 "항목 10001개"),
                ({"big.bin": bytes(64_000_001)}, "항목 64MB 초과")]:
            expect_error(lambda bad=bad: pack(bad, out), label)
            assert out.read_bytes() == b"OLD", label
        nfc = unicodedata.normalize("NFC", "OBS/café.obs")
        nfd = unicodedata.normalize("NFD", "OBS/café.obs")
        assert nfc != nfd
        expect_error(lambda: pack({nfc: b"1", nfd: b"2"}, out),
                     "NFC/NFD 중복")
        assert out.read_bytes() == b"OLD"
        out.chmod(0o644)
        pack({"a.txt": b"hello"}, out)
        assert out.stat().st_mode & 0o777 == 0o644
        assert read_4lpk(out) == {"a.txt": b"hello"}

        # 77-10 read_4lpk 앱 상한.
        def raw_4lpk(count, name=b"a.txt", size=1):
            comp = zlib.compress(b"x")[2:-4]
            index = struct.pack("<H", len(name)) + name
            index += struct.pack(
                "<QQQI", 12 + 2 + len(name) + 28,
                len(comp), size, binascii.crc32(b"x") & 0xFFFFFFFF)
            return (b"4LPK" + struct.pack("<II", 1, count)
                    + index + comp)
        bad = tmp / "bad.pak"
        for data, label in [
                (raw_4lpk(0), "항목 0개"),
                (raw_4lpk(10001), "항목 10001개"),
                (raw_4lpk(1, b"a" * 304 + b".txt"), "이름 과대"),
                (raw_4lpk(1, size=64_000_001), "항목 과대")]:
            bad.write_bytes(data)
            expect_error(lambda: read_4lpk(bad), label)

        # 77-9 collect NFC/NFD, 80-8 collect stem.
        dice_dir = tmp / "Dice"
        (dice_dir / "OBS").mkdir(parents=True)
        (dice_dir / "OBS" / unicodedata.normalize(
            "NFC", "café.obs")).write_bytes(b"1")
        (dice_dir / "OBS" / unicodedata.normalize(
            "NFD", "café.obs")).write_bytes(b"2")
        expect_error(lambda: collect(dice_dir), "collect NFD")
        stem_dir = tmp / "StemDice"
        stem_dir.mkdir()
        (stem_dir / " OBS.pak").write_bytes(
            make_original_pak([("x.obs", b"1")]))
        expect_error(lambda: collect(stem_dir), "collect stem 공백")

        # 82-12 collect_client 필수 항목.
        client = tmp / "client"
        client.mkdir()
        (client / "CardData.pak").write_bytes(
            make_original_pak([("junk.gif", b"1")]))
        (client / "MainFrame.pak").write_bytes(make_original_pak(
            [(name, b"1") for name in
             ("SnapLogo.gif", "Title.gif", "wallpaper.gif",
              "Pannel.gif")]))
        (client / "Registry.pak").write_bytes(make_original_pak(
            [(f"SAva{n:02d}.gif", b"1") for n in
             list(range(7)) + list(range(80, 87))]))
        (client / "Setup.pak").write_bytes(
            make_original_pak([("junk.gif", b"1")]))
        expect_error(lambda: collect_client(client),
                     "collect_client junk만")

        # 76-12/78-9/79-12/80-14 validate_png.
        plte = (b"PLTE", b"\xff\0\0")
        validate_png(make_png(3, [plte, (b"tRNS", b"\x80")]))
        validate_png(make_png(0, [(b"tRNS", struct.pack(">H", 0))]))
        validate_png(make_png(
            2, [(b"tRNS", struct.pack(">HHH", 0, 0, 0))]))
        for data, label in [
                (make_png(3, [plte, (b"tRNS", b"")]),
                 "팔레트 빈 tRNS"),
                (make_png(0, [(b"tRNS",
                               struct.pack(">H", 256))]),
                 "그레이 투명값 256"),
                (make_png(2, [(b"tRNS",
                               struct.pack(">HHH", 256, 0, 0))]),
                 "RGB 투명값 256"),
                (make_png(6, [(b"\0\0\0\0", b"1234")]),
                 "청크 타입 NUL"),
                (make_png(6, [(b"ab\0d", b"1234")]),
                 "청크 타입 깨짐"),
                (make_png(3, [(b"tRNS", b"\x80"), plte]),
                 "tRNS가 PLTE 앞"),
                (make_png(3, [plte, (b"gAMA", b"\0\0\0\1"),
                              (b"tRNS", b"\x80")]),
                 "gAMA가 PLTE 뒤"),
                (make_png(6, [(b"iCCP", b"a\0\0x"),
                              (b"iCCP", b"b\0\0y")]),
                 "iCCP 중복"),
                (make_png(6, [(b"bKGD", bytes(6)),
                              (b"bKGD", bytes(6))]),
                 "bKGD 중복"),
                (make_png(6, [(b"pHYs",
                               struct.pack(">IIB", 0, 0, 0))]),
                 "pHYs 둘 다 0")]:
            expect_error(lambda data=data: validate_png(data), label)
        # 현재 pak pHYs (0,1,0)은 허용한다.
        validate_png(make_png(
            6, [(b"pHYs", struct.pack(">IIB", 0, 1, 0))]))

        # 76-11/78-11/81-10 extract_pak CLI.
        def run_extract(*args):
            return subprocess.run(
                [sys.executable, str(HERE / "extract_pak.py"),
                 *map(str, args)],
                capture_output=True, text=True)
        abl_pak = tmp / "ABL.pak"
        abl_pak.write_bytes(make_original_pak(
            [("0019.abl", b"data")]))
        catalog_dir = tmp / "catalog-dir"
        catalog_dir.mkdir()
        result = run_extract(
            abl_pak, "--out", tmp / "ext1",
            "--catalog", catalog_dir)
        assert result.returncode != 0, result.stdout
        assert not (tmp / "ext1").exists()
        dot_pak = tmp / "..pak"
        dot_pak.write_bytes(make_original_pak([("x.obs", b"1")]))
        result = run_extract(dot_pak, "--out", tmp / "ext2")
        assert result.returncode != 0, result.stdout
        assert not (tmp / "ext2").exists()
        dest = tmp / "ext3" / "ABL"
        dest.mkdir(parents=True)
        result = run_extract(
            abl_pak, "--out", tmp / "ext3",
            "--catalog", dest / "catalog.json")
        assert result.returncode != 0, result.stdout
        assert list(dest.iterdir()) == []
        result = run_extract(
            abl_pak, "--out", tmp / "ext4",
            "--catalog", tmp / "ext4" / "catalog.json")
        assert result.returncode == 0, result.stderr
        assert (tmp / "ext4" / "catalog.json").exists()
        assert (tmp / "ext4" / "ABL" / "0019.abl").exists()

        # 76-14/77-12 dice_parse CLI.
        def run_parse(*args):
            return subprocess.run(
                [sys.executable, str(HERE / "dice_parse.py"),
                 *map(str, args)],
                capture_output=True, text=True)
        sentinel_dir = tmp / "SentinelDice"
        sentinel_dir.mkdir()
        (sentinel_dir / "OBS.pak").write_bytes(b"SENTINEL")
        result = run_parse(
            sentinel_dir, "--maplist-json",
            sentinel_dir / "OBS.pak")
        assert result.returncode != 0
        assert (sentinel_dir / "OBS.pak").read_bytes() == b"SENTINEL"
        unicode_dir = tmp / "UnicodeDice"
        unicode_dir.mkdir()
        maplist = bytearray(1048 + 4)
        struct.pack_into("<II", maplist, 0, 1, 0)
        struct.pack_into("<I", maplist, 1048, 1)
        (unicode_dir / "MapList.d1").write_bytes(bytes(maplist))
        (unicode_dir / "DMP.pak").write_bytes(make_original_pak(
            [("²²²².mve".encode("cp949"), b"junk")]))
        for pak_name, entry in [
                ("CHR.pak", "CHR/0040.chr"),
                ("ABL.pak", "ABL/0019.abl"),
                ("CRD.pak", "CRD/0008.crd"),
                ("TIS.pak", "TIS/0000.tis")]:
            (unicode_dir / pak_name).write_bytes(
                make_original_pak(
                    [(entry.split("/")[1], items[entry])]))
        # 93회차: 비정규 DMP 항목은 건너뛰지 않고 거부한다.
        result = run_parse(unicode_dir)
        assert result.returncode != 0, result.stdout

        # 77-11/78-8 decode_frame, 81-9 write_png.
        expect_error(
            lambda: decode_frame(
                Frame(0, 32767, 32767, 0, 0, b""), bytes(768)),
            "거대 프레임")
        expect_error(
            lambda: decode_frame(
                Frame(6, 2, 1, 0, 0,
                      struct.pack("<HH", 1, 0) + bytes([0, 2])
                      + b"\0\1"),
                b"\xff\0\0"),
            "짧은 팔레트")
        png_out = tmp / "big.png"
        expect_error(
            lambda: write_png(
                png_out, 478, 320, bytes(478 * 320 * 4),
                scale=1000),
            "write_png scale")
        assert not png_out.exists()

        # 78-10 add_card2x 파일명.
        assert parse_card2x_name(
            "0008_카드_frame1_손패_57x70.png") == ("0008", 1)
        expect_error(
            lambda: parse_card2x_name(
                "0008_x_frame0_y_frame1_z.png"),
            "frame 토큰 둘")

        # 76-15/79-11/80-9 encode_obs, 77-13 load_frames.
        from PIL import Image
        from add_veramod_awakened import encode_obs, load_frames
        image = Image.new("RGBA", (2, 1), (0, 0, 0, 255))
        slots = [(None, None, 10, None, [], [])]
        expect_error(lambda: encode_obs([], [[(0, 10, 0)]], slots),
                     "프레임 0")
        expect_error(
            lambda: encode_obs([(image, 0, 0)], [], []), "슬롯 0")
        expect_error(
            lambda: encode_obs(
                [(image, 0, 0)], [[(0, -5, 0)]], slots),
            "duration 음수")
        expect_error(
            lambda: encode_obs(
                [(image, 0, 0)], [[(20, 5, 0)]], slots),
            "시작 틱 범위 밖")
        magenta = Image.new("RGBA", (2, 1))
        magenta.putdata([(252, 0, 252, 255), (0, 0, 0, 255)])
        expect_error(
            lambda: encode_obs(
                [(magenta, 0, 0)], [[(0, 10, 0)]], slots),
            "마젠타 컬러키 겹침")
        obs, _ = encode_obs(
            [(image, 0, 0)], [[(5, 5, 0), (0, 5, 0)]],
            [(None, None, 10, None,
              [(3, 2, 1112, 1, 0, 0)], [(1, 1, 2124)])])
        records = parse_animations(obs)[0].records
        starts = [r[0] for r in records]
        assert starts == sorted(starts), records
        frame_zip = tmp / "frames.zip"
        with zipfile.ZipFile(frame_zip, "w") as archive:
            archive.writestr("frames.json", json.dumps([{
                "id": 0, "width": 9000, "height": 9000,
                "offset_x": 0, "offset_y": 0}]))
            buffer = io.BytesIO()
            Image.new("RGBA", (1, 1)).save(buffer, "PNG")
            archive.writestr("frame_000.png", buffer.getvalue())
        expect_error(lambda: load_frames(frame_zip),
                     "load_frames 거대 PNG")

        # 80-13 애니메이션 896 쓰레기 블록.
        obs_data = items["OBS/1097.obs"]
        from sprite_decode import parse_sprites
        _, tail = parse_sprites(obs_data)
        garbage = bytearray(obs_data)
        garbage[tail:tail + 896] = b"\xab" * 896
        assert parse_animations(bytes(garbage)) == []

    # 81-8 simulate_rules 워프 거리·착지 연쇄.
    def node(link=0, route=0, target=0):
        return {"dir": 0, "x": 0, "y": 0, "link_type": link,
                "link_route": route, "link_node": target}
    routes = [{"nodes": [node(), node(10, 0, 3), node(), node()]}]
    tiles = {(0, 0): "시작", (0, 1): "워프1",
             (0, 2): "연습", (0, 3): "종료"}
    dist = goal_distances(routes, tiles)
    assert dist[(0, 1)] == 0 and dist[(0, 0)] == 1, dist
    routes = [{"nodes": [node(), node(), node(10, 0, 5),
                         node(), node(), node(), node(),
                         node(), node()]}]
    tiles = {(0, i): tile for i, tile in enumerate(
        ["시작", "연습", "워프1", "연습", "연습", "감옥",
         "연습", "연습", "종료"])}
    dist = goal_distances(routes, tiles)

    class StubRng:
        def __init__(self, values):
            self.values = list(values)

        def choice(self, _options):
            return 1

        def randint(self, _a, _b):
            return self.values.pop(0)

    # 2칸 이동해 워프 -> 감옥 착지, 탈출 뒤 이동해 종료.
    # 감옥 연쇄가 없으면 2라운드에 바로 종료한다.
    result = simulate_game(
        tiles, routes, dist, StubRng([2, 3, 3, 1, 2]), 1)
    assert result == (3, 0), result
    assert random.Random(0) is not None

    # Swift FourLeafApp 적용 확인.
    for marker in [
            "precomposedStringWithCanonicalMapping",  # 77-9
            "compression_stream_process",  # 78-14
            "remaining == 0",
            "MapList 중복 ID/분류 범위 초과",  # 79-8
            "MVE 연결 노드 범위 초과",  # 79-9
            "candidate.name == name",  # 79-10
            "CHR/NNNN.chr 정규형만 쓴다",  # 79-15
            "ABL/NNNN.abl 정규형",  # 79-15
            "spriteLayouts(in: data).first?.frameCount",  # 80-10
            "guard recordCount == 0 else { return nil }",  # 80-11
            "전 항목을 압축 해제·CRC까지 확인",  # 80-12
            "isEmptySpriteBlock",  # 80-13
            "방향값·분기 총수·본경로 0",  # 81-11
            "CHR 능력치 범위 초과",  # 81-12
            "DMP 미등록 셀 이름",  # 82-8
            "DMO 배치 범위 초과",  # 82-8
            "원본 OBS가 없어도 유효한 2x는 쓴다",  # 82-14
            "NNNN.crd 형식·중복 ID를 본다",  # 82-15
            "말미 개수·뒤 쓰레기·중복 파일명",  # 78-15
    ]:
        assert marker in app, marker
    assert "positions.count >= 16" not in app  # 79-14
    # 빌드 #110: dst_ptr/src_ptr는 non-optional이라
    # nil 초기화가 컴파일되지 않는다.
    # 빌드 #111: compression_stream_init이 구조체를
    # 초기화하므로 포인터·크기는 init 뒤에 넣어야
    # MapList.d1 압축 해제가 된다.
    assert "dst_ptr: nil" not in app
    assert "src_ptr: nil" not in app
    assert "dst_ptr: dstBase" in app
    assert "src_ptr: srcBase" in app
    init_at = app.index("compression_stream_init(")
    for assignment in [
            "stream.dst_ptr = dstBase",
            "stream.dst_size = entry.size",
            "stream.src_ptr = srcBase",
            "stream.src_size = src.count",
    ]:
        assert app.index(assignment) > init_at, assignment

    # Swift SoundManager 적용 확인.
    for marker in [
            "fresh = ChannelState()",  # 76-13
            "var bendRange = 2.0",
            "dataEntryMSBSet",  # 77-14
            "releaseLevel",  # 77-15
            "CC91 리버브도 변경 시점을 따라간다",  # 78-12
            "240초 상한 안에 시작하는 노트",  # 79-13
            "노트온 전 폴리 애프터터치",  # 81-13
            "무음·실패·누락 큐는 간격을 차지하지 않는다",  # 81-14
            "fact가 실제보다 크거나",  # 81-15
            "ADPCM 해제 출력 상한",  # 82-13
    ]:
        assert marker in sound, marker

    print("76~82회차 자원/도구/문서/사운드 56건 적용 확인 OK")


if __name__ == "__main__":
    main()
