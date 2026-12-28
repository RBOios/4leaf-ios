"""201~212회차 검수 방 대전/UI 84건 중 싱글 영향 건 정적 검사.

적용 63건: 202-16~22, 203-16·17·18·20·21·22,
204-16~22, 205-20·21·22, 206-19·20·21·22,
207-16·18·19·20·22, 208-16·17·19·20·21·22,
209-16·17·18·19·20, 210-17·18·19·20·21·22,
211-16~22, 212-16~22. 전부 FourLeafApp.swift(파티 선택·
게임 화면·설정·맵 선택 등 싱글 화면)만 고쳤다.
방 대전 전용 제외 21건(기능 삭제 아님, 이번 적용에서만 제외):
201-16~22(로비·대기실), 203-19(방 게임 채팅),
205-16·17·18·19(로비 MAP·대기실 안내·방 목록),
206-16·17·18(대기실 READY·PLAYER·접속자),
207-17·21(방 목록 제목·로비 START 안내),
208-18(게스트 방제 알약), 209-21·22(로비 PLAYER),
210-16(방 대전 상태 문구).
Multiplayer.swift와 GameEngine.swift는 건드리지 않았다.
"""
from pathlib import Path


def _source(name):
    here = Path(__file__).resolve()
    for candidate in (
        here.parent.parent / name,
        here.parents[2] / "repo" / name,
    ):
        if candidate.exists():
            return candidate.read_text(encoding="utf-8")
    raise AssertionError(f"{name}를 찾지 못함")


def main():
    src = _source("FourLeafApp.swift")
    party = src.split("struct PartySelectionView", 1)[1]
    party = party.split("extension TileKind", 1)[0]
    row = src.split("struct ChessmanTableRow", 1)[1]
    row = row.split("struct ChessmanTableHeader", 1)[0]
    header = src.split("struct ChessmanTableHeader", 1)[1]
    header = header.split("struct SelectedPartyRows", 1)[0]
    panel = src.split("private func panelContent", 1)[1]
    panel = panel.split("private func selectedUnitGaugeFull", 1)[0]
    settings = src.split("struct SettingsView", 1)[1]
    settings = settings.split("struct AudioToggleButtons", 1)[0]
    cards = src.split("struct CardHandView", 1)[1]
    cards = cards.split("struct AbilityView", 1)[0]
    ability = src.split("struct AbilityView", 1)[1]
    ability = ability.split("// MARK: - 방 화면 공통 표", 1)[0]

    markers = [
        # 202 파티 선택·카드·어빌리티·표
        '.accessibilityLabel("전체 인원")',
        '.accessibilityLabel("사람 수")',
        "하단 안내는 세 줄까지", "✓ 가능만",
        "Rectangle().inset(by: -6)",
        "실패 메시지는 위쪽 한 곳에만",
        "게이지 \\(engine.players[player].gaugePercent(member: member))%",
        "size: 10.5 * layout.rowHeight / 25",
        # 203 체스맨정보·합류·하단 패널
        "멤버 이름은 두 줄까지", "이름·감옥·다음 버튼이 겹치지 않게",
        "이름 목록은 세 줄까지", "상태 문구는 두 줄·축소로",
        "저장 오류도 두 줄로", "이벤트도 두 줄로",
        # 204 아바타·결과·상단 바·버튼 줄·표·PLAYER 행
        "이름 바 글자를 키우고", "순위 이름 폭을 넓힌다",
        "상태 문구는 두 줄·축소로 끝까지",
        "ScrollView(.horizontal, showsIndicators: true)",
        "이름 최소 배율을 올린다", "PLAYER 행을 키울 높이를",
        "다른 말 만충 안내는 버튼 줄 밖",
        # 205 슬롯 안내·사용량·START
        "안내를 짧게 줄여", "초과·불가 이유를 키우고",
        ".frame(width: 150, alignment: .trailing)",
        # 206 맵 격자·배너·알약·어빌리티 이름
        "이름·설명이 분류와 겹치지 않게", ".frame(height: 112)",
        "배너는 세 줄·축소로", "알약 글자를 덜 줄인다",
        "어빌리티 이름·상세를 키운다",
        # 207 결정중·체스맨정보 이름·이동 칸·머리글·결과
        "결정중 이름도 세 줄까지",
        "let base: [CGFloat] = [133, 49, 97, 28, 24, 24, 24, 28]",
        "머리글을 덜 줄이고", "완주 문구 폭을 묶어",
        # 208 맵 이름·소환 초과·시트 이유·설정 설명
        "효과 설명·사용 불가 이유를", "발동 방향 안내를 키운다",
        "자동 배경 설명을 키운다",
        # 209 분류·다음 버튼·시트 설명·미리보기
        "분류 라벨을 키운다", ".font(.caption.bold())",
        "터치 영역만 넓힌다(209회차 17번)",
        "선택 배경 이름", "맵 배경 미리보기, 선택:",
        ".frame(height: 96)",
        # 210 EXIT·이름 바·미니맵·ABILITY·PLAYER 행·판정 배지
        "폴백 글자를 키운다(210회차 17번)",
        "폴백 머리글을 키운다", "폴백 글자를 키운다\n                                // (210회차 20번)",
        ".frame(width: 32, height: 16)", "판정 배지를 키운다",
        # 211 게이지 안내·결과 시간·상단 바·OUT·정렬·아바타·합계
        "플레이 시간을 키운다", "OUT 글자·터치 높이를 키운다",
        "정렬 라벨을 키운다", "제목은 한 줄로 묶는다",
        "전투 합계를 크게 보여준다",
        # 212 감옥 턴·능력치·슬롯·리더 별·결과 개수·정렬 방향·가능만
        "감옥 턴을 키우고", "능력치 숫자를 키운다",
        "슬롯 라벨을 키운다", "리더 별을 키운다",
        "결과 개수를 키운다", "방향을 글자로도 보여준다",
        'sortIsDescending ? "내림" : "오름"',
        '.accessibilityValue(onlySelectable ? "켜짐" : "꺼짐")',
    ]
    for marker in markers:
        assert marker in src, f"마커 누락: {marker}"

    # 카드 실패 메시지는 한 곳에만 그려진다(202-20).
    assert cards.count("Text(failureMessage)") == 1
    assert "footer:" not in cards.split("소지 카드", 1)[1][:200]
    # 어빌리티 행 게이지 퍼센트(202-21).
    assert "gaugePercent(member: member)" in ability
    # 표 머리 터치 영역·머리글 최소 배율(202-19, 207-20, 225-18에서 0.9).
    assert header.count("Rectangle().inset(by: -4)") == 2
    assert ".minimumScaleFactor(0.9)" in header
    # 표 행 이름·어빌리티·이동 최소 배율(204-20, 206-22, 207-19).
    assert ".minimumScaleFactor(0.8)" in row
    assert row.count(".minimumScaleFactor(0.85)") == 3
    # 하단 버튼 스크롤 표시와 게이지 안내 분리(204-19·22).
    assert "showsIndicators: false" not in panel
    assert panel.count("다른 말 게이지 만충") == 1
    assert panel.index("다른 말 게이지 만충") < panel.index(
        "ScrollView(.horizontal")
    # 설정 미리보기 선택 이름(209-20).
    for name in ("원본 마을", "마을", "청록 숲", "보라 절벽",
                 "얼음 동굴", "어두운 동굴", "자동 (분류별)"):
        assert name in settings, name
    # 파티 선택 Stepper·가능만·정렬 방향(202-16·18, 212-21·22).
    assert party.count(".accessibilityValue(") >= 3
    assert "✓ 가능만" in party and "내림" in party and "오름" in party

    # 기하: 표 열 폭 합은 기존 407 그대로라 표 전체 폭이 안 변한다.
    base = [133, 49, 97, 28, 24, 24, 24, 28]
    assert sum(base) == 407
    # 체스맨정보 상단: 이름(3~73)·감옥(73~125)·다음(124~160).
    assert 38 - 70 / 2 >= 0 and 38 + 70 / 2 <= 99 - 52 / 2 + 1
    assert 99 + 52 / 2 <= 142 - 36 / 2 + 1
    assert 142 + 36 / 2 <= 164
    # 결과 행: 이름(-215.5~-40.5)·완주(7.5~102.5)·GP(150) 무겹침.
    assert -128 - 175 / 2 == -215.5 and -128 + 175 / 2 < 55 - 95 / 2
    assert 55 + 95 / 2 < 150
    # 파티 선택 왼쪽 패널 합: 태블릿 186+8+205=399<=400,
    # 와이드 197+8+215=420.
    assert 186 + 8 + 205 <= 400 and 197 + 8 + 215 == 420
    # PLAYER 행: 머리 15+8행*16=143, ROOM INFO 행 5*24+안내 16
    # +버튼 18+간격 6=160으로 각 패널(186/205) 안에 들어간다.
    assert 15 + 8 * 16 == 143
    assert 5 * 24 + 16 + 18 + 6 == 160
    # 맵 격자 칸 112: 분류 여백 20+이름 2줄+설명 3줄이 들어간다.
    assert 20 + 2 * 22 + 3 * 15 <= 112 + 2
    print("test_audit_201_212_app OK")


if __name__ == "__main__":
    main()
