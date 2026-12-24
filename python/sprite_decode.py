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
  건너뛴 영역이 투명하다. Python 디코더는 리터럴 픽셀을
  인덱스와 무관하게 불투명하게 찍지만, 앱은 팔레트[@17]
  색상과 같은 리터럴 픽셀을 투명으로 건너뛴다(131회차.
  TIS/0012·0019에서 6,624픽셀 차이).
- OBS: u32 스프라이트 수(빈 896바이트 블록 포함, 94회차
  실측) + 스프라이트 여러 개 + 애니메이션 테이블 꼬리.
  첫 u32가 실제 스프라이트 수와 어긋나는 8개 파일은 전부
  빈 블록까지 세면 맞는다. 애니메이션 슬롯 수로 쓰지 않는다.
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
    """PAK(헤더만 바이트 NOT 난독화)에서 엔트리 하나를 꺼낸다.

    검증은 extract_pak.read_pak과 같다(52회차). 대소문자만
    다른 엔트리는 그쪽에서 거부하고, 조회는 정확히 일치하는
    이름을 먼저, 없으면 대소문자 무시 유일 일치를 쓴다
    (71회차).
    """
    import stat as _stat
    import sys as _sys
    from pathlib import Path as _Path
    _sys.path.insert(0, str(_Path(__file__).parent))
    # FIFO·거대 입력에서 멈추거나 메모리를 채우지 않는다
    # (137회차 13번). 현재 pak 최대 항목보다 넉넉한
    # 200MB(앱 pak 상한과 같음)까지만 읽는다.
    _info = _Path(path).stat()
    assert _stat.S_ISREG(_info.st_mode), \
        f"{path}: 정규 파일이 아님"
    assert _info.st_size <= 200_000_000, \
        f"{path}: 파일 과대 {_info.st_size}바이트"
    # 현재 dice.pak(4LPK)도 읽는다(100회차).
    if _Path(path).read_bytes()[:4] == b"4LPK":
        from pack_dice import read_4lpk as _read_4lpk
        entries = list(_read_4lpk(_Path(path)).items())
    else:
        from extract_pak import read_pak as _read_pak
        entries = _read_pak(_Path(path))
    for name, data in entries:
        if name == entry:
            return data
    matches = [data for name, data in entries
               if name.casefold() == entry.casefold()]
    if len(matches) == 1:
        return matches[0]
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


def _is_empty_sprite_block(data, pos):
    """896바이트 빈 스프라이트 블록인지 본다(80회차).

    헤더 128바이트는 컬러키(@17) 외 전부 0이고 뒤에
    팔레트 768바이트가 온다. 0xAB 쓰레기 블록을 건너뛰어
    애니메이션 테이블을 찾지 않는다.
    """
    if pos < 0 or pos + 896 > len(data):
        return False
    header = data[pos:pos + HEADER_SIZE]
    return not any(header[:17]) and not any(header[18:])


def _parse_sprite_at(data, base):
    """base 위치의 스프라이트 하나를 파싱한다. 실패하면 None."""
    if base + HEADER_SIZE > len(data):
        return None
    header = data[base:base + HEADER_SIZE]
    # 서명 자리는 FAST.PAL.COLORKEY이거나 OBS의 0 채움뿐이다.
    # 앞 17바이트 쓰레기를 스프라이트로 받지 않는다(72회차).
    if header[:len(SIGNATURE)] not in (
            SIGNATURE, bytes(len(SIGNATURE))):
        return None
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
        if width <= 0 or height <= 0 \
                or pos + 12 + size > len(data):
            return None
        # 앵커 극단값은 스프라이트를 화면 밖으로 밀어낸다
        # (124회차). 현재 프레임 8,108개 앵커는
        # x -320~152·y -240~168이다.
        if not (-640 <= ax <= 640 and -640 <= ay <= 640):
            return None
        frames.append(Frame(size, width, height, ax, ay,
                            data[pos + 12:pos + 12 + size]))
        pos += 12 + size
    if pos + PALETTE_SIZE > len(data):
        return None
    palette = data[pos:pos + PALETTE_SIZE]
    return Sprite(base, header[17], frames, palette, pos + PALETTE_SIZE)


def _parse_sprites_detail(data):
    """(sprites, tail_offset, empty_blocks, is_obs_container).

    empty_blocks는 스프라이트 사이에 끼어 건너뛴 896바이트
    빈 블록 수다. OBS 첫 u32(빈 블록 포함 스프라이트 수)
    대조에 쓴다(90·94회차).
    """
    # OBS 컨테이너(u32 + 0 채움 헤더 스프라이트)가 먼저다.
    # OBS 데이터 안에 FAST 서명 구간이 있어도 단일 SPR로
    # 오인하지 않는다(73회차). TIS/CRD 내장 SPR은 오프셋 4에
    # 스프라이트가 없어 아래 서명 탐색으로 간다.
    first = _parse_sprite_at(data, 4) if len(data) > 4 else None
    if first is not None and data[4:4 + len(SIGNATURE)] == \
            bytes(len(SIGNATURE)):
        sprites = []
        pos = 4
        empty_blocks = 0
        while True:
            sprite = _parse_sprite_at(data, pos)
            if sprite is None:
                if sprites and _is_empty_sprite_block(data, pos) \
                    and _parse_sprite_at(data, pos + 896):
                    pos += 896
                    empty_blocks += 1
                    continue
                break
            sprites.append(sprite)
            pos = sprite.end_offset
        return sprites, pos, empty_blocks, True
    # 가짜 서명이 앞에 붙어도 진짜 스프라이트를 찾도록
    # 모든 FAST 서명 위치를 차례로 시도한다(58회차).
    # 스프라이트 끝이 파일 끝이어야 한다. 뒤 쓰레기
    # 바이트를 수용하지 않는다(95회차). 현재 pak
    # SPR 14·TIS 32·CRD 22개는 전부 꼬리 0바이트다.
    sig = data.find(SIGNATURE)
    first_valid_end = None
    while sig >= 0:
        sprite = _parse_sprite_at(data, sig)
        if sprite is not None:
            # 연속 FAST 스프라이트는 비 OBS 컨테이너에서
            # 뒤쪽만 채택하지 않고 거부한다(99회차).
            if first_valid_end is not None \
                    and sig == first_valid_end:
                raise ValueError(
                    "연속 FAST 스프라이트는 OBS 컨테이너가 아님")
            if sprite.end_offset == len(data):
                return [sprite], sprite.end_offset, 0, False
            if first_valid_end is None:
                first_valid_end = sprite.end_offset
        sig = data.find(SIGNATURE, sig + 1)
    if SIGNATURE in data:
        raise ValueError("FAST 서명은 있으나 스프라이트 파싱 실패")
    # OBS: u32 스프라이트 수 뒤에 스프라이트가 이어진다.
    sprites = []
    pos = 4
    empty_blocks = 0
    while True:
        sprite = _parse_sprite_at(data, pos)
        if sprite is None:
            # 896바이트 블록이 끼면 건너뛰어 다음을 찾는다
            # (1221/1256, Swift SpriteDecoder와 같은 규칙).
            if sprites and _is_empty_sprite_block(data, pos) \
                    and _parse_sprite_at(data, pos + 896):
                pos += 896
                empty_blocks += 1
                continue
            break
        sprites.append(sprite)
        pos = sprite.end_offset
    if not sprites:
        raise ValueError("스프라이트를 찾지 못함")
    return sprites, pos, empty_blocks, True


def parse_sprites(data):
    """파일 바이트에서 스프라이트 목록을 꺼낸다.

    SPR/TIS/CRD는 FAST 서명 위치의 스프라이트 1개,
    OBS는 오프셋 4부터 이어지는 스프라이트들을 반환한다.
    반환값: (sprites, tail_offset) — tail_offset부터는 미해석 꼬리.
    """
    sprites, tail, _empty, _obs = _parse_sprites_detail(data)
    return sprites, tail


def decode_frame(frame, palette):
    """프레임을 RGBA 바이트열(너비*높이*4)로 디코딩한다.

    구간 헤더 둘째 바이트는 count&3이라 0~3만 허용하고
    (66회차), 선언 구간 수는 실제 구간 수와 같거나 종료
    구간 포함 +1이어야 하며(69회차, 현재 pak 8,108프레임
    전수 분포), 프레임 밖 픽셀은 조용히 버리지 않고
    거부한다(75회차).
    """
    width, height = frame.width, frame.height
    # 거대 RGBA 버퍼를 할당하기 전에 치수·팔레트부터
    # 본다(77·78회차). 현재 pak 프레임 최대 478x320,
    # 팔레트는 전부 768바이트다.
    if not (0 < width <= 1024 and 0 < height <= 1024
            and width * height <= 1_000_000):
        raise ValueError(f"프레임 치수 과대: {width}x{height}")
    if len(palette) != PALETTE_SIZE:
        raise ValueError(
            f"팔레트 길이 {len(palette)} != {PALETTE_SIZE}")
    rgba = bytearray(width * height * 4)
    data = frame.data
    if len(data) < 4:
        # 빈 프레임(2바이트)은 00 00 형태만 허용한다.
        if data not in (b"", b"\0\0"):
            raise ValueError("빈 프레임 형태 오류")
        return bytes(rgba)
    declared, cursor = struct.unpack_from("<HH", data, 0)
    pos = 4
    actual = 0
    terminated = False
    while pos < len(data):
        if pos + 2 > len(data):
            raise ValueError("리터럴 헤더가 잘림")
        a, b = data[pos], data[pos + 1]
        pos += 2
        if a == 0 and b == 0:
            terminated = True
            break  # 종료 구간
        if b > 3:
            raise ValueError(f"구간 헤더 둘째 바이트 {b} > 3")
        count = a * 4 + b
        actual += 1
        if pos + count > len(data):
            raise ValueError("리터럴 픽셀이 잘림")
        for j in range(count):
            y, x = divmod(cursor + j, PITCH)
            if not (0 <= x < width and 0 <= y < height):
                raise ValueError(
                    f"프레임 밖 픽셀 ({x},{y}) {width}x{height}")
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
    # 구간이 없는데 초기 커서만 있는 프레임은 거부한다
    # (107회차). 현재 pak에 그런 프레임은 없다.
    if actual == 0 and struct.unpack_from(
            "<H", data, 2)[0] != 0:
        raise ValueError("구간 없는 프레임의 초기 커서 오류")
    if declared not in (actual, actual + 1) \
            or (terminated and declared != actual + 1):
        raise ValueError(
            f"선언 구간 수 {declared}, 실제 {actual}")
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
    def __init__(self, total_ticks, records,
                 sprite_frame_counts=None):
        self.total_ticks = total_ticks
        self.records = records  # i16 9개 튜플 목록
        # OBS 안 스프라이트별 프레임 수. 종류 0 레코드의
        # 스프라이트 번호(r[3])와 프레임 번호(r[4])가 실제
        # 범위 안인지 판정한다(56·62회차). 원본에도 없는
        # 스프라이트를 가리키는 레코드가 18건 있어(1223
        # 슬롯 21~26 등) 테이블 전체를 버리지는 않고,
        # frame_steps에서만 제외한다.
        self.sprite_frame_counts = sprite_frame_counts

    def _valid_frame_record(self, record):
        if self.sprite_frame_counts is None:
            return record[4] >= 0
        return (0 <= record[3] < len(self.sprite_frame_counts)
                and 0 <= record[4]
                < self.sprite_frame_counts[record[3]])

    @property
    def invalid_frame_records(self):
        """없는 스프라이트/프레임을 가리키는 종류 0 레코드."""
        return [r for r in self.records
                if r[2] == 0 and not self._valid_frame_record(r)]

    @property
    def frame_steps(self):
        """(시작틱, 길이, 프레임) 목록. 종류 0 레코드만."""
        return [(r[0], r[1], r[4]) for r in self.records
                if r[2] == 0 and self._valid_frame_record(r)]

    @property
    def sprite_steps(self):
        """(시작틱, 길이, 스프라이트, 프레임) 목록.

        종류 0 레코드의 매개변수는 OBS 안 스프라이트
        번호다. 주사위 1171/1223처럼 스프라이트가 여러
        개인 파일은 이 값을 버리면 굴러가는 프레임을
        못 읽는다.
        """
        return [(r[0], r[1], r[3], r[4])
                for r in self.records
                if r[2] == 0 and self._valid_frame_record(r)]

    def frame_at(self, tick, loop=True):
        # Swift SpriteAnimation.step과 같은 규칙이다(58회차):
        # 구간 안이면 그 프레임, 빈 구간이면 직전 프레임
        # 유지, 첫 구간 전이면 None.
        steps = self.frame_steps
        if self.total_ticks <= 0 or not steps:
            return None
        if loop:
            t = tick % self.total_ticks
        else:
            t = min(max(tick, 0), self.total_ticks - 1)
        # 비정렬 레코드에서는 순서상 마지막이 아니라 시작
        # 틱이 가장 큰 직전 프레임을 고른다(106회차).
        previous = None
        previous_start = -1
        for start, duration, frame in steps:
            if start <= t < start + duration:
                return frame
            if start <= t and start > previous_start:
                previous = frame
                previous_start = start
        return previous


def _parse_animation_table(data, start, sprite_frame_counts):
    # sprite_frame_counts는 스프라이트별 프레임 수 목록이다.
    # 정수 하나로 주면 스프라이트 1개로 본다(기존 호출 호환).
    if isinstance(sprite_frame_counts, int):
        sprite_frame_counts = [sprite_frame_counts]
    if start < 0 or start + 4 > len(data):
        return None
    slot_count = struct.unpack_from("<I", data, start)[0]
    if slot_count == 0 or slot_count > 512:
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
            # 종류 6/8은 원본 24,003건에 없다(87회차).
            # 종류 1/2의 음수 길이·ID·변이도 거부한다
            # (84회차). 현재 종류1 길이 0~150·소리 0~2200,
            # 종류2 길이 3~102·효과 230~1277·변이 0~13이다.
            if r[2] not in (0, 1, 2, 3, 4, 5, 7, 9) or r[0] < 0:
                return None
            # 미사용 필드 종류별 고정값(138회차 9번).
            # 현재 OBS 계열 250개 24,125건 전수다.
            if r[2] in (0, 1, 3, 4, 7) and r[5:] != (9, 9, 9, 9):
                return None
            if r[2] == 2 and (r[7] != 0 or r[8] != 9):
                return None
            if r[2] == 5 and r[5:] != (8, 0, 1, 1):
                return None
            if r[2] == 9 and r[5:] != (0, 0, 9, 9):
                return None
            if r[2] == 0 and (r[1] <= 0 or r[4] < 0):
                return None
            if r[2] == 1 and (r[1] < 0 or r[3] < 0):
                return None
            if r[2] == 2 and (r[1] <= 0 or r[3] <= 0 or r[4] < 0):
                return None
            # 있는 스프라이트의 프레임 범위 초과는 테이블
            # 전체를 버린다. 없는 스프라이트 번호(원본 템플릿
            # 잔재 18건)만 frame_steps에서 제외한다.
            if r[2] == 0 and 0 <= r[3] < len(sprite_frame_counts) \
                    and r[4] >= sprite_frame_counts[r[3]]:
                return None
            # 총 틱 밖에서 시작하는 레코드는 루프에서 영원히
            # 닿지 않는다(75회차). 현재 pak 2,573슬롯 전수 0건.
            if total > 0 and r[0] >= total:
                return None
            # 프레임 구간이 총 틱을 넘으면 루프 경계에서
            # 잘린다(108회차). 소리·효과 레코드는 현재
            # pak에도 총 틱 초과가 있어 제외한다.
            if total > 0 and r[2] == 0 \
                    and r[0] + r[1] > total:
                return None
        # 총 틱 0 슬롯도 레코드를 보존한다. OBS 1092
        # 슬롯 6의 패배 효과(종류 2)가 여기 들어 있다
        # (58회차). Swift 쪽은 아직 총 틱 0 슬롯을 읽지
        # 않지만 슬롯 7의 같은 효과를 쓴다.
        result.append(Animation(total, records,
                                sprite_frame_counts))
    if not any(a.frame_steps for a in result):
        return None
    # 테이블 뒤 쓰레기를 수용하지 않는다(70회차). 원본
    # 꼬리는 0바이트, 34바이트 0 패딩, 또는 162바이트
    # (1087/1089/1191, +32에 8)뿐이다.
    tail = data[pos:]
    if tail:
        if len(tail) == 34 and not any(tail):
            pass
        elif len(tail) == 162 and tail[32] == 8 \
                and not any(tail[:32]) and not any(tail[33:]):
            pass
        else:
            return None
    return result


def parse_animations(data):
    """OBS 파일 바이트에서 애니메이션 슬롯 목록을 꺼낸다.

    첫 스프라이트 뒤 꼬리에서 파싱하고, 실패하면 896바이트
    빈 블록(1097/1251은 다섯 개) 뒤에서 다시 시도한다.
    """
    sprites, tail, empty_blocks, is_obs = \
        _parse_sprites_detail(data)
    if not sprites:
        return []
    sprite_frame_counts = [len(s.frames) for s in sprites]
    # OBS 첫 u32는 빈 블록 포함 스프라이트 수다(90·94회차).
    # 어긋나면 테이블을 찾지 않은 것으로 본다. 현재 pak
    # OBS 계열 250개가 전부 이 대조를 통과한다.
    declared = struct.unpack_from("<I", data, 0)[0] \
        if is_obs and len(data) >= 4 else None
    for blocks in range(9):
        # 건너뛰는 블록이 빈 스프라이트 형태인지 본다
        # (80회차).
        if any(not _is_empty_sprite_block(
                data, tail + i * 896) for i in range(blocks)):
            break
        parsed = _parse_animation_table(
            data, tail + blocks * 896, sprite_frame_counts)
        if parsed is not None:
            if declared is not None and declared != \
                    len(sprites) + empty_blocks + blocks:
                return []
            return parsed
    return []


def write_png(path, width, height, rgba, scale=1):
    """표준 라이브러리만으로 RGBA PNG를 쓴다."""
    assert width > 0 and height > 0, (width, height)
    assert isinstance(scale, int) and scale >= 1, scale
    # scale 상한 없이 거대 RGBA를 할당하지 않는다
    # (81회차). 출력 픽셀 64M 이하로 제한한다.
    assert width * scale <= 20000 and height * scale <= 20000 \
        and width * height * scale * scale <= 64_000_000, \
        (width, height, scale)
    assert len(rgba) == width * height * 4, len(rgba)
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

    # 출력이 입력 원본과 같으면 PNG로 덮지 않는다(67회차).
    # 하드링크 출력도 막는다(90회차).
    from pathlib import Path as _Path
    sys.path.insert(0, str(_Path(__file__).parent))
    from extract_pak import is_same_file as _is_same_file
    if args.output and not args.all_frames:
        assert _Path(args.output).resolve() != \
            _Path(args.input).resolve() \
            and not _is_same_file(args.output, args.input), \
            "출력 경로가 입력 파일과 같음"
    if args.entry:
        data = read_pak_entry(args.input, args.entry)
    else:
        # 단일 파일도 FIFO·크기 상한을 먼저 본다
        # (137회차 13번).
        import stat as _stat
        _info = _Path(args.input).stat()
        assert _stat.S_ISREG(_info.st_mode), \
            f"{args.input}: 정규 파일이 아님"
        assert _info.st_size <= 64_000_000, \
            f"{args.input}: 파일 과대 {_info.st_size}바이트"
        data = _Path(args.input).read_bytes()
    sprites, tail = parse_sprites(data)
    # 정보 출력 모드에서도 잘못된 옵션을 무시하지 않는다
    # (104회차).
    assert args.scale >= 1, f"--scale {args.scale}"
    assert 0 <= args.sprite < len(sprites), \
        f"--sprite {args.sprite} (스프라이트 {len(sprites)}개)"
    # --info·--animations·--all-frames는 단일 프레임
    # 번호를 쓰지 않으므로 검사하지 않는다(139회차 16번).
    if not (args.info or args.animations or args.all_frames):
        assert 0 <= args.frame < len(
            sprites[args.sprite].frames), \
            f"--frame {args.frame}"
    if args.info or args.animations:
        assert not args.output, \
            "--info/--animations와 --output 동시 사용 불가"
        assert not args.all_frames, \
            "--info/--animations와 --all-frames 동시 사용 불가"

    if args.animations:
        animations = parse_animations(data)
        # OBS 컨테이너인데 애니메이션이 없으면 손상으로
        # 보고 실패한다. 애니메이션 없는 SPR은 정상이다
        # (98회차).
        _sprites, _tail, _empty, is_obs = \
            _parse_sprites_detail(data)
        assert animations or not is_obs, \
            "OBS 애니메이션 테이블 파싱 실패"
        print(f"애니메이션 슬롯 {len(animations)}개")
        for i, anim in enumerate(animations):
            # 스프라이트 번호를 버리지 않는다(133회차).
            frames = [(sprite, f) for _, _, sprite, f
                      in anim.sprite_steps]
            events = [(r[0], r[1], r[2], r[3]) for r in anim.records
                      if r[2] != 0]
            print(f"  {i}: 총 {anim.total_ticks}틱 "
                  f"(스프라이트,프레임) {frames}"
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
        # 전부 디코딩한 뒤에만 쓴다. 뒤 프레임 실패로 앞
        # PNG만 남는 부분 결과를 만들지 않는다(67회차).
        decoded = [(frame, decode_frame(frame, sprite.palette))
                   for frame in sprite.frames]
        from pathlib import Path as _Path
        for fi in range(len(decoded)):
            frame_out = _Path(outdir) / f"frame_{fi:03d}.png"
            assert frame_out.resolve() \
                != _Path(args.input).resolve() \
                and not _is_same_file(frame_out, args.input), \
                "출력 경로가 입력 파일과 같음"
            # 기존 PNG를 조용히 덮지 않는다(102회차).
            assert not frame_out.exists(), \
                f"기존 파일이 있어 덮지 않음: {frame_out}"
        os.makedirs(outdir, exist_ok=True)
        for fi, (frame, rgba) in enumerate(decoded):
            write_png(os.path.join(outdir, f"frame_{fi:03d}.png"),
                      frame.width, frame.height, rgba, args.scale)
        print(f"{len(sprite.frames)}개 프레임을 {outdir}에 저장")
    else:
        assert 0 <= args.frame < len(sprite.frames), \
            f"--frame {args.frame} (프레임 {len(sprite.frames)}개)"
        frame = sprite.frames[args.frame]
        rgba = decode_frame(frame, sprite.palette)
        output = args.output or "sprite.png"
        # 기존 PNG를 경고 없이 덮지 않는다(123회차).
        assert not _Path(output).exists() \
            and not _Path(output).is_symlink(), \
            f"기존 파일이 있어 덮지 않음: {output}"
        write_png(output, frame.width, frame.height, rgba, args.scale)
        print(f"{output}: {frame.width}x{frame.height} "
              f"앵커=({frame.anchor_x},{frame.anchor_y})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
