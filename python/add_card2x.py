#!/usr/bin/env python3
"""사용자가 2x 업스케일링한 아이템 카드 PNG를 dice.pak에 넣는다.

원본 CRD 카드(정면 72x103, 손패 57x70)를 추출해 사용자가
Waifu2x 2x로 키운 PNG 44장(카드 22종 x frame0/frame1)을
CRD2X/<번호>_frame<프레임>.png 항목으로 추가한다. 앱은
cardFrame에서 이 PNG를 먼저 읽고 scale=2로 열어 표시 크기를
원본 57x70/72x103 그대로 유지한다. 원본 CRD 항목은 폴백으로
그대로 남는다.
"""
import re
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from pack_dice import (assert_2x_matches_original,
                       assert_out_path_available,
                       split_force_flag,  # noqa: E402
                       check_zip_limits, pack, prune_prefix,
                       read_4lpk, read_zip_entry,
                       normalize_png_bytes,
                       replacement_summary, validate_png)
from sprite_decode import decode_frame, parse_sprites  # noqa: E402

EXPECTED = {0: (144, 206), 1: (114, 140)}
# 원본 CRD 카드 22종 고정. pak에서 카드가 빠져도 기대
# 집합이 함께 줄어 성공하지 않는다(60회차).
def parse_card2x_name(name):
    """카드 2x 파일명에서 (카드 ID, 프레임)을 뽑는다.

    frame 토큰이 둘 이상이면 탐욕적 정규식이 뒤쪽을
    채택하던 것을 막고 모호한 이름으로 거부한다(78회차).
    """
    # frame 토큰은 파일명에서만 센다(96회차). 폴더명에
    # frame 토큰이 있어도 정상 파일을 거부하지 않는다.
    base = name.replace("\\", "/").rsplit("/", 1)[-1]
    tokens = re.findall(r"_frame([01])_", base)
    assert len(tokens) == 1, f"frame 토큰 {len(tokens)}개: {name}"
    m = re.fullmatch(
        r"([0-9]{4})_[^/]*_frame([01])_.+\.png",
        base, re.IGNORECASE)
    assert m, name
    return m.group(1), int(m.group(2))


EXPECTED_CARD_IDS = {
    "0008", "0009", "0010", "0011", "0012", "0013", "0014",
    "0015", "0016", "0017", "0026", "0028", "0029", "0030",
    "0031", "0032", "0033", "0034", "0035", "0038", "0039",
    "0040",
}




def main():
    # 인자 개수를 검사한다. 없으면 IndexError, 여분은
    # 조용히 무시되던 것을 막는다(70회차).
    # --out을 주면 입력 pak을 덮지 않고 따로 쓴다
    # (100회차). 기본은 기존 제자리 갱신이다.
    argv, force = split_force_flag(sys.argv[1:])
    out_path = None
    if len(argv) == 4 and argv[2] == "--out":
        out_path = Path(argv[3])
        argv = argv[:2]
    if len(argv) != 2:
        print(f"사용법: {sys.argv[0]} <dice.pak> <zip> "
              "[--out <출력 pak>] [--force]",
              file=sys.stderr)
        return 2
    pak_path = Path(argv[0])
    zip_path = Path(argv[1])
    if out_path is None:
        out_path = pak_path
    # --out이 입력 pak 아닌 기존 파일을 덮지 않게 한다
    # (174회차 14번). 제자리 갱신은 허용한다.
    assert_out_path_available(out_path, [pak_path], force)
    assert out_path.resolve() != zip_path.resolve(), \
        "출력 pak과 zip 경로가 같음"
    assert pak_path.resolve() != zip_path.resolve(), \
        "pak과 zip 경로가 같음"
    items = read_4lpk(pak_path)
    before_items = dict(items)
    before = len(items)
    # 기대 집합은 pak 안 원본 CRD 카드 전종 x frame0/1이다.
    # 중복 1건+누락 1건이 함께 있어도 개수만으로는
    # 통과하던 구멍을 막는다(46회차).
    # CRD/0008x.crd 같은 비정규 항목이 섞여도 통과하지
    # 않는다(96회차). NNNN.crd 정규형만 카드로 센다.
    crd_entries = [k for k in items
                   if k.startswith("CRD/") and k.endswith(".crd")]
    assert all(re.fullmatch(r"CRD/[0-9]{4}\.crd", k)
               for k in crd_entries), crd_entries
    card_ids = sorted(k[4:8] for k in crd_entries)
    assert len(card_ids) == len(set(card_ids)), card_ids
    assert set(card_ids) == EXPECTED_CARD_IDS, (
        f"pak CRD 카드 집합 불일치: 누락 "
        f"{sorted(EXPECTED_CARD_IDS - set(card_ids))} "
        f"추가 {sorted(set(card_ids) - EXPECTED_CARD_IDS)}")
    # 미출시 오딘 0032는 CardList 풀(21종)에 없어 앱이
    # 읽지 않는다. 2배본을 새로 넣지 않고 기존 잔류도
    # prune으로 지운다(134회차 16번). 현재 pak의
    # 96,591바이트는 다음 재생성 때 빠진다.
    expected = {(cid, frame) for cid in card_ids
                if cid != "0032" for frame in (0, 1)}
    seen = set()
    added = 0
    with zipfile.ZipFile(zip_path) as z:
        check_zip_limits(z)
        for name in z.namelist():
            # 디렉터리·__MACOSX 등 비PNG는 건너뛴다
            # (49회차). 폴더 접두도 허용한다(50회차).
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            card_id, frame = parse_card2x_name(name)
            # 보관 zip에 든 미출시 오딘 0032는 넣지
            # 않고 건너뛴다(194-13). 잔류 2배본은
            # 아래 prune이 지운다.
            if card_id == "0032":
                continue
            assert card_id in EXPECTED_CARD_IDS, \
                f"카드풀 밖 ID: {name}"
            assert (card_id, frame) not in seen, (
                f"중복 항목: {name}")
            seen.add((card_id, frame))
            data = read_zip_entry(z, name)
            # 기대 치수는 pak 안 원본 CRD 프레임의 2배다.
            sprites, _ = parse_sprites(
                items[f"CRD/{card_id}.crd"])
            original = sprites[0].frames[frame]
            assert (original.width * 2,
                    original.height * 2) == EXPECTED[frame]
            validate_png(data, EXPECTED[frame])
            # 같은 치수 다른 카드로 바꿔 넣은 경우를
            # 내용으로 잡는다(135회차 13번).
            from PIL import Image
            original_image = Image.frombytes(
                "RGBA", (original.width, original.height),
                decode_frame(original,
                             sprites[0].palette))
            assert_2x_matches_original(
                data, original_image,
                f"CRD2X/{card_id}_frame{frame}.png")
            # 무손실 정규화(187-11·14): optimize 재인코딩과
            # sRGB 등 보조 청크 제거.
            items[f"CRD2X/{card_id}_frame{frame}.png"] = \
                normalize_png_bytes(data)
            added += 1
    assert seen == expected, (
        f"누락 {sorted(expected - seen)} "
        f"카드풀 밖 {sorted(seen - expected)}")
    assert added == len(expected), added
    # 접두사 잔류 항목을 지우고 보고한다(72회차).
    removed = prune_prefix(items, "CRD2X/", {f"CRD2X/{cid}_frame{frame}.png" for cid, frame in expected})
    if removed:
        print(f"잔류 {len(removed)}개 제거: {removed}")
    items = dict(sorted(items.items()))
    total = pack(items, out_path)
    assert read_4lpk(out_path) == items, "round-trip mismatch"
    print(f"{out_path}: {before} -> {len(items)} entries "
          f"(+{added} CRD2X, " + replacement_summary(
              before_items, items, "CRD2X/") +
          f"), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
