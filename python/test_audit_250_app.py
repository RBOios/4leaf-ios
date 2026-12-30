#!/usr/bin/env python3
"""검수 250회차 5건 적용 검사. pak 없이 통과해야 한다."""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = (ROOT / "FourLeafApp.swift").read_text(encoding="utf-8")
MULTI = (ROOT / "Multiplayer.swift").read_text(encoding="utf-8")
BUILD = (ROOT / ".github/workflows/build.yml").read_text(
    encoding="utf-8")
failed = []


def check(name, cond):
    if not cond:
        failed.append(name)


# 1) 배지 대체 글자는 두 자원 다 없을 때만.
for name, src in (("party", APP), ("lobby", MULTI)):
    check(f"badge fallback {name}",
          'entry: "Gif/D1WaitRoom.gif"' in src
          and "PlayerBadgeImage.cropRect(" in src
          and "chromaKey: .waitRoomBadge) == nil," in src
          and 'store.uiFrame(entry: "IMG/avatar.spr",' in src)

# 2) 지력 크롭 너비 26 (x110+26=136, 게이지 첫 열 제외).
check("intellect crop width",
      "headerIcon(cropX: 110, cropWidth: 26," in APP
      and "cropWidth: CGFloat = 27" in APP
      and "width: cropWidth, height: 28)" in APP)

# 3) 선택 세그먼트 분홍 불투명도 0.65 (흰 글자 대비 4.5:1 이상).
check("segmented contrast", ".opacity(0.65)" in APP)
panel = (0.24, 0.22, 0.62)
pink = (0.95, 0.30, 0.75)
bg = tuple(pink[i] * 0.65 + panel[i] * 0.35 for i in range(3))


def lum(c):
    def f(x):
        return x / 12.92 if x <= 0.04045 else (
            (x + 0.055) / 1.055) ** 2.4
    r, g, b = (f(x) for x in c)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


check("segmented contrast ratio",
      1.05 / (lum(bg) + 0.05) >= 4.5)

# 4) 로비 스테퍼 접근성 값.
check("lobby stepper values",
      '\\(settings.playerCount)명' in MULTI
      and '\\(settings.humanCount)명' in MULTI)

# 5) TOTAL TIME 접근성 라벨.
check("total time label",
      '"총 플레이 시간 "' in APP
      and "seconds / 3600" in APP)

check("ci registered", "python/test_audit_250_app.py" in BUILD)

if failed:
    print("FAIL:", ", ".join(failed))
    raise SystemExit(1)
print("audit 250 app ok")
