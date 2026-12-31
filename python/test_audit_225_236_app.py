"""225~236회차 검수 UI 53건 중 싱글 영향 27건 정적 검사.

적용 27건: 225-17·18·19·20·21·22, 226-16·17·19·20,
227-18·19·20·21, 228-16·18·19·20·22, 229-16·17,
230-19·20·21·22, 231-21·22. 전부 FourLeafApp.swift만 고쳤고
글자 크기·최소 배율·세그먼트/스테퍼 크기만 키웠다
(볼륨 라벨 틀 104->92로 슬라이더 폭 확보 포함).
같은 지점 중복: 225-22=231-22(정렬 선택)는 한 번 고쳐
두 건으로 센다.
방 대전 전용 제외 26건(기능 삭제 아님, 이번 적용에서만 제외):
225-16, 226-18·21·22, 227-16·17·22, 228-17·21,
229-18·19·20·21·22, 230-16·17·18,
231-16·17·18·19·20, 232-4·5·6·7.
233~236회차에는 UI 항목이 없다.
Multiplayer.swift·build.yml은 건드리지 않았다.
EXIT 터치 오버레이(124x72, menu.bmp 536~660, y 0~72,
보조 DragGesture minimumDistance 0·이동 40 미만,
requestExit 가드)는 그대로다.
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

    markers = [
        "멤버 이름을 더 키우고 덜 줄인다(225회차 17번)",
        "표 머리글을 더 키우고 덜 줄인다(225회차 18번)",
        "표 머리 아이콘을 키운다(225회차 19번)",
        "아바타 선택 제목을 키우고 덜 줄인다(225회차 20번)",
        "검색 결과 개수를 더 키운다(225회차 21번)",
        "(225회차 22번, 231회차 22번)",
        "판정 배지를 또 키운다(226회차 16번)",
        "분류 라벨을 더 키운다(226회차 17번)",
        "다음 버튼 글자를 더 키운다(226회차 19번)",
        "검색 지우기 아이콘·터치 영역을 키운다(226회차 20번)",
        "RoomStepper(value: $playerCount,",  # 작은 컨트롤 교체(2026-12-29)
        "RoomStepper(value: $humanCount,",
        "GP 기록 없음 표시를 키운다(227회차 20번)",
        "WIN RATE 기록 없음 표시를 키운다(227회차 21번)",
        "맵 설명을 키우고 밝게 한다(228회차 16번)",
        "이름 바 글자를 더 키우고 덜 줄인다(228회차 18번)",
        "PLAYER 머리글을 더 키운다(228회차 19번)",
        "슬롯 상태 안내를 더 키운다(228회차 20번)",
        "음악 볼륨 라벨 틀을 줄여 슬라이더를 넓힌다(228회차 22번)",
        "감옥 턴을 더 키우고 덜 줄인다(229회차 16번)",
        "완주 문구를 키우고 덜 줄인다(229회차 17번)",
        "효과음 볼륨 라벨 틀을 줄여 슬라이더를 넓힌다(230회차 19번)",
        "슬롯 라벨을 더 키운다(230회차 20번)",
        "방향 선택을 키운다(230회차 21번)",
        "카드 효과 설명을 키운다(230회차 22번)",
        "검색 입력칸 글자를 키운다(231회차 21번)",
    ]
    for marker in markers:
        assert marker in src, f"마커 누락: {marker}"

    snippets = [
        # 멤버 11.5/0.85·폭 50, 다음 14·36x20, 감옥 12.5/0.85·폭 52
        ".font(.system(size: 11.5, weight: .bold))",
        ".frame(width: 50)",
        ".font(.system(size: 14, weight: .bold))",
        ".frame(width: 36, height: 20)",
        ".font(.system(size: 12.5, weight: .bold))",
        ".frame(width: 52)",
        # 표 머리글 13.5 배율/0.9, 머리 아이콘 14.5 배율
        ".font(.system(size: 13.5 * layout.rowHeight / 25,",
        ".font(.system(size: 14.5 * layout.rowHeight / 25,",
        # 맵 분류 13.5, 맵 설명 footnote/0.9·3줄
        ".font(.system(size: 13.5, weight: .bold))",
        ".font(.footnote)",
        ".lineLimit(3)",
        # 이름 바 13 배율/0.85·틀 84/88 그대로
        ".font(.system(size: 13 * phoneUIScale,",
        ".frame(width: 84 * phoneUIScale,",
        ".frame(width: 88 * phoneUIScale,",
        # 결과: 완주 14/0.8·폭 95, 기록 없음 14.5
        ".frame(width: 85,",
        ".font(.system(size: 14.5,",
        # 볼륨 라벨 틀 92·최소 배율 0.85
        ".frame(width: 92, alignment: .leading)",
        # 스테퍼 small, 방향 large, 정렬 regular·폭 88 그대로
        ".controlSize(.small)",
        ".controlSize(.large)",
        ".controlSize(.regular)",
        ".frame(width: 88)",
        # 카드 효과 설명 body, 검색 입력 15.5, 지우기 36x36 그대로
        ".font(.body)",
        ".font(.system(size: 15.5))",
        ".frame(width: 36, height: 36)",
        ".font(.system(size: 17))",
        # 판정 배지 11.5
        ".font(.system(size: 11.5,",
    ]
    for snippet in snippets:
        assert snippet in src, f"조각 누락: {snippet}"
    assert ".controlSize(.mini)" not in src
    assert src.count(".frame(width: 92, alignment: .leading)") == 2

    # 방 대전 전용 지점은 그대로다(225-16 상태 11pt,
    # 228-17 모두·동맹 피커 폭 92).
    assert "Text(roomStatusText)\n" in src
    room_status = src.split("Text(roomStatusText)", 1)[1][:200]
    assert ".font(.system(size: 11, weight: .bold))" in room_status
    # 251-4: 피커와 입력칸 사이에 접근성 라벨이 붙었다.
    assert '.accessibilityLabel("채팅 대상")' in src
    assert 'TextField("채팅 입력"' in src

    # EXIT 터치 오버레이·보조 제스처·requestExit 가드 무변경.
    overlay = src.split("// EXIT 터치 전용 오버레이", 1)[1]
    overlay = overlay.split("// 상단 보라색 바와 EXIT", 1)[0]
    for kept in (
        "requestExit()",
        ".frame(width: 124 * phoneUIScale,",
        "height: 72 * phoneUIScale)",
        ".contentShape(Rectangle())",
        "DragGesture(minimumDistance: 0)",
        "abs(value.translation.width) < 40",
        "abs(value.translation.height) < 40",
        "+ (598 - 304) * phoneUIScale,",
        "y: 36 * phoneUIScale)",
        '.accessibilityLabel("나가기")',
        "(menu.bmp 536~660)과 아래(y 0~72)",
    ):
        assert kept in overlay, f"EXIT 오버레이 변경: {kept}"
    guard = src.split("private func requestExit()", 1)[1][:400]
    assert "guard !exitTapHandled else { return }" in guard
    assert "exitTapHandled = true" in guard
    # 상단 바 EXIT 폴백 글자의 hitArea·allowsHitTesting(false) 유지.
    top_bar = src.split("AudioToggleButtons(audio: store.audio)", 1)[1]
    top_bar = top_bar.split("// 버튼 줄도 menu.bmp", 1)[0]
    assert ".allowsHitTesting(false)" in top_bar

    # EXIT 오버레이: 중심 598, 폭 124라 536~660, 높이 72라 0~72.
    assert 598 - 124 / 2 == 536 and 598 + 124 / 2 == 660
    assert 36 - 72 / 2 == 0 and 36 + 72 / 2 == 72
    print("test_audit_225_236_app OK")


if __name__ == "__main__":
    main()
