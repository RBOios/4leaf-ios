#!/usr/bin/env python3
"""사용자가 2x 업스케일링한 맵 타일 PNG를 dice.pak에 넣는다.

원본은 dice.pak 안 TIS/*.tis 타일 스프라이트(145x97)다.
사용자가 Waifu2x 2x로 키운 PNG를 TIS2X/ 항목으로
추가한다. 앱은 업스케일 토글이 켜져 있으면 이 PNG를
먼저 읽고 scale=2로 열어 표시 크기를 원본 그대로
유지한다. 원본 항목은 폴백으로 그대로 남는다.

0012·0019 타일은 원본에서 컬러키 색상 픽셀이 투명하게
처리되는데, 업스케일 원본 PNG에서는 그 모서리가 검게
불투명하다. 그대로 넣으면 타일 모서리가 사각으로
덮이므로, 원본 알파 마스크(컬러키 투명 포함)를 2배로
키워 업스케일본 알파에 씌운다.
"""
import io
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


def parse_tile2x_name(name):
    """zip 파일명에서 타일 번호를 찾는다."""
    base = name.replace("\\", "/").rsplit("/", 1)[-1]
    m = re.fullmatch(r"([0-9]{4})_Waifu2x_.+(?i:\.png)",
                     base)
    assert m, name
    return m.group(1)


def original_tile_image(items, number):
    """원본 TIS 프레임을 앱과 같은 컬러키 규칙으로 편다."""
    from PIL import Image
    sprites, _ = parse_sprites(items[f"TIS/{number}.tis"])
    sprite = sprites[0]
    frame = sprite.frames[0]
    rgba = bytearray(decode_frame(frame, sprite.palette))
    palette = sprite.palette
    key = palette[sprite.colorkey * 3:
                  sprite.colorkey * 3 + 3]
    # 앱은 팔레트[컬러키] 색상과 같은 픽셀을 투명으로
    # 건너뛴다. Python 디코더는 불투명하게 찍으므로
    # 여기서 같은 규칙으로 알파를 지운다.
    for i in range(0, len(rgba), 4):
        if rgba[i:i + 3] == key:
            rgba[i + 3] = 0
    return Image.frombytes(
        "RGBA", (frame.width, frame.height), bytes(rgba))


def apply_original_alpha_mask(data, original):
    """원본 알파 마스크를 2배로 키워 PNG 알파에 씌운다."""
    from PIL import Image
    with Image.open(io.BytesIO(data)) as opened:
        image = opened.convert("RGBA")
    mask = original.getchannel("A").resize(
        image.size, Image.BILINEAR)
    alpha = image.getchannel("A")
    # 둘 중 작은 쪽을 써서 업스케일본의 부드러운
    # 가장자리는 살리고, 컬러키 모서리만 투명하게 한다.
    merged = Image.frombytes(
        "L", image.size,
        bytes(min(a, m) for a, m in zip(
            alpha.tobytes(), mask.tobytes())))
    image.putalpha(merged)
    buffer = io.BytesIO()
    image.save(buffer, format="PNG")
    return buffer.getvalue()


def main():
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
    expected = {
        name[len("TIS/"):-len(".tis")]
        for name in items
        if name.startswith("TIS/") and name.endswith(".tis")
    }
    seen = set()
    with zipfile.ZipFile(zip_path) as z:
        check_zip_limits(z)
        for name in z.namelist():
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            number = parse_tile2x_name(name)
            assert number not in seen, name
            assert number in expected, \
                f"원본 타일 없음: {number}"
            seen.add(number)
            original = original_tile_image(items, number)
            data = read_zip_entry(z, name)
            validate_png(
                data, (original.width * 2,
                       original.height * 2))
            # 내용 대조. 다른 타일을 맞바꿔 넣으면
            # 평균 오차로 걸린다.
            assert_2x_matches_original(
                data, original, f"TIS2X/{number}.png")
            data = apply_original_alpha_mask(data, original)
            # 투명 RGB 잔류 제거·무손실 재압축(187-13,
            # 188-14).
            data = normalize_png_bytes(data)
            validate_png(
                data, (original.width * 2,
                       original.height * 2))
            items[f"TIS2X/{number}.png"] = data
    assert seen == expected, \
        f"타일 누락/초과: {sorted(expected ^ seen)}"
    removed = prune_prefix(
        items, "TIS2X/",
        {f"TIS2X/{number}.png" for number in expected})
    if removed:
        print(f"잔류 {len(removed)}개 제거: {removed}")
    items = dict(sorted(items.items()))
    total = pack(items, out_path)
    assert read_4lpk(out_path) == items, \
        "round-trip mismatch"
    print(f"{out_path}: {before} -> {len(items)} entries "
          f"(+{len(seen)} TIS2X, " + replacement_summary(
              before_items, items, "TIS2X/") +
          f"), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
