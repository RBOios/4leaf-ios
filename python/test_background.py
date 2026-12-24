"""맵 바닥 배경(BG) 정적 검사.

bgtile 2배 PNG와 새 배경 JPEG 5장(마을·청록 숲·
보라 절벽·얼음 동굴·어두운 동굴)을 BG/ 항목으로
넣는다. 설정에서 맵 배경을 고를 수 있고 기본값
자동은 분류·맵 ID별로 번갈아 배정한다. 원본 마을은
업스케일 토글이 켜져 있으면 bgtile2x를 먼저 쓴다.
새 배경은 비율을 유지한 채 가운데 기준으로 잘라
보이는 영역을 덮는다(aspect fill). 스마트폰 와이드는
위아래가, 태블릿 4:3은 양옆이 잘리며 늘려서
찌그러뜨리지 않는다.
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


def test_background() -> None:
    src = _read("FourLeafApp.swift")
    # 배경 선택 설정과 분류·맵 ID별 자동 배정.
    assert "enum BoardBackgroundSetting" in src
    assert 'static let key = "boardBackground"' in src
    assert 'static let village = "village"' in src
    assert 'static let ice = "ice"' in src
    assert 'return "BG/village.jpg"' in src
    assert 'return "BG/ice.jpg"' in src
    assert "mapID % 2 == 0" in src
    assert "mapID % 3" in src
    assert 'Picker("맵 배경", selection: $boardBackground)' \
        in src
    for label in ("자동 (분류별)", "원본 마을", "마을",
                  "청록 숲", "보라 절벽", "얼음 동굴",
                  "어두운 동굴"):
        assert f'Text("{label}")' in src, label
    # 새 배경은 aspect-fill로 보이는 영역을 덮는다.
    # 이미지 비율과 영역 비율을 비교해 짧은 쪽을 맞추고
    # 긴 쪽은 가운데 기준으로 잘라낸다. 영역 크기에
    # 그대로 늘리는 방식이 아니어야 한다.
    assert "BoardBackgroundSetting.entry(" in src
    assert "choice: boardBackground, category: info.category" \
        in src
    assert "mapID: info.id" in src
    assert "let imageAspect = backdrop.size.width" in src
    assert "let areaAspect = area.width / area.height" in src
    assert "if imageAspect > areaAspect" in src
    assert "width: area.height * imageAspect" in src
    assert "height: area.width / imageAspect" in src
    assert "x: area.midX - drawSize.width / 2" in src
    assert "y: area.midY - drawSize.height / 2" in src
    assert "context.draw(Image(uiImage: backdrop), in: drawRect)" \
        in src
    # 원본 마을은 토글이 켜져 있으면 bgtile2x 먼저.
    assert 'store.uiImage(entry: "BG/bgtile2x.png")' in src
    assert 'entry: "IMG/bgtile.bmp"' in src
    # pack 검증: bgtile2x 치수와 배경 JPEG 치수.
    pack = _read("pack_dice.py")
    assert '"BG/bgtile2x.png": "IMG/bgtile.bmp"' in pack
    assert "BG_BACKDROPS" in pack
    assert '"BG/village.jpg": (1920, 823)' in pack
    assert '"BG/forest.jpg": (1920, 1080)' in pack
    assert '"BG/cliff.jpg": (1920, 1080)' in pack
    assert '"BG/ice.jpg": (1920, 1080)' in pack
    assert '"BG/cave.jpg": (1600, 1792)' in pack
    assert "_validate_jpeg(data, name)" in pack
    # 추가 도구도 같은 항목표를 쓰고 가로 1920으로 줄인다.
    add = _read("add_background.py")
    assert '"BG/bgtile2x.png"' in add
    assert '"BG/village.jpg"' in add
    assert '"BG/ice.jpg"' in add
    assert "MAX_BACKDROP_WIDTH = 1920" in add
    assert "assert_2x_matches_original" in add
    assert "validate_resource_content(entry, data)" in add


if __name__ == "__main__":
    test_background()
    print("test_background OK")
