#!/usr/bin/env python3
"""맵 바닥 배경을 dice.pak에 넣는다.

사용자가 준 파일 6장:
- bgtile 2배 PNG -> BG/bgtile2x.png
  (원본 IMG/bgtile.bmp 725x485의 정확히 2배)
- 마을 JPEG -> BG/village.jpg
- 청록 숲 JPEG -> BG/forest.jpg
- 보라 절벽 JPEG -> BG/cliff.jpg
- 얼음 동굴 JPEG -> BG/ice.jpg
- 어두운 동굴 JPEG -> BG/cave.jpg

가로 1920을 넘는 배경은 비율을 유지해 가로 1920으로
줄여 JPEG 품질 88로 다시 저장한다. 그 이하라도
1MB를 넘는 과대 인코딩(어두운 동굴 1600x1792
2,050,434바이트)은 같은 치수 품질 88로 다시 저장해
약 1.31MB를 줄인다(186-10). 나머지는 원본 바이트
그대로 넣는다.
앱은 설정의 맵 배경 선택(자동/원본 마을/마을/청록
숲/보라 절벽/얼음 동굴/어두운 동굴)에 따라 깔고,
자동은 분류·맵 ID별로 번갈아 배정한다. 원본 마을은
업스케일 토글이 켜져 있으면 bgtile2x를 먼저 쓴다.
원본 bgtile.bmp는 폴백으로 그대로 남는다.
"""
import io
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from pack_dice import (BG_BACKDROPS,
                       assert_out_path_available,
                       split_force_flag,  # noqa: E402
                       assert_2x_matches_original, pack,
                       prune_prefix, read_4lpk,
                       normalize_png_bytes,
                       replacement_summary, validate_png,
                       validate_resource_content)

# 입력 파일명 -> pak 항목. 이 순서의 인자로 받는다:
# bgtile2x village forest cliff ice cave. 파일명에 다른
# 배경 이름이 들어 있으면 맞바꾼 인자로 보고 거부한다
# (174회차 10번). forest/cliff/ice는 치수가 같아 내용
# 검사만으로는 맞바꿈을 잡을 수 없다.
BACKGROUND_ENTRIES = (
    "BG/bgtile2x.png",
    "BG/village.jpg",
    "BG/forest.jpg",
    "BG/cliff.jpg",
    "BG/ice.jpg",
    "BG/cave.jpg",
)

MAX_BACKDROP_WIDTH = 1920

# 배경 역할별 파일명 토큰. 입력 파일명에 다른 역할
# 토큰이 있으면 순서가 바뀐 것이다.
BACKGROUND_NAME_TOKENS = (
    ("bgtile",),
    ("village", "마을"),
    ("forest", "숲"),
    ("cliff", "절벽"),
    ("ice", "얼음"),
    ("cave", "어두운"),
)


def assert_background_input_names(inputs):
    """입력 파일명 토큰과 인자 순서가 맞는지 본다."""
    for index, input_path in enumerate(inputs):
        name = Path(input_path).name.lower()
        for role, tokens in enumerate(
                BACKGROUND_NAME_TOKENS):
            if role == index:
                continue
            for token in tokens:
                assert token not in name, (
                    f"배경 입력 순서 의심: {input_path}는 "
                    f"{BACKGROUND_ENTRIES[role]} 이름인데 "
                    f"{BACKGROUND_ENTRIES[index]} 자리에 있음")



def _backdrop_bytes(data: bytes) -> bytes:
    """가로 1920 초과는 줄이고, 과대 인코딩은 다시 쓴다.

    186-10: 동굴 배경만 1600x1792에 2,050,434바이트로
    다른 배경의 3.6~7.1배였다. 1MB 초과 JPEG는 같은
    치수 품질 88로 재인코딩하되, 결과가 더 크면 원본을
    유지한다.
    """
    from PIL import Image
    with Image.open(io.BytesIO(data)) as opened:
        assert opened.format == "JPEG", opened.format
        if opened.width <= MAX_BACKDROP_WIDTH \
                and len(data) <= 1_000_000:
            return data
        width = min(opened.width, MAX_BACKDROP_WIDTH)
        height = round(opened.height * width / opened.width)
        resized = opened.convert("RGB").resize(
            (width, height), Image.LANCZOS)
        buffer = io.BytesIO()
        resized.save(buffer, format="JPEG", quality=88)
        encoded = buffer.getvalue()
        return encoded if len(encoded) < len(data) else data


def main():
    argv, force = split_force_flag(sys.argv[1:])
    out_path = None
    if len(argv) == 9 and argv[7] == "--out":
        out_path = Path(argv[8])
        argv = argv[:7]
    if len(argv) != 7:
        print(f"사용법: {sys.argv[0]} <dice.pak> "
              "<bgtile2x.png> <village.jpg> <forest.jpg> "
              "<cliff.jpg> <ice.jpg> <cave.jpg> "
              "[--out <출력 pak>] [--force]", file=sys.stderr)
        return 2
    pak_path = Path(argv[0])
    inputs = [Path(arg) for arg in argv[1:]]
    if out_path is None:
        out_path = pak_path
    # --out이 입력 pak 아닌 기존 파일을 덮지 않게 한다
    # (174회차 14번). 제자리 갱신은 허용한다.
    assert_out_path_available(out_path, [pak_path], force)
    assert_background_input_names(inputs)
    for input_path in inputs:
        assert out_path.resolve() != input_path.resolve(), \
            "출력 pak과 입력 경로가 같음"
        assert pak_path.resolve() != input_path.resolve(), \
            "pak과 입력 경로가 같음"
    items = read_4lpk(pak_path)
    before_items = dict(items)
    before = len(items)
    assert "IMG/bgtile.bmp" in items
    from PIL import Image
    original = Image.open(
        io.BytesIO(items["IMG/bgtile.bmp"])).convert("RGBA")

    # bgtile 2배본: Waifu2x 출력은 알파 없는 RGB라
    # 픽셀은 그대로 두고 RGBA로 다시 인코딩한다.
    data = inputs[0].read_bytes()
    with Image.open(io.BytesIO(data)) as opened:
        assert opened.format == "PNG", opened.format
        if opened.mode != "RGBA":
            buffer = io.BytesIO()
            opened.convert("RGBA").save(buffer, format="PNG")
            data = buffer.getvalue()
    validate_png(data, (original.width * 2,
                        original.height * 2),
                 allow_opaque=True)
    # 내용 대조. 다른 그림을 맞바꿔 넣으면 걸린다.
    assert_2x_matches_original(
        data, original, "BG/bgtile2x.png")
    # 불투명 타일은 RGB·optimize로 정규화한다
    # (187-12의 PNG 유지안). JPEG 전환은 항목명과
    # 앱 경로가 함께 바뀌어야 해 여기서 하지 않는다.
    items["BG/bgtile2x.png"] = normalize_png_bytes(
        data, opaque_to_rgb=True)

    # 새 배경 JPEG 5장은 가로 1920으로 줄여 넣고
    # pack 검증(구조·치수)으로 확인한다.
    for entry, input_path in zip(
            BACKGROUND_ENTRIES[1:], inputs[1:]):
        data = _backdrop_bytes(input_path.read_bytes())
        validate_resource_content(entry, data)
        assert entry in BG_BACKDROPS, entry
        items[entry] = data

    removed = prune_prefix(
        items, "BG/", set(BACKGROUND_ENTRIES))
    if removed:
        print(f"잔류 {len(removed)}개 제거: {removed}")
    items = dict(sorted(items.items()))
    total = pack(items, out_path)
    assert read_4lpk(out_path) == items, \
        "round-trip mismatch"
    print(f"{out_path}: {before} -> {len(items)} entries "
          f"({len(BACKGROUND_ENTRIES)} BG, "
          + replacement_summary(
              before_items, items, "BG/")
          + f"), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
