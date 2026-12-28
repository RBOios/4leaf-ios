#!/usr/bin/env python3
"""225~236회차 BGM/사운드 갈래 정적 검증.

234회차 보드곡 선택·캐시 상한, 235회차 BGM 폴백,
236회차 반복 페이드 경계를 본다. dice.pak 없이 돈다.
"""
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent


def section(src, start, end):
    return src.split(start, 1)[1].split(end, 1)[0]


def main():
    sound = (REPO / "SoundManager.swift").read_text(
        encoding="utf-8")

    # 234-4 pak 교체 시 이전 보드곡 선택을 버린다
    archive = section(
        sound, "func setArchive", "// 무음 스위치에서도")
    assert "boardBGMEntry = nil" in archive
    assert "234회차" in archive

    # 234-5 BGM 캐시 개수 상한이 현재 9곡을 담는다
    assert "bgmCacheOrder.count > 9" in sound
    assert "bgmCacheOrder.count > 8" not in sound

    # 235-4 셋업·전투·승리·패배도 03번 폴백을 탄다
    for func, entry in (
            ("func playSetupBGM()", "MIDI/00.mid"),
            ("func playBattleBGM()", "MIDI/04.mid"),
            ("func playWinBGM()", "MIDI/05.mid"),
            ("func playLoseBGM()", "MIDI/06.mid")):
        body = section(sound, func, "\n    }")
        assert "playBGMWithFallback(" in body, func
        assert f'entry: "{entry}"' in body, func
        assert 'fallback: "MIDI/03.mid"' in body, func
    # 폴백 곡까지 없으면 이전 곡을 멈추고 래치하지 않는다
    helper = section(
        sound, "private func playBGMWithFallback",
        "// 커스텀 곡이 없는 구 pak")
    assert "archiveHasBGM(entry)" in helper
    assert "archiveHasBGM(fallback)" in helper
    assert "stopBGM()" in helper
    assert "currentBGM = nil" in helper
    assert "failedBGMEntries" not in helper
    # 메뉴·보드도 같은 폴백 경로를 쓴다
    assert "playBGMWithFallback(entry: entry" in sound
    board = section(
        sound, "private func playBoardEntry",
        "private func chooseBoardBGM")
    assert "playBGMWithFallback(" in board

    # BGM 배정 규칙 유지: 메뉴 07·셋업 00·보드
    # 08/01/02/03 랜덤 유지·전투 04·승리 05·패배 06
    menu = section(sound, "func playMenuBGM()", "\n    }")
    assert '"MIDI/07.mid"' in menu
    candidates = section(
        sound, "private func chooseBoardBGM",
        "// 새 게임 시작")
    for entry in ("08", "01", "02", "03"):
        assert f'"MIDI/{entry}.mid"' in candidates
    assert "boardBGMEntry = chooseBoardBGM()" in sound
    after = section(
        sound, "func playBoardBGMAfterBattle()", "\n    }")
    assert "playBoardBGM()" in after
    assert "chooseBoardBGM" not in after

    # 236-3 경계 0.8초 안 이어재생도 바로 페이드아웃
    fade = section(
        sound, "private func scheduleBGMFadeOut",
        "// 반복 시작점이 있는 곡")
    assert "player.currentTime < end - 0.4" not in fade
    assert "if player.currentTime >= fadeStart" in fade
    assert "let remainingToEnd = end - player.currentTime" in fade
    assert "player.setVolume(0, fadeDuration: fadeDuration)" in fade
    # 예약 콜백도 남은 시간으로 페이드 길이를 제한한다
    assert "min(0.8, remainingToEnd)" in fade
    assert "current.setVolume(0, fadeDuration: 0.8)" not in fade
    # 패배곡 트림 지점·02 제외 구분은 유지한다
    assert 'case "MIDI/06.mid":' in fade
    assert "end = 65.83" in fade
    assert '"MIDI/02.mid"' not in fade

    print("test_audit_225_236_sound: ok")


if __name__ == "__main__":
    main()
