"""스마트폰 보드 UI 확대 정적 검사.

원본 UI는 800x600 설계(상단 30, 하단 152, 기둥 96,
미니맵 172, 채팅 406, 어빌리티 222)다. 와이드
스마트폰(설계 폭 약 1300)에서는 화면 높이가 작아
그대로면 UI가 작게 보이므로 설계 폭 1100 이상에서만
UI를 1.25배 키운다. 태블릿(설계 폭 800~914)은
기존 그대로이고 보드 타일·카메라 배율은 안 바꾼다.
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


def test_phone_ui_scale() -> None:
    src = _app_source()
    # 와이드 스마트폰에서만 1.25배, 태블릿은 1배
    assert "stageWidth >= 1100 ? 1.25 : 1" in src
    # 상단 바·하단 패널 높이가 배율을 따른다
    assert "30 * phoneUIScale" in src
    assert "152 * phoneUIScale" in src
    # 하단 패널 세 조각을 설계 크기로 그리고 확대한다
    assert "minimapView(height: 152)" in src
    assert "selectorPanel(height: 152)" in src
    assert "172 * uiScale" in src
    assert "222 * uiScale" in src
    assert "(stageWidth - 394 * uiScale) / uiScale" in src
    # 양옆 기둥·손패·ROLL도 같은 배율
    assert "96 * phoneUIScale" in src
    assert "183 * phoneUIScale" in src
    # 아바타 카드 높이는 인원수에 맞춰 주고, 좁으면
    # 아바타만 줄여 얼굴이 이름 바에 가려지지 않는다
    assert "104.5 * phoneUIScale" in src
    assert "max(players.count, 1)" in src
    assert "let avatarScale = min(" in src
    assert "(height - 13 * phoneUIScale) / 92" in src
    # 하단 패널 이음새 검은 모서리 크롭(스마트폰만)
    assert "phoneUIScale > 1 ? 174 : 188" in src
    assert "width: 158, height: 152" in src
    assert "CGRect(x: 20, y: 0" in src
    # 보드 타일·카메라 기본 배율은 그대로
    assert "private let defaultCameraScale: CGFloat = 1.25" in src


if __name__ == "__main__":
    test_phone_ui_scale()
    print("test_phone_ui_scale OK")
