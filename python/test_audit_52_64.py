#!/usr/bin/env python3
"""52~64회차 검수 싱글 적용 정적·기능 확인.

방 전용 항목은 넣지 않는다. repo/와 ios-port/tools/ 양쪽
배치에서 Swift 원본과 dice.pak(4leaf/dice.pak)을 찾으며,
못 찾으면 조용히 건너뛰지 않고 실패한다.
"""
import binascii
import hashlib
import struct
import sys
import tempfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import (  # noqa: E402
    collect, collect_client, pack, read_4lpk,
    replacement_summary)


def read(name):
    path = HERE / name
    if not path.exists():
        path = HERE.parents[1] / "repo" / name
    return path.read_text(encoding="utf-8")


def code_lines(source):
    # 주석 속 과거 버그 설명은 화면 문구가 아니다.
    return "\n".join(
        line for line in source.splitlines()
        if not line.strip().startswith("//"))


def main():
    app = read("FourLeafApp.swift")
    engine = read("GameEngine.swift")
    sound = read("SoundManager.swift")

    # CPU 선공: 방어 측 카드 확인 단계가 왼쪽 선공을 막지
    # 않는다. 방어 측 카드는 후공 ROLL(defenderRoll)에 붙는다.
    assert "카드 없이 확인" not in code_lines(app)
    assert "카드 없이 확인" not in code_lines(engine)
    assert "case preRoll, defenderRoll, response" in engine
    assert "context.stage = .defenderRoll" in engine
    assert "context.decisionPlayer = defender" in engine
    assert "guard (context.stage == .preRoll)\n                == (player == context.attacker)" in engine
    assert "case .defenderRoll:\n            revealDefenderRoll(context: &context)" in engine
    assert "hasUsableBattleCard(player: defender" not in engine
    assert "logBattleRoll(context: context, side: 0)" in engine
    assert "logBattleRoll(context: context, side: 1)" in engine

    # 세이브 백업: 덮어쓰기 전 직전 저장 보관, 깨진 본 파일로
    # 백업을 오염시키지 않음, 검증 실패 시 백업 시도, 삭제 시
    # 백업·임시 파일까지 제거.
    assert '"slot\\(slot).backup.json"' in app
    assert "(try? decode(url)) != nil" in app
    assert "backupURL\n                    .appendingPathExtension(\"tmp\")" in app
    assert "try data.write(to: url, options: [.atomic])" in app
    assert "static func loadBackup(slot: Int)" in app
    assert "SaveStore.loadBackup(slot: slot)" in app
    assert "저장이 깨져 백업으로 불러왔어" in app
    assert "for backup in [false, true]" in app

    # 구세이브 successMask nil 복원(59회차).
    assert "func restoringSuccessMasks(" in app
    assert "snapshot = restoringSuccessMasks(snapshot)" in app
    assert "patched.engine.syncChecksum" in app
    assert "!hasMissingMask(patched)" in app

    # GameEngine 주요 변경(52~64회차 싱글).
    # 주사위 +N 이득 판정(상한·아마게돈 반감).
    assert "func diceCountGain(player: Int, base: Int, cap: Int," in engine
    assert "return effective(base + added) > effective(base)" in engine
    # 상대 사용 가능 게이지는 역할 위치·조건까지 본다.
    assert "private func opponentUsableGauges(player: Int) -> [Int]" in engine
    # 게이지 충전 가치: 순간이동은 워프 반영 칸수, 아마게돈
    # 활성 중에는 만충 가치로 세지 않는다.
    assert "teleportThreshold(unit: unitState)" in engine  # 83·88회차 6/10/14 기준
    assert "return !armageddonActive" in engine
    # 신의저주는 아군이 먼저 밟거나 가치 있는 타일이면 안 깐다.
    assert "let allyFirst: Bool = {\n                        guard ability == .curseTile," in engine
    assert "curseTileValuable" in engine
    # 방어 측 재굴림·발키리는 후공 카드 결정 뒤 공개 때 적용.
    assert "func revealDefenderRoll(" in engine
    assert "context.defenderValkyrieDiceApplied = true" in engine
    # 세이브 검증: 범위 검사 전 인덱싱 금지, 전투 단계·결정자
    # 대조, 방어 발키리 플래그 대조.
    assert "guard currentGraph.contains(unit.position)" in engine
    assert "let stageOK: Bool = {" in engine
    assert "guard stageOK else" in engine
    assert "context.defenderValkyrieDiceApplied\n                            != false" in engine

    # SoundManager BGM 교체: 새 플레이어가 재생을 시작한
    # 뒤에만 옛 곡을 멈추고, 일시 실패는 영구 차단하지 않는다.
    assert "guard player.prepareToPlay(), player.play() else {" in sound
    assert sound.index("guard player.prepareToPlay(), player.play()") \
        < sound.index("oldPlayer.stop()")
    assert "playingBGMEntry = entry" in sound
    assert "currentBGM = playingBGMEntry" in sound
    assert "재생 시작 실패는 일시적일 수 있어 영구 차단하지" in sound
    # 전투곡은 폴백 래퍼 playBattleBGM()이 04번을
    # 직접 부르고 없으면 03번으로 폴백한다(239-2).
    assert "func playBattleBGM()" in sound
    battle_bgm = sound.split("func playBattleBGM()")[1].split(
        "func playWinBGM()")[0]
    assert "playBGMWithFallback(" in battle_bgm
    assert 'entry: "MIDI/04.mid", fallback: "MIDI/03.mid"' \
        in battle_bgm
    assert "battleBGMLoopStart: TimeInterval = 1.608" in sound

    # pack_dice 검증 강화(기능 확인).
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        # 항목 순서 정규화: 삽입 순서가 달라도 같은 바이트.
        first = tmp / "first.pak"
        second = tmp / "second.pak"
        pack({"b.txt": b"2", "a.txt": b"1"}, first)
        pack({"a.txt": b"1", "b.txt": b"2"}, second)
        assert first.read_bytes() == second.read_bytes()
        assert read_4lpk(first) == {"a.txt": b"1", "b.txt": b"2"}
        # 파일 끝 쓰레기 거부.
        trailing = tmp / "trailing.pak"
        trailing.write_bytes(first.read_bytes() + b"JUNK")
        try:
            read_4lpk(trailing)
            raise AssertionError("파일 끝 쓰레기 미검출")
        except AssertionError as exc:
            assert "쓰레기" in str(exc)
        # 압축 스트림 뒤 쓰레기(csize 안) 거부.
        raw = b"1"
        comp = zlib.compress(raw, 6)[2:-4] + b"JUNKJUNK"
        offset = 12 + (2 + 5 + 28)
        entry = struct.pack("<H", 5) + b"a.txt" + struct.pack(
            "<QQQI", offset, len(comp), len(raw),
            binascii.crc32(raw) & 0xFFFFFFFF)
        junk = tmp / "junk.pak"
        junk.write_bytes(b"4LPK" + struct.pack("<II", 1, 1)
                         + entry + comp)
        try:
            read_4lpk(junk)
            raise AssertionError("압축 스트림 뒤 쓰레기 미검출")
        except AssertionError as exc:
            assert "쓰레기" in str(exc)
        # 숨김 파일은 수집에서 제외.
        dice_dir = tmp / "dice"
        dice_dir.mkdir()
        (dice_dir / ".DS_Store").write_bytes(b"x")
        (dice_dir / "a.txt").write_bytes(b"1")
        assert collect(dice_dir) == {"a.txt": b"1"}
        # 하위 폴더의 .pak은 조용히 버리지 않고 오류.
        sub = dice_dir / "sub"
        sub.mkdir()
        (sub / "x.pak").write_bytes(b"x")
        try:
            collect(dice_dir)
            raise AssertionError("하위 폴더 PAK 미검출")
        except AssertionError as exc:
            assert "하위 폴더의 PAK" in str(exc)
        # 없는 폴더·클라이언트 PAK 누락은 assert로 멈춘다.
        for func, arg in ((collect, tmp / "없음"),
                          (collect_client, tmp)):
            try:
                func(arg)
                raise AssertionError("누락 입력 미검출")
            except AssertionError:
                pass
        # 재실행 보고는 신규/교체/동일을 구분한다.
        assert replacement_summary(
            {"CRD2X/a": b"1", "CRD2X/b": b"2"},
            {"CRD2X/a": b"1", "CRD2X/b": b"3",
             "CRD2X/c": b"4"}, "CRD2X/") == "신규 1 교체 1 동일 1 삭제 0"

    # 빌드 #102 오류 회귀: 세이브 검증 주사위 대조 블록은
    # attackerUnit을 attackUnit으로 바인딩해야 하고(범위 밖
    # 참조 금지), 고정 효과 종류는 명시 타입으로 비교한다.
    assert "if let attackUnit = attackerUnit {\n                func baseDice" in engine
    assert "if let attackUnit {\n                func baseDice" not in engine
    assert "effect.kind == .fixedAttack" in engine
    assert "effect.kind == .fixedDefense" in engine

    # dice.pak 현재본: 1,101항목·MD5. 못 찾으면 실패한다.
    pak_candidates = [HERE.parent / "dice.pak",
                      HERE.parents[1] / "dice.pak"]
    pak_path = next((c for c in pak_candidates if c.exists()), None)
    assert pak_path is not None, f"dice.pak 없음: {pak_candidates}"
    items = read_4lpk(pak_path)
    assert len(items) == 1102, len(items)
    assert pak_path.stat().st_size == 43_027_574
    digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
    assert digest == "2281772d78a5cc37cd470fb1d7f7d836", digest
    print("test_audit_52_64: 전부 통과")


if __name__ == "__main__":
    main()
