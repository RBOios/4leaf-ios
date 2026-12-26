#!/usr/bin/env python3
"""시라노 커스텀 체스맨 검증.

CHR 512/OBS 512/ABL 902, 소드·이동 네모 주사위 2개·
공격 4·방어 2·지력 3·소환 190, 어빌리티 상대
주사위 합 -6이어야 한다. 공격 슬롯 12는 301~313
순서이고, 301~308은 흑태자 앞 2타 속도인 51틱
(흑태자 공격 72틱 3타, 효과 스폰 15·39·60틱,
소리 16·40·61틱, 2타 효과 종료 51틱)이어야 한다.
흑태자 공격 효과음 2179가 찌르기 끝 303 시작
16틱과 돌진 타격 자세 307 시작 다음 틱인 40틱에
총 2타 있어야 한다. 마법 동작 슬롯 14~16은 309~313
순서이고 효과음 1878이 시작 틱에 1타만 있어야 한다.
공격 슬롯 12 뒤쪽 309~313(51틱부터)에도 같은
효과음 1878과 이펙트 513(55틱부터 16틱)이 있어야
전투 공격에서 마법 동작 소리·이펙트가 나온다.
마법 이펙트 OBS 513(보라 소용돌이 8프레임)은 슬롯
14~16에서 손 앞 (-75,-40)에 4틱부터 16틱 스폰해
손에 붙지 않고 앞에 떨어져 나와야 한다. 어빌리티
제단 창에서도 슬롯 14 스폰(별빛 1118 제외)을
멤버 앞에 그려야 한다. 앞 기본 자세는 012~015
4장(각 6틱, 슬롯 2), 전투 기본 자세는 024~027
4장(각 6틱, 슬롯 1, 거울상) 반복이어야 하고,
상태이상 옆/앞(슬롯 10/11)과 선행(슬롯 13)도
같은 자세를 써야 한다. 뒤 대기(슬롯 0)는 전용
반복이 없어 084 한 장이다. dice.pak이 없는
CI에서는 건너뛴다(로컬에서는 전부 본다).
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
    pak_candidates = [
        HERE.parent / "dice.pak",
        HERE.parents[1] / "dice.pak",
        Path.home() / "workspace/games/4leaf/dice.pak",
    ]
    pak_path = next((c for c in pak_candidates if c.exists()),
                    None)
    if pak_path is None:
        print("dice.pak 없음: 시라노 검사 건너뜀")
        return 0
    from PIL import Image
    items = read_4lpk(pak_path)
    assert len(items) == 1090, len(items)
    digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
    assert digest == "3bc8b8de5997dc1b06f00a828c3278f3", digest

    chr_data = items["CHR/0512.chr"]
    assert chr_data[196:260].split(b"\0")[0].decode("cp949") \
        == "시라노"
    assert chr_data[260:324].split(b"\0")[0] == b"512"
    stats = [struct.unpack_from("<H", chr_data, 448 + i * 2)[0]
             for i in range(12)]
    # 방어2·소드1·어빌리티902·공격4·이동2·소환190·지력3
    assert stats == [0, 0, 2, 1, 902, 0, 4, 2, 190, 3, 0, 0], \
        stats

    abl = items["ABL/0902.abl"]
    assert struct.unpack_from("<I", abl, 252)[0] == 50
    assert struct.unpack_from("<I", abl, 256)[0] == 902
    assert abl[260:324].split(b"\0")[0].decode("cp949") \
        == "상대 주사위-6"
    assert struct.unpack_from("<H", abl, 324)[0] == 2

    sprites, _ = parse_sprites(items["OBS/512.obs"])
    animations = parse_animations(items["OBS/512.obs"])
    assert len(sprites[0].frames) == 34
    assert [a.total_ticks for a in animations] == [
        24, 24, 24, 24, 24, 24, 36, 36, 36, 36, 36, 36,
        71, 24, 20, 20, 20]
    # 앞 기본 012~015·전투 기본 024~027 반복.
    # 선택 순서: 0=084, 1~4=024~027(거울상),
    # 5~8=012~015다. 슬롯 총 틱은 기존과 같다.
    assert animations[1].frame_steps == \
        [(i * 6, 6, 1 + i) for i in range(4)]
    assert animations[2].frame_steps == \
        [(i * 6, 6, 5 + i) for i in range(4)]
    assert animations[10].frame_steps == \
        [(i * 9, 9, 1 + i) for i in range(4)]
    assert animations[11].frame_steps == \
        [(i * 9, 9, 5 + i) for i in range(4)]
    assert animations[13].frame_steps == \
        animations[1].frame_steps
    assert animations[0].frame_steps == [(0, 24, 0)]
    battle_frames = sprites[0].frames[1:5]
    assert [(f.width, f.height) for f in battle_frames] == \
        [(57, 67), (55, 67), (53, 65), (55, 67)]
    assert [(f.anchor_x, f.anchor_y)
            for f in battle_frames] == \
        [(-29, -58), (-28, -58), (-27, -56), (-28, -58)]
    front_frames = sprites[0].frames[5:9]
    assert [(f.width, f.height) for f in front_frames] == \
        [(47, 68)] * 4
    assert [(f.anchor_x, f.anchor_y)
            for f in front_frames] == [(-23, -59)] * 4
    # 301~308은 흑태자 앞 2타 속도인 51틱이다.
    assert [step[1] for step in animations[12].frame_steps[:8]] == \
        [6, 10, 6, 6, 8, 3, 3, 9]
    assert animations[12].frame_steps[7][0] + \
        animations[12].frame_steps[7][1] == 51
    # 공격 효과음은 찌르기 끝 303 시작 16틱과 돌진
    # 타격 자세 307 시작 다음 틱인 40틱에 흑태자
    # 2179 총 2타로, 흑태자 앞 2타 소리 시점과 같다.
    sounds = [(r[0], r[1], r[3]) for r in animations[12].records
              if r[2] == 1]
    assert sounds == [(16, 30, 2179), (40, 30, 2179),
                      (51, 20, 1878)], sounds
    attack_effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
                      for r in animations[12].records
                      if r[2] == 2]
    assert attack_effects == [(55, 16, 513, 0, -75, -40)], \
        attack_effects
    assert animations[12].frame_steps[2][0] == 16
    assert animations[12].frame_steps[6][0] == 39
    assert "SND2/2179.snd" in items
    # 마법 동작 효과음은 슬롯 14~16 시작 틱에 1878 1타만.
    for slot in (14, 15, 16):
        magic = [(r[0], r[1], r[3])
                 for r in animations[slot].records if r[2] == 1]
        assert magic == [(0, 20, 1878)], (slot, magic)
    assert "SND/1878.snd" in items
    # 마법 이펙트 513은 슬롯 14~16 손 앞
    # (-75,-40)에 4틱부터 16틱 스폰한다. 슬롯 14는
    # 기존 별빛 1118도 함께 있다.
    for slot in (14, 15, 16):
        effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
                   for r in animations[slot].records
                   if r[2] == 2]
        expected = [(4, 16, 513, 0, -75, -40)] \
            if slot > 14 else \
            [(3, 17, 1118, 0, -1, -90),
             (4, 16, 513, 0, -75, -40)]
        assert effects == expected, (slot, effects)
    effect_sprites, _ = parse_sprites(items["OBS/513.obs"])
    effect_animations = parse_animations(items["OBS/513.obs"])
    assert len(effect_sprites[0].frames) == 8
    assert [a.total_ticks for a in effect_animations] == [16]
    assert effect_animations[0].frame_steps == \
        [(i * 2, 2, i) for i in range(8)]

    portrait = Image.open(io.BytesIO(items["CardData/chm_512.gif"]))
    assert portrait.size == (56, 69), portrait.size
    portrait2x = Image.open(io.BytesIO(items["CHM2X/chm_512.png"]))
    assert portrait2x.size == (112, 138), portrait2x.size

    # 엔진·앱 연결: 어빌리티 902, 네모 주사위 예외,
    # 초상 표 512가 있어야 한다.
    repo = HERE.parent
    engine = (repo / "GameEngine.swift").read_text()
    assert "case opponentMinus = 902" in engine
    assert "id == 512 || moveDice <= 1 ? 6 : 4" in engine
    app = (repo / "FourLeafApp.swift").read_text()
    assert "512: 512," in app
    # 제단: 슬롯 14 자체 효과 스폰을 버리지 않는다.
    # 별빛 1118은 제단 뒤에 따로 그려 중복 제외하고,
    # 513은 멤버 앞(zIndex 4)에 dx/dy 그대로 둔다.
    assert "abilityAltarEffects" in app
    assert "effect.effectID != 1118" in app
    assert "190 + CGFloat(effect.dx)" in app
    assert "190 + CGFloat(effect.dy)" in app
    assert ".zIndex(4)" in app
    # 20틱 마법 동작·이펙트를 제단 시간(66틱)에
    # 비례해 재생한다.
    assert "max(0, tick) * slotTicks" in app
    # 제단·보드 어빌리티/승리 슬롯 소리(1878 등)를
    # 버리지 않고 연출 시간에 비례해 재생한다.
    assert "playHighlightSlotSounds" in app
    print("test_cyrano ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
