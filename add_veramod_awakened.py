#!/usr/bin/env python3
"""베라모드(각성)를 dice.pak에 추가한다.

사용자가 준 0507 캐릭터 프레임과 0575 오라 프레임을 앵커
기준으로 합성해 기존 4LEAF OBS 형식으로 변환한다. 캐릭터
크기는 기존 베라모드(CHR 136/OBS 1210)와 같은 1배다.

0507 원본 애니메이션 표를 확인한 결과 대기 슬롯 0~2는
팔 벌린 포즈 frame_006/042/078 한 장이고, 이동 슬롯 3~5는
방향별 6프레임이며, 각 슬롯이 0575 오라 변이
0/2/4(대기 뒤/옆/앞)와 1/3/5(이동 뒤/옆/앞)를
30틱 동안 스폰한다. 0575 오라 슬롯도 방향·대기/이동별로
6프레임씩 나뉘어 프레임당 5틱이다. 대기 포즈가 팔 벌린
자세라 대기 중에도 방향 오라가 나오는 게 맞다
(2026-12-20 사용자 확인). 대기 포즈 한 장만으로는 움직임이
없으므로, 오라 6프레임이 5틱마다 넘어갈 때 캐릭터만
1~2px씩 위아래로 움직여 숨 쉬는 대기 동작을 만든다.
이동 슬롯 3~5는 걷는 방향 오라를 5틱마다 넘긴다.

추가 항목:
  CHR/0507.chr          베라모드(각성) 능력치
  OBS/507.obs           오라 합성 스프라이트/애니메이션
  ABL/0900.abl          Destroy+Block
  CardData/chm_507.gif  기존 베라모드 초상 재사용

사용 예:
  add_veramod_awakened.py --char-zip 0507_frames.zip \
      --aura-zip 0575_aura_frames.zip \
      --pak dice.pak --out dice.pak
"""
import argparse
import hashlib
import io
import json
import struct
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from pack_dice import pack, read_4lpk  # noqa: E402
from sprite_decode import decode_frame, parse_animations, parse_sprites  # noqa: E402

try:
    from PIL import Image
except ImportError as exc:  # pragma: no cover
    raise SystemExit("Pillow가 필요하다: pip install Pillow") from exc

CHAR_ID = 507
ABILITY_ID = 900
NAME = "베라모드(각성)"

# 슬롯: (캐릭터 프레임, 프레임당 틱, 총 틱, 오라 시작 프레임,
# 효과, 소리). 효과는 (시작, 길이, OBS ID, 변이, dx, dy),
# 소리는 (시작, 길이, ID)다.
# 오라 시작 프레임은 0575 슬롯 그룹의 첫 프레임이다.
# 대기 뒤/옆/앞 = 0/12/24, 이동 뒤/옆/앞 = 6/18/30이며
# 각 그룹 6프레임을 프레임당 5틱으로 재생한다(0575 원본).
# 패배/상태/공격/선행/어빌리티는 0507 원본에 오라 스폰이
# 없지만, 사용자가 그 외에도 오라를 두르라고 해 방향이
# 같은 대기 그룹을 쓴다.
AURA_TICKS = 5
# 대기 숨쉬기: 오라 프레임이 넘어갈 때마다 캐릭터만 이만큼
# 위아래로 움직인다(앵커 기준 dy, 오라는 고정). 한 바퀴
# 30틱(1초)이며 이웃 프레임 차이는 최대 1px다.
IDLE_BOB = [-1, -2, -1, 0, 1, 0]
SLOTS = [
    # 0~2 대기 뒤/옆/앞. 0507 원본 팔 벌린 포즈 한 장에
    # 방향 오라를 붙이고 IDLE_BOB으로 숨쉬기 동작을 만든다.
    ([6], 30, 30, 0, [], []),
    ([42], 30, 30, 12, [], []),
    ([78], 30, 30, 24, [], []),
    # 3~5 이동 뒤/옆/앞. 포즈와 오라가 5틱마다 함께 넘어간다.
    ([7, 8, 9, 10, 11, 12], 5, 30, 6, [], []),
    ([43, 44, 45, 46, 47, 48], 5, 30, 18, [], []),
    ([79, 80, 81, 82, 83, 84], 5, 30, 30, [], []),
    # 6~8 패배 뒤/옆/앞. 옆은 frame_049다.
    ([13], 36, 36, 0, [(0, 15, 1112, 1, -4, -30)], []),
    ([49], 36, 36, 12, [(0, 15, 1112, 1, -4, -30)], []),
    ([85], 36, 36, 24, [(0, 15, 1112, 1, 0, -30)], []),
    # 9~11 상태이상 뒤/옆/앞.
    ([4], 36, 36, 0, [(0, 35, 1114, 0, -27, -55)], []),
    ([39], 36, 36, 12, [(0, 35, 1114, 0, -27, -55)], []),
    ([75], 36, 36, 24, [(0, 35, 1114, 0, -2, -45)], []),
    # 12 공격 옆모습 frame_054~071. 무기가 프레임에 있어
    # 기존 무기 효과 OBS 1231은 겹치지 않고 소리 2178만 쓴다.
    (list(range(54, 72)), 2, 36, 12, [], [(3, 60, 2178)]),
    # 13 선행 연출. 기존 베라모드 frame_053 자리다.
    ([53], 24, 24, 12, [(3, 10, 1099, 1, -30, -55)], []),
    # 14~16 어빌리티/승리 앞모습 frame_108~121.
    (list(range(108, 122)), 3, 42, 24,
     [(3, 39, 1118, 0, -1, -110)], []),
    (list(range(108, 122)), 3, 42, 24,
     [(3, 39, 1118, 0, -1, -110)], []),
    (list(range(108, 122)), 3, 42, 24,
     [(3, 39, 1118, 0, -1, -110)], []),
]


def load_frames(zip_path):
    """프레임 zip에서 PNG와 frames.json 앵커를 읽는다."""
    with zipfile.ZipFile(zip_path) as archive:
        names = archive.namelist()
        meta_name = next(n for n in names
                         if n.endswith("frames.json"))
        meta = {entry["id"]: entry for entry in
                json.loads(archive.read(meta_name))}
        frames = {}
        for entry_id, entry in meta.items():
            png_name = next(
                n for n in names
                if n.endswith(f"frame_{entry_id:03d}.png"))
            image = Image.open(
                io.BytesIO(archive.read(png_name))).convert("RGBA")
            assert image.size == (entry["width"], entry["height"]), \
                png_name
            frames[entry_id] = (image, entry["offset_x"],
                                entry["offset_y"])
    return frames


def composite(char_frame, aura_frame, char_dy=0):
    """오라를 뒤에, 캐릭터를 앞에 앵커 기준으로 합성한다.

    char_dy는 캐릭터만 위아래로 옮긴다(대기 숨쉬기).
    오라 위치와 합성 앵커는 그대로다.
    """
    char_image, char_x, char_y = char_frame
    char_y += char_dy
    aura_image, aura_x, aura_y = aura_frame
    min_x = min(char_x, aura_x)
    min_y = min(char_y, aura_y)
    max_x = max(char_x + char_image.width,
                aura_x + aura_image.width)
    max_y = max(char_y + char_image.height,
                aura_y + aura_image.height)
    canvas = Image.new("RGBA", (max_x - min_x, max_y - min_y),
                       (0, 0, 0, 0))
    canvas.alpha_composite(aura_image,
                           (aura_x - min_x, aura_y - min_y))
    canvas.alpha_composite(char_image,
                           (char_x - min_x, char_y - min_y))
    return canvas, min_x, min_y


def build_frames(char_frames, aura_frames):
    """방향 그룹 오라를 5틱마다 넘기는 슬롯별 합성본."""
    assert len(aura_frames) == 36, len(aura_frames)
    frames = []       # (이미지, 앵커X, 앵커Y)
    slot_steps = []   # 슬롯별 프레임 번호 목록(틱 순서)
    # 14~16은 같은 동작이라 합성본을 공유한다.
    shared_ability = None
    for slot, (poses, pose_ticks, total, aura_start,
               _, _) in enumerate(SLOTS):
        if slot in (15, 16) and shared_ability is not None:
            slot_steps.append(shared_ability)
            continue
        steps = []
        tick = 0
        while tick < total:
            pose = poses[(tick // pose_ticks) % len(poses)]
            next_pose = (tick // pose_ticks + 1) * pose_ticks
            # 오라는 슬롯 방향 그룹 6프레임만 5틱마다 넘긴다.
            aura_index = (tick // AURA_TICKS) % 6
            aura = aura_start + aura_index
            next_aura = (tick // AURA_TICKS + 1) * AURA_TICKS
            next_tick = min(total, next_pose, next_aura)
            # 대기 슬롯만 캐릭터를 1~2px 흔들어 숨쉬게 한다.
            char_dy = IDLE_BOB[aura_index] if slot < 3 else 0
            image, anchor_x, anchor_y = composite(
                char_frames[pose], aura_frames[aura], char_dy)
            steps.append((tick, next_tick - tick, len(frames)))
            frames.append((image, anchor_x, anchor_y))
            tick = next_tick
        slot_steps.append(steps)
        if slot == 14:
            shared_ability = steps
    return frames, slot_steps


def encode_frame(image, palette_index):
    """RGBA 이미지를 OBS 프레임 픽셀 데이터로 인코딩한다."""
    width, height = image.size
    pixels = image.load()
    runs = []  # (선형 커서, 팔레트 인덱스 목록)
    for y in range(height):
        x = 0
        while x < width:
            if pixels[x, y][3] == 0:
                x += 1
                continue
            start = x
            indices = []
            while x < width and pixels[x, y][3] != 0:
                indices.append(palette_index[pixels[x, y][:3]])
                x += 1
            runs.append((y * 640 + start, indices))
    body = bytearray()
    cursor = 0
    for index, (start, indices) in enumerate(runs):
        if index:
            body += struct.pack("<H", start - cursor)
        body += bytes((len(indices) // 4, len(indices) % 4))
        body += bytes(indices)
        cursor = start + len(indices)
    body += b"\0\0"
    # 초기 커서는 첫 구간의 시작 위치여야 한다. 0으로 두면
    # 디코더가 첫 픽셀만큼 전체를 왼쪽으로 밀어, 오라 첫
    # 픽셀 x가 프레임마다 달라 캐릭터가 흔들려 보인다
    # (2026-12-20 실기기 보고). 첫 구간은 항상 y=0이다.
    assert runs and runs[0][0] < 640, runs[:1]
    return struct.pack("<HH", len(runs) + 1,
                       runs[0][0]) + bytes(body)


def encode_obs(frames, slot_steps):
    colors = sorted({pixel[:3]
                     for image, _, _ in frames
                     for pixel in image.getdata() if pixel[3]})
    assert len(colors) <= 255, len(colors)
    palette_index = {color: i for i, color in enumerate(colors)}
    palette = bytearray()
    for color in colors:
        palette += bytes(color)
    # 컬러키(인덱스 255)는 쓰지 않는 마젠타로 둔다.
    palette += b"\xfc\0\xfc" * (256 - len(colors))

    header = bytearray(128)
    header[17] = 255
    struct.pack_into("<H", header, 66, len(frames))
    out = bytearray(struct.pack("<I", 1))
    out += header
    for image, anchor_x, anchor_y in frames:
        data = encode_frame(image, palette_index)
        out += struct.pack("<Ihhhh", len(data), image.width,
                           image.height, anchor_x, anchor_y)
        out += data
    out += palette

    out += struct.pack("<I", len(SLOTS))
    for slot, (_, _, total, _, effects, sounds) in enumerate(SLOTS):
        records = []
        for tick, duration, frame in slot_steps[slot]:
            records.append((tick, duration, 0, 0, frame,
                            9, 9, 9, 9))
            if tick == 0:
                records.append((0, 1, 4, 1, 9, 9, 9, 9, 9))
        for start, duration, effect, variant, dx, dy in effects:
            records.append((start, duration, 2, effect, variant,
                            dx, dy, 0, 9))
        for start, duration, sound in sounds:
            records.append((start, duration, 1, sound, 9,
                            9, 9, 9, 9))
        out += struct.pack("<iI", total, len(records))
        for record in records:
            out += struct.pack("<9h", *record)
    return bytes(out), len(colors)


def put_cstring(data, offset, length, text):
    encoded = text.encode("cp949")
    assert len(encoded) < length, text
    data[offset:offset + length] = encoded + b"\0" * (
        length - len(encoded))


def build_chr(items):
    """기존 베라모드 CHR을 복제해 이름/능력치만 바꾼다."""
    data = bytearray(items["CHR/0136.chr"])
    assert len(data) == 472
    put_cstring(data, 196, 64, NAME)
    put_cstring(data, 260, 64, str(CHAR_ID))
    struct.pack_into("<I", data, 388, 1)  # 분류
    # 능력치: [2]방어4 [3]소드(1) [4]Destroy+Block(900)
    # [6]공격4 [7]이동2(삼각 주사위 2개) [8]소환185
    # (살라딘2와 동일) [9]지력1. [5]는 기존 베라모드 값을 둔다.
    stats = {2: 4, 3: 1, 4: ABILITY_ID, 6: 4, 7: 2,
             8: 185, 9: 1}
    for index, value in stats.items():
        struct.pack_into("<H", data, 448 + index * 2, value)
    return bytes(data)


def build_abl(items):
    """GS ABL을 복제해 Destroy+Block으로 바꾼다."""
    data = bytearray(items["ABL/0056.abl"])
    struct.pack_into("<I", data, 252, 74)  # 게이지 최대치(GS와 동일)
    struct.pack_into("<I", data, 256, ABILITY_ID)
    put_cstring(data, 260, 64, "Destroy+Block")
    return bytes(data)


def verify(obs, source_frames=None):
    sprites, _ = parse_sprites(obs)
    animations = parse_animations(obs)
    assert len(sprites) == 1
    assert len(animations) == 17, len(animations)
    assert [a.total_ticks for a in animations] == \
        [slot[2] for slot in SLOTS]
    # 대기는 방향 오라 6프레임이 5틱씩, 총 30틱이며
    # 숨쉬기 때문에 프레임이 전부 다르다.
    for slot in range(3):
        steps = animations[slot].frame_steps
        assert [(s[0], s[1]) for s in steps] == \
            [(tick, AURA_TICKS) for tick in range(0, 30, AURA_TICKS)], \
            (slot, steps)
        assert len({s[2] for s in steps}) == 6, slot
    # 이동은 걷는 방향 오라 6프레임이 5틱씩, 총 30틱이다.
    for slot in range(3, 6):
        steps = animations[slot].frame_steps
        assert [(s[0], s[1]) for s in steps] == \
            [(tick, AURA_TICKS) for tick in range(0, 30, AURA_TICKS)], \
            (slot, steps)
        assert len({s[2] for s in steps}) == 6, slot
    # 공격은 frame_054~071 열여덟 포즈가 전부 나온다.
    # 포즈 2틱/오라 5틱 경계마다 합성 프레임이 바뀐다.
    attack_frames = [step[2] for step in animations[12].frame_steps]
    assert len(set(attack_frames)) == len(attack_frames)
    assert sum(step[1] for step in animations[12].frame_steps) == 36
    for index, frame in enumerate(sprites[0].frames):
        rgba = decode_frame(frame, sprites[0].palette)
        if source_frames is not None:
            # 디코딩한 불투명 픽셀 위치가 합성본과 같아야
            # 한다. 초기 커서가 틀리면 여기서 어긋난다.
            image = source_frames[index][0]
            assert (frame.width, frame.height) == image.size
            decoded = {(i % frame.width, i // frame.width)
                       for i in range(frame.width * frame.height)
                       if rgba[i * 4 + 3]}
            source = {(x, y) for y in range(image.height)
                      for x in range(image.width)
                      if image.getpixel((x, y))[3]}
            assert decoded == source, index
    return len(sprites[0].frames)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--char-zip", required=True)
    parser.add_argument("--aura-zip", required=True)
    parser.add_argument("--pak", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--preview",
                        help="합성 미리보기 PNG를 쓸 경로")
    args = parser.parse_args()

    char_frames = load_frames(args.char_zip)
    aura_frames = load_frames(args.aura_zip)
    frames, slot_steps = build_frames(char_frames, aura_frames)
    obs, color_count = encode_obs(frames, slot_steps)
    frame_count = verify(obs, frames)

    if args.preview:
        # 대기 앞 숨쉬기 6프레임, 대기 옆/뒤, 공격 중간,
        # 패배 옆을 나란히 보여준다.
        picks = [step[2] for step in slot_steps[2]] + \
            [slot_steps[1][0][2], slot_steps[0][0][2],
             slot_steps[12][12][2], slot_steps[7][0][2]]
        sheet = Image.new("RGBA", (180 * len(picks), 190),
                          (45, 70, 55, 255))
        for i, frame_index in enumerate(picks):
            image, anchor_x, anchor_y = frames[frame_index]
            sheet.alpha_composite(
                image, (i * 180 + 90 + anchor_x, 170 + anchor_y))
        sheet.convert("RGB").save(args.preview)

    items = read_4lpk(Path(args.pak))
    items[f"CHR/{CHAR_ID:04d}.chr"] = build_chr(items)
    items[f"OBS/{CHAR_ID}.obs"] = obs
    items[f"ABL/{ABILITY_ID:04d}.abl"] = build_abl(items)
    items[f"CardData/chm_{CHAR_ID}.gif"] = \
        items["CardData/chm_112.gif"]
    items = dict(sorted(items.items()))
    total = pack(items, Path(args.out))
    assert read_4lpk(Path(args.out)) == items
    digest = hashlib.md5(Path(args.out).read_bytes()).hexdigest()
    print(f"{args.out}: {len(items)} entries, {total} bytes, "
          f"md5 {digest}")
    print(f"OBS/{CHAR_ID}.obs: {len(obs)} bytes, "
          f"{frame_count} frames, {color_count} colors")
    return 0


if __name__ == "__main__":
    sys.exit(main())
