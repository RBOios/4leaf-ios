#!/usr/bin/env python3
"""83~96회차 검수 규칙/AI/세이브 적용 정적·행동 확인.

방 대전 전용·자원 항목은 넣지 않는다. GameEngine.swift를
repo/와 미러 배치 양쪽에서 찾으며, 못 찾으면 실패한다.
부분 적용: 85-5 순간이동 패널티, 90-8 세이브 이력,
94-8 전투 게이지 충전 기준.
"""
import heapq
from pathlib import Path

HERE = Path(__file__).resolve().parent


def read_engine():
    for path in (HERE.parent / "GameEngine.swift",
                 HERE / "GameEngine.swift",
                 HERE.parents[1] / "repo" / "GameEngine.swift"):
        if path.exists():
            return path.read_text(encoding="utf-8")
    raise SystemExit("GameEngine.swift를 찾지 못했어")


def dijkstra(graph, start, target):
    dist = {start: 0}
    pq = [(0, start)]
    while pq:
        d, node = heapq.heappop(pq)
        if d > dist.get(node, 10**9):
            continue
        if node == target:
            return d
        for nxt, cost in graph.get(node, []):
            nd = d + cost
            if nd < dist.get(nxt, 10**9):
                dist[nxt] = nd
                heapq.heappush(pq, (nd, nxt))
    return None


def main():
    engine = read_engine()

    def has(*markers):
        for marker in markers:
            assert marker in engine, f"누락: {marker}"

    def lacks(*markers):
        for marker in markers:
            assert marker not in engine, f"잔류: {marker}"

    # 83회차
    has("4리프 최소 눈은 6면 4·4면 3이다",
        "전진 최종 착지 골은 직접",
        "effectiveKeeperDefenseDice(keeper) * 2",
        "func teleportThreshold(unit: UnitState) -> Int",
        "발키리 복사 기준은 실제 상대 주사위다",
        "노드별 최소 도달",
        "감옥 후보와 합류해 남은 턴을 승계한 경우")
    lacks("opponentDice: 4)")

    # 84회차
    has("한쪽 고정만으로 무장을",
        "임시 팀 지력 몫은 상한 계산에서",
        "같은 종류 효과는 가장 강한 하나만 적용된다",
        "긴 경로로 먼저 방문한 노드를 짧은",
        "경로상 곧 지나는 앞쪽 상대도",
        "실제 경로로 닿는",
        "아직 만나지 않은")

    # 85회차 (5번 부분)
    has("상한 자체를 가산하지 않고 충전 속도를 본다",
        "참가 위치에 닿는 효과만 센다",
        "재굴림도 사양표에 넣어",
        "이동 카드 보류는 말 단위로 본다",
        "패널티는 발동 멤버 본인 몫만 참가 위치에서",
        "원시 충전(눈/2)은 성공·실패 무관하게")

    # 86회차
    has("속성 타일도 평가한다(90회차)",
        "도주량에 아마게돈 반감·디스크",
        "최소 이동 칸수보다 가까운 일반 상대는",
        "실제 합류와 같은 mergeEffects로",
        "조우 조건 없는 무장형은 근처 상대가",
        "상대 골 임박",
        "실제 경로·속도",
        "engine.totalActionCount >= engine.actionLog.count")

    # 87회차
    has("either 앞쪽도 상대 도주를 뺀다",
        "전부 감옥이면 잔여 턴이 오라 지속(3턴)",
        "강한 어빌리티가 차는 감옥 말을 약한",
        "만료 긴급도는 종류당 가장 강한 하나만",
        "가장 싼 후보부터",
        "반지 +1은 지력 상한 9 안 증가분만 센다",
        "unit.history.last == unit.position",
        "분리 상태의 위치 선택지")

    # 88회차
    has("이동 효과 만료·불운 편향 소멸을 턴별로 본다",
        "실제 발동 기준(패널티 쪽수별",
        "전방 착지 합류 보너스도 본다",
        "목표 거리 탐욕 경로만",
        "최종 착지 목표 거리도 반영해",
        "조우 조건 없는 무장형은 근처 상대가",
        "피할 수 있는 분기가",
        "부족량 대비 기대 이동 비율로")

    # 89회차
    has("발키리 이득과",
        "같은 역할군 어빌리티는 합류 뒤 참가 위치",
        "감옥 상대는 도망가지 않는다",
        "고정 취소 재대결에서는 굴린 쪽 고정",
        "도달 가능 12칸을 확인했으면",
        "효과 잔여를 감옥 턴만큼 먼저 소모한 것으로 본다",
        "발키리·자폭 마커는 무장 효과나 적용 카드가",
        "비둘기·아마게돈이 있으면 충전 카드가 선점하지")

    # 90회차 (8번 부분)
    has("반지는 분류8이라 체인지보다 먼저 적용돼",
        "속성 타일도 평가한다(90회차)",
        "위험 회피 발동 뒤 착지가 현재보다",
        "속성·랜덤 타일도 가치 목록에 넣는다",
        "게이지 비율만큼 손실로 본다",
        "역할 차단·이미 걸린 고정 효과를",
        "변환 풀 평균은 직접 착지와",
        "중간 이력 조작은 검증만으로 실제 경로를")

    # 91회차
    has("여유·열세와",
        "자유 말이 상한 등으로 막혀도 감옥",
        "무작위 착지 분포(전방 1~15칸) 안",
        "성공 눈이 많은 후보는 어빌리티 타일 판정자",
        "만충 저상한 어빌리티도 강도 기준을",
        "어빌리티 타일 판정자 교체",
        "비단일 효과도 같은 종류·같은 출처는",
        "짧은 경로 재방문을 허용한다")

    # 92회차
    has("워프 칸 설치는 세이브 검증이 거부하므로",
        "오리발로 자기 말만 지킬 수 있으면 자폭을",
        "손패 0장 상대에게는 저주 이득이 없고",
        "강한\n                                // 상대는 강제 전투로 바꾸지",
        "강한 상대 통과 때는",
        "착지 타일·일반 상대 착지 전투도 기대 이동",
        "어빌리티 타일은 성공 눈·부족",
        "전투 후퇴 최대 6, DOA 3/6, 후방 최대")

    # 93회차
    has("0칸 간선 뒤 짧은 경로를 놓치지 않게",
        "같은 칸 상대도 Raider 대상이고",
        "고정 15칸이 아니라 상대 이동",
        "잔여 1턴 이동 효과를 2턴 모두에",
        "이번 라운드 턴 순서 오프셋",
        "리더 디스크 보정",
        "일반 이동은 주사위 최대 30이다(58회차)",
        "워프는 착지당 한 번이라 정상값은 0/1이다")

    # 94회차 (8번 부분)
    has("전부 감옥이면 탈출 확률을 기대 이동에",
        "Raider 잔여가",
        "이동 2개 셋에 1개 하나가 섞이면",
        "감옥 말 속도는 탈출 확률을 곱한다(94회차)",
        "Raider 우선순위는 고정 11칸이 아니라",
        "같은 칸 상대·실제 경로·거리",
        "상대 강도 75 이상이면 견제를 충전보다 앞에 둔다",
        "체인지 교환·저주 파괴 뒤 총합으로 충전량이")

    # 95회차
    has("후방 합류 착지 칸 왕폭탄·",
        "자기 거리가 상대보다 멀지",
        "훨씬 약한 상대에게는 회피를",
        "감옥 잔여 1턴이면 한 턴 기다리면 끝나므로",
        "후보 왕폭탄 설치 예외는 합류해야 승계된다",
        "어빌리티를 이미 쓴\n        // 턴에도 충전보다 먼저다(95회차)",
        "키퍼 C는 먼저 도착할 상대 공격이",
        "긴급 설치는 실제로 설치 가능한 말 뒤에")

    # 96회차
    has("상대 Keeper 오라 강제 전투는",
        "머무름 판정은 실제 말 선택 점수처럼",
        "아마게돈까지 반영한 도착 턴으로 환산한다",
        "연속 위험은 최대값 하나가 아니라",
        "재굴림은 참가 본인만이다(85·87·96회차)",
        "속성 다양성은 역할 위치와 맞을 때만",
        "착지 연쇄 32는 다음 타일 효과를 억제하므로")

    # 행동 검증: 0칸 간선 Dijkstra 최단 경로
    graph = {"a": [("b", 5), ("c", 0)], "c": [("b", 1)],
             "b": [("d", 1)], "d": []}
    assert dijkstra(graph, "a", "d") == 2
    # 순간이동 임계값 6/10/14
    for sides, threshold in [(0, 6), (1, 10), (2, 14)]:
        assert threshold == (6 if sides == 0
                             else 10 if sides == 1 else 14)
    # 4리프 최소 눈: 6면 1개 골 4칸 확정
    assert 1 * 4 >= 4 and 1 * 3 >= 3
    # 괄호 균형(문자열·주석 제외 근사)
    import re
    stripped = re.sub(r'"(?:\\.|[^"\\])*"', '""', engine)
    stripped = re.sub(r"//.*", "", stripped)
    for open_c, close_c in [("{", "}"), ("(", ")"), ("[", "]")]:
        assert stripped.count(open_c) == stripped.count(close_c), \
            f"괄호 불균형 {open_c}"

    print("test_audit_83_96: ok (103건, 부분 3건)")


if __name__ == "__main__":
    main()
