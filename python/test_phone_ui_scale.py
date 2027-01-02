"""스마트폰 보드 UI 확대 정적 검사.

원본 UI는 800x600 설계(상단 30, 하단 152, 기둥 96,
미니맵 172, 채팅 406, 어빌리티 222)다. 와이드
스마트폰(설계 폭 약 1300)에서는 화면 높이가 작아
그대로면 UI가 작게 보이므로 설계 폭 1100 이상에서만
UI를 1.25배 키운다. 하단 패널만 세로 1.1배로
낮춰 전투 ROLL·주사위가 하단 창에 잘리거나 닿지
않게 한다. 태블릿(설계 폭 800~914)은 기존 그대로이고
보드 타일·카메라 배율은 안 바꾼다.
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
    # 상단 바는 1.25배, 하단 패널 높이는 세로만
    # 1.1배로 낮춘다(가로·글자 크기는 1.25배 유지).
    assert "30 * phoneUIScale" in src
    assert "phoneUIScale > 1 ? 1.1 : 1" in src
    assert "152 * phonePanelScale" in src
    assert src.count("y: panelScale") == 3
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
    # 아바타만 줄여 얼굴이 이름 바에 가려지지 않는다.
    # 박스는 몸에 맞게 틀 78 + 이름 바 13 = 91이다.
    # 원본 치비(OBS 1187) 높이 70, 앵커 Y -33~-39라
    # 틀 78이면 윗변이 잘리지 않고 이름 바가 몸 바로
    # 아래에 붙는다(2026-12-25 사용자 캡처).
    assert "91 * phoneUIScale" in src
    assert "105 * phoneUIScale" not in src
    assert "max(players.count, 1)" in src
    assert "let avatarScale = min(" in src
    assert "(height - 13 * phoneUIScale) / 78" in src
    assert "height: 78 * avatarScale" in src
    assert "height: 92 * avatarScale" not in src
    # 기하: 틀 78 안에서 얼굴 높이 70, 앵커 오프셋
    # -4~+2라 얼굴 위아래가 틀 안에 들어간다.
    for anchor_y in (-39, -33):
        top = (78 - 70) / 2 + (anchor_y + 35)
        assert 0 <= top and top + 70 <= 78
    # 아바타 기둥 배경은 박스 아래 빈 공간까지 하단
    # 패널에 이어지게 보드 높이 전체에 깐다
    assert "let panelHeight" not in src
    assert src.count("height: boardHeight") >= 2
    # 하단 패널 이음새에는 단색 채움 덮개를 넣지
    # 않는다. 원본 모서리가 검게 보이는 그대로 둔다.
    # seamFill은 양옆 아바타 기둥 뒤 배경 한 곳만 남는다.
    assert "phoneUIScale > 1 ? 174 : 188" not in src
    assert "width: 158, height: 152" not in src
    assert "CGRect(x: 148, y: 0," not in src
    assert "CGRect(x: 382, y: 0," not in src
    assert src.count("DiceTheme.seamFill") == 1
    assert ".background(DiceTheme.seamFill)" not in src
    assert ".frame(width: 12, height: 24)" not in src
    assert ".frame(width: 10, height: 15)" not in src
    assert ".frame(width: 25, height: 24)" not in src
    # 미니맵 탭(minipanel.spr 75x20 두 개)은
    # minimap.bmp 원본 탭 자리(x 5, y 3)에 맞춘다.
    # 가운데 정렬(x 11)이면 왼쪽 모서리가 겹쳐
    # 튀어나온다.
    assert ".padding(.leading, 5)" in src
    assert ".padding(.top, 3)" in src
    # 상단 바 배경은 menu.bmp 아이콘 없는 가운데
    # 조각을 양쪽 기둥 사이 폭으로 늘린다. 그림에
    # 박힌 편지·얼굴·EXIT가 버튼과 겹치지 않는다
    # (2027-01-01 사용자 샘플).
    assert "topBarFill" not in src
    assert "topBarGapWidth" not in src
    assert "crop: CGRect(x: 124, y: 0," in src
    assert "width: 360, height: 30" in src
    assert "- 192 * phoneUIScale" in src
    # 폰 전투 ROLL만 태블릿과 같은 96x56(배율 1)으로
    # 줄인다. 상단 방패 장식이 BATTLE에 닿아
    # (2027-01-01 실기기 #318) 아이폰만 요소별로
    # 조정한다. 머리글(BATTLE·양쪽 합계) +4로 내려
    # BATTLE 윗변 y 38, 방패 아랫변 y 32.5와 간격
    # 5.5다. 아래 연출(체스맨·대좌·양쪽 주사위)
    # -23으로 6 더 내려 2줄 주사위 아래변 379다.
    # VS는 winBattle.spr #1 가운데 조각만 잘라 -37로
    # 8 올려 VS 아래변 y 265.5다. ROLL -27(중심
    # y 357, 아래변 385라 대화창까지 여백 약 10.3),
    # ROLL 위 주사위 -37(중심 y 304, 윗변 281이라
    # VS와 간격 15.5)이다. 태블릿은 ROLL 위 주사위가
    # VS에 닿지 않게 머리글 0(방패 아랫변 y 25와 BATTLE 윗변 y 34 간격 9), 아래 연출 -20,
    # ROLL과 그 위 주사위 -14다(보드 418, ROLL
    # 아래변 412에서 398로 올려 여백 20).
    assert "phoneUIScale > 1 ? 4 : 0" in src
    assert "phoneUIScale > 1 ? -23 : -20" in src
    assert "phoneUIScale > 1 ? -37 : -20" in src
    assert "phoneUIScale > 1 ? -27 : -14" in src
    assert "phoneUIScale > 1 ? -37 : -14" in src
    assert "crop: CGRect(x: 142, y: 0," in src
    assert "y: 292 + battleVsYOffset" in src
    assert 384 - 14 + 56 / 2 == 398
    assert 418 - 398 == 20
    # ABILITY 92x72 칸 2열은 selector.bmp 222 너비에서
    # x 38부터 시작해야 오른쪽 끝(38+184=222)에 붙는다.
    assert ".offset(x: 38, y: 8)" in src
    assert ".offset(x: 27, y: 8)" not in src
    assert 38 + 92 * 2 == 222
    assert abs(600 - 30 * 1.25 - 152 * 1.1 - 395.3) < 1e-9
    assert 384 - 27 + 56 / 2 == 385
    assert abs(395.3 - 385 - 10.3) < 1e-9
    assert 305 + 2 * 46 + 5 - 23 == 379
    assert abs(395.3 - 379 - 16.3) < 1e-9
    # BATTLE 윗변 y 38, 방패 아랫변 y 32.5라 간격 5.5다.
    assert 55 + 4 - 42 / 2 == 38
    assert abs(37.5 + 26 * 1.25 - 37.5 - 32.5) < 1e-9
    assert 38 - 32.5 == 5.5
    # VS 아래변: 대좌 중심 292-37, 프레임 윗변에서
    # VS 픽셀 아래변 y 66까지라 265.5다. ROLL 위
    # 주사위 윗변 281과 간격 15.5다.
    assert 292 - 37 - 113 / 2 + 67 == 265.5
    assert 341 - 37 - 46 / 2 == 281
    assert 281 - 265.5 == 15.5
    # 채팅 가운데는 균일한 열(x 195~196)만 늘린다.
    assert "CGRect(x: 195, y: 0," in src
    assert "width: 2, height: 152" in src
    # 채팅 틀 HStack의 frame/clipped는 모서리 덮개 if
    # 블록보다 앞에 붙어야 한다. if 블록 뒤에 붙이면
    # ViewBuilder에서 컴파일 오류가 난다(빌드 #160).
    assert (".frame(width: 202, height: height)\n"
            "            }\n"
            "            .frame(width: width, height: height)\n"
            "            .clipped()") in src
    assert ".allowsHitTesting(false)\n            }\n            ." not in src
    # 아바타 이름 바는 원본 폭 88에 왼쪽 정렬이다.
    # 바 64 안에 글자 틀 86이 가운데 정렬되면 글자가
    # 왼쪽으로 밀려 첫 글자가 잘린다(2026-12-27
    # 실기기 사진, 오른쪽 '컴퓨터 1'). 오프셋 4와
    # 합쳐 92라 열 폭 96 안에 들어간다.
    assert "ZStack(alignment: .leading) {\n                DiceResourceImage(entry: \"IMG/avatar.spr\",\n                                  frame: 15 + player.id)" in src
    assert src.count("width: 88 * phoneUIScale") == 3
    assert "width: 64 * phoneUIScale" not in src
    assert "width: 86 * phoneUIScale" not in src
    assert "width: 84 * phoneUIScale" in src
    assert 4 + 88 <= 96
    assert 2 + 84 <= 88
    # 보드 타일·카메라 기본 배율은 그대로
    assert "private let defaultCameraScale: CGFloat = 1.25" in src


if __name__ == "__main__":
    test_phone_ui_scale()
    print("test_phone_ui_scale OK")
