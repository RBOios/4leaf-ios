#!/usr/bin/env python3
"""검수 249회차 5건 + 사용자 요청 3건 회귀 검사.

pak 없이 통과해야 한다. 마커 존재만이 아니라 같은
문자열이 이미 있던 건은 개수로 고정한다.
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = (ROOT / "FourLeafApp.swift").read_text(encoding="utf-8")
ENGINE = (ROOT / "GameEngine.swift").read_text(encoding="utf-8")
BUILD = (ROOT / ".github/workflows/build.yml").read_text(
    encoding="utf-8")
ADD_ZERO = (ROOT / "python/add_zero.py").read_text(
    encoding="utf-8")
PACK = (ROOT / "python/pack_dice.py").read_text(
    encoding="utf-8")

CHECKS = [
    # 249-1 제로 방향 저장/복원
    ("249-1", ENGINE, "zeroLastHorizontalIsLeft"),
    ("249-1b", APP, "snapshot.zeroLastHorizontalIsLeft ="),
    ("249-1c", APP, "validatedZeroFacing("),
    # 249-2 ROLL·턴 배너 간격
    ("249-2", APP, "rollBannerFrameInterval"),
    ("249-2b", APP, "frameInterval: rollBannerFrameInterval"),
    ("249-2c", APP, "animated: canRoll && !reduceMotion"),
    # 249-4 시트 자동 잠금
    ("249-4", APP, "&& !showingCards && !showingAbilities"),
    ("249-4b", APP, ".onChange(of: showingCards)"),
    ("249-4c", APP, ".onChange(of: showingAbilities)"),
    ("249-4d", APP, ".onChange(of: showingSettings)"),
    # 249-5 staging 백업 제외
    ("249-5", APP, "Self.excludeFromBackup(staged)"),
    # 사용자 요청: 결과 표 글씨 칸 정렬
    ("result-name", APP, ".offset(x: -164,"),
    ("result-complete", APP, ".offset(x: -13, y: rowY - 83)"),
    ("result-gp", APP, ".offset(x: 92, y: rowY - 83)"),
    ("result-winrate", APP, ".offset(x: 202, y: rowY - 83)"),
    ("result-total", APP, "resultRowCount"),
    ("result-overlay-frame", APP, "height: 533 * overlayScale"),
    # 사용자 요청: 제로 dash 출발 한 번/도착 반복
    ("dash-arrival", APP, "dashArrival"),
    ("dash-tick", APP,
     "dashTick = 4 + Int(max(0, dashProgress) * 6) % 6"),
    ("dash-arrival-elapsed", APP, "let arrivalElapsed = max("),
    # 사용자 요청: 제로 승리 소리 319
    ("win-sound-app", APP, "store.audio.playSoundID(319)"),
    ("win-sound-tool", ADD_ZERO, "WIN_SOUND_ID = 319"),
    ("win-sound-tick", ADD_ZERO, "WIN_SOUND_TICK = 20"),
    ("win-sound-pack", PACK, '"SND/319.snd": (59380, 0x028BB57E)'),
    ("ci", BUILD, "python/test_audit_249_app.py"),
]

failed = []
for name, text, marker in CHECKS:
    if marker not in text:
        failed.append(f"{name}: 마커 없음 {marker!r}")

# 249-3: 런처 설정 시트까지 detent가 4곳이어야 한다.
count = APP.count("presentationDetents([.medium, .large])")
if count != 4:
    failed.append(f"249-3: presentationDetents {count}곳 != 4")
count = APP.count("presentationDragIndicator(.visible)")
if count != 4:
    failed.append(f"249-3: dragIndicator {count}곳 != 4")

# 249-1: 이어하기 초기화가 사라져 초기화는 새 게임·방
# 게임 2곳만 남아야 한다.
count = APP.count("pawnLastHorizontalIsLeft = [:]")
if count != 2:
    failed.append(f"249-1: 방향 초기화 {count}곳 != 2")

# EXIT 한 번 나가기 회귀: 오버레이와 가드가 그대로다.
for marker in ("width: 124 * phoneUIScale",
               "height: 72 * phoneUIScale",
               "requestExit()",
               "allowsHitTesting(false)"):
    if marker not in APP:
        failed.append(f"EXIT 회귀: 마커 없음 {marker!r}")

if failed:
    print("FAIL")
    for line in failed:
        print(" -", line)
    sys.exit(1)
print(f"OK (249 마커 {len(CHECKS)}건 + 개수/EXIT 검사)")
