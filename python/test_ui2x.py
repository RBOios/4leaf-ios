"""보드 UI 2배 PNG(UI2X)·상단 그라데이션 이어붙이기 검사.

사용자가 Waifu2x 2x로 키운 UI 그림 9장(abilityBar,
avatarBack, chatwnd, columnTop, menu, minimap, Panel,
selector, topbar)을 UI2X/ 항목으로 넣고, 업스케일
토글이 켜져 있으면 원본 BMP 대신 scale=2로 읽어
표시 크기를 원본 그대로 유지한다. 상단 바 양끝
빈 공간은 menu.bmp 가장자리 그라데이션 조각을
잘라 이어붙이고, 하단 패널 이음새에는 단색 채움
덮개를 넣지 않는다.
"""
from pathlib import Path


def _read(name: str) -> str:
    here = Path(__file__).resolve()
    for candidate in (
        here.parent.parent / name,
        here.parents[2] / "repo" / name,
        here.parent / name,
    ):
        if candidate.exists():
            return candidate.read_text(encoding="utf-8")
    raise AssertionError(f"{name}를 찾지 못함")


def test_ui2x() -> None:
    src = _read("FourLeafApp.swift")
    # UI2X 대응표 9개
    for entry in (
        '"IMG/abilityBar.bmp": "UI2X/abilityBar.png"',
        '"IMG/avatarBack.bmp": "UI2X/avatarBack.png"',
        '"IMG/chatwnd.bmp": "UI2X/chatwnd.png"',
        '"IMG/columnTop.bmp": "UI2X/columnTop.png"',
        '"IMG/menu.bmp": "UI2X/menu.png"',
        '"IMG/minimap.bmp": "UI2X/minimap.png"',
        '"Gif/Panel.bmp": "UI2X/Panel.png"',
        '"IMG/selector.bmp": "UI2X/selector.png"',
        '"IMG/topbar.bmp": "UI2X/topbar.png"',
    ):
        assert entry in src, entry
    # 토글이 켜져 있을 때만 2배본을 읽고, crop 좌표는
    # 2배 픽셀 좌표로 바꿔 자른다.
    assert "preferUI2x: Bool = false" in src
    assert "preferUI2x, Upscale2xSetting.isEnabled" in src
    assert "pixelScale = 2" in src
    assert "crop.origin.x * pixelScale" in src
    assert "preferUI2x: true" in src
    assert "store.hasUI2x(entry: entry)" in src
    # 크로마키 뒤에도 scale=2가 유지된다.
    assert "scale: image.scale" in src
    # 상단 바 양끝은 menu.bmp 가장자리 그라데이션
    # 조각을 잘라 이어붙이고, 하단 패널 이음새에는
    # 단색 덮개가 없다.
    assert "topBarFill" not in src
    assert "let topBarGapWidth = max(" in src
    assert "crop: CGRect(x: 606, y: 0," in src
    assert "static let seamFill" in src
    assert "31 / 255, green: 40 / 255, blue: 76 / 255" \
        in src
    assert src.count("DiceTheme.seamFill") == 1
    assert ".background(DiceTheme.seamFill)" not in src
    # pack 검증도 UI2X 치수를 원본 BMP와 대조한다.
    pack = _read("pack_dice.py")
    assert "UI2X_ORIGINALS" in pack
    assert '"UI2X/topbar.png": "IMG/topbar.bmp"' in pack
    assert "_ui2x_expected" in pack
    # 추가 도구도 같은 대응표를 쓴다.
    add = _read("add_ui2x.py")
    assert '"Panel": ("Gif/Panel.bmp", "UI2X/Panel.png")' \
        in add
    assert "assert_2x_matches_original" in add


if __name__ == "__main__":
    test_ui2x()
    print("test_ui2x OK")
