"""맵 타일 2배 PNG(TIS2X)·경계 선 방지 정적 검사.

사용자가 Waifu2x 2x로 키운 타일 그림 32장(원본
TIS/*.tis 145x97의 2배)을 TIS2X/ 항목으로 넣고,
업스케일 토글이 켜져 있으면 원본 TIS 대신 scale=2로
읽어 표시 크기를 원본 그대로 유지한다. 이미 2배
픽셀이므로 런타임 업스케일을 또 하지 않고, 타일
경계 선을 막으려 타일을 사방 0.5만큼 넓혀 겹친다.
0012·0019 컬러키 모서리는 원본 알파 마스크로
투명하게 되돌린다.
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


def test_tile2x() -> None:
    src = _read("FourLeafApp.swift")
    # 빌드 #166 오류: crop 뒤 UIImage에 orientation 필수.
    assert "orientation: image.imageOrientation" in src
    # 토글이 켜져 있을 때만 TIS2X를 읽고 원본 치수·
    # 앵커를 쓰며, 원본 정확히 2배만 받는다.
    assert '"TIS2X/" + file.dropLast(4) + ".png"' in src
    assert "cgImage.width == original.width * 2" in src
    assert "cgImage.height == original.height * 2" in src
    assert "decodedPixelScale: 2" in src
    # 이미 2배 픽셀인 타일은 런타임 업스케일을 또
    # 하지 않는다.
    assert "item.frame.decodedPixelScale < 2" in src
    assert "needsRuntimeUpscale" in src
    # 타일 맞물림 간격: 윗면 육각형 꼭짓점
    # (40,0)-(104,0)-(144,40.5)-(104,81)-(40,81)-
    # (0,40.5)이라 대각 이웃과 빗변을 공유하는 중심
    # 간격은 (104,40.5), 위/아래 이웃은 (0,81)이다.
    # 사용자 샘플(sample01~03) 실측 대각 (104,40~41),
    # 위/아래 (0,80~81)과 일치한다. 실루엣 절반 48이면
    # 윗면 사이에 옆면·배경이 벌어져 떠 보인다.
    assert "y: CGFloat(x + y) * 40.5" in src
    assert "CGFloat(x - y) * 108" not in src
    assert "CGFloat(x + y) * 36" not in src
    assert "CGFloat(x + y) * 48" not in src
    assert "depth) * 40.5" in src
    assert "let a = p.x / 104" in src
    assert "let b = p.y / 40.5" in src
    # 타일 경계 선 방지 겹침.
    assert "rect.insetBy(dx: -0.5, dy: -0.5)" in src
    assert "item.isTile && upscale2xEnabled" in src
    # pack 검증도 TIS2X 치수를 원본 TIS와 대조한다.
    pack = _read("pack_dice.py")
    assert 'name.startswith("TIS2X/")' in pack
    assert 'items.get(f"TIS/{stem}.tis")' in pack
    # 추가 도구는 컬러키 알파 마스크를 씌운다.
    add = _read("add_tile2x.py")
    assert "apply_original_alpha_mask" in add
    assert "assert_2x_matches_original" in add
    assert 'items[f"TIS2X/{number}.png"] = data' in add


if __name__ == "__main__":
    test_tile2x()
    print("test_tile2x OK")
