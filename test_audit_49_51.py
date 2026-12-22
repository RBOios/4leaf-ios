#!/usr/bin/env python3
"""49~51회차 검수 적용 정적·기능 확인."""
import hashlib
import struct
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import pack, read_4lpk  # noqa: E402
import dice_parse  # noqa: E402
import extract_pak  # noqa: E402

# repo/와 ios-port/tools/ 양쪽 배치에서 Swift 원본을 찾는다.
SWIFT_DIR = HERE if (HERE / "GameEngine.swift").exists() \
    else HERE.parents[1] / "repo"


def read(name):
    path = HERE / name
    if not path.exists():
        path = SWIFT_DIR / name
    return path.read_text(encoding="utf-8")


def main():
    app = read("FourLeafApp.swift")
    engine = read("GameEngine.swift")
    multi = read("Multiplayer.swift")
    sound = read("SoundManager.swift")

    # 49회차
    # 1. 감옥 합류 뒤 이동 타일·후퇴 중단
    assert "감옥 파티 착지에서는 전진·워프·DOA 이동 타일" in engine
    assert "frames.flatMap" in engine
    assert "case .retreat:" in engine
    # 2. 출발 칸 아레나 뒤 4칸 카드 이동 재개(이미충족)
    assert "fromRollStart: true" in engine
    # 3. 방어 참가자 지력 상한 9
    assert "max(0, 9 - member.intellect)" in engine
    assert "max(0, 9 - participant.intellect)" in engine
    # 4. AI 조우 범위 실제 이동 최대치
    assert "let perTurn = ownReach(turn: 0)" in engine  # 88회차 턴별 계산
    assert "turns == 1 ? 12" not in engine
    # 5. 전역 어빌리티 선평가
    assert "전역 어빌리티(어빌-50%/아마게돈)는 가까운 말" in engine
    # 6. 속성 타일 이미 같은 맵 속성
    assert "mapAttribute != tileAttribute" in engine
    # 7. 게이지 충전 순간이동 막힘
    # 골 거리 대신 워프 반영 텔레포트 칸수로 본다.
    assert "teleportThreshold(unit: unitState)" in engine  # 83·88회차 6/10/14 기준
    # 8. 자동 잠금 복원
    assert "onChange(of: scenePhase)" in app
    assert app.count("isIdleTimerDisabled = true") >= 2
    # 9. 로비 다시만들기 파티 초기화
    assert "방 만들기/찾기 전에도 세션 파티를" in multi
    # 10. 세이브 요약 캐시
    assert "private static var cache" in app
    assert "loadUncached" in app
    # 11. sprite_decode 사본 동기화(미러에서 확인)
    assert "origin_y" not in read("sprite_decode.py")
    # 12. test_cards 경로 후보
    assert "parents[2]" in read("test_cards_abilities.py")
    # 13. 도구 중복 이름
    assert "중복 항목" in read("pack_dice.py")
    # dice_parse는 extract_pak 판정을 위임받아 중복을 거부한다.
    assert "from extract_pak import read_pak as _read_pak_entries" in read("dice_parse.py")
    assert "duplicate entry" in read("extract_pak.py")
    # 14. 2x 비PNG 건너뛰기
    for name in ("add_card2x.py", "add_avatar2x.py",
                 "add_portrait2x.py", "add_attribute2x.py"):
        assert "__MACOSX" in read(name), name
    # 15. origin_y 잔존 제거
    assert "origin_y" not in read("add_nayatrei.py")
    assert "origin_y" not in read("add_veramod_awakened.py")

    # 50회차
    # 1. GS 발키리 허용, 고정 취소 뒤 6개 차단
    assert "GS" in engine
    assert "dice < 6" in engine
    # 2. 무장 오리발·체인지 + 상대 저주
    assert engine.count("opponentCurseThreat") >= 2
    # 3. 같은 좌표 합류 전환 0칸
    assert "func stepCost(from: NodeRef, to ref: NodeRef)" in engine
    assert "graph.stepCost(from: from, to: ref) > 0" in engine
    assert "같은 좌표 합류 전환은 칸수를" in engine
    # 4. 후방 초과 거부 + UI 제한
    assert "-parameter > backwardStepsAvailable" in engine
    assert "backwardAvailable" in app
    # 5. 후방 워프 착지 재발동 방지
    assert "후방 착지는 타일 효과를 적용하지 않는다" in engine
    # 6. AI 말 선택 경로 키퍼·폭탄
    assert "pathPenalty" in engine
    # 7. AI 아마게돈 여유
    assert "var margin = 3 + Int(((own.speed - opponent.speed)" in engine  # 80·81회차 속도 기반 마진
    # 8. 게이지 충전 대상 점수·액면
    assert "usableFillScore" in engine
    # 9. 날개·4칸 실제 착지 칸
    assert "bombTriggersUnit" in engine
    assert "func landings(" in engine
    # 10. 제출+무장 반대 홀짝 저주
    assert "parities.count > 1" in engine
    # 11. 키퍼 A 보존
    assert "keeperA" in engine
    # 12. 전투 재개 칸수 일치(오프라인·방)
    assert "battleResumeMovement == expectedResume" in engine
    assert "전투 재개 정보가 깨졌어" in multi
    # 13. 키퍼·폭탄 겹침 금지
    assert engine.count("occupiedCells") >= 2
    assert multi.count("occupiedCells") >= 2
    # 14. 종료 칸 주차 금지
    assert "주차할 수 없다(65회차)" in engine
    assert "종료 칸 주차 금지" in multi
    # 15. 발키리·자폭 출처
    assert 'triggeredEffects.insert("valkyrie-' in engine
    assert "발키리·자폭 플래그는 출처" in engine
    assert "발키리·자폭 플래그 출처 검사" in multi
    # 16. 오프라인 행동 기록 범위
    assert "행동 기록 항목 범위도 방 검증과 같게" in engine
    # 17. DICE_DATA 현재본
    assert "1,037항목, 30,225,858바이트" in read("DICE_DATA.md")
    # 18. SoundManager 머리 주석
    assert "MP3를 먼저 재생" in sound
    # 19. card2x 폴더 접두
    assert "frame 토큰은 파일명에서만 센다" in read("add_card2x.py")  # 96회차
    # 20. extract_pak .PAK·같은 stem 분리
    extract = read("extract_pak.py")
    assert 'suffix.lower() == ".pak"' in extract
    # 같은 stem은 부모 폴더 접두+번호로 갈라 쓴다.
    assert "dest_dirs[pak] = dest_dir" in extract
    assert "pak.parent.name" in extract

    # 51회차
    # 1. 서스테인 중 All Sound/Notes Off
    assert "case 120:" in sound and "case 123:" in sound  # 90회차 분리
    assert "endAllHeld(channel: channel, tick: tick)" in sound  # 90회차 CC120
    # 2. RULES 사운드 표
    rules = read("RULES.md")
    assert "| 주사위 | SND/3000.snd |" in rules
    assert "| 합류 프롬프트 | 무음 |" in rules
    assert "| 패배 | SND/2124.snd |" in rules
    # 3. README 방향
    readme = (SWIFT_DIR / "README.md").read_text(encoding="utf-8")
    assert "같은 와이파이" in readme
    assert "dice.pak" in readme
    # 4. 찾은 방 안정 식별자
    assert 'roomID.isEmpty' in multi
    assert '"room:' in multi

    # 기능: 중복 항목 검출
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        import binascii
        import zlib
        raw = b"1"
        comp = zlib.compress(raw, 6)[2:-4]
        # 4LPk: magic+version+count, 색인 2개(같은 이름)
        index_size = 2 * (2 + 5 + 28)
        offset = 12 + index_size
        entry = struct.pack("<H", 5) + b"a.txt" + struct.pack(
            "<QQQI", offset, len(comp), len(raw),
            binascii.crc32(raw) & 0xFFFFFFFF)
        dup = tmp / "dup.4lpk"
        dup.write_bytes(b"4LPK" + struct.pack("<II", 1, 2)
                        + entry + entry + comp)
        try:
            read_4lpk(dup)
            raise AssertionError("read_4lpk 중복 미검출")
        except AssertionError as exc:
            assert "중복" in str(exc)
        ok = tmp / "ok.4lpk"
        pack({"a.txt": b"1"}, ok)
        assert read_4lpk(ok) == {"a.txt": b"1"}

        # 원본 PAK 중복 검출: 헤더 전체가 바이트 NOT
        def pak_entry(name, start, end):
            e = bytearray(28)
            e[0:len(name)] = name
            struct.pack_into("<II", e, 20, start, end)
            return bytes(e)
        header = struct.pack("<I", 2) \
            + pak_entry(b"a.txt", 0, 0) \
            + pak_entry(b"a.txt", 1, 1)
        pak_path = tmp / "dup.PAK"
        pak_path.write_bytes(
            bytes(b ^ 0xFF for b in header) + b"xy")
        for reader in (dice_parse.read_pak, extract_pak.read_pak):
            try:
                reader(pak_path)
                raise AssertionError("read_pak 중복 미검출")
            except (AssertionError, ValueError) as exc:
                assert "중복" in str(exc) \
                    or "duplicate" in str(exc)

    # dice.pak 재포장 없음
    # dice.pak은 4leaf/dice.pak이다(repo: HERE.parent,
    # ios-port/tools: HERE.parents[1]). 못 찾으면 실패한다.
    pak_candidates = [HERE.parent / "dice.pak",
                      HERE.parents[1] / "dice.pak"]
    pak_path = next((c for c in pak_candidates if c.exists()), None)
    assert pak_path is not None, \
        f"dice.pak 없음: {pak_candidates}"
    if pak_path is not None:
        items = read_4lpk(pak_path)
        assert len(items) == 1037
        assert pak_path.stat().st_size == 30_225_858
        digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
        assert digest == "d0522beede237d6be6f44d3e838ff95a", digest
    print("test_audit_49_51: 전부 통과")



if __name__ == "__main__":
    main()
