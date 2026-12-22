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
    # repo/와 ios-port/tools/ 양쪽 배치에서 Swift·문서를 찾는다.
    path = HERE / name
    if not path.exists():
        path = HERE.parents[1] / "repo" / name
    return path.read_text(encoding="utf-8")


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
    # 41회차에 넣었던 대기 미리 거울상은 2026-12-22 실기기
    # 사진으로 되돌렸다. 선공에서 후공 자세가 됐다.
    assert "MIRRORED_FRAMES = set()" in nayatrei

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
    # 역할 위치가 맞지 않으면 발동 자체를 막는다.
    assert "역할 위치가 맞지 않으면 효과가 참가 멤버에게" in engine
    assert "guard unitState.members[0].id == member.id" in engine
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
    assert "1,034항목," in ui and "30,159,882바이트" in ui

    # dice.pak 나야트레이 슬롯 15·16 별빛 제거, 14 유지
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
        assert len(items) == 1034
        anims = parse_animations(items["OBS/509.obs"])
        for slot in (15, 16):
            assert not [r for r in anims[slot].records
                        if r[2] == 2 and r[3] == 1118], slot
        assert [r for r in anims[14].records
                if r[2] == 2 and r[3] == 1118]
        digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
        assert digest == "71cc93cae2fd7dc67bbac4e399e37946", digest
    print("test_audit_41_43: 전부 통과")


if __name__ == "__main__":
    main()
