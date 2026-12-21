#!/usr/bin/env python3
"""44~46회차 검수 적용 정적 확인."""
import hashlib
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import read_4lpk  # noqa: E402


def read(name):
    return (HERE / name).read_text(encoding="utf-8")


def main():
    app = read("FourLeafApp.swift")
    engine = read("GameEngine.swift")
    multi = read("Multiplayer.swift")
    card2x = read("add_card2x.py")

    # 44회차
    assert "!armedDuck, !armedChange,\n               !armedSelfDestruct" in engine
    assert "unitState.hasPeace || foe.hasPeace" in engine
    assert "opponentUsableGauge" in engine
    assert engine.count("opponentUsableGauge(") >= 3
    assert "diceNow >= 4" in engine
    assert "contribution >= 9" in engine
    assert "engine.cardPool.map(\\.id)\n                    == cardCatalog.map(\\.id)" in engine
    assert "expectedCardPoolIDs" in multi

    # 45회차
    assert "nearestTeleport <= 12" in engine
    assert "nearestTeleport <= 4" in engine
    assert "enum EncounterKind" in engine
    assert "return .attack" in engine and "return .defense" in engine
    assert "combined.map(\\.moveDice).min()" in engine
    assert "brown" not in app.lower()
    assert "keyingOutBrown" not in app

    # 46회차
    assert "if spent > 0,\n                                   allyHere || onKeeperCell" in engine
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
    assert "totalCostLimit = 32_000_000" in app
    assert "countLimit = 128" in app
    assert "upscaled2x(enabled:" in app
    assert ".upscaled2x()" not in app

    # dice.pak은 이번 적용에서 재포장하지 않았다(41~43 적용본 그대로).
    pak_path = HERE.parent / "dice.pak"
    if pak_path.exists():
        items = read_4lpk(pak_path)
        assert len(items) == 1030
        digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
        assert digest == "0650c1de819caa6882ffe4c936d928e4", digest
        assert len(pak_path.read_bytes()) == 30_116_487
    print("test_audit_44_46: 전부 통과")


if __name__ == "__main__":
    main()
