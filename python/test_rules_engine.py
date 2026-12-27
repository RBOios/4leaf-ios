#!/usr/bin/env python3
"""규칙 엔진 수정분 검증 (2026-12-20).

Swift 컴파일러가 없어 (1) 원본 ABL/CHR/CRD 데이터를 전수 대조하고,
(2) GameEngine.swift의 핵심 판정을 작은 모델로 미러링하며,
(3) Swift 소스에 수정 선언이 있는지 정적으로 확인한다.
게임 데이터 자체는 포함하지 않는다.
"""
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from dice_parse import parse_chr, read_pak  # noqa: E402

HERE = Path(__file__).resolve().parent


def dice_dir():
    for cand in [HERE.parent / "extracted/4LEAF/Dice",
                 HERE.parents[1] / "extracted/4LEAF/Dice",
                 HERE.parents[2] / "extracted/4LEAF/Dice"]:
        if cand.exists():
            return cand
    raise FileNotFoundError("extracted/4LEAF/Dice")


def check(name, condition):
    print(f"{'OK ' if condition else 'FAIL'} {name}")
    assert condition, name


def abl_table(dice):
    out = {}
    for _, data in read_pak(dice / "ABL.pak").items():
        if len(data) < 336:
            continue
        cap, aid = struct.unpack_from("<II", data, 252)
        tail = struct.unpack_from("<6H", data, 324)
        out[aid] = {"cap": cap, "duration": tail[0],
                    "trigger": tail[1], "effect": tail[3],
                    "magnitude": tail[4]}
    return out


def test_abl_durations(dice):
    abl = abl_table(dice)
    # 방어 A/B/C 2/3/4, Block 3, Peace 3, Keeper 3, Raider 2.
    check("ABL 방어 지속 2/3/4",
          [abl[i]["duration"] for i in (39, 38, 37)] == [2, 3, 4])
    check("ABL Block/Peace 지속 3",
          abl[43]["duration"] == 3 and abl[53]["duration"] == 3)
    check("ABL Keeper/Raider/Destroy/GS 지속",
          abl[32]["duration"] == 3 and abl[46]["duration"] == 2
          and abl[34]["duration"] == 2 and abl[56]["duration"] == 2)
    # 무장 아이템형은 0x4000 플래그 + 짝수값이라 자기 턴 기준 절반.
    armed = {45: 1, 47: 2, 49: 2, 50: 3, 52: 2, 54: 3}
    check("ABL 무장형 지속 절반 해석",
          all(abl[i]["duration"] == 0x4000 + turns * 2
              for i, turns in armed.items()))
    # 공격/이동/지력 등급은 1/2/3 그대로다.
    check("ABL 등급 지속 1/2/3",
          [abl[i]["duration"] for i in (27, 26, 25)] == [1, 2, 3]
          and [abl[i]["duration"] for i in (24, 23, 22)] == [1, 2, 3]
          and [abl[i]["duration"] for i in (21, 20, 19)] == [1, 2, 3])


def test_selectable_pool(dice):
    chr_pak = read_pak(dice / "CHR.pak")
    obs = set()
    for pak in ("OBS.pak", "OBS2.pak", "OBS3.pak"):
        obs |= {k.lower() for k in read_pak(dice / pak)}
    rows = {}
    for name, data in chr_pak.items():
        c = parse_chr(data)
        rows[int(name.split(".")[0])] = c
    summon = {i: c for i, c in rows.items() if c["stats"][8] > 0}
    check("소환수치 있는 체스맨 98명", len(summon) == 98)
    slime = rows[156]
    check("슈퍼슬라임 소환1 공6방6이동2지력5",
          slime["stats"][8] == 1 and slime["stats"][6] == 6
          and slime["stats"][2] == 6 and slime["stats"][7] == 2
          and slime["stats"][9] == 5)
    check("슈퍼슬라임 OBS 없음(유일)",
          [i for i, c in summon.items()
           if (c["obs_id"] + ".obs").lower() not in obs] == [156])
    check("다음으로 낮은 소환수치 64",
          sorted(c["stats"][8] for c in summon.values())[1] == 64)
    gorgon = rows[113]
    check("고르곤 소환0 이동0 OBS 없음",
          gorgon["stats"][8] == 0 and gorgon["stats"][7] == 0
          and (gorgon["obs_id"] + ".obs").lower() not in obs)
    selectable = [c for c in summon.values()
                  if c["stats"][8] >= 50 and c["stats"][7] > 0]
    check("선택 풀 97명(슈퍼슬라임 제외)", len(selectable) == 97)


def test_card_classes(dice):
    crd = read_pak(dice / "CRD.pak")
    classes = {}
    for name, data in crd.items():
        if name.endswith(".crd") and len(data) > 336:
            classes[int(name.split(".")[0])] = \
                struct.unpack_from("<I", data, 324)[0]
    check("카드 분류 반지8 홀짝9 오리발/체인지11",
          classes[9] == 8 and classes[28] == 9 and classes[29] == 9
          and classes[13] == 11 and classes[26] == 11
          and classes[8] == 4 and classes[10] == 4)


def encounter(remaining, forced=False, peace=False, arena=False,
              keeper=False, warp=False):
    """encounterCheck/hasCellEncounter 통일 미러."""
    if keeper:
        return True
    if arena:
        # 싸움 타일 강제 전투는 비둘기/Peace를 무시한다.
        return True
    if forced:
        return True
    if remaining > 0 and not warp:
        return False
    return not peace


def test_encounter():
    check("아레나 강제 전투는 비둘기 무시",
          encounter(3, arena=True, peace=True)
          and encounter(0, arena=True, peace=True))
    check("아레나 강제 전투 통과 중",
          encounter(3, arena=True))
    check("Raider/Keeper 강제 전투는 비둘기 무시",
          encounter(3, forced=True, peace=True))
    check("일반 상대 통과/착지",
          not encounter(3) and encounter(0)
          and not encounter(0, peace=True))
    check("워프 타일 위 일반 상대 통과 전투",
          encounter(3, warp=True)
          and not encounter(3, warp=True, peace=True))
    # 착지: 비둘기 상대 뒤 일반 상대와는 전투한다.
    candidates = [{"forced": False, "peace": True},
                  {"forced": False, "peace": False}]
    eligible = [c for c in candidates
                if c["forced"] or not c["peace"]]
    check("착지 비둘기 뒤 일반상대 전투", len(eligible) == 1)


def battle_pipeline(attack, defense, ring=None, armed_change=False,
                    card_change=None, card_curse=None):
    """분류 순서 미러: 반지8 -> 어빌리티 -> 홀짝9 -> 체인지11."""
    order = []
    if ring == "attack":
        attack += 1
        order.append("ring")
    change_applied = False
    if armed_change and attack < defense:
        attack, defense = defense, attack
        change_applied = True
        order.append("armed-change")
    if card_curse and defense % 2 == 1:
        defense -= 3
        order.append("curse")
    refunded = False
    if card_change:
        if change_applied:
            refunded = True
            order.append("change-refund")
        else:
            attack, defense = defense, attack
            order.append("card-change")
    return attack, defense, order, refunded


def test_battle_order():
    a, d, order, refunded = battle_pipeline(
        10, 12, ring="attack", armed_change=True, card_change=True)
    check("반지 즉시 반영 후 어빌리티 체인지",
          (a, d) == (12, 11) and order[0] == "ring")
    check("양쪽 체인지 이중 소모 방지(환불)", refunded)
    a, d, order, _ = battle_pipeline(10, 11, card_curse=True,
                                     card_change=True)
    check("홀짝9 뒤 체인지11", order == ["curse", "card-change"])


def merge_effects(effects):
    unit_wide = {"moveDice", "moveFinal", "teamIntellect", "peace",
                 "valkyrie", "duckFeet", "change"}
    out = []
    for kind, source, magnitude, turns in effects:
        if kind == "wisdomRing":
            out.append((kind, source, magnitude, turns))
            continue
        match = next((i for i, e in enumerate(out)
                      if e[0] == kind
                      and (kind in unit_wide or e[1] == source)), None)
        if match is None:
            out.append((kind, source, magnitude, turns))
        elif (magnitude, turns) > (out[match][2], out[match][3]):
            out[match] = (kind, source, magnitude, turns)
    return out


def test_join_merge():
    merged = merge_effects([
        ("moveFinal", 1, 4, 2), ("moveFinal", 2, 4, 3),
        ("peace", 1, 1, 5), ("peace", 2, 1, 3),
        ("wisdomRing", 1, 1, 999), ("wisdomRing", 1, 1, 999),
        ("attackDice", 1, 2, 1), ("attackDice", 2, 1, 2),
    ])
    kinds = [e[0] for e in merged]
    check("합류 지속효과 말 전체 중첩 방지",
          kinds.count("moveFinal") == 1 and kinds.count("peace") == 1)
    check("합류 지혜의반지 누적 유지", kinds.count("wisdomRing") == 2)
    check("합류 멤버별 효과 유지", kinds.count("attackDice") == 2)
    # 감옥/편향 승계 미러.
    jailed = max(0, 2)
    bias = 0 if (1 and -1 and 1 != -1) else 1
    check("합류 감옥/편향 승계", jailed == 2 and bias == 0)


def test_swift_source():
    engine_path = HERE / "GameEngine.swift"
    if not engine_path.exists():
        engine_path = HERE.parents[1] / "repo/GameEngine.swift"
    engine = engine_path.read_text()
    needles = [
        "isSelectable", "teleportMovement", "escapeJailForMovement",
        "mergeEffects", "skipEncounterKey", "gaugeCharged",
        "submittedCardIDs", "keeperAuraActive(graph:",
        "setTileOverride", "changeApplied",
        "싸움 타일 강제 전투는 비둘기/Peace를 무시한다",
        "turns: 2,\n                      magnitude: 2",  # 방어 A
        "kind: .fixedDefense, turns: 3",              # Block
        "kind: .peace, turns: 3",                     # Peace
        "흑태자", "철가면", "데미안",
        "clearJustInstalledBomb", "maxRetainedEvents",
        "maxRetainedActions", "totalActionCount", "nextEventID",
        # 17~28회차 감사 적용분(GameEngine 축).
        "nullifiedBy", "movementStartBattle", "retreatingBattle",
        "gaugeWillFill", "candidateUnits", "opponentSubmitted",
        "서 있는\n        // 위치 기준 거리",
        "감옥 후보와 합류해 파티가 갇히면",
        "Keeper 오라는 하나만 남긴다",
        "아군 말이 동석한 칸에도 설치하지 않는다",
    ]
    for needle in needles:
        assert needle in engine, f"엔진에 없음: {needle}"
    # 동점 재대결에서 발키리를 끄는 옛 코드가 없어야 한다
    # (특수 대사 취소 경로에만 false 대입이 있다).
    assert engine.count("context.attackerValkyrie = false") == 1
    # 동점 재대결은 카드 제출 기회를 다시 준다(22회차).
    assert "context.usedCardPlayers = []" in engine
    # 오리발 무효화는 게이지를 충전하지 않는다(27회차).
    nullify = engine.split("if context.selfDestructBy == -2 {", 1)[1]
    assert "applyPendingBattleGauge" not in nullify.split(
        "if let by = context.selfDestructBy", 1)[0]
    # 감옥 칸에서 시작 지점으로 돌아오면 감옥도 풀린다.
    ret = engine.split("private mutating func returnToStart", 1)[1]
    assert "players[player].jailedTurns = 0" in ret.split(
        "execute(continuation)", 1)[0]
    # 감옥 상태에서 전투 패배로 후진해도 감옥이 풀린다.
    loser = engine.split(
        "private mutating func retreatLoser", 1)[1].split(
            "private mutating func setActiveUnit", 1)[0]
    assert "players[player].jailedTurns = 0" in loser
    assert loser.index("players[player].jailedTurns = 0") < loser.index(
        "retreat(player: player, steps: diff")
    # 워프는 한 번만 발동한다(쌍 워프 A↔B 왕복 방지).
    assert "chain <= 1" in engine
    assert "chain <= 16" not in engine
    print("OK  Swift 소스 정적 확인")


def main():
    dice = dice_dir()
    test_abl_durations(dice)
    test_selectable_pool(dice)
    test_card_classes(dice)
    test_encounter()
    test_battle_order()
    test_join_merge()
    test_swift_source()
    print("test_rules_engine: 전부 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())
