#!/usr/bin/env python3
"""47~48회차 검수 적용 정적 확인 (+48회차 영상 정정 후보 2건)."""
import hashlib
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import pack, read_4lpk, validate_png  # noqa: E402


def read(name):
    # repo/와 ios-port/tools/ 양쪽 배치에서 Swift·문서를 찾는다.
    path = HERE / name
    if not path.exists():
        path = HERE.parents[1] / "repo" / name
    return path.read_text(encoding="utf-8")


def main():
    app = read("FourLeafApp.swift")
    engine = read("GameEngine.swift")
    multi = read("Multiplayer.swift")
    sound = read("SoundManager.swift")

    # 47회차
    # 1. 설치 아군 검사 비대칭 해소
    assert "effect == .kingBomb" in engine
    # 아군·상대 거리와 턴 순서까지 보는 클로저로 바뀌었다.
    assert "let allyFirst: Bool = {\n                        guard ability == .curseTile," in engine
    # 2. 날개 착지 칸 평가
    assert "착지 평가: 사용 중인 카드를 뺀" in engine
    assert "landingPenalty" in engine
    # 3. 분기 상대 강도 벌점
    assert "opponentBattlePenalty" in engine
    assert "score += 4 }" not in engine.split(
        "awaitingBranch")[1].split("awaitingJoin")[0]
    # 4. 오프라인 연출 기록 숫자 검증
    assert "presentation.sides == 4" in engine
    assert "presentation.battleKeeperObjectID" in engine
    # 5. CHM2X 초상 정상 경로 표시
    assert app.count("chessmanPortrait(") >= 4
    assert "고른 체스맨 초상(CHM2X 2x 우선)" in app
    # 6. 2x 부정 캐시
    assert app.count("failedSpriteKeys.insert(entry)") >= 3
    assert "failedUIImageEntries.insert(entry)" in app
    # 7. 폴백 원본에 .high 미적용
    assert "frame.decodedPixelScale > 1" in app
    assert "portrait.scale > 1 ? .high : .none" in app
    # 8. 2x 치수 검증
    assert "cgImage.width == expectedWidth * 2" in app  # 82회차 폴백
    assert "cgImage.width == 112, cgImage.height == 138" in app
    assert "expectedWidth: 20, expectedHeight: 22" in app

    # 48회차 영상 정정 후보 2건 중 ROLL 맥동은
    # 2026-12-22 실기기 지적으로 원본 표대로 복원했다.
    # 굴릴 수 있을 때만 16틱 왕복으로 움직인다.
    assert "16틱 왕복(0→7→7→0" in app
    assert "frameIndex(tick: tick)" in app
    assert "return step < 8 ? step : 15 - step" in app
    assert "낙하" in app and "341 - 42" not in app

    # 48회차
    # 1. 상대 무장 자폭
    assert "opponentArmedSelfDestruct" in engine
    assert "selfDestructBenefitsMe" in engine
    # 2. 자기 무장 체인지 + 반지
    assert "!armedChange, !opponentEndsBattle," in engine  # 76회차 순서 변경
    # 3. 어빌리티 타일 마스크 점수
    assert "abilityTileBonus" in engine
    assert "mask.nonzeroBitCount" in engine
    # 4. 합류 만충 역할 차단
    assert "합류 뒤 역할 위치가 바뀌어 만충 어빌리티를" in engine
    # 5. 충전 카드 순서
    assert "fillableStrong" in engine
    # 6. 배치 몬스터 대조
    assert "placedKeepersAreValid" in engine
    assert "placedKeepersProvider" in multi
    assert "placedMonsterKeepers(mapID:" in app
    # 7. 지속효과 사양 대조
    assert "timedEffectIsValid" in engine
    assert "timedEffectIsValid" in multi
    assert "timedEffectCountsAreValid" in multi
    # 8. 맵 속성 도달 가능성
    assert "mapAttributeIsValid" in engine
    assert "mapAttributeIsValid" in multi
    # 9. 원자적 패키징 (기능 확인)
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "dice.pak"
        pack({"a.txt": b"hello"}, out)
        assert read_4lpk(out) == {"a.txt": b"hello"}
        pack({"a.txt": b"world!"}, out)
        assert read_4lpk(out) == {"a.txt": b"world!"}
        assert not list(Path(tmp).glob("*.tmp"))
    assert "os.replace(tmp_name, out)" in read("pack_dice.py")
    # 10. 2x 검증이 원본 치수 + PNG 전수 검증
    assert "original_sizes[frame]" in read("add_avatar2x.py")
    assert "original_sizes[index][frame]" in read(
        "add_attribute2x.py")
    for name in ("add_avatar2x.py", "add_attribute2x.py",
                 "add_card2x.py", "add_portrait2x.py"):
        assert "validate_png" in read(name), name
    # 11. 효과음 꺼짐 조기 반환
    assert "guard soundEnabled else { return }" in sound
    # 12. SPRITE_DATA 문서 정정
    sprite = read("SPRITE_DATA.md")
    assert "아직 재생하지 않는다" not in sprite
    assert "순서대로 순환한다" not in sprite

    # dice.pak은 이번 적용에서 재포장하지 않았다.
    # dice.pak은 4leaf/dice.pak이다. repo 배치에서는
    # HERE.parent, ios-port/tools 배치에서는 HERE.parents[1]이다.
    # 못 찾으면 조용히 건너뛰지 않고 실패한다(57회차 12번).
    pak_candidates = [HERE.parent / "dice.pak",
                      HERE.parents[1] / "dice.pak"]
    pak_path = next((c for c in pak_candidates if c.exists()), None)
    assert pak_path is not None, \
        f"dice.pak 없음: {pak_candidates}"
    if pak_path.exists():
        items = read_4lpk(pak_path)
        assert len(items) == 1030
        # 2x PNG 171장 전수 검증 통과
        count = 0
        for key, data in items.items():
            if "2X/" in key:
                validate_png(data)
                count += 1
        assert count == 171, count
        digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
        assert digest == "3201d7cf0af5fdc2a047f91615850784", digest
        assert len(pak_path.read_bytes()) == 30_116_308
    print("test_audit_47_48: 전부 통과")


if __name__ == "__main__":
    main()
