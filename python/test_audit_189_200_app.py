"""189~200회차 검수 방 대전/UI 85건 중 싱글 영향 건 정적 검사.

적용 51건: 189-16~22, 190-19~22, 191-17·18,
192-16·17·20·21, 193-17·18·19·22, 194-16·17·19·21·22,
195-17·20·21, 196-16·20·22, 197-18,
198-16·17·18·19·20·22, 199-16~22, 200-16·17·18·20·21.
방 대전 전용 제외 33건(기능 삭제 아님): 190-16·17·18,
191-16·19·20·21·22, 192-18·19·22, 193-16·20·21,
194-18·20, 195-16·18·19·22·23, 196-17·18·19·21,
197-16·17·19·20·21·22, 198-21, 200-22.
기타 제외 1건: 200-19 한 기기 팀플레이는 오프라인
세이브 검증(GameEngine)이 팀 배정을 거부해 엔진·세이브
스키마 변경 없이는 이어하기가 깨진다.
"""
from pathlib import Path


def _source() -> str:
    here = Path(__file__).resolve()
    for candidate in (
        here.parent.parent / "FourLeafApp.swift",
        here.parents[2] / "repo" / "FourLeafApp.swift",
    ):
        if candidate.exists():
            return candidate.read_text(encoding="utf-8")
    raise AssertionError("FourLeafApp.swift를 찾지 못함")


def _contrast(a, b):
    def lum(c):
        def f(v):
            return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
        r, g, bl = (f(x) for x in c)
        return 0.2126 * r + 0.7152 * g + 0.0722 * bl
    la, lb = lum(a), lum(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


def _initial(ch):
    table = "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ"
    code = ord(ch)
    if 0xAC00 <= code <= 0xD7A3:
        return table[(code - 0xAC00) // 588]
    return ch


def _matches(name, query):
    """Swift matchesSearch의 파이썬 거울."""
    name = "".join(name.lower().split())
    query = "".join(query.lower().split())
    choseong = set("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
    if not query:
        return True
    for start in range(len(name) - len(query) + 1):
        ok = True
        for off, qc in enumerate(query):
            nc = name[start + off]
            if qc in choseong:
                if _initial(nc) != qc:
                    ok = False
                    break
            elif qc != nc:
                ok = False
                break
        if ok:
            return True
    return False


def _sanitize(raw, count=14):
    """Swift 아바타 저장값 검증의 파이썬 거울."""
    used, out = set(), []
    for value in raw[:8]:
        if not 0 <= value < count or value in used:
            value = next((i for i in range(count)
                          if i not in used), 0)
        used.add(value)
        out.append(value)
    return out


def main():
    src = _source()
    party = src.split("struct PartySelectionView", 1)[1]
    party = party.split("extension TileKind", 1)[0]
    row = src.split("struct ChessmanTableRow", 1)[1]
    row = row.split("struct ChessmanTableHeader", 1)[0]
    header = src.split("struct ChessmanTableHeader", 1)[1]
    header = header.split("struct SelectedPartyRows", 1)[0]

    markers = [
        # 189
        ".tint(.black)", "범위 밖·중복 저장값",
        "matchesSearch", "attributeSearchNames",
        "chessmanListTop", "검색어는 남기고 파티와 정렬만",
        ".disabled(selectingHuman > 0)", "onSort",
        # 190
        "체스맨을 골라줘", "autocorrectionDisabled(true)",
        "전체 인원도", "사람 수도",
        # 191·192
        "pickBlockText", "가능만", "visibleChessmen.count)명",
        "showsIndicators: true", "종 중",
        # 193·194
        ".frame(width: 88)", "scale: layout.rowHeight / 25",
        "Color(white: 0.35)", "지우기 자리를 항상 비워",
        "기준을 바꾸면 기본 방향으로",
        "목록 행은 넣기·빼기, 선택 행은 리더 지정",
        "인원·사람·제한·슬롯",
        # 195·196
        "검색어·정렬은 유지한다", "Rectangle().inset(by: -4)",
        ".frame(height: 40)", ".minimumScaleFactor(0.8)",  # 223-17에서 0.65→0.8 상향
        'Text("팀").frame(width: 104, alignment: .leading)',
        "이름 머리는 초상이 아닌 이름 글자 위에",
        # 197·198
        "간격·사용량 행을 줄여 패널 여유를",
        "터치 영역만 넓힌다", "눌러도 목록을 움직이지 않는다",
        ".minimumScaleFactor(0.8)",  # 204회차 20번에서 상향
        # 199
        "플레이어 \\($0 + 1)이 선택함", "판정자 \\(selected.last",
        "searchFocused", "키보드 닫기", "onlySelectable",
        "뒷사람 기본 아바타까지 예약", "고르던 파티가 사라져",
        'Text("정렬")',
        # 200
        'moveDiceSides == 6 ? "□" : "△"',
        "abilityDetailText", "게이지 \\(cap)",
        "지금 파티 고르는 중", "어빌리티 타일 판정자",
    ]
    for marker in markers:
        assert marker in src, f"마커 누락: {marker}"

    # 다시만들기가 검색어를 지우지 않고, 사람 이동도
    # 검색어·정렬을 초기화하지 않는다.
    assert 'selected = []\n                        searchText = ""' not in party
    assert party.count('searchText = ""') == 2  # 선언+지우기 버튼만
    # 못 고르는 행이 disabled로 잠기지 않는다.
    assert "!selected.contains(chessman)\n                                    && !canAdd(chessman))" not in party
    # 표 머리 정렬 버튼과 이름 머리 오프셋.
    assert "Button { onSort(sort) }" in header
    assert "8 + 24 * layout.rowHeight / 25" in header
    # 행 정보: 성공 눈·게이지·이동 모양.
    assert "successMask" in row and "gaugeCap" in row

    # 검색 거울: 내부 공백·혼합 초성.
    assert _matches("살라딘", "살 라딘")
    assert _matches("살라딘", "살ㄹ")
    assert _matches("살라딘", "ㅅㄹㄷ")
    assert not _matches("살라딘", "살ㅁ")
    assert _matches("베라모드(각성)", "베라 모드")
    # 아바타 검증 거울.
    assert _sanitize([0, 0, 99, -1, 3]) == [0, 1, 2, 3, 4]
    assert len(set(_sanitize([5] * 8))) == 8
    # 대비: 밝힌 색이 보라 패널 위 4.5:1 이상.
    panel = (0.24, 0.22, 0.62)
    assert _contrast((1, 0.62, 0.85), panel) >= 4.5
    assert _contrast((1, 0.72, 0.35), panel) >= 4.5
    assert _contrast((1, 0.65, 0.65), panel) >= 4.5
    assert _contrast((1, 1, 1), panel) >= 4.5
    print("test_audit_189_200_app OK")


if __name__ == "__main__":
    main()
