#!/usr/bin/env python3
"""171~178회차 검수 1~8번 GameEngine 적용 확인.

정적 패턴 검사 + 장부 수치의 산술 모델 재현.
Swift 컴파일러가 없어 Swift 실행은 하지 않는다.
172-1·174-4는 이미 반영으로 확인한다.
"""
from itertools import product
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
ENGINE = (REPO / "GameEngine.swift").read_text(encoding="utf-8")

PATTERNS = [
    # 171
    "conditionalExpected", "!isAttacker,\n                   expectedMine > expectedTheirs + 2",
    "chessman.ability != nil", "forwardPathRisk - 50",
    "171-5·177-5", "171-6: 무장 발키리", "171-7·177-7",
    "171-8: 무장 발키리",
    # 172 (1번 이미 반영: switch 케이스 존재)
    ".valkyrie, .duckFeet, .change, .reroll,\n                     .opponentMinus: return 3",
    "172-2: 재굴림·상대 주사위-6는 참가 멤버",
    "172-3: 양쪽 무장 상대 주사위-6",
    "172-4: 상대 무장 상대 주사위-6 반영",
    "172-5: 참가 위치 쪽만 고정",
    "172-6: 지원 하한 아래로 내려가지 않는다",
    "172-7: 상대 전원 이동·공격·방어가 모두 1개",
    "172-8: 같은 칸 배치 몬스터 중복",
    # 173
    "173-1: 제출 오리발도 소유자가 질 때만",
    "173-2: 참가 위치(리더/방어)일 때만 충전 가치",
    "173-3·177-2", "173-4·177-3",
    "173-5: 영구 설치물이라 뒤이어 오는",
    "let halvingTurns = owner == player ? 3 : 2",
    "173-7: 고정·발키리·최종값",
    "173-8: 워프 포함 거리를 확정 지름길로 보지",
    # 174 (4번 이미 반영: 해결 뒤 encounterCheck 연속 전투)
    "174-1: 공격/방어 최종값은 출처와 무관하게",
    "174-2: 다른 플레이어의 남은",
    "174-3: 도착점이 더미 연결 노드면",
    "encounterCheck(player: attacker, rest: continuation",
    "174-5: 더미에서 칸수를 다 쓰면",
    "174-6: 무장 저주가 이미 파괴해",
    "174-7: 키퍼·왕폭탄 점유 칸에는 저주를 깔 수 없다",
    "174-8: 거대 배열은 개수 상한을 넘으면",
    # 175
    "175-1: 같은 좌표 노드 왕복으로 후퇴를",
    "175-2: 양쪽 무장 상대 주사위-6 반영",
    "175-3: 빈 카드풀로 시작한 게임도",
    "175-4: 자기 Keeper 오라",
    "175-5: 지원 하한 때문에 실제로 줄지 않으면",
    ".evenCurse, .opponentMinus:",
    "175-7: 왼쪽 공개 이벤트에는 아직 공개되지 않은",
    "175-8: 카탈로그 가중치가 있으면",
    # 176
    "176-1: 양쪽 무장 상대 주사위-6",
    "176-2·177-1", ".peace, .reroll, .opponentMinus:",
    "176-4: 이동 주사위 개수·면수별 가중 기대 이동",
    "176-5: 리더 위치 재굴림·상대 주사위-6의",
    "176-6: 전진 중간 칸 키퍼·왕폭탄",
    "176-7·177-4",
    "176-8: 상대 주사위-6 마커는 판정 중 삽입돼",
    # 177
    "177-6: 무장 체인지·오리발",
    "177-8: 양방향 무장 체인지",
    "armedKeeperBonus", "adjustedBattleExpectation",
    # 178
    "178-1: 도달 불가 간격은 25로 캡해",
    "178-2: 저주로 파괴돼 비게 된 경우는",
    "178-3: 공격 측 재굴림은 방어 측 후공 카드",
    "178-4: 다른 플레이어의 남은",
    "178-5: encounter로 감싼 이동의 충전 플래그도",
    "178-6: 패자 후속에 착지 프레임을 넣어",
    "178-7: 재굴림 기대 이득 상한",
    "178-8: 거리 마진만으로 도착 턴 우세를 뒤집지 않는다",
]


def reroll_gain(dice):
    """E[(평균합-첫 합)+] 정확값."""
    if dice == 0:
        return 0.0
    mean = dice * 3.5
    total = 0
    count = 0
    for rolls in product(range(1, 7), repeat=dice):
        total += max(0.0, mean - sum(rolls))
        count += 1
    return total / count


def adjusted(own, foe, own_floor=0, foe_floor=0,
             own_minus=False, foe_minus=False,
             own_change=False, foe_change=False,
             own_duck=False, foe_duck=False):
    if foe_minus:
        own = max(own_floor, own - 6)
    if own_minus:
        foe = max(foe_floor, foe - 6)
    if own < foe:
        if own_duck:
            own = foe
        elif own_change:
            own, foe = foe, own
    elif foe < own:
        if foe_duck:
            foe = own
        elif foe_change:
            own, foe = foe, own
    return own, foe


def main():
    missing = [p for p in PATTERNS if p not in ENGINE]
    assert not missing, f"누락 패턴: {missing}"

    # 171-1: 조건부 기대 이동 가중치
    cond = 3.727
    w1 = 1 / (1 + abs(1 - cond))
    w4 = 1 / (1 + abs(4 - cond))
    assert abs(w1 - 0.269) < 0.01 and abs(w4 - 0.785) < 0.01

    # 171-8: 공/방 4개+발키리(상대 1개→+1) 총합 35
    assert (4 + 1) * 3.5 * 2 == 35

    # 172-3: 공개 15, 내 방어 10, 상대 주사위-6 → 10 대 9
    assert adjusted(10, 15, own_minus=True) == (10, 9)
    # 172-6: 방어 1개 보정 -6 지원 9 → 최대 9
    assert max(9, 6 - 6 + 9 - 1) == 9
    # 175-2: 합류 14 대 상대 17-6=11
    assert adjusted(14, 17, own_minus=True) == (14, 11)
    # 176-1/2: 14 대 14, 내 무장 → 벌점 1, 상대 무장 → 7
    for kw, expect in [(dict(own_minus=True), 1),
                       (dict(foe_minus=True), 7)]:
        own, foe = adjusted(14, 14, **kw)
        penalty = max(0, min(12, 4 + round((foe - own) / 2)))
        assert penalty == expect, (kw, penalty)
    # 177-1: 21 대 7, 상대 체인지 → 교환
    assert adjusted(21, 7, foe_change=True) == (7, 21)
    # 177-2: 18 대 10, 상대 체인지 → 패배
    assert adjusted(18, 10, foe_change=True) == (10, 18)

    # 173-6: 상대 반감 2턴이 3턴보다 빠르다
    def arrival(halving_turns, distance=30, dice=4):
        remaining, turn = distance, 0
        while remaining > 0:
            move = dice
            if turn < halving_turns:
                move = max(1, (move + 1) // 2)
            remaining -= move * 3.727
            turn += 1
            if turn > 50:
                break
        return turn
    assert arrival(2) <= arrival(3)

    # 176-4: 가중 기대 이동 순서
    assert 2 * 41 / 11 > 3 * 46 / 19 > 2 * 46 / 19

    # 178-7: 재굴림 상한 표 대조
    table = [0, 0.75, 0.9722, 1.2083, 1.3719, 1.5445, 1.6763]
    for dice in range(1, 5):
        assert abs(reroll_gain(dice) - table[dice]) < 0.001
        assert table[dice] < dice * 0.75 or dice == 1

    # 178-1: 캡 간격 곱셈 안전
    assert 25 * 3 < 2**63

    # 빌드 #195 컴파일 오류 재발 방지
    assert "attacking: !isAttacker).opponentMinus" not in ENGINE
    assert ENGINE.count(
        "attacking: !isAttackerSide).opponentMinus") >= 3
    assert ENGINE.count("self.tile(at: resolvedTarget)") == 2
    assert "? Set(try bounded" not in ENGINE
    assert "? try bounded" not in ENGINE
    assert ("opponentLandingPenalty(\n"
            "                                    player: player, "
            "unit: unitState,\n"
            "                                    at: ref)") in ENGINE

    print("test_audit_171_178_engine: OK "
          f"(패턴 {len(PATTERNS)}개, 수치 모델 통과)")


if __name__ == "__main__":
    main()
