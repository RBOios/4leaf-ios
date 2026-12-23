#!/usr/bin/env python3
"""살라딘2(C) 확정 GIF 공격 모션 검증.

공격 슬롯 12는 39/40/41 뒤 GIF 마스크 칼 나오는
6단계, 분홍 이펙트 1186(OBS/511 변이 0/1/2)과
함께 43~51 휘두르기·찌르기, 그 뒤 휘두르기를
되돌리지 않고 칼 나오는 6단계 역순으로 칼이 도로
들어가는 순서여야 한다. 옆모습 원본(026~051)은
왼쪽을 보므로 pak에도 거울상 없이 원본 그대로
넣는다. 거울상으로 넣으면 보드에서 거꾸로 걷는다
(2026-12-23 실기기 지적). 전투 패배 스프라이트는
사용자 지정대로 원본 038 파일이며, 패배 슬롯
6·7·8이 전부 같은 038 프레임이어야 한다.
전투에서 ROLL을 누르기 전 옆모습 자세는 사용자
사진 지정대로 손을 얼굴 쪽으로 올린 원본 039이며,
옆 대기 슬롯 1과 빛 선행 슬롯 13이 모두 공격 시작
039와 같은 프레임이어야 한다. 026 팔 내민 자세가
아니다(2026-12-23 사용자 지적).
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
    assert digest == "6e016e8526f54170fd10aefe6d1513f7", digest

    # CHR 510: 살라딘2(C), OBS 510. 속성은 사용자
    # 지정대로 속성은 살라딘2와 동일(소드·순간이동),
    # 소환 수치는 205, 능력치는 이동 2·공격 5·방어 3·
    # 지력 1이다.
    chr_data = items["CHR/0510.chr"]
    assert len(chr_data) == 472
    assert chr_data[196:260].split(b"\0")[0].decode("cp949") \
        == "살라딘2(C)"
    assert chr_data[260:324].split(b"\0")[0] == b"510"
    stats = [struct.unpack_from("<H", chr_data, 448 + i * 2)[0]
             for i in range(11)]
    assert stats[2:10] == [3, 1, 30, 1, 5, 2, 205, 1], stats

    # 베라모드(각성) CHR 507 소환 수치도 205다
    # (2026-12-23 사용자 지정).
    vera = items["CHR/0507.chr"]
    assert vera[196:260].split(b"\0")[0].decode("cp949") \
        == "베라모드(각성)"
    vera_stats = [struct.unpack_from("<H", vera, 448 + i * 2)[0]
                  for i in range(11)]
    assert vera_stats[2:10] == [4, 1, 900, 3, 4, 2, 205, 1], \
        vera_stats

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
    assert starts == [0, 3, 6, 9, 15, 18, 21, 24, 27, 30,
                      34, 38, 42, 45, 50, 55, 60, 63, 75,
                      78, 81, 84, 86, 88], starts
    assert durations == [3, 3, 3, 6, 3, 3, 3, 3, 3] \
        + [4, 4, 4, 3, 5, 5, 5, 3, 12] \
        + [3, 3, 3, 2, 2, 2], durations
    # 마지막 6단계는 칼 나오는 단계의 정확한 역순이다
    # (휘두르기 프레임 역재생이 아니다).
    step_frames = [step[2] for step in attack.frame_steps]
    assert step_frames[-6:] == step_frames[3:9][::-1], step_frames
    effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
               for r in attack.records if r[2] == 2]
    assert effects == [(30, 15, 511, 0, 0, 0),
                       (45, 12, 511, 1, 0, 0),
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

    # 칼 나오는 6단계(공격 단계 3~8)는 같은 87x72
    # 캔버스에서 불투명 픽셀이 단계마다 늘고, 마지막
    # 단계가 가장 많다. 원본 방향 그대로라 몸 뒤쪽
    # 가로 칼날이 뻗는 오른쪽 절반 픽셀이 늘어난다.
    frames = sprites[0].frames
    palette = sprites[0].palette
    counts = []
    right_counts = []
    for step in attack.frame_steps[3:9]:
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
    # 마지막 단계는 완성 042(불투명 2,487픽셀)여야
    # 한다. 중간 단계에서 멈추면 칼날 끝 75픽셀이
    # 빠져 온전히 안 나온 것처럼 보인다(2026-12-23
    # 사용자 사진·영상 대조, 녹화 프레임 문제 아님).
    assert counts[-1] == 2487, counts
    # 칼 나오기 전 첫 단계에는 대각선 칼날 끝 자락이
    # 보이면 안 된다(2026-12-23 사용자 사진 대조).
    first = frames[attack.frame_steps[3][2]]
    first_rgba = decode_frame(first, palette)
    for x, y in ((57, 16), (58, 16), (59, 16),
                 (57, 17), (58, 17), (59, 17), (60, 17),
                 (60, 18), (61, 18)):
        assert first_rgba[(y * first.width + x) * 4 + 3] == 0, \
            (x, y)
    assert right_counts[0] < right_counts[-1], right_counts
    # 대각선 칼날 밑동 조각(코트 아래 다리 옆 은색
    # 부분)은 칼날이 닿는 세 번째 단계 전까지 보이면
    # 안 된다. GIF 마스크에 밑동이 첫 단계부터 들어
    # 있어 칼이 밑에 먼저 생기는 현상이 있었다
    # (2026-12-23 사용자 사진·영상 대조).
    for stage, step in enumerate(attack.frame_steps[3:9]):
        frame = frames[step[2]]
        rgba = decode_frame(frame, palette)
        bottom = sum(
            1 for y in range(40, 60) for x in range(30, 50)
            if rgba[(y * frame.width + x) * 4:
                    (y * frame.width + x) * 4 + 3] ==
            bytes((120, 124, 140)))
        assert bottom == (0 if stage <= 2
                          else 71 if stage == 5 else 68), \
            (stage, bottom)

    # 전투 롤 전 자세 회귀: 옆 대기(슬롯 1)와 빛
    # 선행(슬롯 13)은 사용자 사진 자세인 원본 039
    # (32x82, 앵커 -18,-75)여야 하고 공격 시작 프레임과
    # 같아야 한다. 026(44x82, 앵커 -30,-75)은 팔을
    # 앞으로 내민 자세라 전투 대기로 쓰지 않는다.
    # 옆 걷기(슬롯 4)·찌르기(공격 단계 16) 앵커도
    # 원본 032/051 값 그대로여야 한다. 거울상으로
    # 넣으면 보드에서 거꾸로 걷는다.
    idle_side = frames[animations[1].frame_steps[0][2]]
    assert (idle_side.width, idle_side.height) == (32, 82)
    assert (idle_side.anchor_x, idle_side.anchor_y) == (-18, -75)
    assert animations[1].total_ticks == 24
    assert [s[2] for s in animations[1].frame_steps] == \
        [attack.frame_steps[0][2]] * 2
    assert animations[13].total_ticks == 24
    assert [s[2] for s in animations[13].frame_steps] == \
        [attack.frame_steps[0][2]]
    walk_side = frames[animations[4].frame_steps[0][2]]
    assert (walk_side.width, walk_side.height) == (51, 79)
    assert (walk_side.anchor_x, walk_side.anchor_y) == (-22, -70)
    stab = frames[attack.frame_steps[17][2]]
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
    assert len(frames) == 55, len(frames)

    # OBS 511 분홍 이펙트 1186: 변이 0=13~17,
    # 1=19~22, 2=23~25(페이드 프레임 포함), 각 3틱.
    effect_obs = items["OBS/511.obs"]
    effect_sprites, _ = parse_sprites(effect_obs)
    effect_animations = parse_animations(effect_obs)
    assert len(effect_sprites[0].frames) == 12
    assert [a.total_ticks for a in effect_animations] == \
        [15, 12, 9]
    assert [len(a.frame_steps) for a in effect_animations] == \
        [5, 4, 3]
    # 첫 프레임은 원본 13번(180x107, 앵커 -140,-91)이다.
    first = effect_sprites[0].frames[0]
    assert (first.width, first.height) == (180, 107)
    assert (first.anchor_x, first.anchor_y) == (-140, -91)

    # 초상 규격. 얼굴은 사용자 지정대로 살라딘2
    # (CHR 137, chm_113)와 바이트 단위로 동일해야 한다.
    assert items["CardData/chm_510.gif"] == \
        items["CardData/chm_113.gif"]
    assert items["CHM2X/chm_510.png"] == \
        items["CHM2X/chm_113.png"]
    portrait = Image.open(
        io.BytesIO(items["CardData/chm_510.gif"]))
    assert portrait.size == (56, 69), portrait.size
    portrait2x = Image.open(
        io.BytesIO(items["CHM2X/chm_510.png"]))
    assert portrait2x.size == (112, 138), portrait2x.size

    # 앱 등록 지점과 문서 지문.
    app = read_doc("FourLeafApp.swift")
    assert "507: 507" in app and "509: 509" in app and "510: 510" in app
    assert "510: 510," in app
    for doc in ("APP_SKELETON.md", "SPRITE_DATA.md"):
        text = read_doc(doc)
        assert "살라딘2(C)" in text and "분홍 이펙트" in text, doc
        assert "6e016e8526f54170fd10aefe6d1513f7" in text, doc
    print("test_saladin3: 전부 통과")


if __name__ == "__main__":
    main()
