#!/usr/bin/env python3
"""검수 237~248회차 41건 적용 회귀 검사 (pak 없이 통과해야 한다)."""
import pathlib
import plistlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = (ROOT / "FourLeafApp.swift").read_text(encoding="utf-8")
ENGINE = (ROOT / "GameEngine.swift").read_text(encoding="utf-8")
SOUND = (ROOT / "SoundManager.swift").read_text(encoding="utf-8")
BUILD = (ROOT / ".github/workflows/build.yml").read_text(encoding="utf-8")
PROJECT = (ROOT / "project.yml").read_text(encoding="utf-8")
INFO = plistlib.loads((ROOT / "Info.plist").read_bytes())

CHECKS = [
    # 237 제로 방향 / CI
    ("237-1", APP, "recordWalkedHorizontalDirection"),
    ("237-3", APP, "transferPawnLastHorizontalAfterJoin"),
    ("237-4", BUILD, "python/test_audit_122_133_app.py"),
    # 238 이어하기 스냅샷 밖 상태
    ("238-1", ENGINE, "boardBGMEntry"),
    ("238-1b", SOUND, "restoreBoardBGMEntry"),
    ("238-2", ENGINE, "avatarIndices"),
    ("238-3", APP, "inactiveSince"),
    # 239 자동 잠금 / 테스트 마커
    ("239-1", APP, "shouldDisableIdleTimer"),
    # 240 예약 작업 세대 / 헤드폰 래치
    ("240-1", SOUND, "routePausedAudio"),
    ("240-1b", SOUND, "cancelQueuedCues()"),
    ("240-2", APP, "announcedTurnKey"),
    # 241 pak 저장·백업·안내
    ("241-1", APP, "dice.pak.staging-"),
    ("241-2", APP, "isExcludedFromBackup"),
    ("241-3", APP, "pakCopyWarning"),
    ("241-4", APP, "cachedCopyNotice"),
    # 242 TimelineView / 저전력 / 캐시
    ("242-1", APP, "cardHandEntrySettled"),
    ("242-3", APP, "powerConstrained"),
    ("242-3b", APP, "isLowPowerModeEnabled"),
    ("242-3c", APP, "thermalState"),
    ("242-4", APP, "didReceiveMemoryWarningNotification"),
    # 245 지속성
    ("245-1", APP, "OfflineSetupPreset"),
    # 246 카메라 제스처
    ("246-1", APP, "segmentCameraUserDelta"),
    ("246-2", APP, "displayedCameraOffset"),
    # 244 미니맵/시트/포인터
    ("244-1", APP, "accessibilityDifferentiateWithoutColor"),
    ("244-1b", APP, "colorSchemeContrast"),
    ("244-2", APP, "presentationDetents([.medium, .large])"),
    ("244-2b", APP, "presentationDragIndicator(.visible)"),
    ("244-3", APP, "hoverEffect(.highlight)"),
    # 247 설정 피드백
    ("247-1", APP, "onEditingChanged"),
    # 248 런처 pak
    ("248-1", APP, "userCancelled"),
    ("248-2", APP, "isLoadingArchive"),
    ("248-3", APP, "byteCount"),
]

failed = []
for name, text, marker in CHECKS:
    if marker not in text:
        failed.append(f"{name}: 마커 없음 {marker!r}")

# 244-4 런치 스크린 어두운 배경 + 에셋 포함
launch = INFO.get("UILaunchScreen") or {}
if launch.get("UIColorName") != "LaunchBackground":
    failed.append(f"244-4: UILaunchScreen={launch!r}")
if "Assets.xcassets" not in PROJECT:
    failed.append("244-4: project.yml에 Assets.xcassets 없음")
colorset = ROOT / "Assets.xcassets/LaunchBackground.colorset/Contents.json"
if not colorset.exists():
    failed.append("244-4: LaunchBackground.colorset 없음")

# 빌드 #291 회귀: Assets.xcassets를 넣으면 actool이 AppIcon.appiconset을 요구한다.
# 루트 AppIcon.png를 loose resource로 또 넣으면 actool 산출물과 겹칠 수 있어
# 아이콘은 appiconset 한 곳으로만 공급한다.
import json as _json
import struct as _struct

appiconset = ROOT / "Assets.xcassets/AppIcon.appiconset"
contents_path = appiconset / "Contents.json"
if not contents_path.exists():
    failed.append("291: AppIcon.appiconset/Contents.json 없음")
else:
    try:
        contents = _json.loads(contents_path.read_text(encoding="utf-8"))
        images = contents.get("images") or []
        entry = next((i for i in images if i.get("size") == "1024x1024"), None)
        if entry is None or not entry.get("filename"):
            failed.append(f"291: 1024x1024 아이콘 항목 없음 {images!r}")
        else:
            icon_path = appiconset / entry["filename"]
            if not icon_path.exists():
                failed.append(f"291: 아이콘 파일 없음 {entry['filename']}")
            else:
                header = icon_path.read_bytes()[:24]
                if header[:8] != b"\x89PNG\r\n\x1a\n":
                    failed.append("291: 아이콘 파일이 PNG가 아님")
                else:
                    width, height = _struct.unpack(">II", header[16:24])
                    if (width, height) != (1024, 1024):
                        failed.append(f"291: 아이콘 크기 {width}x{height} != 1024x1024")
    except Exception as exc:  # noqa: BLE001
        failed.append(f"291: Contents.json 파싱 실패 {exc}")
if "ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon" not in PROJECT:
    failed.append("291: project.yml에 ASSETCATALOG_COMPILER_APPICON_NAME 없음")
if "- path: AppIcon.png" in PROJECT:
    failed.append("291: 루트 AppIcon.png가 loose resource로 남아 있음")

# 빌드 #295 회귀: 저전력 알림은 ProcessInfo 멤버가 아니다.
# Notification.Name.NSProcessInfoPowerStateDidChange로만 노출되고,
# 발열 알림만 ProcessInfo.thermalStateDidChangeNotification이다.
# 같은 종류(알림 이름 멤버) 전수: AVAudioSession 3종과
# UIApplication 메모리 경고는 타입 멤버가 맞는 형태다.
if ".NSProcessInfoPowerStateDidChange" not in APP:
    failed.append("295: NSProcessInfoPowerStateDidChange 없음")
if ".powerStateDidChangeNotification" in APP:
    failed.append("295: 없는 멤버 powerStateDidChangeNotification 잔류")
for marker in [
    "ProcessInfo\n                .thermalStateDidChangeNotification",
    ".didReceiveMemoryWarningNotification",
]:
    if marker not in APP:
        failed.append(f"295: 알림 마커 없음 {marker!r}")
for marker in [
    "AVAudioSession.interruptionNotification",
    ".mediaServicesWereResetNotification",
    "AVAudioSession.routeChangeNotification",
]:
    if marker not in SOUND:
        failed.append(f"295: 알림 마커 없음 {marker!r}")

# EXIT 한 번 나가기 회귀: 오버레이 124x72, 보조 탭, requestExit 가드
for marker in [
    ".frame(width: 124 * phoneUIScale,",
    "height: 72 * phoneUIScale)",
    "DragGesture(minimumDistance: 0)",
    "abs(value.translation.width) < 40",
    "guard !exitTapHandled else { return }",
    "(598 - 304) * phoneUIScale",
    "y: 36 * phoneUIScale",
]:
    if marker not in APP:
        failed.append(f"EXIT 회귀: 마커 없음 {marker!r}")

if failed:
    print("FAIL")
    for line in failed:
        print(" -", line)
    sys.exit(1)
print(f"OK (237~248 마커 {len(CHECKS)}건 + 런치 + EXIT 회귀)")
