#!/usr/bin/env python3
"""체스맨 앵커 배치와 OBS 애니메이션 선택 검증.

FourLeafApp.swift의 말 배치(발밑 원점=타일 중심, 같은 칸
중심 기준 오프셋, 이동 중 경로 중심)와 프레임 선택(대기/이동
슬롯, 루프/클램프, 방향)을 수치 모델로 미러링해 확인한다.
sprite_decode.parse_animations는 합성 꼬리로 검증한다.
게임 데이터는 포함하지 않는다.
"""
import struct
import sys
import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sprite_decode import (Animation, _parse_animation_table,
                           parse_animations, parse_sprites,
                           read_pak_entry)


def record(start, duration, kind, param, frame):
    return struct.pack("<9h", start, duration, kind, param, frame,
                       9, 9, 9, 9)


def synthetic_tail():
    # 슬롯 3개: 대기(프레임 0,1,2 각 3틱 + 이벤트),
    # 빈 슬롯, 공격(프레임 5,6).
    out = struct.pack("<I", 3)
    out += struct.pack("<iI", 9, 4)
    out += record(0, 3, 0, 0, 0)
    out += record(0, 1, 4, 1, 9)
    out += record(3, 3, 0, 0, 1)
    out += record(6, 3, 0, 0, 2)
    out += struct.pack("<iI", -1, 0)
    out += struct.pack("<iI", 6, 2)
    out += record(0, 3, 0, 0, 5)
    out += record(3, 3, 0, 0, 6)
    out += bytes(34)
    return out


def test_parse():
    anims = _parse_animation_table(synthetic_tail(), 0, 10)
    assert anims is not None and len(anims) == 3
    assert anims[0].frame_steps == [(0, 3, 0), (3, 3, 1), (6, 3, 2)]
    assert anims[1].total_ticks == -1 and anims[1].frame_steps == []
    assert anims[2].frame_steps == [(0, 3, 5), (3, 3, 6)]
    # 프레임 번호가 범위를 벗어나면 테이블 전체를 버린다.
    assert _parse_animation_table(synthetic_tail(), 0, 3) is None
    # 슬롯 수 0이면 테이블이 아니다.
    assert _parse_animation_table(struct.pack("<I", 0), 0, 10) is None


def test_frame_at():
    idle = Animation(9, [(0, 3, 0, 0, 0, 9, 9, 9, 9),
                         (3, 3, 0, 0, 1, 9, 9, 9, 9),
                         (6, 3, 0, 0, 2, 9, 9, 9, 9)])
    assert [idle.frame_at(t) for t in range(9)] == \
        [0, 0, 0, 1, 1, 1, 2, 2, 2]
    assert idle.frame_at(9) == 0          # 루프
    assert idle.frame_at(100, loop=False) == 2   # 클램프
    assert idle.frame_at(-5, loop=False) == 0
    empty = Animation(-1, [])
    assert empty.frame_at(0) is None


def pawn_rect(foot, width, height, anchor_x, anchor_y, stretch=1.0):
    """Swift 배치식 미러: 고정 배율 1.15, 앵커도 같은 배율.

    프레임 높이를 고정 표시 높이로 맞추면 프레임마다 배율이
    바뀌어 깜빡이므로 원본 크기 기준 고정 배율을 쓴다.
    """
    disp_h = height * 1.15 * stretch
    disp_w = width * 1.15 / stretch
    scale_x = disp_w / max(1, width)
    scale_y = disp_h / max(1, height)
    return (foot[0] + anchor_x * scale_x,
            foot[1] + anchor_y * scale_y, disp_w, disp_h)


def test_anchor_origin():
    # 실측 샘플(너비, 높이, 앵커X, 앵커Y). 발밑 원점은
    # 프레임 안에서 (-앵커X, -앵커Y) 지점이다.
    samples = [
        (67, 99, -33, -78),    # 흑태자 프레임 0
        (69, 93, -29, -81),    # 흑태자 대기 앞
        (35, 73, -15, -64),    # 1025 프레임 0
        (34, 78, -18, -67),    # 1025 대기 앞
        (45, 76, -25, -69),    # 1030 프레임 0
        (26, 71, -11, -59),    # 1040 프레임 0
        (36, 76, -17, -66),    # 1199 프레임 0
        (145, 97, -72, -48),   # 타일
    ]
    foot = (320.0, 240.0)  # 타일 중심
    for width, height, ax, ay in samples:
        for stretch in (1.0, 1.08):
            x, y, w, h = pawn_rect(foot, width, height, ax, ay,
                                   stretch)
            origin = (x + (-ax) * (w / width),
                      y + (-ay) * (h / height))
            assert abs(origin[0] - foot[0]) < 1e-9, (samples, origin)
            assert abs(origin[1] - foot[1]) < 1e-9, (samples, origin)


def cell_offsets(count):
    """Swift cellOffset 미러. 중심 기준 대칭 배치."""
    if count <= 1:
        return [(0.0, 0.0)] * count
    columns = min(count, 4)
    rows = (count + columns - 1) // columns
    result = []
    for index in range(count):
        row, column = divmod(index, columns)
        in_row = min(columns, count - row * columns)
        result.append(((column - (in_row - 1) / 2) * 34,
                       (row - (rows - 1) / 2) * 20))
    return result


def test_cell_offsets():
    assert cell_offsets(1) == [(0.0, 0.0)]       # 혼자면 중심
    assert cell_offsets(2) == [(-17.0, 0.0), (17.0, 0.0)]
    assert cell_offsets(3) == [(-34.0, 0.0), (0.0, 0.0), (34.0, 0.0)]
    for count in range(1, 9):
        offsets = cell_offsets(count)
        # 행별 가로 합이 0이라 무게중심이 타일 중심에 남는다.
        rows = {}
        for x, y in offsets:
            rows.setdefault(y, []).append(x)
        for xs in rows.values():
            assert abs(sum(xs)) < 1e-9
        assert len(set(offsets)) == count        # 서로 겹치지 않음


def facing(dx, dy):
    """Swift facing(dx:dy:) 미러(방향값 없을 때 추정)."""
    if abs(dx) > abs(dy):
        return 3 if dx >= 0 else 1
    if dy < 0:
        return 4 if dx > 0 else 0
    return 5 if dx < 0 else 2


def test_facing():
    # 옆으로 이동하면 옆을 보고 걷는다. 1 옆 왼쪽,
    # 3 옆 오른쪽 거울상. 곧장 위/아래만 뒤/앞이다.
    assert facing(104, 40.5) == 3     # 아래-오른쪽: 옆 오른쪽
    assert facing(-104, 40.5) == 1    # 아래-왼쪽: 옆 왼쪽
    assert facing(104, -40.5) == 3    # 위-오른쪽: 옆 오른쪽
    assert facing(-104, -40.5) == 1   # 위-왼쪽: 옆 왼쪽
    assert facing(208, 0) == 3      # 오른쪽: 옆 거울상
    assert facing(-208, 0) == 1     # 왼쪽: 옆
    assert facing(0, 81) == 2       # 아래: 앞
    assert facing(0, -81) == 0      # 위: 뒤


def test_dice_obs_original():
    """원본 주사위 OBS 1171/1223 구조 검증.

    6면체 1171은 스프라이트 4개, 삼각 4면체 1223은
    3개다. 평면 눈은 스프라이트0 앞 프레임, 슬롯 12
    굴리기는 다른 스프라이트 프레임 + 소리 이벤트
    2125, 슬롯 20은 스프라이트0 회전 프레임이다.
    """
    here = os.path.dirname(os.path.abspath(__file__))
    candidates = [
        os.path.join(here, "..", "extracted/4LEAF/Dice"),
        os.path.join(here, "..", "..", "extracted/4LEAF/Dice"),
    ]
    base = next((c for c in candidates if os.path.isdir(c)), None)
    if base is None:
        return
    for object_id, sprite_count, faces in (
            (1171, 4, 6), (1223, 3, 4)):
        data = read_pak_entry(
            os.path.join(base, "OBS.pak"), f"{object_id}.obs")
        sprites, _ = parse_sprites(data)
        assert len(sprites) == sprite_count, object_id
        assert len(sprites[0].frames) >= faces
        anims = parse_animations(data)
        assert len(anims) > 20, object_id
        roll = anims[12]
        assert roll.sprite_steps, object_id
        assert all(step[2] != 0 for step in roll.sprite_steps)
        sounds = [r for r in roll.records if r[2] == 1]
        assert sounds and sounds[0][3] == 2125, sounds
        spin = anims[20]
        assert spin.sprite_steps
        assert all(step[2] == 0 for step in spin.sprite_steps)


if __name__ == "__main__":
    test_parse()
    test_frame_at()
    test_anchor_origin()
    test_cell_offsets()
    test_facing()
    test_dice_obs_original()
    print("test_animation_anchor: 전부 통과")
