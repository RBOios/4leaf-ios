#!/usr/bin/env python3
"""사용자가 2x 업스케일링한 보드 UI PNG를 dice.pak에 넣는다.

원본은 dice.pak 안 IMG/*.bmp 8장과 Gif/Panel.bmp다.
사용자가 Waifu2x 2x로 키운 PNG 9장을 UI2X/ 항목으로
추가한다. 앱은 업스케일 토글이 켜져 있으면 이 PNG를
먼저 읽고 scale=2로 열어 표시 크기를 원본 그대로
유지한다. 원본 항목은 폴백으로 그대로 남는다.
Panel.bmp는 현재 앱 화면에서 쓰지 않지만 사용자가
함께 업스케일링해 줬으므로 같이 넣는다.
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

# zip 파일명 앞부분 -> (원본 항목, UI2X 항목)
UI2X_MAP = {
    "abilityBar": ("IMG/abilityBar.bmp",
                   "UI2X/abilityBar.png"),
    "avatarBack": ("IMG/avatarBack.bmp",
                   "UI2X/avatarBack.png"),
    "chatwnd": ("IMG/chatwnd.bmp", "UI2X/chatwnd.png"),
    "columnTop": ("IMG/columnTop.bmp",
                  "UI2X/columnTop.png"),
    "menu": ("IMG/menu.bmp", "UI2X/menu.png"),
    "minimap": ("IMG/minimap.bmp", "UI2X/minimap.png"),
    "Panel": ("Gif/Panel.bmp", "UI2X/Panel.png"),
    "selector": ("IMG/selector.bmp",
                 "UI2X/selector.png"),
    "topbar": ("IMG/topbar.bmp", "UI2X/topbar.png"),
    # 실사용인데 2배본이 없던 3종(199-9). 입력이
    # 오면 넣고, 없어도 기존 9장 재현은 된다.
    "dialog": ("IMG/dialog.bmp", "UI2X/dialog.png"),
    "okcancelbut": ("IMG/okcancelbut.bmp",
                    "UI2X/okcancelbut.png"),
    "stats": ("IMG/stats.bmp", "UI2X/stats.png"),
}
REQUIRED_UI2X = {
    "abilityBar", "avatarBack", "chatwnd", "columnTop",
    "menu", "minimap", "Panel", "selector", "topbar",
}


def parse_ui2x_name(name):
    """zip 파일명에서 UI2X_MAP 키를 찾는다."""
    base = name.replace("\\", "/").rsplit("/", 1)[-1]
    m = re.fullmatch(r"([A-Za-z]+)_Waifu2x_.+(?i:\.png)",
                     base)
    assert m and m.group(1) in UI2X_MAP, name
    return m.group(1)


def load_ui2x_png(data, name):
    """UI2X 입력이 실제 PNG인지 보고 RGBA로 다시 쓴다.

    .png 이름만으로 JPEG 손실 압축본을 받아들이지
    않는다(176회차 13번). Waifu2x 출력은 알파 없는
    RGB라 픽셀은 그대로 두고 RGBA로 다시 인코딩한다.
    """
    from PIL import Image
    with Image.open(io.BytesIO(data)) as opened:
        assert opened.format == "PNG", \
            f"{name}: PNG 아님 ({opened.format})"
        assert getattr(opened, "n_frames", 1) == 1, name
    # 불투명 UI는 RGB로 담고 무손실 정규화한다
    # (188-9·14). Waifu2x RGB 입력도 그대로 통과한다.
    return normalize_png_bytes(data, opaque_to_rgb=True)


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
    from PIL import Image
    seen = set()
    with zipfile.ZipFile(zip_path) as z:
        check_zip_limits(z)
        for name in z.namelist():
            if not name.lower().endswith(".png") \
                    or "__MACOSX" in name \
                    or Path(name).name.startswith("._"):
                continue
            key = parse_ui2x_name(name)
            assert key not in seen, name
            seen.add(key)
            original_entry, entry = UI2X_MAP[key]
            assert original_entry in items, original_entry
            original = Image.open(
                io.BytesIO(items[original_entry])
            ).convert("RGBA")
            data = load_ui2x_png(read_zip_entry(z, name), name)
            validate_png(
                data, (original.width * 2,
                       original.height * 2))
            # 내용 대조. 다른 UI 그림을 맞바꿔 넣으면
            # 평균 오차로 걸린다.
            assert_2x_matches_original(
                data, original, entry)
            items[entry] = data
    assert REQUIRED_UI2X <= seen <= set(UI2X_MAP), seen
    # 입력에 없던 선택 3종은 기존 항목을 지우지
    # 않는다(199-9).
    keep = {UI2X_MAP[key][1] for key in seen}
    keep |= {entry for entry in items
             if entry.startswith("UI2X/")}
    removed = prune_prefix(items, "UI2X/", keep)
    if removed:
        print(f"잔류 {len(removed)}개 제거: {removed}")
    items = dict(sorted(items.items()))
    total = pack(items, out_path)
    assert read_4lpk(out_path) == items, \
        "round-trip mismatch"
    print(f"{out_path}: {before} -> {len(items)} entries "
          f"(+{len(seen)} UI2X, " + replacement_summary(
              before_items, items, "UI2X/") +
          f"), {total} bytes, round-trip OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
