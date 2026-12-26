#!/usr/bin/env python3
"""65~75회차 검수 규칙/AI/세이브 적용 정적 확인.

방 대전 전용 항목과 자원 항목은 넣지 않는다. GameEngine.swift를
repo/와 미러 배치 양쪽에서 찾으며, 못 찾으면 실패한다.
"""
import re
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

    # 65회차: 후퇴 착지 새 전투 금지, 방어 발키리 기본 주사위,
    # GS 발키리 개당 6, 아마게돈 선두 감옥, 합류 보너스 거절 조건,
    # 오프라인 팀 배정·더미 연결 노드 주차 거부.
    has("afterRetreatEncounterContinuation",
        "case .afterLandMerge(let framePlayer),\n                     .battleAndEnd(let framePlayer):",
        "let baseDefenseDice = effectiveDefenseDice(",
        "6, baseDefenseDice",
        "? 6.0 : 3.5",
        "armageddonShouldUse(player: player)",
        "candidate.jailedTurns\n                                <= active.jailedTurns",
        "guard players.allSatisfy({ $0.team == nil })",
        "!currentGraph.isDummyConnector(")

    # 66회차: 자기 Peace 자폭, 상대 Peace 잔여, 키퍼 오라 경로,
    # 발키리 만충 가치, 합류 즉시 전투 기대값, 손패 카탈로그 대조,
    # 종료 칸 주차 거부(이미 충족 항목 유지).
    has("!destructUnit\n                                                .hasPeace",
        "foePeaceRemaining <= 1",
        "foePeaceRemaining <= 2",
        "canReachCell(\n                                                    from: foe.position,",
        "valkyrieBenefits(",
        "func sideExpectation(owner: Int, unit: UnitState,",
        "card.name == original.name",
        "card.effectID\n                                  == original.effectID",
        "currentGraph.node(unit.position).tile\n                        == .goal")

    # 67회차: 지능 반지 임시 보정 제외, 무장 저주 재굴림 판정,
    # 합류 정지 착지 효과, Raider Peace 무시, 같은 칸 일반 상대,
    # 저주 역전 우선, 오라 이력 요구 제거, 분기 잔여 상한,
    # 무효화 표시 증거.
    has("return participant.intellect + rings < 9",
        "armedKind(opponentUnit, .oddCurse,",
        "return [.afterWarp(\n                                player: framePlayer)]",
        "return forced || kind != .attack",
        "let curseCanReverse: Bool =",
        "!graph.isDummyConnector(position)",
        "128회차 2번: 잔여는 그 말의 실제 최대",
        "submittedEffects[nullifiedBy]\n                        == CardKind.Effect.duckFeet.rawValue")

    # 68회차: 조우 이동 아마게돈·디스크, Raider 도달 범위,
    # 약한 상대 기대값, 뒤 감옥 상대 Peace 제외, 확정 골인
    # 워프 없는 거리, 재발동 가능 게이지, 상대 게이지 실제 조건,
    # 설치 경로 도달.
    has("if armageddonAffects(player: owner) {",
        "raiderTurnReach(turn: 0)",  # 93회차 턴별 도달 범위
        "ownExpected >= foeExpected + 7",
        "&& !(foeDistance > distance\n                                        && foe.jailedTurns > 0)",
        "plainDistance <= minSteps",
        "effectWouldApply(",
        "gsBenefits(\n                                player: other, unit: unit)",
        "installArrivalScore(")

    # 69회차: 이미 걸린 효과 재발동, 워프 도착 강제 전투,
    # 미래 착지 평가, 컵 지원자, 날개 착지 속성·최종값,
    # 게이지 강도 가중, 로스터 무작위 축소.
    has("allowEncounterSwitch: Bool = true",
        "targetArena",
        "case .goal:\n                                penalty -= 10_000",
        "컵은 방어 참가자를 뺀 지원자",
        "role: .sword,",
        "opponentGaugeStrength(player: Int)",
        # 183회차 8번: 후보 순서·제외 여부에 밀리지 않게
        # 시드·후보 ID·슬롯 해시로 0~300 가산을 정한다.
        "candidate.id &* 2_654_435_761",
        ">> 33) % 301")

    # 70회차: 체인지 있으면 자폭 보류, 자폭 도달 범위,
    # 날개·4칸 위험 회피, 설치 도착 순서, 후속 프레임 소유자,
    # 공격/방어 등급 아마게돈 이득.
    has("!cards.contains { $0.effect == .change }",
        "destructDice =\n                            max(1, (destructDice + 1) / 2)",
        "let hazardAhead: Bool =",
        "private func installArrivalScore(",
        "framesBelong(engine.pendingContinuation,",
        "diceCountGain(\n                        player: player, base: base, cap: 6,")

    # 71회차: 분기 종료 칸 우선, 전진 최종 착지 강제 전투,
    # 날개 우선순위 텔레포트 칸수, 4칸 후방 강제 전투,
    # 이동 시작 상태 전파, 상대 차단 재굴림, 종료 세이브 거부.
    has("tile(at: effectiveRef) == .goal {\n                    return -10_000",
        "let finalForced: Bool =",
        "let nearestTeleportSteps =",
        "retreating: true,",
        "movementStart:\n                            context.movementStartBattle == true",
        "submittedEffect(context.attacker) == .change",
        'return "종료된 게임은 이어할 수 없어"')

    # 72회차: 자폭 중복 소모, FreeWarp 착지 위험, 전진 중간 칸,
    # 불운 편향 지평, 분기 안전 칸, ID 상한, 재굴림 기대값 차단.
    has("return context.selfDestructBy == nil\n                    && !armedActive(.selfDestruct)",
        "착지 왕폭탄·감옥·키퍼·상대·",
        "전진 도중 왕폭탄·강제 전투",
        "unit.nextRollBias < 0\n                    ? unit.moveDiceSides / 2",
        "func cellDangerous(_ ref: NodeRef) -> Bool",
        "(0...1_000_000).contains(keeper.id)",
        "let rerollBlockedExpected: Bool = {")

    # 73회차: 베라모드 참가 위치 고정, 게이지 실제 발동 조건,
    # 키퍼 오라 경로, 여신 신발 감옥 보류, 전진 중간·랜덤 풀,
    # 아마게돈 마진, 이력 상한 128.
    has("베라모드 Destroy+Block도 참가 위치 쪽만 고정한다",
        "오라는 워프 칸에서도 발동된다(73회차)",
        "if allJailed, shoesUnit.jailedTurns >= 2",
        "맵 변환 후보 풀 평균으로",
        "143회차 4번",  # 팀플레이 자기 손실 제외 마진
        "unit.history.count <= 128,")

    # 74회차: 잔여 짧은 효과 재발동 위협, 워프 출발 일반 상대,
    # 무장 체인지 우선, 자폭 중복, 지력 상한 발동 차단,
    # 여신 신발 확정 골 우선. 손패 대조는 66회차와 중복.
    has("워프 출발 칸 일반 상대 전투는 워프보다",
        "if !armedDuck, !armedChange,",
        "let armedSelfDestructEarly = armedActive(",
        "지력 등급·팀 지력+는 반지·컵 보정 포함 유효 지력이",
        "func goalReachable(_ index: Int) -> Bool")

    # 75회차: 공격 측 오리발 반격, 후방 착지 후보 평가,
    # 무장 발키리 분기 벌점, Destroy 만료 긴급도,
    # 건너뛰기 키 단계·칸, 영구 패널티 출처, 재굴림 양쪽 고정.
    has("let armedChange = armedActive(myUnit, .change, player)",
        "let allyCandidates = candidates",
        "무장 발키리 추가 주사위도 기대값에 넣는다",
        "effect.magnitude == 0\n                            || effect.sourceMemberID",
        "조우 건너뛰기 키는 무효화 직후 같은 칸·같은",
        "$0.ability == .teleport",
        "let bothFixedLong: Bool =")

    # 후속 처리 새 필드와 구버전 디코딩 기본값.
    has("case retreat(player: Int, remainingSteps: Int,\n                     voluntary: Bool)",
        "retreating: Bool, movementStart: Bool)",
        "Bool.self, forKey: .voluntary) ?? false",
        "Bool.self, forKey: .movementStart) ?? false")

    # 정적 괄호 균형(문자열·주석 제거 근사).
    stripped = []
    for line in engine.splitlines():
        line = re.sub(r'"(?:\\.|[^"\\])*"', '""', line)
        stripped.append(line.split("//")[0])
    text = "\n".join(stripped)
    for open_b, close_b in (("{", "}"), ("(", ")"), ("[", "]")):
        assert text.count(open_b) == text.count(close_b), (
            open_b, text.count(open_b), text.count(close_b))

    print("test_audit_65_75: OK")


if __name__ == "__main__":
    main()
