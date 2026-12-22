#!/usr/bin/env python3
"""44~46회차 검수 적용 정적 확인."""
import hashlib
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import read_4lpk  # noqa: E402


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
    card2x = read("add_card2x.py")

    # 44회차
    assert "!armedDuck, !armedChange,\n               !armedSelfDestruct" in engine
    assert "unitState.hasPeace || foe.hasPeace" in engine
    assert "opponentUsableGauge" in engine
    assert engine.count("opponentUsableGauge") >= 3  # 65~75회차에서 Details로 확장
    assert "diceNow >= 4" in engine
    assert "contribution >= 9" in engine
    assert "engine.cardPool.map(\\.id)\n                    == cardCatalog.map(\\.id)" in engine
    assert "expectedCardPoolIDs" in multi

    # 45회차
    # 85회차에서 말 단위 판단으로 바뀌어 steps 기준으로 본다.
    assert "steps <= 12 || unit.jailedTurns > 0" in engine
    assert "steps <= 4 || unit.jailedTurns > 0" in engine
    assert "enum EncounterKind" in engine
    assert "return .attack" in engine and "return .defense" in engine
    assert "combined.map(\\.moveDice).min()" in engine
    assert "brown" not in app.lower()
    assert "keyingOutBrown" not in app

    # 46회차
    # 시작 칸 착지 제외가 사이에 추가됐다.
    assert "guard spent > 0," in engine and "let allyHere" in engine  # 65~75회차 재구성
    assert "graphProvider" in multi
    assert "archiveStore.routeGraph" in multi
    assert "context.attackRolls.count <= 6" in engine
    assert "context.attackRolls.count <= 6" in multi
    assert "context.attackRolls.count <= 12" not in engine
    assert "context.attackRolls.count <= 12" not in multi
    assert "decodedPixelScale: 2" in app
    assert app.count("decodedPixelScale: 2") == 3
    assert "frame.cacheBytes" in app
    assert "seen == expected" in card2x
    assert "중복 항목" in card2x
    assert "totalCostLimit = 32_000_000" in app or "64_000_000" in app
    assert "countLimit = 128" in app or "countLimit = 256" in app
    assert "upscaled2x(enabled:" in app
    assert ".upscaled2x()" not in app

    # dice.pak은 이번 적용에서 재포장하지 않았다(41~43 적용본 그대로).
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
        assert len(items) == 1037
        digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
        assert digest == "d0522beede237d6be6f44d3e838ff95a", digest
        assert len(pak_path.read_bytes()) == 30_225_858
    print("test_audit_44_46: 전부 통과")


if __name__ == "__main__":
    main()
