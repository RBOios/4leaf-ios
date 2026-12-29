#!/usr/bin/env python3
"""제로 커스텀 체스맨 검증.

CHR 514/OBS 514/ABL 903, 소드·이동 세모 주사위 2개·
공격 4·방어 3·지력 1·소환 185, 어빌리티 주사위 합
+6(게이지 55는 살라딘2 ABL 0030과 동일, 지속 2턴)이어야
한다. 공격 슬롯 12는 32프레임 34틱 3타(GIF 속도보다
1.5배 빠름)이고 보이스 315가 1타·2타
시작(0·7틱), 316이 3타 시작(13틱), 칼 소리
317이 1·2타 보이스와 같은 0·7틱과 3타
16틱에 있어야 한다. 스프라이트는 일반
체스맨 비율로 1.5배 확대돼 기본 자세 높이가
71~72px이어야 한다. dash는 슬롯 17
5프레임 10틱+소리 318이고, 앱은 끊긴 발판 페이드 때
제로만 슬롯 17을 써야 한다. 전투 롤 빛은 앞방향
최소 50px, 철가면은 칼끝(39,-8)이어야 한다.
dice.pak이 없는 CI에서는 pak 검사를 건너뛴다.
"""
import hashlib
import io
import struct
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import read_4lpk  # noqa: E402
from sprite_decode import parse_animations, parse_sprites  # noqa: E402


def main():
    repo = HERE.parent
    engine = (repo / "GameEngine.swift").read_text()
    assert "case selfPlus = 903" in engine
    app = (repo / "FourLeafApp.swift").read_text()
    assert "514: 514," in app
    assert "leader.id == 514" in app
    # 롤 전 자리표시는 아마게돈 반감 반영 유효 개수.
    assert "placeholderBattleDiceCount" in engine
    assert "placeholderBattleDiceCount" in app
    assert "effectiveKeeperDefenseDice" in app
    assert "animations[17]" in app
    assert "playSoundID(318)" in app
    # 맵 기본 자세: 시작은 오른쪽, 왼쪽 이동 후 왼쪽,
    # 오른쪽 이동 후 오른쪽. 세로 이동은 마지막 가로
    # 방향을 유지하고 전투·승리·어빌리티·dash는 제외한다.
    assert "pawnLastHorizontalIsLeft" in app
    assert "if abs(moveDX) > abs(moveDY)" in app
    assert "pawnLastHorizontalIsLeft[key] = moveDX < 0" in app
    assert "let idleFlip = !isMoving && leader.id == 514" in app
    assert "(pawnLastHorizontalIsLeft[key] ?? false)" in app
    assert app.count("pawnLastHorizontalIsLeft = [:]") == 2
    # 강조·dash 반환은 idleFlip이 아닌 기존 flip을 쓴다.
    assert "return (step.frame, step.sprite, flip,\n" \
        "                        animations[17].effects," in app
    assert "return (step.frame, step.sprite, flip,\n" \
        "                            animations[slot].effects, at)" in app
    # 전투 롤 빛: 앞방향 최소 50px, 철가면 칼끝 예외.
    assert "-max(abs(step.dx), frontEdge, 50)" in app
    assert "member?.id == 91" in app
    # 전투 승리 때 제로만 슬롯 14 win 포즈를 재생한다.
    assert "member.id == 514" in app
    assert "animations[14].frameIndex(" in app
    # 공격은 지금(34틱)보다 1.75배 빠르게 압축 재생한다.
    assert "battleAttackSpeed" in app
    assert "? 1.75 : 1" in app
    assert "/ battleAttackSpeed(battle, side: side)" in app

    pak_candidates = [
        HERE.parent / "dice.pak",
        HERE.parents[1] / "dice.pak",
        Path.home() / "workspace/games/4leaf/dice.pak",
    ]
    pak_path = next((c for c in pak_candidates if c.exists()),
                    None)
    if pak_path is None:
        print("dice.pak 없음: 제로 pak 검사 건너뜀")
        return 0
    from PIL import Image
    items = read_4lpk(pak_path)
    assert len(items) == 1102, len(items)
    digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
    assert digest == "2281772d78a5cc37cd470fb1d7f7d836", digest

    chr_data = items["CHR/0514.chr"]
    assert chr_data[196:260].split(b"\0")[0].decode("cp949") \
        == "제로"
    assert chr_data[260:324].split(b"\0")[0] == b"514"
    stats = [struct.unpack_from("<H", chr_data, 448 + i * 2)[0]
             for i in range(12)]
    assert stats == [0, 0, 3, 1, 903, 0, 4, 2, 185, 1, 0, 0], \
        stats

    abl = items["ABL/0903.abl"]
    assert struct.unpack_from("<I", abl, 252)[0] == 55
    assert struct.unpack_from("<I", abl, 256)[0] == 903
    assert abl[260:324].split(b"\0")[0].decode("cp949") \
        == "주사위+6"
    assert struct.unpack_from("<H", abl, 324)[0] == 2

    sprites, _ = parse_sprites(items["OBS/514.obs"])
    animations = parse_animations(items["OBS/514.obs"])
    assert len(sprites[0].frames) == 84
    assert [a.total_ticks for a in animations] == [
        24, 24, 24, 28, 28, 28, 36, 36, 36, 36, 36, 36,
        34, 24, 28, 28, 28, 10]
    # 1.5배 확대: 기본 자세(슬롯 2) 높이 71~72px,
    # 공격 셀 194x108, 발밑 앵커 +9 기준.
    idle = [sprites[0].frames[step[2]]
            for step in animations[2].frame_steps]
    assert all(f.height in (71, 72) for f in idle), \
        [(f.width, f.height) for f in idle]
    assert all(f.anchor_y + f.height == 9 for f in idle)
    attack = [sprites[0].frames[step[2]]
              for step in animations[12].frame_steps]
    assert all((f.width, f.height) == (194, 108)
               for f in attack)
    assert all((f.anchor_x, f.anchor_y) == (-120, -87)
               for f in attack)
    sounds = [(r[0], r[1], r[3]) for r in animations[12].records
              if r[2] == 1]
    assert sounds == [(0, 6, 315), (0, 18, 317),
                      (7, 6, 315), (7, 18, 317),
                      (13, 13, 316), (16, 18, 317)], sounds
    dash_sounds = [(r[0], r[1], r[3])
                   for r in animations[17].records if r[2] == 1]
    assert dash_sounds == [(0, 35, 318)], dash_sounds
    for sound_id in (315, 316, 317, 318, 319):
        assert f"SND/{sound_id}.snd" in items
    # 승리 소리 319는 r22_06 시작(20틱)에 슬롯 14·16에만
    # 있고 어빌리티 슬롯 15에는 없다.
    for slot in (14, 16):
        win_sounds = [(r[0], r[1], r[3])
                      for r in animations[slot].records
                      if r[2] == 1]
        assert win_sounds == [(20, 41, 319)], (slot, win_sounds)
    assert not [r for r in animations[15].records
                if r[2] == 1]
    # dash 출발 44~48 한 번 / 도착 46~48 반복 구분이
    # 앱에 있다. 도착 진행도는 정지 구간까지 실제
    # 경과 시간으로 이어져 1을 넘고 틱 4~9를 순환한다.
    assert "dashArrival" in app
    assert "dashTick = 4 + Int(max(0, dashProgress) * 6) % 6" \
        in app
    assert "let arrivalElapsed = max(" in app
    assert "dashTick = min(9, Int(progress * 10))" in app
    assert "store.audio.playSoundID(319)" in app

    portrait = Image.open(io.BytesIO(items["CardData/chm_514.gif"]))
    assert portrait.size == (56, 69), portrait.size
    portrait2x = Image.open(io.BytesIO(items["CHM2X/chm_514.png"]))
    assert portrait2x.size == (112, 138), portrait2x.size
    print("test_zero ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
