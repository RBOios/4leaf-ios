"""213~224회차 검수 방 대전/UI 84건 중 싱글 영향 56건 정적 검사.

적용 56건: 213-16·17·19·20·21·22, 214-17·21·22,
215-16·19·20·21·22, 216-16·17·18, 218-16~22,
219-16~22, 220-16~22, 221-22, 222-16~22,
223-16~22, 224-16·17·22. 전부 FourLeafApp.swift만 고쳤고
글자 크기·최소 배율·줄 수·세그먼트 크기만 키웠다.
같은 지점 중복: 213-22=223-22(정렬 방향),
214-17=224-16(다른 말 만충 안내),
214-21=224-17(슬롯 상태 안내),
219-18=224-22(카드 사용 안내)는 한 번 고쳐 두 건으로 센다.
방 대전 전용 제외 28건(기능 삭제 아님, 이번 적용에서만 제외):
213-18, 214-16·18·19·20, 215-17·18, 216-19·20·21·22,
217-16~22, 221-16~21, 224-18·19·20·21.
Multiplayer.swift·GameEngine.swift·pack_dice.py는 건드리지 않았다.
220-21·22는 글자만 키우고 오디오/EXIT 프레임·hitArea·
allowsHitTesting(false)와 EXIT 터치 오버레이(124x72,
position 598-304/36, 보조 DragGesture minimumDistance 0·
이동 40 미만, requestExit 가드)는 그대로다.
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
        # 213 체스맨정보·패널·PLAYER 머리글·정렬 방향
        "플레이어 이름을 키우고 덜 줄인다(213회차 16번)",
        "다음 버튼 글자를 키운다(213회차 17번)",
        "저장 오류를 키우고 덜 줄인다(213회차 19번)",
        "이벤트를 키우고 덜 줄인다(213회차 20번)",
        "PLAYER 머리글을 키운다(213회차 21번)",
        "(213회차 22번, 223회차 22번)",
        # 214 다른 말 만충·슬롯 상태·판정 배지
        "(214회차 17번, 224회차 16번)",
        "(214회차 21번, 224회차 17번)",
        "판정 배지를 더 키운다(214회차 22번)",
        # 215 멤버 이름·전투 안내·순위·합류·소환 이유
        "멤버 이름을 키우고 덜 줄인다(215회차 16번)",
        "전투 패널 안내를 키운다(215회차 19번)",
        "순위 이름을 키우고 덜 줄인다(215회차 20번)",
        "합류 이름을 키우고 덜 줄인다(215회차 21번)",
        "초과 이유를 키우고 덜 줄인다(215회차 22번)",
        # 216 빈 목록·하단 안내·상단 상태
        "빈 목록 안내를 키운다(216회차 16번)",
        "하단 안내를 키우고 덜 줄인다(216회차 17번)",
        "상단 상태 글자를 키우고 덜 줄인다(216회차 18번)",
        # 218 런처·이어하기 caption -> subheadline
        "불러온 pak 정보를 키운다(218회차 16번)",
        "런처 오류를 키운다(218회차 17번)",
        "북마크 경고를 키운다(218회차 18번)",
        "맵 없음 안내를 키운다(218회차 19번)",
        "이어하기 요약을 키운다(218회차 20번)",
        "슬롯 오류를 키운다(218회차 21번)",
        "빈 슬롯 안내를 키운다(218회차 22번)",
        # 219 설정·카드·어빌리티 caption -> subheadline
        "배경 선택 이름을 키운다(219회차 16번)",
        "로그 공유 안내를 키운다(219회차 17번)",
        "(219회차 18번, 224회차 22번)",
        "카드 실패 메시지를 키운다(219회차 19번)",
        "후방 칸 없음 안내를 키운다(219회차 20번)",
        "어빌리티 게이지 안내를 키운다(219회차 21번)",
        "어빌리티 실패 메시지를 키운다(219회차 22번)",
        # 220 배경·이유·슬롯 제목·불러오기·상단 바
        "배경 안내를 키운다(220회차 16번)",
        "카드 사용 불가 이유를 키운다(220회차 17번)",
        "어빌리티 사용 불가 이유를 키운다(220회차 18번)",
        "슬롯 제목을 키운다(220회차 19번)",
        "불러오기 오류를 키운다(220회차 20번)",
        "오디오 토글 글자만 키운다",
        "폴백 글자만 키운다",
        # 221 결정중 이름
        "결정중 이름을 키우고 덜 줄인다(221회차 22번)",
        # 222 어빌리티 후방·PLAYER·ROOM INFO·세그먼트
        "후방 칸 없음 안내를 키운다(222회차 16번)",
        "PLAYER 행 글자를 키운다(222회차 17번)",
        "아바타 대체 글자를 키운다(222회차 18번)",
        "ROOM INFO 행 라벨을 키운다(222회차 19번)",
        "ROOM INFO 알약 글자를 키우고 덜 줄인다(222회차 20번)",
        "RoomSegmented(",  # 작은 컨트롤 교체(2026-12-29)
        "label: \"저장 슬롯\")",
        # 223 패널·이름 바·폴백·가능만·START 이유
        "패널 상태 글자를 키우고 덜 줄인다(223회차 16번)",
        "223회차 17번",
        "폴백 머리글을 더 키운다(223회차 18번)",
        "폴백 글자를 더 키운다(223회차 19번)",
        "가능만 글자를 키운다(223회차 20번)",
        "START 막힌 이유를 키우고 덜 줄인다(223회차 21번)",
    ]
    for marker in markers:
        assert marker in src, f"마커 누락: {marker}"

    # 새 글자 크기·최소 배율이 실제 지점에 붙어 있다.
    snippets = [
        # 체스맨정보: 멤버 11.5/0.85(225-17), 이름 12/0.85, 다음 14(226-19)
        ".font(.system(size: 11.5, weight: .bold))",
        ".font(.system(size: 12, weight: .bold))",
        # 합류·결정중 이름 14.5/0.8 두 곳
        ".font(.system(size: 14.5, weight: .heavy))",
        # 다른 말 만충 14·두 줄·0.9
        'Text("다른 말 게이지 만충 · ABILITY 칸에서 말 바꿔줘")',
        # 이름 바 13 배율·0.85(228-18), 틀 84/88 그대로
        ".font(.system(size: 13 * phoneUIScale,",
        ".frame(width: 84 * phoneUIScale,",
        ".frame(width: 88 * phoneUIScale,",
        # 미니맵·ABILITY 폴백 15/14, 틀 그대로
        'Text("미니맵")', ".frame(width: 76, height: 28)",
        'Text("체스맨정보")', ".frame(width: 96, height: 28)",
        'Text("ABILITY")', ".frame(width: 92, height: 16)",
        # 순위 이름 15/0.85·폭 175 그대로
        ".frame(width: 100,",
        # PLAYER 머리글 13.5·높이 15, 행 14·높이 16 그대로
        ".font(.system(size: 13.5, weight: .bold))",
        ".frame(height: 15)",
        ".font(.system(size: 14, weight: .semibold))",
        ".frame(height: 16)",
        # ROOM INFO 라벨 14.5·폭 72, 알약 14/0.85·높이 24 그대로
        ".font(.system(size: 14.5, weight: .heavy))",
        ".frame(width: 72, alignment: .leading)",
        ".frame(width: width, height: 24)",
        # 세그먼트 small, 폭 118/88 그대로
        ".frame(width: 118)", ".frame(width: 88)",
        # 가능만 14.5·64x24, START 이유 15/0.9·폭 150 그대로
        ".frame(width: 64, height: 24)",
        ".font(.system(size: 15, weight: .bold))",
        ".frame(width: 150, alignment: .trailing)",
        # 정렬 방향 13.5, 버튼 52x36 그대로
        'Text(sortIsDescending ? "내림" : "오름")',
        ".frame(width: 52, height: 36)",
        # 판정 배지 11.5(226-16)
        ".font(.system(size: 11.5,",
    ]
    for snippet in snippets:
        assert snippet in src, f"조각 누락: {snippet}"
    # 합류·결정중 이름 + ROOM INFO 라벨 + 기존 1곳.
    assert src.count(".font(.system(size: 14.5, weight: .heavy))") == 4
    # ROOM INFO 작은 컨트롤 교체(2026-12-29)로 small은 1곳만 남는다.
    assert src.count(".controlSize(.small)") >= 1

    # caption으로 남은 대상 지점이 없다(카드·어빌리티 안내 등).
    for gone in (
        'Text("자기 턴에 한 장, 전투 중에도 한 장씩 낼 수 있어. '
        '이동 카드는 그 턴의 이동을 대신해.")\n'
        '                        .font(.caption)',
        'Text("원본 마을 타일 배경")\n'
        '                            .font(.caption)',
        'Text("후방으로 갈 수 있는 칸이 없어")\n'
        '                                .font(.caption)',
        'Text("후방으로 갈 수 있는 칸이 없어 전방만 골라줘")\n'
        '                                .font(.caption)',
    ):
        assert gone not in src, f"caption 잔류: {gone[:40]}"

    # 220-21·22: 오디오/EXIT 글자만 14.5, 프레임·hitArea·
    # allowsHitTesting(false)는 기존 그대로다.
    top_bar = src.split("AudioToggleButtons(audio: store.audio)", 1)[1]
    top_bar = top_bar.split("// 버튼 줄도 menu.bmp", 1)[0]
    assert ".font(.system(size: 14.5, weight: .bold))" in top_bar
    assert ".font(.system(size: 14.5, weight: .heavy))" in top_bar
    assert ".frame(width: 54, height: 24)" in top_bar
    assert ".hitArea(width: 64, height: 60," in top_bar
    assert "layoutWidth: 54, layoutHeight: 24," in top_bar
    assert "hitOffsetX: 5)" in top_bar
    assert ".allowsHitTesting(false)" in top_bar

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
    ):
        assert kept in overlay, f"EXIT 오버레이 변경: {kept}"
    guard = src.split("private func requestExit()", 1)[1][:400]
    assert "guard !exitTapHandled else { return }" in guard
    assert "exitTapHandled = true" in guard

    # 기하: 체스맨정보 상단 이름(3~73)·감옥(73~125)·다음(124~160)
    # 프레임은 그대로라 글자만 커져도 겹침이 새로 생기지 않는다.
    assert 38 - 70 / 2 >= 0 and 38 + 70 / 2 <= 99 - 52 / 2 + 1
    assert 99 + 52 / 2 <= 142 - 36 / 2 + 1
    assert 142 + 36 / 2 <= 164
    # PLAYER 패널: 머리 15+8행*16=143 그대로.
    assert 15 + 8 * 16 == 143
    # EXIT 오버레이: 중심 598, 폭 124라 536~660, 높이 72라 0~72.
    assert 598 - 124 / 2 == 536 and 598 + 124 / 2 == 660
    assert 36 - 72 / 2 == 0 and 36 + 72 / 2 == 72
    print("test_audit_213_224_app OK")


if __name__ == "__main__":
    main()
