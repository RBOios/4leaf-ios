#!/usr/bin/env python3
"""검수 251회차 5건 적용 검사. pak 없이 통과해야 한다."""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = (ROOT / "FourLeafApp.swift").read_text(encoding="utf-8")
MULTI = (ROOT / "Multiplayer.swift").read_text(encoding="utf-8")
BUILD = (ROOT / ".github/workflows/build.yml").read_text(
    encoding="utf-8")
sys.path.insert(0, str(ROOT / "python"))
from pack_dice import REQUIRED_IDENTITIES  # noqa: E402

failed = []


def check(name, cond):
    if not cond:
        failed.append(name)


# 1) 방 나가기 확인 알림 중 자동 잠금 해제 끔 + onChange.
check("exit confirm idle timer",
      "&& !showingExitConfirm" in APP
      and ".onChange(of: showingExitConfirm)" in APP)

# 2) 방 스냅샷에 제로 방향을 싣고 재입장 쪽에서 복원.
# 구버전 호스트 스냅샷은 nil로 읽혀 지금 방향을 둔다.
check("snapshot zero facing field",
      "zeroLastHorizontalIsLeft: [String: Bool]?" in MULTI
      and "forKey: .zeroLastHorizontalIsLeft" in MULTI
      and "decodeIfPresent" in MULTI)
check("snapshot zero facing send",
      APP.count("zeroLastHorizontalSnapshot(") >= 4
      and "zeroLastHorizontalIsLeft:" in MULTI)
check("snapshot zero facing restore",
      "let zeroFacing" in APP
      and "if zeroFacing != nil" in APP
      and "validatedZeroFacing(" in APP)

# 3·5) 콤보박스·팀/노멀 버튼 정체성 고정(현재 pak 실측).
for entry, identity in (
        ("Gif/D1CmbBtn.gif", (480, 0xEB474AC3)),
        ("Gif/D1CmbBtn1.gif", (1525, 0xF64C1408)),
        ("Gif/D1TeamBtn.gif", (1357, 0x67BB3EE2)),
        ("Gif/D1NormalBtn.gif", (1758, 0xDA7AEB21))):
    check(f"identity {entry}",
          REQUIRED_IDENTITIES.get(entry) == identity)

# 4) 채팅 대상 피커 접근성 라벨.
check("chat picker label",
      '.accessibilityLabel("채팅 대상")' in APP)

check("ci registered", "python/test_audit_251_app.py" in BUILD)

if failed:
    print("FAIL:", ", ".join(failed))
    raise SystemExit(1)
print("audit 251 app ok")
