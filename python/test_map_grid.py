"""맵 선택 5열 격자 정적 검사.

원본 Dice/MapList.d1은 맵 25개, 분류 0 초급 5개·
1 중급 10개·2 고급 10개이고 순서 첫째가
마그나카르타(고급), 둘째가 슈발츠 슈트름(고급)이다.
격자는 그 순서를 그대로 쓰고 칸에 분류를 작게 단다.
"""
from pathlib import Path


def _app_source() -> str:
    here = Path(__file__).resolve()
    for candidate in (
        here.parent.parent / "FourLeafApp.swift",
        here.parents[2] / "repo" / "FourLeafApp.swift",
    ):
        if candidate.exists():
            return candidate.read_text(encoding="utf-8")
    raise AssertionError("FourLeafApp.swift를 찾지 못함")


def test_map_grid() -> None:
    src = _app_source()
    # 5열 격자, 전체면 25개가 5x5. List 안 LazyVGrid는
    # 분류를 바꿀 때 행 높이를 캐시해 전체로 돌아오면
    # 큰 빈 간격이 생겼다(2026-12-31 폰·태블릿). 맵
    # 선택은 5개씩 행으로 직접 쌓는 비지연 격자여야 한다.
    assert 'Section("맵 선택")' in src
    map_section = src.split('Section("맵 선택")', 1)[1]
    map_section = map_section.split(
        ".scrollContentBackground", 1)[0]
    assert "LazyVGrid(" not in map_section
    assert "visibleMapRows" in map_section
    assert ".id(mapCategory)" in map_section
    assert "private var visibleMapRows: [[MapInfo]]" in src
    assert "stride(from: 0, to: visibleMaps.count, by: 5)" in src
    # 분류 필터와 선택 동작 유지
    assert 'Picker("분류", selection: $mapCategory)' in src
    assert "private var visibleMaps: [MapInfo]" in src
    # EXIT는 부모 상태를 직접 비우는 onExit로 나간다.
    assert "BoardView(info: info, onExit: {" in src
    # 칸 왼쪽 위 작은 분류 표기
    assert "private func mapGridCell(info: MapInfo)" in src
    assert '["초급", "중급", "고급"]' in src
    assert ".font(.caption.bold())" in src  # 209회차 16번에서 확대
    # 옛 한 줄 목록 섹션은 없어야 한다
    assert 'Section(["초급", "중급", "고급"][category])' not in src
    # 격자 칸은 NavigationLink가 아니라 버튼+상태로 연다.
    # List 한 행 안 NavigationLink 여럿은 한 번에 전부
    # 눌려 보드가 여러 겹 쌓이고 EXIT를 여러 번 눌러야
    # 나가지던 문제(2026-12-24 실기기 로그).
    assert "@State private var selectedMap: MapInfo?" in src
    assert "selectedMap = info" in src
    cell = src.split("private func mapGridCell", 1)[1]
    cell = cell.split("private func saveRow", 1)[0]
    assert "NavigationLink" not in cell
    assert "return Button {" in cell


if __name__ == "__main__":
    test_map_grid()
    print("test_map_grid OK")
