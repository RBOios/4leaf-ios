#!/usr/bin/env python3
"""어젯밤 네 건 + 검수 253회차 4건 적용 검사.

pak 없이 통과해야 한다.
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = (ROOT / "FourLeafApp.swift").read_text(encoding="utf-8")
BUILD = (ROOT / ".github/workflows/build.yml").read_text(
    encoding="utf-8")
sys.path.insert(0, str(ROOT / "python"))
from pack_dice import REQUIRED_IDENTITIES  # noqa: E402

failed = []


def check(name, cond):
    if not cond:
        failed.append(name)


topbar = APP.split("private var stageTopBar: some View")[1].split(
    "private func boardStack")[0]

# 어젯밤 1 + 253-1) 워프게이트 분기 화살표: 동쪽
# 방향값 2는 슬롯 3, 서쪽 방향값 5는 슬롯 5.
# 구체 없는 더미에 구체를 임의로 만들지 않는다.
check("branch east slot",
      "optionDirection == 2" in APP
      and "node.x - current.x == 1" in APP
      and "direction = 3" in APP)
check("branch west slot",
      "optionDirection == 5" in APP
      and "node.x - current.x == -1" in APP
      and "direction = 5" in APP)
check("branch slot angles actual",
      "-26, 14, 90, 166]" in APP)
check("no invented sphere",
      "hasTeleportSphere(middleNode)" in APP)

# 어젯밤 2) 상단 바: 줄 조각만 늘리고 모서리·방패는
# 원본 폭으로 양옆·가운데에 붙인다.
check("topbar line piece",
      "crop: CGRect(x: 41, y: 0," in topbar
      and "width: 225, height: 42" in topbar)
check("topbar corners natural",
      "crop: CGRect(x: 0, y: 0," in topbar
      and "crop: CGRect(x: 567, y: 0," in topbar
      and topbar.count("width: 41, height: 42") == 4
      and "alignment: .leading" in topbar
      and "alignment: .trailing" in topbar)
check("topbar shield natural",
      "crop: CGRect(x: 267, y: 0," in topbar
      and "width: 74, height: 42" in topbar)
# menu 배경 조각 중심(124+360/2=304)이 topbar 방패
# 중심(267+74/2=304)과 같아야 menu 아래 밝은 줄의
# 어두운 간격이 방패와 맞아 양쪽 줄이 대칭이다.
# 원본 menu y 28 밝은 줄은 x 91~268·339~538,
# y 29는 x 87~270·337~552라 조각 안 좌우 길이가
# 각각 145·147로 같다.
check("topbar menu line symmetric",
      "crop: CGRect(x: 124, y: 0," in topbar
      and 124 + 360 / 2 == 267 + 74 / 2 == 304
      and 268 - 124 + 1 == 484 - 339
      and 270 - 124 + 1 == 484 - 337)
# menu 아래 줄 좌우 조각(y 28~29)을 기둥부터 방패
# 대각선 가장자리(가운데에서 29*배율)까지 늘려
# 연결한다. 조각 끝(37*배율)까지만 이으면 줄 끝이
# 대각선에서 살짝 떨어져 보인다.
check("topbar menu line connected",
      "crop: CGRect(x: 124, y: 28," in topbar
      and "crop: CGRect(x: 339, y: 28," in topbar
      and topbar.count("width: 145, height: 2") == 2
      and topbar.count("- 29 * phoneUIScale") == 2
      and "alignment: .bottomLeading" in topbar
      and "alignment: .bottomTrailing" in topbar)

# 어젯밤 3) 설정 배경 제거.
settings = APP.split("struct SettingsView: View")[1].split(
    "struct AudioToggleButtons")[0]
check("settings background removed",
      'DiceResourceImage(entry: "Setup/Dialog4.gif")'
      not in settings
      and "DiceTheme.deep.ignoresSafeArea()" in settings)

# 어젯밤 4) 태블릿 전투 머리글 0, BATTLE 윗변 y 34라
# 방패 아랫변 y 25와 9 벌어진다.
check("tablet battle header",
      "phoneUIScale > 1 ? 4 : 0" in APP
      and 55 + 0 - 42 // 2 == 34
      and 34 - 25 == 9)
check("battle result follows header",
      "let battleResultYOffset: CGFloat =\n"
      "                battleHeaderYOffset" in APP)

# 253-2) 정체성 검사 없던 OBS 잔여 전부 고정.
for entry, identity in (
        ("OBS/0074.obs", (26045, 0x4F80DDFB)),
        ("OBS/1083.obs", (66945, 0x547CCF89)),
        ("OBS/1084.obs", (37216, 0xC17196ED)),
        ("OBS/1156.obs", (34805, 0x0AB073AC)),
        ("OBS/1187.obs", (50902, 0xDF350077)),
        ("OBS/1188.obs", (20498, 0xDA0CAB97)),
        ("OBS/1193.obs", (3104, 0x99AC629B)),
        ("OBS/1194.obs", (5848, 0xB3B40048)),
        ("OBS/1223.obs", (116521, 0xC8B7F3A1)),
        ("OBS/1224.obs", (4575, 0x30CC62BF)),
        ("OBS/508.obs", (36432, 0xE8410583)),
        ("OBS/509.obs", (79607, 0x317DC7DA)),
        ("OBS/510.obs", (134987, 0xE09B0BAE)),
        ("OBS/511.obs", (64930, 0xDC96AE11)),
        ("OBS/513.obs", (102742, 0xC571851C))):
    check(f"identity {entry}",
          REQUIRED_IDENTITIES.get(entry) == identity)

# 253-3) 상단 바 설정·전체 보기 터치 너비 44.
check("topbar button hit width",
      topbar.count(".hitArea(width: 44, height: 44,") == 2
      and "layoutWidth: 44, layoutHeight: 24" in topbar)

# 253-4) 하단 탭·아이콘 열 터치 높이 44.
check("bottom tab hit height",
      APP.count(".hitArea(width: 75, height: 44,") == 2)
check("selector icon hit height",
      APP.count(".hitArea(width: 44, height: 44,") >= 2)

# EXIT 한 번 나가기 구조 유지.
check("exit overlay",
      "width: 124 * phoneUIScale" in APP
      and "height: 72 * phoneUIScale" in APP
      and "requestExit()" in APP)

check("ci registered", "python/test_audit_253_app.py" in BUILD)

if failed:
    print("FAIL:", ", ".join(failed))
    raise SystemExit(1)
print("audit 253 app ok")
