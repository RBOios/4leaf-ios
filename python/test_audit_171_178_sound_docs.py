#!/usr/bin/env python3
"""171~178회차 SoundManager·문서·설정 영역 정적 검증.

dice.pak 없이 돈다(CI 포함). ios-port 사본은 로컬에 있을 때만
대조한다.
"""
import re
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
IOS = REPO.parent / "ios-port"


def read(name):
    return (REPO / name).read_text(encoding="utf-8")


def main():
    sound = read("SoundManager.swift")
    # 177-12 effect2만 켠 곡도 wet 버퍼·꼬리 판정에 센다
    assert "$0.reverb > 0 || $0.effect2 > 0" in sound
    # 177-13 소스테누토는 꺼짐→켜짐 전이에서만 캡처
    assert "let wasSostenuto" in sound
    assert "!wasSostenuto" in sound
    assert "else if !channels[channel].sostenuto" in sound
    # 177-14 같은 틱 하이햇 초크는 순서까지 본다
    assert "note.startOrder" in sound
    assert "closer.tick < rawNotes[index].endTick" in sound
    assert "$0 > rawNotes[index].startTick" not in sound
    # 178-9 드럼 effect1·generalPurpose
    assert "control.effect1 * 0.5" in sound
    assert sound.count("(0.7 + 0.6 * control.generalPurpose)") >= 2
    # 178-10 드럼 디케이는 프레임마다 현재 컨트롤
    assert "let decay = kitDecay * control.releaseScale" in sound
    assert "drumDecay" not in sound
    assert "endControl" not in sound

    dice = read("DICE_DATA.md")
    ui = read("UI_RESOURCES.md")
    sprite = read("SPRITE_DATA.md")
    # 171-9 맵 타일 거리 수치
    for doc in (dice, ui, sprite):
        assert "216px" not in doc
        assert "208px" in doc
    assert "81px" in dice and "112px" in dice
    assert "96px 또는 약 118px" not in dice
    # 171-10 윗면 꼭짓점·앞쪽 거리
    assert "(144,40.5)" in sprite and "앞쪽 33px" in sprite
    assert "앞쪽 24px" not in sprite
    # 171-21 로비 배경 서술(문서 오류 정정)
    assert "맵 목록 헤더 |" not in ui.split("D1Lobby.gif")[1][:200]
    assert "DiceTheme.deep" in ui
    assert "D1WaitRoom.gif`를 더 진하게" not in ui
    # 173-10·178-13 재현 순서 add_cyrano + 04.mp3 수정본
    assert "add_cyrano.py" in dice
    assert "4leaf-battle-04-original-fixed.mp3" in dice
    assert "0036e87ae5f0166aa423f3e497206d4b" in dice
    assert "1,883,368" in dice and "627,693" in dice
    # 174-13 README 도구 목록
    assert "add_cyrano.py" in read("README.md")
    # 174-15·176-9 초상·자원 개수
    assert "507·509·510·512" in ui and "101종" in ui
    assert "CHR 123개" in dice and "ABL 37개" in dice
    assert "CardData 101종" in dice and "CHM2X 101종" in dice
    assert "252개(OBS 173" in dice and "17개다" in dice

    # 173-9 문서 사본 동기화(로컬 전용)
    if IOS.is_dir():
        for name in ("RULES.md", "DICE_DATA.md",
                     "UI_RESOURCES.md", "SPRITE_DATA.md"):
            assert (IOS / name).read_bytes() == \
                (REPO / name).read_bytes(), name

    # 173-12 .gitignore
    ignore = read(".gitignore")
    for pat in ("__pycache__/", "*.pyc", "custom/", "preview.png"):
        assert pat in ignore, pat

    # 173-13·178-11 워크플로
    wf = read(".github/workflows/build.yml")
    assert "macos-26-intel" in wf and "2.49.1" in wf
    assert "test_audit_171_178_sound_docs.py" in wf
    assert "permissions:" in wf and "contents: read" in wf
    assert "shasum -a 256 -c" in wf
    # #189: 바이너리만 복사하면 SettingPresets를 못 찾아 PRODUCT_NAME이
    # 비어 ".app" 중복 출력으로 실패한다. 풀린 자리에서 실행해야 한다.
    assert "./xcodegen/bin/xcodegen generate" in wf
    assert "cp xcodegen/bin/xcodegen /usr/local/bin" not in wf
    assert "PRODUCT_NAME: FourLeaf" in read("project.yml")
    assert re.search(r"85a9fc41[0-9a-f]{56}", wf)
    uses = re.findall(r"uses:\s*(\S+)", wf)
    assert uses and all(
        re.search(r"@[0-9a-f]{40}$", u) for u in uses), uses
    try:
        import yaml
        yaml.safe_load(wf)
    except ImportError:
        pass
    print("test_audit_171_178_sound_docs: ok")


if __name__ == "__main__":
    main()
