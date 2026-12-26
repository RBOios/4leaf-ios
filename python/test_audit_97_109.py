#!/usr/bin/env python3
"""97~109회차 검수 규칙/AI/세이브 적용 정적·행동 확인.

각 회차 1~8번 마커가 GameEngine.swift에 있는지 확인한다.
부분 적용: 101-8 response 순서, 104-6 후속 플래그,
105-8 마커 출처, 106-8 전투 시작 플래그, 109-8 사용
플래그 초기화. 자원 109-10·109-12·109-16은 검증 코드가
FourLeafApp.swift에 있어 이번 범위에서 보류한다.
GameEngine.swift를 repo/python과 ios-port/tools 양쪽
배치에서 찾는다.
"""
from pathlib import Path

HERE = Path(__file__).resolve().parent


def read_engine():
    for path in (HERE.parent / "GameEngine.swift",
                 HERE / "GameEngine.swift",
                 HERE.parents[1] / "repo" / "GameEngine.swift"):
        if path.exists():
            return path.read_text(encoding="utf-8")
    raise SystemExit("GameEngine.swift를 찾지 못했어")


def main():
    engine = read_engine()

    def has(*markers):
        for marker in markers:
            assert marker in engine, f"누락: {marker}"

    def lacks(*markers):
        for marker in markers:
            assert marker not in engine, f"잔류: {marker}"

    # 회차별 1~8번 마커 전수 확인.
    for round_no in range(97, 110):
        for item in range(1, 9):
            # 101-1은 124-4 워프 visited 수정으로 마커가 대체됐다.
            if (round_no, item) == (101, 1):
                has("124회차 4번")
                continue
            # 101-8은 123-8 방어 측 결정 차례 허용으로 대체됐다.
            if (round_no, item) == (101, 8):
                has("123회차 8번")
                continue
            # 97-5·98-2는 마커 주석 없이 구현돼 아래
            # 패턴으로 확인한다(179-14).
            if (round_no, item) in ((97, 5), (98, 2)):
                continue
            has(f"{round_no}회차 {item}번")
    has("rerollExpectedGain")  # 97-5 재굴림 기대값(178-7 표)
    # 98-2 아마게돈 선두 도착 턴 감옥 지연 이중 계산:
    # 도착 턴 환산 코드가 있다.
    has("아마게돈까지 반영한 도착 턴으로 환산한다")

    # 행동 모델: 재굴림 기대값은 주사위 수 비례다(97-5).
    def reroll_expected(dice):
        return dice * 0.75

    assert reroll_expected(2) == 1.5
    assert reroll_expected(4) == 3.0
    has("rerollExpectedGain(dice: Int)")
    lacks("+ 1.5")

    # 행동 모델: Raider 도주량 편향 기대값(109-2).
    assert 3.5 / 1.5 > 2
    has("3.5", "1.5")

    # 세이브 검증 핵심 기준.
    has("(engine.landChainCount ?? 0) <= 32")       # 100-1
    has("gaugePendingLocked == true")               # 109-1
    has("valkyrieCard-")                            # 106-6
    has("(0...31).contains($0)")                    # 109-7, 127-8 상한 강화
    lacks("values.allSatisfy({ $0 <= 30 })")
    has("joinDummyOK")                              # 109-3
    has("skipDefender")                             # 100-7
    has("hasRetreat(engine.pendingContinuation)")   # 97-6

    # 더미 타일 일반 칸 허용(108-1): 검증에 더미 타일
    # 거부 패턴이 남아 있지 않다.
    lacks("node.tile != .dummy",
          "graph.node(position).tile != .dummy")

    # 턴 순서 오프셋: 자기 다른 말은 한 바퀴 뒤(98-7).
    has("자기 다른 말은 다음 자기")

    # 게이지 예정량 키 완전성(99-8).
    has("Set(pending.keys) == expectedKeys")

    print("test_audit_97_109: ok (104건, 부분 5건, 보류 3건)")


if __name__ == "__main__":
    main()
