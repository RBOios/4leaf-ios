#!/usr/bin/env python3
"""4LEAF 스프라이트(SPR/OBS/TIS/CRD 내장 SPR) 디코더.

포맷 요약 (SPRITE_DATA.md 참조):
- 스프라이트: 128바이트 헤더 + 프레임들 + 768바이트 팔레트(256색 RGB,
  각 성분은 6비트 VGA 값 << 2).
  헤더: 'FAST.PAL.COLORKEY' + u8 컬러키 인덱스 추정 @17,
        u16 프레임 수 @66. OBS 내장 스프라이트는 문자열 자리가 0이다.
- 프레임: u32 데이터 크기, i16 너비, i16 높이, i16 앵커X, i16 앵커Y
  (12바이트) + 픽셀 데이터.
- 픽셀 데이터: u16 리터럴 구간 수(종료 구간 포함 가능),
  u16 초기 커서 오프셋(피치 640 선형 버퍼 기준).
  이후 반복: u8 count>>2, u8 count&3, 팔레트 인덱스 count개,
  u16 커서 전진량(다음 구간까지 건너뛸 픽셀 수).
  마지막 구간 뒤 전진량은 없을 수 있고, 00 00 종료 구간이 올 수 있다.
  건너뛴 영역이 투명하다. 리터럴 픽셀은 인덱스와 무관하게 불투명하다.
- OBS: u32 값(애니메이션 수 추정) + 스프라이트 여러 개 +
  애니메이션 테이블 꼬리(미해석).
- TIS/CRD: 앞부분 메타데이터 뒤에 SPR이 내장돼 있다(FAST 서명 탐색).

사용 예:
  sprite_decode.py Dice/IMG.pak --entry avatar.spr --frame 0 -o avatar.png
  sprite_decode.py Dice/OBS.pak --entry 1025.obs --all-frames -o outdir/
  sprite_decode.py some.spr --info
"""
import argparse
import os
import struct
import sys
import zlib

PITCH = 640
HEADER_SIZE = 128
PALETTE_SIZE = 768
SIGNATURE = b"FAST.PAL.COLORKEY"


def read_pak_entry(path, entry):
    """PAK(헤더만 바이트 NOT 난독화)에서 엔트리 하나를 꺼낸다."""
    raw = open(path, "rb").read()
    count = struct.unpack("<I", bytes(b ^ 0xFF for b in raw[:4]))[0]
    header_size = 4 + count * 28
    header = bytes(b ^ 0xFF for b in raw[:header_size])
    for i in range(count):
        name = header[4 + i * 28:4 + i * 28 + 20].split(b"\0")[0]
        name = name.decode("cp949", "replace")
        if name.lower() == entry.lower():
            start, end = struct.unpack_from("<II", header, 4 + i * 28 + 20)
            return raw[header_size + start:header_size + end + 1]
    raise KeyError(f"{entry} not in {path}")


class Frame:
    def __init__(self, size, width, height, anchor_x, anchor_y, data):
        self.size = size
        self.width = width
        self.height = height
        self.anchor_x = anchor_x
        self.anchor_y = anchor_y
        self.data = data


class Sprite:
    def __init__(self, header_offset, colorkey, frames, palette, end_offset):
        self.header_offset = header_offset
        self.colorkey = colorkey
        self.frames = frames
        self.palette = palette
        self.end_offset = end_offset


def _parse_sprite_at(data, base):
    """base 위치의 스프라이트 하나를 파싱한다. 실패하면 None."""
    if base + HEADER_SIZE > len(data):
        return None
    header = data[base:base + HEADER_SIZE]
    # 헤더는 서명(또는 OBS의 0 채움) + @17 바이트 + @66 프레임 수 외에는 0이다.
    for i, b in enumerate(header):
        if i < len(SIGNATURE) or i in (17, 66, 67):
            continue
        if b != 0:
            return None
    frame_count = struct.unpack_from("<H", header, 66)[0]
    if frame_count == 0 or frame_count > 5000:
        return None
    pos = base + HEADER_SIZE
    frames = []
    for _ in range(frame_count):
        if pos + 12 > len(data):
            return None
        size, width, height, ax, ay = struct.unpack_from("<Ihhhh", data, pos)
        if width < 0 or height < 0 or pos + 12 + size > len(data):
            return None
        frames.append(Frame(size, width, height, ax, ay,
                            data[pos + 12:pos + 12 + size]))
        pos += 12 + size
    if pos + PALETTE_SIZE > len(data):
        return None
    palette = data[pos:pos + PALETTE_SIZE]
    return Sprite(base, header[17], frames, palette, pos + PALETTE_SIZE)


def parse_sprites(data):
    """파일 바이트에서 스프라이트 목록을 꺼낸다.

    SPR/TIS/CRD는 FAST 서명 위치의 스프라이트 1개,
    OBS는 오프셋 4부터 이어지는 스프라이트들을 반환한다.
    반환값: (sprites, tail_offset) — tail_offset부터는 미해석 꼬리.
    """
    sig = data.find(SIGNATURE)
    if sig >= 0:
        sprite = _parse_sprite_at(data, sig)
        if sprite is None:
            raise ValueError("FAST 서명은 있으나 스프라이트 파싱 실패")
        return [sprite], sprite.end_offset
    # OBS: u32 값 뒤에 스프라이트가 이어진다.
    sprites = []
    pos = 4
    while True:
        sprite = _parse_sprite_at(data, pos)
        if sprite is None:
            # 896바이트 블록이 끼면 건너뛰어 다음을 찾는다
            # (1221/1256, Swift SpriteDecoder와 같은 규칙).
            if sprites and _parse_sprite_at(data, pos + 896):
                pos += 896
                continue
            break
        sprites.append(sprite)
        pos = sprite.end_offset
    if not sprites:
        raise ValueError("스프라이트를 찾지 못함")
    return sprites, pos


def decode_frame(frame, palette):
    """프레임을 RGBA 바이트열(너비*높이*4)로 디코딩한다."""
    width, height = frame.width, frame.height
    rgba = bytearray(width * height * 4)
    data = frame.data
    if len(data) < 4:
        return bytes(rgba)  # 빈 프레임(2바이트)
    _segments, cursor = struct.unpack_from("<HH", data, 0)
    origin_y = cursor // PITCH
    pos = 4
    while pos < len(data):
        if pos + 2 > len(data):
            raise ValueError("리터럴 헤더가 잘림")
        a, b = data[pos], data[pos + 1]
        pos += 2
        if a == 0 and b == 0:
            break  # 종료 구간
        count = a * 4 + b
        if pos + count > len(data):
            raise ValueError("리터럴 픽셀이 잘림")
        for j in range(count):
            y, x = divmod(cursor + j, PITCH)
            y -= origin_y
            if 0 <= x < width and 0 <= y < height:
                p = data[pos + j]
                o = (y * width + x) * 4
                rgba[o:o + 3] = palette[p * 3:p * 3 + 3]
                rgba[o + 3] = 255
        pos += count
        cursor += count
        if pos >= len(data):
            break
        if pos + 2 > len(data):
            raise ValueError("커서 전진량이 잘림")
        cursor += struct.unpack_from("<H", data, pos)[0]
        pos += 2
    if pos != len(data):
        raise ValueError(f"프레임 데이터 소비 불일치: {pos}/{len(data)}")
    return bytes(rgba)


# OBS 꼬리 애니메이션 테이블.
# 구조: u32 슬롯 수, 슬롯마다 i32 총 틱(-1이면 빈 슬롯),
# u32 레코드 수, 레코드 18바이트(i16 9개: 시작틱, 길이, 종류,
# 매개변수, 프레임/변이, dx, dy, ?, ?). 종류 0은 스프라이트
# 프레임, 1은 소리(매개변수=소리 ID 추정), 2는 효과 OBS 스폰
# (매개변수=OBS ID, 다음 필드=변이, dx/dy=오프셋 추정),
# 3/4/5/7/9는 미해석 이벤트다. 슬롯 의미와 검증 수치는
# SPRITE_DATA.md 참고.
# 1221/1256처럼 첫 스프라이트 뒤에 896바이트(헤더 128+팔레트
# 768) 블록이 끼는 파일은 그 뒤에서 다시 시도한다.


class Animation:
    def __init__(self, total_ticks, records):
        self.total_ticks = total_ticks
        self.records = records  # i16 9개 튜플 목록

    @property
    def frame_steps(self):
        """(시작틱, 길이, 프레임) 목록. 종류 0 레코드만."""
        return [(r[0], r[1], r[4]) for r in self.records if r[2] == 0]

    @property
    def sprite_steps(self):
        """(시작틱, 길이, 스프라이트, 프레임) 목록.

        종류 0 레코드의 매개변수는 OBS 안 스프라이트
        번호다. 주사위 1171/1223처럼 스프라이트가 여러
        개인 파일은 이 값을 버리면 굴러가는 프레임을
        못 읽는다.
        """
        return [(r[0], r[1], r[3], r[4])
                for r in self.records if r[2] == 0]

    def frame_at(self, tick, loop=True):
        steps = self.frame_steps
        if self.total_ticks <= 0 or not steps:
            return None
        t = tick % self.total_ticks if loop else min(
            max(tick, 0), self.total_ticks - 1)
        for start, duration, frame in steps:
            if start <= t < start + duration:
                return frame
        return steps[-1][2]


def _parse_animation_table(data, start, frame_count):
    if start < 0 or start + 4 > len(data):
        return None
    slot_count = struct.unpack_from("<I", data, start)[0]
    if slot_count == 0 or slot_count > 64:
        return None
    pos = start + 4
    result = []
    for _ in range(slot_count):
        if pos + 8 > len(data):
            return None
        total, count = struct.unpack_from("<iI", data, pos)
        pos += 8
        if count > 1000 or pos + count * 18 > len(data):
            return None
        records = [struct.unpack_from("<9h", data, pos + i * 18)
                   for i in range(count)]
        pos += count * 18
        if total in (-1, 0):
            # 마장기 1092 등 8종은 빈 슬롯을 0틱으로 적는다.
            if total == -1 and count != 0:
                return None
        elif total < 0 or total > 100000:
            return None
        for r in records:
            if not (0 <= r[2] <= 9) or r[0] < 0:
                return None
            if r[2] == 0 and (r[1] <= 0
                              or not (0 <= r[4] < frame_count)):
                return None
        result.append(Animation(total, records))
    if not any(a.frame_steps for a in result):
        return None
    return result


def parse_animations(data):
    """OBS 파일 바이트에서 애니메이션 슬롯 목록을 꺼낸다.

    첫 스프라이트 뒤 꼬리에서 파싱하고, 실패하면 896바이트
    빈 블록(1097/1251은 다섯 개) 뒤에서 다시 시도한다.
    """
    sprites, tail = parse_sprites(data)
    if not sprites:
        return []
    # 다중 스프라이트 OBS는 가장 큰 스프라이트 기준이다.
    frame_count = max(len(s.frames) for s in sprites)
    for start in (tail + n * 896 for n in range(9)):
        parsed = _parse_animation_table(data, start, frame_count)
        if parsed is not None:
            return parsed
    return []


def write_png(path, width, height, rgba, scale=1):
    """표준 라이브러리만으로 RGBA PNG를 쓴다."""
    if scale > 1:
        scaled = bytearray(width * scale * height * scale * 4)
        for y in range(height):
            row = rgba[y * width * 4:(y + 1) * width * 4]
            wide = b"".join(row[x * 4:x * 4 + 4] * scale
                            for x in range(width))
            for dy in range(scale):
                o = (y * scale + dy) * width * scale * 4
                scaled[o:o + len(wide)] = wide
        width, height, rgba = width * scale, height * scale, bytes(scaled)
    raw = b"".join(b"\0" + rgba[y * width * 4:(y + 1) * width * 4]
                   for y in range(height))

    def chunk(tag, payload):
        return (struct.pack(">I", len(payload)) + tag + payload +
                struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF))

    png = (b"\x89PNG\r\n\x1a\n" +
           chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) +
           chunk(b"IDAT", zlib.compress(raw)) +
           chunk(b"IEND", b""))
    with open(path, "wb") as f:
        f.write(png)


def main(argv=None):
    ap = argparse.ArgumentParser(description="4LEAF 스프라이트 디코더")
    ap.add_argument("input", help="SPR/OBS/TIS/CRD 파일 또는 PAK 파일")
    ap.add_argument("--entry", help="PAK 안 엔트리 이름")
    ap.add_argument("--sprite", type=int, default=0, help="스프라이트 번호")
    ap.add_argument("--frame", type=int, default=0, help="프레임 번호")
    ap.add_argument("--all-frames", action="store_true",
                    help="선택한 스프라이트의 모든 프레임을 출력 폴더에 저장")
    ap.add_argument("--scale", type=int, default=1, help="최근접 확대 배율")
    ap.add_argument("--info", action="store_true", help="구조 정보만 출력")
    ap.add_argument("--animations", action="store_true",
                    help="OBS 꼬리 애니메이션 슬롯만 출력")
    ap.add_argument("-o", "--output", help="출력 PNG 경로 또는 폴더")
    args = ap.parse_args(argv)

    data = (read_pak_entry(args.input, args.entry) if args.entry
            else open(args.input, "rb").read())
    sprites, tail = parse_sprites(data)

    if args.animations:
        animations = parse_animations(data)
        print(f"애니메이션 슬롯 {len(animations)}개")
        for i, anim in enumerate(animations):
            frames = [f for _, _, f in anim.frame_steps]
            events = [(r[0], r[1], r[2], r[3]) for r in anim.records
                      if r[2] != 0]
            print(f"  {i}: 총 {anim.total_ticks}틱 프레임 {frames}"
                  f" 이벤트 {events}")
        return 0

    if args.info:
        print(f"스프라이트 {len(sprites)}개, 꼬리 {len(data) - tail}바이트"
              f" (오프셋 {tail})")
        for si, sprite in enumerate(sprites):
            print(f"[{si}] 헤더@{sprite.header_offset} "
                  f"컬러키추정={sprite.colorkey} 프레임 {len(sprite.frames)}개")
            for fi, frame in enumerate(sprite.frames):
                print(f"  {fi}: {frame.width}x{frame.height} "
                      f"앵커=({frame.anchor_x},{frame.anchor_y}) "
                      f"데이터 {frame.size}바이트")
        return 0

    sprite = sprites[args.sprite]
    if args.all_frames:
        outdir = args.output or "."
        os.makedirs(outdir, exist_ok=True)
        for fi, frame in enumerate(sprite.frames):
            rgba = decode_frame(frame, sprite.palette)
            write_png(os.path.join(outdir, f"frame_{fi:03d}.png"),
                      frame.width, frame.height, rgba, args.scale)
        print(f"{len(sprite.frames)}개 프레임을 {outdir}에 저장")
    else:
        frame = sprite.frames[args.frame]
        rgba = decode_frame(frame, sprite.palette)
        output = args.output or "sprite.png"
        write_png(output, frame.width, frame.height, rgba, args.scale)
        print(f"{output}: {frame.width}x{frame.height} "
              f"앵커=({frame.anchor_x},{frame.anchor_y})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
