#!/usr/bin/env python3
"""끊김을 손본 전투곡 MIDI/04.mp3를 dice.pak에 넣는다.

원본 extracted/4LEAF/Dice/MIDI/04.mp3는 약 40.81초
구간에 끊김이 있어, 현재 pak의 04.mp3는 원본 음색을
유지해 손본 수정본이다(178회차 13번). 재포장 순서에
이 단계가 없으면 원본 수집본으로 되돌아간다. 수정본
MP3 파일을 인자로 받아 구조를 검증한 뒤 MIDI/04.mp3
항목만 교체한다. 다른 곡은 건드리지 않는다.

사용법:
  add_bgm04.py --pak dice.pak --mp3 <수정본 04.mp3> \\
      --out dice.pak [--force]
"""
import argparse
import hashlib
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from pack_dice import (assert_out_path_available,  # noqa: E402
                       is_same_file, pack, read_4lpk,
                       validate_mp3)

ENTRY = "MIDI/04.mp3"


def replace_bgm04(items, data):
    """검증한 수정본으로 MIDI/04.mp3를 교체한다."""
    validate_mp3(data, ENTRY)
    assert ENTRY in items, f"{ENTRY} 항목이 pak에 없음"
    before = items[ENTRY]
    items[ENTRY] = data
    return before


def main():
    parser = argparse.ArgumentParser(
        description="수정된 전투곡 04.mp3를 dice.pak에 넣는다")
    parser.add_argument("--pak", required=True)
    parser.add_argument("--mp3", required=True,
                        help="끊김을 손본 04.mp3 수정본 경로")
    parser.add_argument("--out", required=True)
    parser.add_argument("--force", action="store_true",
                        help="기존 출력 파일을 교체한다")
    args = parser.parse_args()
    assert_out_path_available(args.out, [args.pak], args.force)
    assert Path(args.out).resolve() != Path(args.mp3).resolve() \
        and not is_same_file(args.out, args.mp3), \
        "출력 pak이 입력 MP3와 같음"
    data = Path(args.mp3).read_bytes()
    items = read_4lpk(Path(args.pak))
    before = replace_bgm04(items, data)
    if before == data:
        print(f"{ENTRY}: 이미 같은 수정본이다 "
              f"({len(data)} bytes)")
    items = dict(sorted(items.items()))
    total = pack(items, Path(args.out))
    assert read_4lpk(Path(args.out)) == items
    digest = hashlib.md5(Path(args.out).read_bytes()).hexdigest()
    print(f"{args.out}: {len(items)} entries, {total} bytes, "
          f"md5 {digest}")
    print(f"{ENTRY}: {len(before)} -> {len(data)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
