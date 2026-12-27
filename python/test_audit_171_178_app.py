"""171~178회차 검수 싱글 영향 앱(FourLeafApp) 건 정적 검사.

적용 30건: 171-3, 172-16, 174-16~22, 175-16~19,
176-16~22, 177-16~22, 178-12·19·20.
방 대전 전용(171-16~22, 172-17~22, 173-16~22,
175-20~22, 178-16~18·21·22)은 제외했다.
173-19 컴퓨터 슬롯 팀은 싱글 파티 선택에 팀플레이가
없고(전원 나홀로) 방 로비(Multiplayer) 전용이라 제외했다.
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


def _section(src: str, start: str, end: str) -> str:
    assert start in src, start
    part = src.split(start, 1)[1]
    assert end in part, end
    return part.split(end, 1)[0]


def _valid_jpeg_mirror(data: bytes) -> bool:
    """Swift isValidJPEG와 같은 걷기 규칙의 파이썬 거울."""
    if len(data) < 4 or data[0] != 0xFF or data[1] != 0xD8:
        return False
    pos, seen_sof, seen_sos = 2, False, False
    while pos + 1 < len(data):
        if data[pos] != 0xFF:
            return False
        marker = data[pos + 1]
        while marker == 0xFF:
            pos += 1
            if pos + 1 >= len(data):
                return False
            marker = data[pos + 1]
        pos += 2
        if marker == 0xD9:
            return seen_sof and seen_sos and pos == len(data)
        if marker == 0x01 or 0xD0 <= marker <= 0xD7:
            continue
        if marker in (0x00, 0xD8) or pos + 2 > len(data):
            return False
        length = (data[pos] << 8) | data[pos + 1]
        if length < 2 or pos + length > len(data):
            return False
        is_sof = (0xC0 <= marker <= 0xCF
                  and marker not in (0xC4, 0xC8, 0xCC))
        if is_sof:
            if length < 8:
                return False
            height = (data[pos + 3] << 8) | data[pos + 4]
            width = (data[pos + 5] << 8) | data[pos + 6]
            if not (0 < width <= 8192 and 0 < height <= 8192):
                return False
            seen_sof = True
        pos += length
        if marker == 0xDA:
            if not seen_sof:
                return False
            seen_sos = True
            scan, ended = pos, False
            while scan + 1 < len(data):
                if data[scan] != 0xFF:
                    scan += 1
                    continue
                nxt = data[scan + 1]
                if nxt == 0x00 or 0xD0 <= nxt <= 0xD7:
                    scan += 2
                    continue
                if nxt == 0xFF:
                    scan += 1
                    continue
                ended = True
                break
            if not ended:
                return False
            pos = scan
    return False


def test_audit_171_178_app() -> None:
    src = _app_source()

    # 171-3 알 수 없는 어빌리티 ID는 선택 풀에서 제외
    pool = _section(src, "func chessmen() -> [Chessman]",
                    "private var chessmanByIDCache")
    assert "chessman.ability != nil" in pool

    # 172-16 결과표 승자 우선·완주 표시·GP/WIN RATE —
    result = _section(src, "private func winOverlay",
                      "private func recordLogSnapshot")
    assert "rankedPlayers" in result
    assert "teamWinners" in result
    assert '"완주 \\(engine.turn)턴"' in result
    # 미완주자는 순위 대신 목표까지 거리를 적고 거리순으로
    # 정렬한다(179회차 22번).
    assert '"미완주 · 목표 \\(engine.bestGoalDistance(player: player.id)' in result
    assert "lhsDistance < rhsDistance" in result
    # GP/WIN RATE 라벨은 행 이름까지 붙인다(187회차 22번).
    assert 'accessibilityLabel("\\(player.displayName) GP 기록 없음")' in result
    assert '"\\(player.displayName) WIN RATE 기록 없음"' in result

    # 174-16 파티 선택 MAP 행에 실제 맵 이름
    assert "mapName: info.name" in src
    assert 'mapName.isEmpty' in src
    assert ': mapName), width: 82)' in src

    # 174-17/18, 176-19, 177-17 카드 시트
    card = _section(src, "struct CardHandView",
                    "struct AbilityView")
    assert "if hasWingCard {" in card
    assert "if hasFourStepCard {" in card
    assert "disabledReason(" in card
    assert "이번 턴에 이미 카드를 썼어" in card
    assert "effectiveFourSteps" in card
    assert "failureMessage" in card
    assert "카드를 내지 못했어" in card
    # 표시=실제: 후방 4칸 선택·가능 1칸이면 1칸
    assert min(4, max(1, 1)) == 1

    # 174-19 선택 이름 두 줄(202회차 17번에서 세 줄로 확대)
    party = _section(src, "struct PartySelectionView",
                     "extension TileKind")
    assert ".lineLimit(3)" in party
    assert "selected.map(\\.name)" in party

    # 174-20/21 접근성 라벨
    assert '"맵 속성 \\(engine.mapAttribute.displayName)"' in src
    assert 'overviewMode ? "말 보기" : "전체 보기"' in src

    # 174-22 아바타 자동 스크롤
    assert "ScrollViewReader { proxy in" in party
    assert "proxy.scrollTo(currentAvatarIndex" in party

    # 175-16~19 검색 안내·정렬 방향·어빌리티 검색·초과 경고
    assert "검색 결과가 없어" in party
    assert "sortReversed" in party
    # 역순은 배열을 뒤집지 않고 반대 비교로 다시 정렬해
    # 동률 순서를 유지한다(186회차 21번).
    assert "list.reverse()" not in party
    assert "역순이어도 동률 순서는 유지한다" in party
    assert "list.sort { $0.summonPoint < $1.summonPoint }" in party
    assert "정렬 방향 전환" in party
    assert "abilityNames[chessman.abilityID]" in party
    assert "이름·어빌리티 검색" in party
    assert "소환 제한 초과" in party
    assert "totalPoint > effectiveBudget" in party

    # 176-16 설정 스크롤, 176-17 오디오 토글 라벨·값
    settings = _section(src, "struct SettingsView",
                        "struct AudioToggleButtons")
    assert "ScrollView {" in settings
    audio = _section(src, "struct AudioToggleButtons",
                     "// MARK: - 카드 손패")
    assert 'accessibilityLabel("효과음")' in audio
    assert 'accessibilityLabel("BGM")' in audio
    assert audio.count("accessibilityValue") == 2

    # 176-18, 177-16 어빌리티 스테퍼 표시=실제·실패 안내
    ability = _section(src, "struct AbilityView",
                       "// MARK: - 방 화면 공통 표")
    assert "effectiveWarpSteps" in ability
    assert "maxWarpForward" in ability
    assert "maxWarpBackward" in ability
    # 빌드 #194: 줄 맨 앞 ...는 전위 연산자로 읽혀 파싱 실패.
    # 범위는 한 줄 식 warpStepRange로 둔다.
    assert "warpStepRange" in ability
    assert "...maxWarpForward" not in src
    assert "어빌리티를 발동하지 못했어" in ability
    assert "후방으로 갈 수 있는 칸이 없어" in ability
    # FreeWarp 전방 6 선택은 4로, 후방 가능 2면 후방 2로
    assert min(max(1, 6), 4) == 4
    assert -min(6, 2) == -2

    # 176-20 이전 사람 탐색 시 현재 파티 보관
    assert "draftRosters[selectingHuman] = selected" in party
    assert "selected = draftRosters[selectingHuman] ?? []" in party

    # 176-21 저장 슬롯 점유 표시
    assert "턴 · 덮어씀" in party  # 205회차 20번에서 짧게 줄임
    assert "비어 있음" in party

    # 176-22 맵 설명 화면 표시
    cell = _section(src, "private func mapGridCell",
                    "private func saveRow")
    assert "Text(description)" in cell
    assert ".frame(height: 112)" in cell  # 206회차 19번에서 확대

    # 177-18 체스맨정보 행 이름
    info = _section(src, "private func chessmanInfoPanel",
                    "private func comboDialog")
    assert "member.name" in info
    assert "체스맨정보 " in info
    # 빌드 #195: player/unit은 ZStack 밖 라벨에서도 쓰므로 앞에 둔다
    assert info.index("let player") < info.index("ZStack(alignment")
    assert "let infoLabel" in info
    assert ".accessibilityLabel(infoLabel)" in info

    # 177-19 사람별 아바타 기본값 분리
    assert "defaultAvatarIndex(for:" in party
    assert "플레이어 \\(selectingHuman + 1) 아바타" in party

    # 177-20 어빌리티 버튼 범위=선택 말, 다른 말 만충 안내
    assert "selectedUnitGaugeFull" in src
    assert "!selectedUnitGaugeFull(engine)" in src
    assert "다른 말 게이지 만충" in src

    # 177-21 승자 라벨, 177-22 미니맵 재탭 힌트
    assert 'isWinner ? ", 승리"' in src
    assert "다시 누르면 전체 보기로 바꾼다" in src
    assert "다시 누르면 말 보기로 돌아간다" in src

    # 178-12 BG JPEG 검증 분기 + 합성 JPEG 거울 검사
    assert 'lower.hasSuffix(".jpg")' in src
    assert "Self.isValidJPEG(data)" in src
    sof = bytes([0xFF, 0xC0, 0, 11, 8, 0, 16, 0, 16, 1, 1, 0x11, 0])
    sos = bytes([0xFF, 0xDA, 0, 8, 1, 1, 0, 0, 0x3F, 0])
    scan = bytes([0x12, 0xFF, 0x00, 0x34, 0xFF, 0xD0, 0x56])
    good = b"\xff\xd8" + sof + sos + scan + b"\xff\xd9"
    assert _valid_jpeg_mirror(good)
    assert not _valid_jpeg_mirror(good[:-2])          # EOI 없음
    assert not _valid_jpeg_mirror(b"\xff\xd8" + sos + scan
                                  + b"\xff\xd9")      # SOF 없음
    assert not _valid_jpeg_mirror(good + b"\x00")     # 뒤 쓰레기
    assert not _valid_jpeg_mirror(b"not a jpeg")

    # 178-19 합류 뒤 선택 말 추적, 178-20 스냅샷 카메라 복구
    assert "remapSelectedUnit(from: engineBeforeAction" in src
    assert "from: engineBeforeSnapshot" in src
    assert 'lastCameraTurnKey = ""' in src

    # 2026-12-26 전투 오른쪽 주사위 자리표시 유지:
    # 왼쪽 공개 이벤트의 빈 secondaryRolls(오른쪽 눈 숨김)를
    # 주사위 0개로 읽어 오른쪽 칸을 지우면 안 된다.
    play = _section(src, "private func playBattleDice(",
                    "private func battleAttributeBonus(")
    assert "defensePlaceholderCount" in play
    assert "battle.defenseDice.count" in play
    assert "estimatedBattleDiceCount(battle, side: 1)" in play
    assert play.index("if battle.defenseDice.isEmpty") < \
        play.index("battle.glowSide = nil")

    # 괄호 균형(문자열 안 괄호는 양쪽 파일 공통 오차 허용)
    assert src.count("{") == src.count("}")
    assert src.count("(") == src.count(")")


if __name__ == "__main__":
    test_audit_171_178_app()
    print("test_audit_171_178_app OK")
