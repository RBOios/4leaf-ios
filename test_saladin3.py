#!/usr/bin/env python3
"""살라딘2(C) 확정 GIF 공격 모션 검증.

공격 슬롯 12는 39/40/41 뒤 GIF 마스크 칼 나오는
5단계, 분홍 이펙트 1186(OBS/511 변이 0/1/2)과
함께 43~51 휘두르기·찌르기, 그 뒤 휘두르기를
되돌리지 않고 칼 나오는 5단계 역순으로 칼이 도로
들어가는 순서여야 한다. 옆모습 원본(026~051)은
왼쪽을 보므로 pak에도 거울상 없이 원본 그대로
넣는다. 거울상으로 넣으면 보드에서 거꾸로 걷는다
(2026-12-23 실기기 지적). 전투 패배 스프라이트는
사용자 지정대로 원본 038 파일이며, 패배 슬롯
6·7·8이 전부 같은 038 프레임이어야 한다.
"""
import hashlib
import io
import struct
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import read_4lpk  # noqa: E402
from sprite_decode import decode_frame, parse_animations, parse_sprites  # noqa: E402

from PIL import Image  # noqa: E402


def read_doc(name):
    for candidate in (HERE / name, HERE.parent / name,
                      HERE.parents[1] / name,
                      HERE.parents[1] / "repo" / name):
        if candidate.exists():
            return candidate.read_text(errors="replace")
    raise AssertionError(f"문서 없음: {name}")


def main():
    pak_candidates = [HERE.parent / "dice.pak",
                      HERE.parents[1] / "dice.pak"]
    pak_path = next((c for c in pak_candidates if c.exists()),
                    None)
    assert pak_path is not None, pak_candidates
    items = read_4lpk(pak_path)
    assert len(items) == 1037, len(items)
    digest = hashlib.md5(pak_path.read_bytes()).hexdigest()
    assert digest == "4d8540c6c447e4174d2a2b392da2a149", digest

    # CHR 510: 살라딘2(C), OBS 510. 속성은 사용자
    # 지정대로 살라딘2와 동일(소드·순간이동·소환 185),
    # 능력치는 이동 2·공격 5·방어 3·지력 1이다.
    chr_data = items["CHR/0510.chr"]
    assert len(chr_data) == 472
    assert chr_data[196:260].split(b"\0")[0].decode("cp949") \
        == "살라딘2(C)"
    assert chr_data[260:324].split(b"\0")[0] == b"510"
    stats = [struct.unpack_from("<H", chr_data, 448 + i * 2)[0]
             for i in range(11)]
    assert stats[2:10] == [3, 1, 30, 1, 5, 2, 185, 1], stats

    # OBS 510 공격 슬롯: 총 90틱, 단계 순서·분홍
    # 이펙트 스폰·소리. 3타 간격은 원본 살라딘2
    # OBS2/1211.obs(효과 스폰 18/33/48틱)와 같은
    # 15틱씩이어야 한다.
    obs = items["OBS/510.obs"]
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(animations) == 17
    attack = animations[12]
    assert attack.total_ticks == 90, attack.total_ticks
    starts = [step[0] for step in attack.frame_steps]
    durations = [step[1] for step in attack.frame_steps]
    assert starts == [0, 3, 6, 9, 15, 18, 21, 24, 30, 34,
                      38, 42, 45, 50, 55, 60, 63, 75, 78,
                      81, 84, 87], starts
    assert durations == [3, 3, 3, 6, 3, 3, 3, 6] \
        + [4, 4, 4, 3, 5, 5, 5, 3, 12] + [3] * 5, durations
    # 마지막 5단계는 칼 나오는 단계의 정확한 역순이다
    # (휘두르기 프레임 역재생이 아니다).
    step_frames = [step[2] for step in attack.frame_steps]
    assert step_frames[-5:] == step_frames[3:8][::-1], step_frames
    effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
               for r in attack.records if r[2] == 2]
    assert effects == [(30, 12, 511, 0, 0, 0),
                       (45, 9, 511, 1, 0, 0),
                       (60, 9, 511, 2, 0, 0)], effects
    sounds = [(r[0], r[1], r[3]) for r in attack.records
              if r[2] == 1]
    # 휘두르기 3타는 살라딘2 소리 2175/2175/2176,
    # 칼 꺼내기/들어가기는 0057과 그 역재생이다.
    assert sounds == [(15, 23, 313), (31, 30, 2175),
                      (46, 30, 2175), (61, 30, 2176),
                      (75, 23, 314)], sounds
    # 칼 꺼내는 소리 SND/313은 PC 원본 0057 그대로,
    # SND/314는 그 샘플 역재생본이다.
    draw = items["SND/313.snd"]
    retract = items["SND/314.snd"]
    assert len(draw) == len(retract) == 33296
    assert hashlib.md5(draw).hexdigest() == \
        "e9bbb851838ab0f774ea2457e176d682"
    assert hashlib.md5(retract).hexdigest() == \
        "d7dc5675e7d2d05b5a0f3004426ca3ec"
    assert draw[:44] == retract[:44]
    samples = [draw[i:i + 2] for i in range(44, len(draw), 2)]
    assert retract[44:] == b"".join(reversed(samples))

    # 칼 나오는 5단계(공격 단계 3~7)는 같은 87x72
    # 캔버스에서 불투명 픽셀이 단계마다 늘고, 마지막
    # 단계가 가장 많다. 원본 방향 그대로라 몸 뒤쪽
    # 가로 칼날이 뻗는 오른쪽 절반 픽셀이 늘어난다.
    frames = sprites[0].frames
    palette = sprites[0].palette
    counts = []
    right_counts = []
    for step in attack.frame_steps[3:8]:
        frame = frames[step[2]]
        assert (frame.width, frame.height) == (87, 72)
        rgba = decode_frame(frame, palette)
        counts.append(sum(1 for i in range(3, len(rgba), 4)
                          if rgba[i]))
        right = 0
        for y in range(frame.height):
            for x in range(frame.width // 2, frame.width):
                if rgba[(y * frame.width + x) * 4 + 3]:
                    right += 1
        right_counts.append(right)
    assert counts == sorted(counts) and counts[0] < counts[-1], \
        counts
    assert right_counts[0] < right_counts[-1], right_counts

    # 방향 회귀: 옆 대기(슬롯 1)·옆 걷기(슬롯 4)·
    # 찌르기(공격 단계 16) 프레임 앵커가 원본
    # 026/032/051 값 그대로여야 한다. 거울상으로
    # 넣으면 앵커가 -30->-14, -22->-29, -145->0으로
    # 바뀌고 보드에서 거꾸로 걷는다.
    idle_side = frames[animations[1].frame_steps[0][2]]
    assert (idle_side.width, idle_side.height) == (44, 82)
    assert (idle_side.anchor_x, idle_side.anchor_y) == (-30, -75)
    walk_side = frames[animations[4].frame_steps[0][2]]
    assert (walk_side.width, walk_side.height) == (51, 79)
    assert (walk_side.anchor_x, walk_side.anchor_y) == (-22, -70)
    stab = frames[attack.frame_steps[16][2]]
    assert (stab.width, stab.height) == (145, 68)
    assert (stab.anchor_x, stab.anchor_y) == (-145, -62)

    # 전투 패배 스프라이트는 원본 038 파일이다.
    # 패배 슬롯 6·7·8이 전부 같은 프레임(44x63,
    # 앵커 -21,-52) 36틱이며 패배 섬광 1112 변이 1이
    # 붙어 있어야 한다. 패배 뒤 012(32x64)·앞
    # 064(50x66)는 더 이상 쓰지 않는다.
    defeat_frames = []
    for slot in (6, 7, 8):
        animation = animations[slot]
        assert animation.total_ticks == 36, slot
        assert len(animation.frame_steps) == 1, slot
        defeat_frames.append(animation.frame_steps[0][2])
        effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
                   for r in animation.records if r[2] == 2]
        assert effects == [(0, 15, 1112, 1, -4, -30)], \
            (slot, effects)
    assert len(set(defeat_frames)) == 1, defeat_frames
    defeat = frames[defeat_frames[0]]
    assert (defeat.width, defeat.height) == (44, 63)
    assert (defeat.anchor_x, defeat.anchor_y) == (-21, -52)
    assert len(frames) == 53, len(frames)

    # OBS 511 분홍 이펙트 1186: 변이 0=13~16,
    # 1=19~21, 2=23~25, 각 프레임 3틱.
    effect_obs = items["OBS/511.obs"]
    effect_sprites, _ = parse_sprites(effect_obs)
    effect_animations = parse_animations(effect_obs)
    assert len(effect_sprites[0].frames) == 10
    assert [a.total_ticks for a in effect_animations] == \
        [12, 9, 9]
    assert [len(a.frame_steps) for a in effect_animations] == \
        [4, 3, 3]
    # 첫 프레임은 원본 13번(180x107, 앵커 -140,-91)이다.
    first = effect_sprites[0].frames[0]
    assert (first.width, first.height) == (180, 107)
    assert (first.anchor_x, first.anchor_y) == (-140, -91)

    # 초상 규격.
    portrait = Image.open(
        io.BytesIO(items["CardData/chm_510.gif"]))
    assert portrait.size == (56, 69), portrait.size
    portrait2x = Image.open(
        io.BytesIO(items["CHM2X/chm_510.png"]))
    assert portrait2x.size == (112, 138), portrait2x.size

    # 앱 등록 지점과 문서 지문.
    app = read_doc("FourLeafApp.swift")
    assert "[507, 509, 510]" in app
    assert "510: 510," in app
    for doc in ("APP_SKELETON.md", "SPRITE_DATA.md"):
        text = read_doc(doc)
        assert "살라딘2(C)" in text and "분홍 이펙트" in text, doc
        assert "4d8540c6c447e4174d2a2b392da2a149" in text, doc
    print("test_saladin3: 전부 통과")


if __name__ == "__main__":
    main()
