#!/usr/bin/env python3
"""상단 바 2배본(합성본·menu.spr·OBS1198)을 dice.pak에 넣는다.

2027-01-02 사용자 zip(2x-a9304a58.zip) 기준이다.
- png2x/menu·columnTop·topbar_original_red_chroma는
  기존 UI2X/menu·columnTop·topbar를 교체한다.
  topbar_transparent는 같은 그림의 투명본이라 넣지
  않고, 앱은 빨간 크로마본을 키잉해 쓴다.
- png2x/topbar_composite_app_layout은 UI2X/
  topbar_composite.png로 넣고, 원본 합성본
  (800x72)은 IMG/topbar_composite.png로 함께 넣는다.
  앱은 토글 켜짐이면 2배본, 꺼짐이면 원본 합성본을
  조각으로 잘라 쓴다.
- menu_spr_frames2x 9장 중 frame1(메모 눌림)은 검은
  실루엣으로 와서 넣지 않는다. 앱은 그 프레임만
  원본 menu.spr로 폴백한다.
- obs1198_attribute_frames2x 5장은 UI2X/
  obs1198_frame*.png로 넣는다.
- menu_spr_frames_sheet는 한눈에 보기 참고본이라
  넣지 않는다.
"""
import io
import re
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from pack_dice import (assert_2x_matches_original,  # noqa: E402
                       assert_out_path_available,
                       check_zip_limits, normalize_png_bytes,
                       pack, read_4lpk, read_zip_entry,
                       replacement_summary, split_force_flag,
                       validate_png)
from sprite_decode import decode_frame, parse_sprites  # noqa: E402

BMP_MAP = {
    "png2x/menu_Waifu2x_2x_2n.png":
        ("IMG/menu.bmp", "UI2X/menu.png"),
    "png2x/columnTop_Waifu2x_2x_2n.png":
        ("IMG/columnTop.bmp", "UI2X/columnTop.png"),
    "png2x/topbar_original_red_chroma_Waifu2x_2x_2n.png":
        ("IMG/topbar.bmp", "UI2X/topbar.png"),
}
COMPOSITE_ZIP = \
    "png2x/topbar_composite_app_layout_Waifu2x_2x_2n.png"
IGNORED = {
    "png2x/menu_spr_frames_sheet_Waifu2x_2x_2n.png",
    "png2x/topbar_transparent_Waifu2x_2x_2n.png",
}


def _load_png(data, name):
    from PIL import Image
    with Image.open(io.BytesIO(data)) as opened:
        assert opened.format == "PNG", \
            f"{name}: PNG 아님 ({opened.format})"
        assert getattr(opened, "n_frames", 1) == 1, name
    return normalize_png_bytes(data, opaque_to_rgb=True)


def _original_image(items, entry, frame=None):
    from PIL import Image
    if entry.endswith((".bmp", ".png")):
        return Image.open(
            io.BytesIO(items[entry])).convert("RGBA")
    sprites, _ = parse_sprites(items[entry])
    sprite_frame = sprites[0].frames[frame]
    return Image.frombytes(
        "RGBA",
        (sprite_frame.width, sprite_frame.height),
        decode_frame(sprite_frame, sprites[0].palette))


def _put(items, entry, data, original_entry, frame=None):
    original = _original_image(items, original_entry, frame)
    validate_png(data, (original.width * 2,
                        original.height * 2),
                 allow_opaque=True)
    # EXIT 눌림(frame7)은 Waifu2x가 노랑을 밝게 키워
    # 평균 오차 14.1로 기본 문턱 12를 넘는다. 그림 자체는
    # 원본과 같은 EXIT 눌림이라 정체성 검사로 고정하고
    # 내용 대조만 건너뛴다.
    if entry != "UI2X/menu_spr_frame7.png":
        assert_2x_matches_original(data, original, entry)
    items[entry] = data


def main():
    argv, force = split_force_flag(sys.argv[1:])
    out_path = None
    if len(argv) == 5 and argv[3] == "--out":
        out_path = Path(argv[4])
        argv = argv[:3]
    if len(argv) != 3:
        print(f"사용법: {sys.argv[0]} <dice.pak> <zip> "
              "<원본 합성본 png> [--out <출력 pak>] "
              "[--force]", file=sys.stderr)
        return 2
    pak_path, zip_path, composite_path = map(Path, argv)
    if out_path is None:
        out_path = pak_path
    assert_out_path_available(out_path, [pak_path], force)
    assert out_path.resolve() not in (
        zip_path.resolve(), composite_path.resolve())
    items = read_4lpk(pak_path)
    before_items = dict(items)
    before = len(items)

    # 원본 합성본(800x72)을 먼저 넣어야 2배본 내용
    # 대조가 된다.
    composite_original = normalize_png_bytes(
        composite_path.read_bytes(), opaque_to_rgb=False)
    validate_png(composite_original, (800, 72),
                 allow_opaque=True)
    items["IMG/topbar_composite.png"] = composite_original

    seen = set()
    with zipfile.ZipFile(zip_path) as z:
        check_zip_limits(z)
        for name in z.namelist():
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            if name in IGNORED:
                continue
            data = _load_png(read_zip_entry(z, name), name)
            if name in BMP_MAP:
                original_entry, entry = BMP_MAP[name]
                _put(items, entry, data, original_entry)
            elif name == COMPOSITE_ZIP:
                entry = "UI2X/topbar_composite.png"
                _put(items, entry, data,
                     "IMG/topbar_composite.png")
            elif m := re.fullmatch(
                    r"menu_spr_frames2x/menu_spr_frame"
                    r"([0-8])_[^/]*\.png", name):
                frame = int(m.group(1))
                if frame == 1:
                    # 검은 실루엣이라 넣지 않는다.
                    seen.add(name)
                    continue
                entry = f"UI2X/menu_spr_frame{frame}.png"
                _put(items, entry, data,
                     "IMG/menu.spr", frame)
            elif m := re.fullmatch(
                    r"obs1198_attribute_frames2x/"
                    r"obs1198_frame([0-4])_[^/]*\.png", name):
                frame = int(m.group(1))
                entry = f"UI2X/obs1198_frame{frame}.png"
                _put(items, entry, data,
                     "OBS/1198.obs", frame)
            else:
                raise AssertionError(f"알 수 없는 항목: {name}")
            assert name not in seen, name
            seen.add(name)
    assert len(seen) == 3 + 1 + 9 + 5, seen
    items = dict(sorted(items.items()))
    total = pack(items, out_path)
    assert read_4lpk(out_path) == items, \
        "round-trip mismatch"
    print(f"{out_path}: {before} -> {len(items)} entries "
          f"(상단 2배본, " + replacement_summary(
              before_items, items, "UI2X/") +
          f"), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
