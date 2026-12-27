#!/usr/bin/env python3
"""사용자 커스텀 BGM 07·08번을 dice.pak에 넣는다.

2026-12-27 사용자 제공 두 곡이다. 원본 00~06번은
건드리지 않는다.

- MIDI/07.mp3: 0019.mp3(앱 실행·타이틀/메뉴).
  원본 mean -18.0dB·피크 -0.4dB를 +2.5dB+리미터로
  mean -16.1dB·피크 -0.9dB로 맞춘 수정본.
- MIDI/08.mp3: 0046.mp3(맵/보드).
  원본 mean -16.0dB·피크 0.0dB를 +0.5dB+리미터로
  mean -16.1dB·피크 -1.2dB로 맞춘 수정본.

둘 다 48kHz 모노 64kbps다. 볼륨을 맞춘 MP3 두 개를
인자로 받아 구조와 정체성을 검증한 뒤 항목을 넣는다.
수정본을 새로 만들면 이 값과 pack_dice 정체성 표,
RULES.md를 함께 갱신해야 한다.

사용법:
  add_bgm_custom.py --pak dice.pak --title 07.mp3 \\
      --map 08.mp3 --out dice.pak [--force]
"""
import argparse
import hashlib
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from pack_dice import (assert_out_path_available,  # noqa: E402
                       is_same_file, pack, read_4lpk,
                       validate_mp3,
                       validate_required_items)

EXPECTED = {
    "MIDI/07.mp3": (
        1_093_101, "c5b36356253e8ccad7abd12e61e8c571"),
    "MIDI/08.mp3": (
        1_218_861, "488f33e8a9efa6599fa54fbcfe17eda4"),
}


def add_custom_bgm(items, title_data, map_data):
    """검증한 커스텀 두 곡을 넣고 이전 값을 돌려준다."""
    data_by_entry = {
        "MIDI/07.mp3": title_data,
        "MIDI/08.mp3": map_data,
    }
    before = {}
    for entry, data in data_by_entry.items():
        validate_mp3(data, entry)
        size, md5 = EXPECTED[entry]
        assert len(data) == size and \
            hashlib.md5(data).hexdigest() == md5, \
            (f"{entry} 커스텀 수정본 정체성 불일치: "
             f"{len(data)}바이트 "
             f"MD5 {hashlib.md5(data).hexdigest()} "
             f"(기대 {size}바이트 {md5})")
        before[entry] = items.get(entry)
        items[entry] = data
    return before


def main():
    parser = argparse.ArgumentParser(
        description="커스텀 BGM 07·08번을 dice.pak에 넣는다")
    parser.add_argument("--pak", required=True)
    parser.add_argument("--title", required=True,
                        help="볼륨 맞춘 07.mp3(타이틀/메뉴) 경로")
    parser.add_argument("--map", required=True,
                        help="볼륨 맞춘 08.mp3(맵/보드) 경로")
    parser.add_argument("--out", required=True)
    parser.add_argument("--force", action="store_true",
                        help="기존 출력 파일을 교체한다")
    args = parser.parse_args()
    assert_out_path_available(args.out, [args.pak], args.force)
    for source in (args.title, args.map):
        assert Path(args.out).resolve() != \
            Path(source).resolve() \
            and not is_same_file(args.out, source), \
            "출력 pak이 입력 MP3와 같음"
    title_data = Path(args.title).read_bytes()
    map_data = Path(args.map).read_bytes()
    items = read_4lpk(Path(args.pak))
    before = add_custom_bgm(items, title_data, map_data)
    for entry, old in before.items():
        if old == items[entry]:
            print(f"{entry}: 이미 같은 수정본이다 "
                  f"({len(items[entry])} bytes)")
    items = dict(sorted(items.items()))
    # 무효 입력 pak을 성공으로 출력하지 않는다.
    validate_required_items(items)
    total = pack(items, Path(args.out))
    assert read_4lpk(Path(args.out)) == items
    digest = hashlib.md5(Path(args.out).read_bytes()).hexdigest()
    print(f"{args.out}: {len(items)} entries, {total} bytes, "
          f"md5 {digest}")
    for entry, old in before.items():
        old_size = len(old) if old is not None else 0
        print(f"{entry}: {old_size} -> "
              f"{len(items[entry])} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
