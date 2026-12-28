#!/usr/bin/env python3
"""커스텀 BGM 07·08번 배정과 pak 정체성 검사.

CI(pak 없음)에서는 소스 마커만 보고, 로컬에
dice.pak이 있으면 항목 정체성까지 본다.
"""
import hashlib
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))

from add_bgm_custom import EXPECTED, add_custom_bgm  # noqa: E402
from pack_dice import (read_4lpk, validate_mp3,  # noqa: E402
                       validate_required_items)


def expect_error(fn, label):
    try:
        fn()
    except (AssertionError, ValueError):
        return
    raise AssertionError(f"오류가 나야 함: {label}")


def main():
    sound = (REPO / "SoundManager.swift").read_text(
        encoding="utf-8")
    # 메뉴 07, 셋업 00, 보드 08·01·02·03 랜덤 고정,
    # 구 pak은 메뉴 03 폴백·보드 후보에서 08 제외.
    menu = sound.split("func playMenuBGM()")[1] \
        .split("func playSetupBGM()")[0]
    assert '"MIDI/07.mid"' in menu
    assert '"MIDI/03.mid"' in menu
    board = sound.split("func playSetupBGM()")[1] \
        .split("func playBattleBGM")[0]
    assert '"MIDI/00.mid"' in board
    for track in ("08", "01", "02", "03"):
        assert f'"MIDI/{track}.mid"' in board
    assert '"MIDI/07.mid"' not in board
    assert "randomElement()" in board
    # 전투 뒤에는 다시 고르지 않고 같은 곡으로 복귀.
    after = board.split("func playBoardBGMAfterBattle()")[1]
    assert "playBoardBGM()" in after
    assert "randomElement" not in after
    assert "chooseBoardBGM" not in after
    # 전투·승리·패배 원본 규칙 유지.
    assert 'entry: "MIDI/04.mid", fallback: "MIDI/03.mid"' in sound  # 235회차 폴백
    assert 'entry: "MIDI/05.mid", fallback: "MIDI/03.mid"' in sound
    assert 'entry: "MIDI/06.mid", fallback: "MIDI/03.mid"' in sound
    # 반복: 07 머리 무음 0.64초, 08 처음부터, 둘 다 페이드.
    assert '"MIDI/07.mid": 0.64' in sound
    assert '"MIDI/08.mid": 0' in sound
    assert sound.count('"MIDI/07.mid"') >= 4
    assert sound.count('"MIDI/08.mid"') >= 4  # 235회차 폴백 헬퍼로 호출 통합

    # 전환 시점: 오프라인 셋업(엔진 없음·이어하기 아님·
    # 방 아님)에서는 셋업곡 00, startGame에서 보드곡
    # 랜덤 선택, 방 게임 시작에서도 새로 선택.
    app = (REPO / "FourLeafApp.swift").read_text(
        encoding="utf-8")
    assert "engine == nil, resumeSlot == nil" in app
    assert "!isRoomGame" in app
    assert "store.audio.playSetupBGM()" in app
    start = app.split("private func startGame(")[1] \
        .split("private func apply(")[0]
    assert "store.audio.playBoardBGMForNewGame()" in start
    room = app.split("private func startRoomGame(")[1] \
        .split("private func load(")[0]
    assert "store.audio.playBoardBGMForNewGame()" in room

    rules = (REPO / "RULES.md").read_text(encoding="utf-8")
    assert "커스텀 BGM(2026-12-27" in rules
    assert "mean -16.1dB" in rules
    assert "게임 시작" in rules and "셋업" in rules
    assert "랜덤" in rules and "골인" in rules

    # 맞바꾸기·다른 곡 거부(합성 입력).
    expect_error(
        lambda: add_custom_bgm({}, b"old", b"old"),
        "잘못된 MP3 거부")

    pak = REPO.parent / "dice.pak"
    if not pak.exists():
        print("test_bgm_custom: pak 없음, 소스 검사만 통과")
        return 0
    items = read_4lpk(pak)
    for entry, (size, md5) in EXPECTED.items():
        data = items.get(entry)
        assert data is not None, f"필수 BGM 누락: {entry}"
        assert len(data) == size
        assert hashlib.md5(data).hexdigest() == md5
        validate_mp3(data, entry)
    # 원본 7곡도 그대로 있다.
    for track in range(7):
        assert f"MIDI/{track:02d}.mp3" in items
    # 07·08 맞바꾸면 정체성 검증에서 걸린다.
    swapped = dict(items)
    swapped["MIDI/07.mp3"], swapped["MIDI/08.mp3"] = \
        items["MIDI/08.mp3"], items["MIDI/07.mp3"]
    expect_error(
        lambda: validate_required_items(swapped),
        "07/08 맞바꾸기 거부")
    validate_required_items(items)
    print(f"test_bgm_custom: 통과 ({len(items)} entries)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
