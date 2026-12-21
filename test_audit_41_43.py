#!/usr/bin/env python3
"""41~43회차 검수 적용 정적 확인."""
import hashlib
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import read_4lpk  # noqa: E402
from sprite_decode import parse_animations  # noqa: E402


def read(name):
    return (HERE / name).read_text(encoding="utf-8")


def main():
    app = read("FourLeafApp.swift")
    engine = read("GameEngine.swift")
    multi = read("Multiplayer.swift")
    nayatrei = read("add_nayatrei.py")
    ui = read("UI_RESOURCES.md")

    # 41회차
    assert "await wait(0.28)" in app
    assert "member: member" in app
    assert ".disabled(selectingHuman > 0)" in app
    assert "humanAvatarIndices" in app
    assert "이전 사람" in app
    assert "fromRollStart: true" in engine
    assert "MIRRORED_FRAMES = {18, 19, 20}" in nayatrei

    # 42회차
    assert "benefitTile" not in engine
    assert "graph.sameCell(\n                                            players[player]" in engine \
        or "후방 착지 칸이" in engine
    assert "effectiveAttackDice(player: player," in engine
    assert "case .blessing:" in engine
    assert "case .randomOnce, .randomEvery:" in engine
    assert "rawParts.count == 3" in engine
    assert "effectEnd" in app
    assert "? step.variant : 0" not in app
    assert "? effect.variant : 0" not in app

    # 43회차
    assert "ticks > 0 ? ticks : 24" in app
    assert "humanCount > 1" in engine
    assert "워프 출발 칸 조우" in engine
    assert "역할 위치 전용" in engine
    assert ".fixedAttack," in engine
    assert "curseExpectedLoss" in engine
    assert "case .arena:" in engine
    assert "chessmanCatalog" in engine and "cardCatalog" in app
    assert "useAnchor: true)\n                    .offset(y: -24)" in app
    assert "pendingCues" in app and "trailingCues" not in app
    assert "27.0, Double(battleAttackTotalTicks" not in app
    assert 'label.contains("홀수저주")' in app
    assert "playbackGeneration += 1\n            store.audio.stopAllEffects()" in app
    assert "D1CmbBtn.gif" in multi
    assert "CGFloat(rows - 1) * 5" in app
    assert app.count("accessibilityAddTraits") >= 5
    assert "1030항목, 30,116,487바이트" in ui

    # dice.pak 나야트레이 슬롯 15·16 별빛 제거, 14 유지
    pak_path = HERE.parent / "dice.pak"
    if pak_path.exists():
        items = read_4lpk(pak_path)
        assert len(items) == 1030
        anims = parse_animations(items["OBS/509.obs"])
        for slot in (15, 16):
            assert not [r for r in anims[slot].records
                        if r[2] == 2 and r[3] == 1118], slot
        assert [r for r in anims[14].records
                if r[2] == 2 and r[3] == 1118]
        digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
        assert digest == "0650c1de819caa6882ffe4c936d928e4", digest
    print("test_audit_41_43: 전부 통과")


if __name__ == "__main__":
    main()
