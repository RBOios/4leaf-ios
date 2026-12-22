#!/usr/bin/env python3
"""살라딘2(C)를 dice.pak에 커스텀 체스맨으로 추가한다.

표시 이름 살라딘2(C)는 2026-12-23 사용자 지정이다.
PC 원본 chrbody.txt의 이름은 살라딘(3)이다.

원작 주사위의 잔영에는 없는 캐릭터다. PC 원본
1111/Obs/Obs03.pak 안 SpriteCode 1185(1185.obs,
chrbody.txt의 살라딘(3)) 원본 프레임만 주사위 OBS
형식으로 변환한다. 새로 그린 그림은 없다.

사용자 지정(2026-12-23, 확정): 공격 모션은 사용자가
확인한 GIF(saladin3-1185-blade-out-stab-retract-
pink-side.gif) 방식이다. 칼이 스르륵 나온 뒤 분홍
이펙트(PC 원본 SpriteCode 1186)와 함께 휘두르고
찌른 뒤, 휘두르는 동작은 되돌리지 않고 칼 나오는
장면을 역재생해 칼만 도로 들어간다.
옆 공격 39(손 올림) -> 40(팔 뻗음) -> 41(팔 거둠)
뒤에, 42번 자세 그대로 가로 칼날은 몸 뒤쪽에서
좌->우로 평평한 단면이 밀려 나오고 대각선 칼날도
장치에서 같은 방식으로 나오며, 두꺼운 칼날이 닿기
전에 얇은 검은 선이 먼저 뻗는다. 중간 단계는 GIF
프레임의 알파 마스크를 원본 42번 픽셀에 적용해
만들므로 색은 원본 그대로이고, 마지막 단계는 원본
42번과 픽셀 단위로 일치한다. 그 뒤 43~51 휘두르기·
찌르기 원본 프레임으로 이어지고, 분홍 이펙트
1186의 옆모습 구간(첫 휘두르기 13~16, 두 번째
찌르기 19~21, 세 번째 찌르기 23~25)을 각 궤적에
맞춰 스폰한다. 찌른 뒤에는 휘두르기 프레임을
역재생하지 않고 칼 나오는 5단계만 역순으로 재생해
칼이 도로 들어간다.

방향: 1185 옆모습 원본은 오른쪽을 본다. 주사위 OBS
옆모습 규약은 왼쪽을 보고 앱이 왼쪽 진영만 거울상으로
뒤집으므로, 옆 슬롯(대기·걷기·패배·상태이상·공격·
선행) 프레임은 pak 변환 때 거울상 변환한다. 그래야
선공(왼쪽 진영)은 오른쪽, 후공은 왼쪽을 본다.
칼 나오는 단계도 거울상이라 선공에서는 GIF와 같은
좌->우, 후공에서는 우->좌로 나온다.

프레임 구성(그림으로 판단):
  대기 뒤 000~005, 걷기 뒤 006~011, 패배 뒤 012
  대기 옆 026~031, 걷기 옆 032~037, 패배 옆 038
  공격 옆 039~051(042가 쌍칼 완성 자세)
  대기 앞 052~057, 걷기 앞 058~063, 패배 앞 064
  어빌리티 앞 065~075
  076~123(다른 방향 특수·칼 꺼내기 전용 구간)은
  주사위 슬롯에 쓰지 않는다.

추가 항목:
  CHR/0510.chr          살라딘2(C) 능력치
  OBS/510.obs           1185 원본 프레임 변환본
  OBS/511.obs           1186 분홍 이펙트 변환본
  CardData/chm_510.gif  앞모습 원본 프레임 초상
  CHM2X/chm_510.png     초상 2배본

CHR/OBS 번호 510은 기존 dice.pak에 없는 번호다.
능력치는 사용자가 정하지 않아 살라딘2(CHR 137:
방어 3·소드·순간이동·공격 4·이동 2·소환 185·
지력 1)를 그대로 복제한 테스트용 값이다.
"""
import argparse
import hashlib
import io
import re
import struct
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from add_veramod_awakened import (assert_frame_pixels_equal,
                                   encode_obs, put_cstring,
                                   load_pc_frames as _load_pc_frames)  # noqa: E402
from pack_dice import is_same_file, pack, read_4lpk  # noqa: E402
from sprite_decode import decode_frame, parse_animations, parse_sprites  # noqa: E402

try:
    from PIL import Image
except ImportError as exc:  # pragma: no cover
    raise SystemExit("Pillow가 필요하다: pip install Pillow") from exc

CHAR_ID = 510
EFFECT_ID = 511
NAME = "살라딘2(C)"
# 칼 나오는 GIF 단계 수(완성 42번 포함 5단계).
EMERGE_STEPS = 5

# 슬롯 단계 표기: 원본 프레임 번호는 int, 칼 나오는
# 중간 단계는 ("emerge", 단계) 튜플이다.
# 0~2 대기 뒤/옆/앞, 3~5 이동 뒤/옆/앞,
# 6~8 패배 뒤/옆/앞, 9~11 상태이상 뒤/옆/앞,
# 12 공격, 13 선행 연출, 14~16 어빌리티/승리다.
SLOTS = [
    ([(0, 12), (1, 12)], [], []),
    ([(26, 12), (27, 12)], [], []),
    ([(52, 12), (53, 12)], [], []),
    ([(frame, 5) for frame in range(6, 12)], [], []),
    ([(frame, 5) for frame in range(32, 38)], [], []),
    ([(frame, 5) for frame in range(58, 64)], [], []),
    ([(12, 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(38, 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(64, 36)], [(0, 15, 1112, 1, -4, -30)], []),
    ([(0, 36)], [(0, 35, 1114, 0, -27, -55)], []),
    ([(26, 36)], [(0, 35, 1114, 0, -25, -55)], []),
    ([(52, 36)], [(0, 35, 1114, 0, -2, -45)], []),
    # 12 공격: 39 손 올림 -> 40 팔 뻗음 -> 41 팔 거둠
    # -> 칼 나오는 5단계(GIF 110ms 간격 = 3틱, 첫
    # 단계는 칼이 숨은 자세 유지 6틱, 완성 42번 6틱)
    # -> 43~50 휘두르기 -> 51 찌르기 유지.
    # 소리는 살라딘2 공격 소리 2175(칼 완성)와
    # 2176(찌르기)을 쓴다.
    ([(39, 3), (40, 3), (41, 3),
      (("emerge", 0), 6), (("emerge", 1), 3),
      (("emerge", 2), 3), (("emerge", 3), 3),
      (("emerge", 4), 6)] +
     [(frame, 2) for frame in range(43, 51)] +
     [(51, 12)] +
     # 찌른 뒤 휘두르기는 되돌리지 않고, 칼 나오는
     # 장면만 역재생해 칼이 도로 들어간다.
     [(("emerge", i), 3)
      for i in reversed(range(EMERGE_STEPS))],
     # 분홍 이펙트 1186: 첫 휘두르기 변이 0(13~16),
     # 두 번째 찌르기 변이 1(19~21), 세 번째 찌르기
     # 변이 2(23~25). dx/dy=0이면 원본 앵커가 상대
     # 쪽으로 뻗는 GIF 배치와 맞는다.
     [(30, 12, EFFECT_ID, 0, 0, 0),
      (38, 9, EFFECT_ID, 1, 0, 0),
      (44, 9, EFFECT_ID, 2, 0, 0)],
     [(24, 30, 2175), (46, 30, 2176)]),
    # 13 선행 연출: 옆 대기 26 + 작은 빛 1099 변이 1.
    ([(26, 24)], [(3, 10, 1099, 1, -25, -58)], []),
    # 14 어빌리티: 앞 특수 65~75 + 별빛 1118.
    ([(frame, 3) for frame in range(65, 76)],
     [(3, 27, 1118, 0, -1, -110)], []),
    ([(frame, 3) for frame in range(65, 76)], [], []),
    ([(frame, 3) for frame in range(65, 76)], [], []),
]

# 옆모습 슬롯은 원본이 오른쪽을 보므로 거울상 변환한다.
SIDE_SLOTS = {1, 4, 7, 10, 12, 13}


def load_pc_frames(path):
    """PC게임 OBS 1185 메인 스프라이트 프레임(124개)."""
    return _load_pc_frames(path, 124, 123)


def emerge_frames(source_frames, gif_path):
    """GIF 마스크로 42번 칼 나오는 중간 단계를 만든다.

    GIF는 261x216(원본 87x72의 3배) 10프레임이고
    0~4가 칼 나오는 단계, 5가 완성, 6~9가 루프용
    역순이다. 단계마다 GIF 알파를 원본 42번에 적용해
    원본 픽셀만 남기고, GIF에만 있는 얇은 검은 선
    픽셀은 GIF 색 그대로 둔다.
    """
    base, anchor_x, anchor_y = source_frames[42]
    assert base.size == (87, 72), base.size
    steps = []
    with Image.open(gif_path) as gif:
        assert gif.size == (261, 216), gif.size
        assert getattr(gif, "n_frames", 1) >= EMERGE_STEPS + 1
        for index in range(EMERGE_STEPS):
            gif.seek(index)
            mask = gif.convert("RGBA").resize(
                base.size, Image.NEAREST)
            image = Image.new("RGBA", base.size, (0, 0, 0, 0))
            base_px = base.load()
            mask_px = mask.load()
            out_px = image.load()
            for y in range(base.height):
                for x in range(base.width):
                    if mask_px[x, y][3] == 0:
                        continue
                    out_px[x, y] = (base_px[x, y]
                                    if base_px[x, y][3]
                                    else mask_px[x, y])
            steps.append((image, anchor_x, anchor_y))
        # 완성 프레임(GIF 5번) 알파가 원본 42번과
        # 정확히 같은지 확인한다.
        gif.seek(EMERGE_STEPS)
        full = gif.convert("RGBA").resize(
            base.size, Image.NEAREST)
        full_px = full.load()
        base_px = base.load()
        for y in range(base.height):
            for x in range(base.width):
                assert (full_px[x, y][3] > 0) == \
                    (base_px[x, y][3] > 0), (x, y)
    # 단계가 진행될수록 불투명 픽셀이 늘어야 한다.
    counts = [sum(1 for px in image.getdata() if px[3])
              for image, _, _ in steps]
    assert counts == sorted(counts) and counts[0] < counts[-1], \
        counts
    return steps


def converted_frame(source_frames, emerges, key, side):
    if isinstance(key, tuple):
        image, anchor_x, anchor_y = emerges[key[1]]
        image = image.copy()
    else:
        image, anchor_x, anchor_y = source_frames[key]
        image = image.copy()
    if side:
        image = image.transpose(Image.FLIP_LEFT_RIGHT)
        anchor_x = -anchor_x - image.width
    return image, anchor_x, anchor_y


def build_obs(source_frames, emerges):
    """선택한 원본 프레임만 주사위 OBS 형식으로 바꾼다."""
    selected = []          # (key, side) 순서 목록
    index_of = {}
    for slot, (steps, _, _) in enumerate(SLOTS):
        for key, _ in steps:
            entry = (key, slot in SIDE_SLOTS)
            if entry not in index_of:
                index_of[entry] = len(selected)
                selected.append(entry)
    frames = [converted_frame(source_frames, emerges, key, side)
              for key, side in selected]
    slot_steps = []
    slots = []
    for slot, (steps, effects, sounds) in enumerate(SLOTS):
        converted = []
        tick = 0
        for key, duration in steps:
            converted.append(
                (tick, duration,
                 index_of[(key, slot in SIDE_SLOTS)]))
            tick += duration
        slot_steps.append(converted)
        slots.append((None, None, tick if steps else -1,
                      None, effects, sounds))
    obs, color_count = encode_obs(frames, slot_steps, slots)

    # 변환본을 다시 읽어 슬롯·타이밍·픽셀·앵커를 확인한다.
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(sprites) == 1
    assert len(sprites[0].frames) == len(selected)
    assert len(animations) == 17
    assert [a.total_ticks for a in animations] == \
        [slot[2] for slot in slots]
    for slot, steps in enumerate(slot_steps):
        assert animations[slot].frame_steps == steps, slot
    # 공격 순서: 39, 40, 41, 칼 나오는 5단계, 43~51,
    # 칼 나오는 단계 역순(칼 도로 들어감).
    attack_keys = [selected[s[2]][0] for s in slot_steps[12]]
    assert attack_keys == [39, 40, 41] + \
        [("emerge", i) for i in range(EMERGE_STEPS)] + \
        list(range(43, 52)) + \
        [("emerge", i)
         for i in reversed(range(EMERGE_STEPS))], attack_keys
    attack_effects = [(r[0], r[1], r[3], r[4], r[5], r[6])
                      for r in animations[12].records
                      if r[2] == 2]
    assert attack_effects == \
        [(30, 12, EFFECT_ID, 0, 0, 0),
         (38, 9, EFFECT_ID, 1, 0, 0),
         (44, 9, EFFECT_ID, 2, 0, 0)], attack_effects
    attack_sounds = [(r[0], r[1], r[3])
                     for r in animations[12].records if r[2] == 1]
    assert attack_sounds == [(24, 30, 2175), (46, 30, 2176)], \
        attack_sounds
    for index, (key, side) in enumerate(selected):
        image, anchor_x, anchor_y = converted_frame(
            source_frames, emerges, key, side)
        frame = sprites[0].frames[index]
        assert (frame.width, frame.height) == image.size
        assert (frame.anchor_x, frame.anchor_y) == \
            (anchor_x, anchor_y)
        rgba = decode_frame(frame, sprites[0].palette)
        assert_frame_pixels_equal(rgba, image, key)
    return obs, len(selected), color_count


# 분홍 이펙트 1186 옆모습 구간. 변이별 프레임 순서다.
EFFECT_VARIANTS = [[13, 14, 15, 16], [19, 20, 21],
                   [23, 24, 25]]


def build_effect_obs(zip_path):
    """1186 원본 프레임 PNG 묶음을 효과 OBS로 바꾼다.

    zip 안 README의 프레임별 크기·앵커가 원본 값이다.
    쓰는 프레임만 넣고 변이 0/1/2 슬롯에 각 3틱씩
    재생한다. 그림은 원본 그대로이며 앱이 가산
    합성으로 밝은 부분만 빛나게 그린다.
    """
    with zipfile.ZipFile(zip_path) as archive:
        readme = archive.read("README.txt").decode("utf-8")
        anchors = {}
        for match in re.finditer(
                r"^(\d{3}): (\d+)x(\d+), 앵커 "
                r"\((-?\d+),(-?\d+)\)", readme, re.M):
            anchors[int(match.group(1))] = (
                (int(match.group(2)), int(match.group(3))),
                int(match.group(4)), int(match.group(5)))
        assert len(anchors) == 60, len(anchors)
        selected = sorted({frame for variant in EFFECT_VARIANTS
                           for frame in variant})
        frames = []
        for frame_id in selected:
            image = Image.open(io.BytesIO(archive.read(
                f"frame_{frame_id:03d}.png"))).convert("RGBA")
            size, anchor_x, anchor_y = anchors[frame_id]
            assert image.size == size, (frame_id, image.size)
            frames.append((image, anchor_x, anchor_y))
    index_of = {frame_id: i for i, frame_id in enumerate(selected)}
    slot_steps = []
    slots = []
    for variant in EFFECT_VARIANTS:
        steps = [(i * 3, 3, index_of[frame_id])
                 for i, frame_id in enumerate(variant)]
        slot_steps.append(steps)
        slots.append((None, None, len(variant) * 3, None, [], []))
    obs, color_count = encode_obs(frames, slot_steps, slots)
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(sprites[0].frames) == len(selected)
    assert [a.total_ticks for a in animations] == [12, 9, 9]
    for slot, steps in enumerate(slot_steps):
        assert animations[slot].frame_steps == steps, slot
    for index, frame_id in enumerate(selected):
        image, anchor_x, anchor_y = frames[index]
        frame = sprites[0].frames[index]
        assert (frame.width, frame.height) == image.size
        assert (frame.anchor_x, frame.anchor_y) == \
            (anchor_x, anchor_y)
        rgba = decode_frame(frame, sprites[0].palette)
        assert_frame_pixels_equal(rgba, image, frame_id)
    return obs, len(selected), color_count


def build_chr(items):
    """살라딘2 CHR을 복제해 이름/OBS만 바꾼다(테스트용)."""
    data = bytearray(items["CHR/0137.chr"])
    assert len(data) == 472
    put_cstring(data, 196, 64, NAME)
    put_cstring(data, 260, 64, str(CHAR_ID))
    return bytes(data)


def build_portrait(source_frames):
    """앞모습 원본 프레임 상반신을 56x69 초상으로 만든다."""
    image, _, _ = source_frames[52]
    crop = image.crop((0, 0, image.width, 49))
    canvas = Image.new("RGBA", (56, 69), (255, 255, 255, 255))
    scaled = crop.resize((56, 69), Image.NEAREST)
    canvas.alpha_composite(scaled)
    out = io.BytesIO()
    canvas.convert("RGB").convert(
        "P", palette=Image.ADAPTIVE, colors=256) \
        .save(out, format="GIF")
    portrait2x = canvas.resize((112, 138), Image.NEAREST)
    out2x = io.BytesIO()
    portrait2x.save(out2x, format="PNG")
    return out.getvalue(), out2x.getvalue()


def find_custom_file(*relative_paths):
    here = Path(__file__).resolve().parent
    candidates = []
    for relative in relative_paths:
        candidates += [
            here / relative,
            Path.home() / "workspace" / relative,
        ]
    for candidate in candidates:
        if candidate.exists():
            return candidate
    raise SystemExit(f"파일을 찾지 못했다: {candidates}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--obs", help="1185.obs 원본 경로")
    parser.add_argument("--gif", help="칼 나오는 GIF 경로")
    parser.add_argument("--effect-zip",
                        help="1186 분홍 이펙트 PNG zip 경로")
    parser.add_argument("--pak", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--preview",
                        help="변환 미리보기 PNG를 쓸 경로")
    args = parser.parse_args()

    obs_path = Path(args.obs) if args.obs else find_custom_file(
        "../ios-port/custom/saladin3/1185.obs",
        "games/4leaf/ios-port/custom/saladin3/1185.obs")
    gif_path = Path(args.gif) if args.gif else find_custom_file(
        "../ios-port/custom/saladin3/"
        "saladin3-1185-blade-slide-out-side.gif",
        "games/4leaf/ios-port/custom/saladin3/"
        "saladin3-1185-blade-slide-out-side.gif",
        "your_files/saladin3-1185-blade-slide-out-side.gif")
    effect_path = Path(args.effect_zip) if args.effect_zip \
        else find_custom_file(
            "../ios-port/custom/saladin3/"
            "saladin3-pink-effect-1186-png.zip",
            "games/4leaf/ios-port/custom/saladin3/"
            "saladin3-pink-effect-1186-png.zip",
            "your_files/saladin3-pink-effect-1186-png.zip")
    for output in (args.out, args.preview):
        if not output:
            continue
        resolved = Path(output).resolve()
        for input_path in (obs_path, gif_path, effect_path):
            assert resolved != Path(input_path).resolve() \
                and not is_same_file(output, input_path), \
                f"출력 경로가 입력 원본과 같음: {output}"
    if args.preview:
        assert Path(args.preview).resolve() != \
            Path(args.pak).resolve() \
            and not is_same_file(args.preview, args.pak), \
            "미리보기 경로가 pak과 같음"
        assert Path(args.preview).resolve() != \
            Path(args.out).resolve() \
            and not is_same_file(args.preview, args.out), \
            "미리보기 경로가 출력 pak과 같음"
    source_frames = load_pc_frames(obs_path)
    emerges = emerge_frames(source_frames, gif_path)
    obs, frame_count, color_count = build_obs(
        source_frames, emerges)
    items = read_4lpk(Path(args.pak))
    items[f"CHR/{CHAR_ID:04d}.chr"] = build_chr(items)
    items[f"OBS/{CHAR_ID}.obs"] = obs
    effect_obs, effect_frames, effect_colors = \
        build_effect_obs(effect_path)
    items[f"OBS/{EFFECT_ID}.obs"] = effect_obs
    portrait, portrait2x = build_portrait(source_frames)
    items[f"CardData/chm_{CHAR_ID}.gif"] = portrait
    items[f"CHM2X/chm_{CHAR_ID}.png"] = portrait2x
    if args.preview:
        # 공격 순서 미리보기: 39, 40, 41, 칼 나오는
        # 단계, 43, 45, 51을 거울상(저장본) 그대로 둔다.
        picks = [39, 40, 41] + \
            [("emerge", i) for i in range(EMERGE_STEPS)] + \
            [43, 45, 51]
        sheet = Image.new(
            "RGBA", (150 * len(picks), 130), (105, 112, 120, 255))
        for i, key in enumerate(picks):
            image, anchor_x, anchor_y = converted_frame(
                source_frames, emerges, key, True)
            sheet.alpha_composite(
                image, (i * 150 + 75 + anchor_x, 115 + anchor_y))
        sheet.convert("RGB").save(args.preview)
    items = dict(sorted(items.items()))
    total = pack(items, Path(args.out))
    assert read_4lpk(Path(args.out)) == items
    digest = hashlib.md5(Path(args.out).read_bytes()).hexdigest()
    print(f"{args.out}: {len(items)} entries, {total} bytes, "
          f"md5 {digest}")
    print(f"OBS/{CHAR_ID}.obs: {len(obs)} bytes, "
          f"{frame_count} frames, {color_count} colors")
    print(f"OBS/{EFFECT_ID}.obs: {len(effect_obs)} bytes, "
          f"{effect_frames} frames, {effect_colors} colors")
    return 0


if __name__ == "__main__":
    sys.exit(main())
