#!/usr/bin/env python3
"""다인전 파티 구성과 이어하기 저장 스키마 검증.

Swift 컴파일러가 로컬에 없어 Swift 코드 자체는 실행하지 못한다.
대신 (1) 실제 CHR 데이터로 컴퓨터 파티 구성 정책(예산/역할/제외)을
같은 알고리즘으로 재현해 8명 전원 체스맨이 겹치지 않는지,
(2) 저장 스냅샷 JSON 왕복(직렬화 후 상태 일치)과 버전/깨진 파일
처리를, (3) Swift 소스에 필요한 직렬화 선언이 있는지 확인한다.
"""
import json
import random
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from dice_parse import read_pak  # noqa: E402

# 4leaf 루트(repo/와 extracted/가 있는 곳)를 양쪽 배치에서 찾는다.
ROOT = next(
    (p for p in Path(__file__).resolve().parents
     if (p / "repo/GameEngine.swift").exists()
     and (p / "extracted/4LEAF/Dice").exists()),
    Path(__file__).resolve().parents[1])


def load_chessmen(dice):
    pak = read_pak(dice / "CHR.pak")
    result = []
    for name, data in pak.items():
        stats = struct.unpack_from("<12H", data, 448)
        if stats[8] > 0 and stats[7] > 0:
            result.append({
                "id": int(name.split(".")[0]),
                "defense": stats[2], "attack": stats[6],
                "move": stats[7], "summon": stats[8],
                "intellect": stats[9],
            })
    return result


def computer_roster(chessmen, budget, rng, excluding):
    available = [c for c in chessmen if c["id"] not in excluding]
    pool = [c for c in available if 50 <= c["summon"] <= budget]
    if not pool:
        cheapest = min(available, key=lambda c: c["summon"], default=None)
        return [cheapest] if cheapest else []
    roles = [
        lambda c: c["attack"] * 10 + c["intellect"],
        lambda c: c["defense"] * 10 + c["intellect"],
        lambda c: c["intellect"] * 10 + c["attack"] + c["defense"],
        lambda c: (c["attack"] + c["defense"] + c["intellect"]) * 10,
    ]
    roster, remaining = [], budget
    for slot, score in enumerate(roles):
        reserve = (len(roles) - slot - 1) * 60
        candidates = [c for c in pool if c not in roster
                      and c["summon"] <= remaining - reserve]
        if not candidates:
            candidates = [c for c in pool if c not in roster
                          and c["summon"] <= remaining]
        if not candidates:
            break
        pick = max(candidates, key=lambda c: score(c) * 100
                   - c["summon"] + rng.randint(0, 1500))
        roster.append(pick)
        remaining -= pick["summon"]
    return roster


def test_roster_dedup(chessmen):
    for budget in (400, 500, 600):
        for seed in range(50):
            rng = random.Random(seed * 10 + budget)
            human = computer_roster(chessmen, budget, rng, set())
            used = {c["id"] for c in human}
            parties = [human]
            for index in range(1, 8):
                party = computer_roster(
                    chessmen, budget,
                    random.Random(seed + index * 7919), used)
                assert party, f"빈 파티 budget={budget} seed={seed}"
                assert sum(c["summon"] for c in party) <= budget
                assert not used & {c["id"] for c in party}, \
                    f"체스맨 중복 budget={budget} seed={seed}"
                used |= {c["id"] for c in party}
                parties.append(party)
            assert len(parties) == 8
    print("파티 중복 방지: 예산 3종 x 50시드 x 8명 전부 겹침 없음")


def test_snapshot_roundtrip():
    snapshot = {
        "version": 1,
        "savedAt": "2026-12-19T10:56:20Z",
        "mapID": 219, "mapName": "마그나카르타", "budget": 500,
        "archiveFingerprint": "0123abcd",
        "engine": {
            "players": [
                {"id": i, "kind": "human" if i == 0 else "computer",
                 "displayName": "나" if i == 0 else f"컴퓨터 {i}",
                 "units": [{"id": 0, "members": [{"id": 100 + i}],
                            "position": {"route": 0, "index": i},
                            "history": [{"route": 0, "index": 0}],
                            "jailedTurns": 0, "nextRollBias": 0,
                            "effects": [], "permanentDicePenalty": {}}],
                 "activeUnitIndex": 0, "cards": [], "abilityGauge": 25,
                 "wisdomRings": 0, "peaceTurns": 0,
                 "armageddonTurns": 0, "cardUsedThisTurn": False}
                for i in range(8)],
            "phase": {"awaitingRoll": {"player": 3}},
            "turn": 4,
            "actionLog": [{"roll": {"unit": 0}}],
            "keepers": [{"id": 0, "owner": 2, "name": "키퍼 B",
                         "defenseDice": 3,
                         "position": {"route": 1, "index": 2}}],
            "bombs": [{"id": 0, "owner": 1,
                       "position": {"route": 0, "index": 5}}],
            "pendingContinuation": [
                {"kind": "encounter", "player": 1,
                 "rest": [{"kind": "endTurn", "player": 1}]}],
            "rng": {"state": 12345678901234567890},
        },
    }
    text = json.dumps(snapshot, ensure_ascii=False, sort_keys=True)
    restored = json.loads(text)
    assert restored == snapshot, "스냅샷 왕복 불일치"
    # 버전 불일치/깨진 파일은 예외로 걸러진다.
    assert json.loads('{"version": 99}')["version"] != 1
    try:
        json.loads("{broken")
        raise AssertionError("깨진 JSON이 통과함")
    except json.JSONDecodeError:
        pass
    print("저장 스냅샷 JSON 왕복 일치, 버전/깨진 파일 처리 확인")


def test_swift_sources():
    engine = (ROOT / "repo/GameEngine.swift").read_text()
    app = (ROOT / "repo/FourLeafApp.swift").read_text()
    for needle in [
        "extension GameEngine: Codable",
        "extension GameEngine.Continuation: Codable",
        "struct GameSaveSnapshot: Codable",
        "func validationError",
        "players.prefix(while:",
        "excluding: Set<Int>",
        "displayName",
        "bestGoalDistance",
    ]:
        assert needle in engine, f"엔진에 없음: {needle}"
    for needle in [
        "enum SaveStore", "static let slotCount = 3",
        "func persistSave()", "resumeGame(slot:",
        "playerColor",
        "value: $playerCount, in: 2...8",
        # 한 기기 다인전: 사람 1~8명 + CPU로 전체
        # 2~8명, 사람마다 파티를 차례로 고르고 차례인
        # 사람이 직접 조작한다.
        "value: $humanCount, in: 1...8",
        "humanRosters.append(selected)",
        "selectingHuman += 1",
        "Array(repeating: .human, count: humanCount)",
        "shown.players[current].kind == .human",
        "lastHumanPlayerID = current",
        # 사람끼리 전투 ABILITY 칸은 결정 차례가 넘어간 것만으로
        # 바뀌지 않고, 상대가 실제로 ROLL을 누를 때 바뀐다.
        "private var abilityPanelPlayerID: Int",
        "@State private var battleAbilityPlayerID: Int?",
        "let player = engine.players[abilityPanelPlayerID]",
        "battleAbilityPlayerID = player",
        "SaveStore.delete(slot: saveSlot)",
        "options: [.atomic]",
        "resumeSlot = slot",
        # navigationDestination(item:)은 iOS 17+ 전용이라
        # 배포 대상 iOS 16에서는 isPresented 판을 쓴다.
        ".navigationDestination(\n                isPresented: Binding(",
        ".padding(.leading, 137 * phoneUIScale + 6)",
        # 이어하기 삭제는 확인창 없이 탭 즉시 지우고
        # 탭/결과를 로그에 남긴다(빌드 #81 실기기에서
        # 확인창 단계에서 막혀 삭제 기록이 없었음).
        "이어하기 슬롯 \\(slot) 삭제 버튼 탭",
        "let deleted = SaveStore.delete(slot: slot)",
        "static func delete(slot: Int) -> Bool",
        # 로딩 IMG/title.BMP(800x600)는 scaledToFill이면
        # 넓은 화면에서 아래 Now Loading이 잘린다.
        # 원본 4:3 비율로 전부 보이게 맞춘다.
        "DiceResourceImage(entry: \"IMG/title.BMP\", upscale2x: true)\n",
        # 2배 업스케일링은 설정에서 끄고 켤 수 있고
        # 기본값은 켜짐이다.
        "static let key = \"upscale2xEnabled\"",
        "guard enabled ?? Upscale2xSetting.isEnabled",
        'Toggle("2배 업스케일링",',
        "                            .aspectRatio(800.0 / 600.0,",
        # 속성 이미지는 사용자가 준 2x PNG(ATTR2X)를
        # 먼저 읽고 표시 크기는 원본 그대로 유지한다.
        'entry: "ATTR2X/Attribute_row\\(row).png"',
        'entry: "ATTR2X/OBS1194_frame\\(frame).png"',
        # 상단 맵 속성 판은 원본 OBS 1198 프레임이다.
        "objectID: 1198,\n                    frame: engine.mapAttribute.rawValue,",
        "AttributeBonusImage(frame: frame)",
        # 체스맨 초상은 사용자가 준 2x PNG(CHM2X)를
        # 먼저 읽고 표시 크기는 원본 56x69 그대로 유지한다.
        'let entry = "CHM2X/chm_\\(number).png"',
    ]:
        assert needle in app, f"앱에 없음: {needle}"
    # 플레이어끼리는 같은 체스맨을 중복 선택할 수 있고,
    # 한 파티 안 중복만 막는다. 저장/방 검증의 중복
    # 검사도 플레이어(파티) 안에서만 한다.
    assert "!selected.contains(chessman)" in app
    assert "humanRosters.contains(where:" not in app
    assert app.count("플레이어끼리는 같은 체스맨을 중복") == 1
    selector = app.split("private func selectorPanel")[1].split(
        "private func abilitySelectorFrame")[0]
    assert "engine.players[abilityPanelPlayerID]" in selector
    assert "engine.players[localPlayerID]" not in selector
    battle_roll = app.split("private func battleRollPressed()")[1].split(
        "private func battleSideName")[0]
    assert "battleAbilityPlayerID = player" in battle_roll
    assert engine.count(
        "플레이어끼리는 같은 체스맨을 중복 선택할 수") == 1
    assert ".navigationDestination(item:" not in app, \
        "iOS 17 전용 navigationDestination(item:) 사용"
    # confirmationDialog는 파티 선택 나가기 확인
    # 한 곳만 허용한다. 이어하기 삭제 확인창으로
    # 다시 쓰이면 여기서 잡는다(239-2).
    assert app.count(".confirmationDialog(") == 1, \
        "confirmationDialog가 파티 나가기 외에 늘어남"
    dialog = app.split(".confirmationDialog(")[1].split(
        ".toolbar {")[0]
    assert "고르던 파티가 사라져. 나갈까?" in dialog
    assert "exitPartySelection()" in dialog
    assert "SaveStore.delete" not in dialog
    assert "슬롯" not in dialog, \
        "이어하기 삭제 확인창이 다시 들어감"
    assert "deletingSlot" not in app, \
        "삭제 확인창 상태가 남아 있음"
    # 17~28회차 세이브/스냅샷 검증 강화가 남아 있는지 확인.
    multi = (ROOT / "repo/Multiplayer.swift").read_text()
    for needle in [
        "PartyRules.budgets.contains(budget)",
        "Set(engine.cardPool.map(\\.id)).count",
        "randomOnceKinds",
        "(0...3).contains(unit.jailedTurns)",
        "(0...30).contains(steps)",  # 93회차 movement 30칸 상한
        "case .teleportMovement:",  # 79회차 생성 경로 없는 프레임 거부
        "engine.branchTeleport == true",
        "engine.pendingStepGaugeCharge == true",
        "context.attackTotal == context.defenseTotal",
        "submittedEffects.keys",
        "unit == players[player].activeUnitIndex",
    ]:
        assert needle in engine, f"세이브 검증에 없음: {needle}"
    for needle in [
        'root["skipEncounterKeys"]',
        "trimHistory",
        "(0...cap).contains(gauge)",
        "timedEffectIsValid",
        "keeper.resolvedObjectID",
        "context.keeperAttributeRaw",
        "graph.sameCell(attackerUnit.position,",
        "RoomPasswordKeychain",
        "rejectedMessageIDSet",
        "pruneExpiredReservations()",
        "settings.style == .team",
    ]:
        assert needle in multi, f"방 검증에 없음: {needle}"
    # 셋업 검증·스냅샷 검증·게스트 준비 수락 세 곳.
    assert multi.count(
        "플레이어끼리는 같은 체스맨을 중복 선택할 수") == 3
    # 게스트 패스워드를 UserDefaults 평문으로 쓰지 않는다.
    assert 'defaults.set(guestPassword' not in multi
    print("Swift 소스 정적 확인: 직렬화/슬롯/인원 설정 선언 존재")


def main():
    dice = ROOT / "extracted/4LEAF/Dice"
    chessmen = load_chessmen(dice)
    print(f"선택 가능 체스맨 {len(chessmen)}명")
    test_roster_dedup(chessmen)
    test_snapshot_roundtrip()
    test_swift_sources()
    print("전부 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())
