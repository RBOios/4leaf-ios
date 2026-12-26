#!/usr/bin/env python3
"""76~82회차 검수 규칙/AI/세이브 적용 정적 확인.

방 대전 전용 항목과 자원 항목은 넣지 않는다. GameEngine.swift를
repo/와 미러 배치 양쪽에서 찾으며, 못 찾으면 실패한다.
"""
import sys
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

    # #109 이후 로컬 수정 보존: afterLandMerge 경로 유지.
    has("case afterLandMerge(player: Int)",
        "private mutating func afterLandMerge(player: Int)")

    # 76회차: 선택 풀 제외 세이브 거부, 저주 대 무장 오리발/자폭,
    # 착지 발키리, 합류 강제 전투 Peace, 분기 재굴림,
    # 워프 착지 상태 평가, 키퍼 완드 보정.
    has("guard PartyRules.isSelectable(member) else",
        "선택할 수 없는 체스맨이 들어 있어",
        "!armedChange, !opponentEndsBattle,",
        "context.selfDestructBy == nil,\n               expectedMine < expectedTheirs + 7",
        "상대 무장 발키리도",
        "let joinedPeace: Bool = active.hasPeace",
        "|| joined.hasEffect(.raiderAura)",
        "무장 재굴림은 낮을 때 다시 굴리는 선택권이라",
        "손패·게이지·편향 상태를",
        "키퍼 완드 속성 보정 ±2도")

    # 77회차: 미래 Keeper 오라, 전부 감옥 1턴 버프 보류,
    # 워프 사용 기준, 키퍼 A 상대 기대값, 고정 출처 핀,
    # 워프 칸 설치 세이브 거부, 합류 발키리 중복 손실.
    has("중간 칸 Keeper 오라 강제",
        "Keeper 오라 강제 전투도 미래",
        "전부 감옥이어도 1턴 버프는 탈출",
        "전부 감옥이어도 1턴 이동 버프는",
        "1턴 자폭은 감옥 탈출 판정 전에",
        "현재 위치보다 나아지지 않으면",
        "let currentScore: Int = distance",
        "상대 원시 공격 주사위만이 아니라",
        "Destroy/Block 고정은 참가 멤버 본인",
        "워프 칸에 서서 설치할 수 없으므로",
        "왕폭탄도 워프 칸에 설치할 수 없다",
        "양쪽 무장 발키리는 합류하면 종류당 하나만")

    # 78회차: 지력 컵 방향별 상한, 합류 활성 감옥,
    # 반대 편향 양방향, 착지 강제 전투, Destroy+Block 양방향,
    # 발키리/반지 역전 시 무장 차단 해제, 단계상 불가능 마커.
    has("func capped(attacking: Bool) -> Bool",
        "방향별 컵 보정(78회차)",
        "if active.jailedTurns > candidate.jailedTurns",
        "|| (active.nextRollBias < 0\n                && candidate.nextRollBias > 0)",
        "Peace 중에도 Raider/Keeper",
        "공/방 고정 동시 적용이라",
        "발키리로 역전하면 자기 무장 오리발·체인지·",
        "!armedChange\n                   || expectedMine + 1 >= expectedTheirs",
        'marker.hasPrefix("wisdomRing-")',
        "저주 파괴 마커는 동점 재대결 때")

    # 79회차: 후퇴 더미 주차 금지, 건너뛰기 키 전량 정리,
    # 후방 합류 벌점 상한, 차이 7 마진, 고정 눈 전부 6,
    # 후속 스택 순서·teleport 프레임 거부, 게이지 쌍.
    has("더미 연결 노드는 통과 노드라 후퇴 목적지가",
        "더미 연결 노드에 주차하지 않는다(79회차)",
        "skipEncounterKeys = []",
        "합류 후보 벌점에 상한을 둔다",
        "$0.penalty <= 20",
        "let marginSevenValkyrie: Bool",
        "이미 앞선 전투에서는 저주로 차이 7",
        "고정 주사위 눈은 전부 6이어야 한다",
        "생성 경로가 없는 프레임이라 조작",
        "턴 종료 뒤에 다른 프레임이 오면",
        "강도·위협은 같은 멤버의 퍼센트와",
        "bestStrength = max(")
    lacks("bestCap")

    # 80회차: 설치 도착 단기 효과, 후보 편향 상속,
    # Keeper 오라 굴릴 수밖에 없는 경우, 불운 도달 범위,
    # 아마게돈 팀원 선두, 전진 최종 착지 상태, 랜덤 평균 상태.
    has("편향·이동 등급·신발·최종값은 잔여 턴이 있는",
        "활성 편향이 0이면 후보 편향을 상속한다",
        "발동 뒤 그 말을 굴릴 수밖에 없으면",
        "let mustRollThis: Bool",
        "불운이면 다음 이동 최대 눈이 절반이다",
        "상대 불운도 첫 이동 최대 눈이 절반이다",
        "불운이면 첫 이동 최대 눈이 절반이다",
        "불운이면 최대 눈이 절반이다(80회차)",
        "팀플레이에서는 팀원 선두도 우리 선두다(80회차)",
        "직접 착지와 같은 손패 기준",
        # 클로버 착지는 주사위 수·면수·아마게돈을 반영하는
        # biasTilePenalty 공용 함수로 계산한다.
        "case .clover:\n                                score += Self.biasTilePenalty(",
        "unit: active, clover: true,",
        "손패·게이지·편향 상태를\n                                // 반영한다(80회차)")

    # 81회차: 신발 아마게돈 반감, 합류 재굴림, 약한 상대 방향,
    # 감옥 상대 조우 지연, 전진 중간 오라, 거절 키 단계,
    # 아마게돈 선두 속도.
    has("아마게돈 반감도 반영한다(81회차)",
        "재굴림 기대값 포함.",
        "171-5·177-5: 상대 위치로 공격/방어",
        "let scenarios: [Bool]",
        "뒤쪽 감옥 상대는 탈출 지연만큼 도달 범위가",
        "func foeReach(_ foe: UnitState, owner: Int) -> Int",
        "140회차 2번",  # 전진 중간 강제 상대 경로 위험
        "합류 거절 키는 이동 중에만 살아 있다(81회차)",
        "if isRollPhase, !engine.declinedJoins.isEmpty",
        "선두 말 이동 속도는 주사위 개수만이 아니라")

    # 82회차: 파티 폴백 예산, 어빌리티 타일 합산,
    # 설치 실제 경로 거리, 미래 워프 출발 칸, Peace 경로 도달,
    # Raider 도주, 반지 개수 상한.
    has("예산 이하 후보가 없으면 예산을 넘는 폴백을",
        "guard !pool.isEmpty else { return [] }",
        "부족량은 평균이 아니라 합으로",
        "let totalMissing = Double(",
        "private func pathDistance(from: NodeRef, target: NodeRef,",
        "간격은 목표 거리 차이가 아니라 설치 칸까지의",
        "워프 출발 칸 위험도 본다",
        "실제 경로로 닿는 상대만",
        "상대 도주 이동(기대값",
        "지혜의반지는 멤버당 지력 상한 9까지만 쌓인다")
    lacks("available.filter(isSelectable)")

    print("test_audit_76_82: ok")


if __name__ == "__main__":
    main()
