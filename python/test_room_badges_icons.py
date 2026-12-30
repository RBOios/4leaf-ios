#!/usr/bin/env python3
"""체스맨 선택 화면 배지·아이콘·ROOM INFO 컨트롤 검사.

2026-12-29 사용자 요청 3건:
1) PLAYER 1P~8P 배지를 원본 대기실 Gif/D1WaitRoom.gif에
   찍힌 색 배지로 교체한다.
2) ROOM INFO 인원·사람·스타일·공개여부 쪽 시스템
   Stepper/segmented 흰 박스가 행보다 커서 겹치므로
   높이 24 직접 그린 컨트롤로 줄인다.
3) CHESSMAN INFO 이동·공격·방어·지력 아이콘을 원본
   IMG/stats.bmp 첫 행 칸으로 교체한다.

pak 없이 통과해야 한다. pak이 있으면 원본 항목이
실제로 들어 있는지도 본다.
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = (ROOT / "FourLeafApp.swift").read_text(encoding="utf-8")
MULTI = (ROOT / "Multiplayer.swift").read_text(encoding="utf-8")
BUILD = (ROOT / ".github/workflows/build.yml").read_text(
    encoding="utf-8")

failed = []


def check(name, condition):
    if not condition:
        failed.append(name)


# 1) 배지: D1WaitRoom 크롭 좌표와 배경 키잉 규칙.
for marker in (
    "struct PlayerBadgeImage: View",
    'entry: "Gif/D1WaitRoom.gif"',
    "CGRect(x: 108, y: 54 + 28 * slot,",
    "width: 30, height: 20)",
    "case waitRoomBadge",
    "chroma: .waitRoomBadge",
    # 어두운 남색 행 배경만 지우는 규칙.
    "r < 60 && g < 60 && b > 80 && b < 160",
    # 폴백 avatar.spr 배지는 남는다.
    'DiceResourceImage(entry: "IMG/avatar.spr",',
):
    check(f"badge marker {marker!r}", marker in APP)
check("badge used party+lobby",
      APP.count("PlayerBadgeImage(slot: slot)") == 1
      and MULTI.count("PlayerBadgeImage(slot: slot)") == 1)

# 3) 아이콘: stats.bmp 칸 좌표와 배경 키잉 규칙.
for marker in (
    'entry: "IMG/stats.bmp"',
    "case statsIcon",
    "chroma: .statsIcon",
    "b > r + 40 && abs(r - g) < 15",
    "headerIcon(cropX: 28,",
    "headerIcon(cropX: 56,",
    "headerIcon(cropX: 83,",
    "headerIcon(cropX: 110,",
    "CGRect(x: cropX, y: 4,",
    "width: cropWidth, height: 28)",
    "headerIcon(cropX: 110, cropWidth: 26,",
):
    check(f"icon marker {marker!r}", marker in APP)
# SF 심볼은 폴백으로만 남는다.
for symbol in ("figure.walk", "sword", "shield",
               "brain.head.profile"):
    check(f"icon fallback {symbol}", symbol in APP)

# 2) 작은 컨트롤: 높이 24, 시스템 컨트롤 잔류 없음.
for marker in (
    "struct RoomStepper: View",
    "struct RoomSegmented<Value: Hashable>: View",
    ".frame(width: 44, height: 24)",
    ".frame(width: width, height: 24)",
):
    check(f"control marker {marker!r}", marker in APP)
check("party steppers", APP.count("RoomStepper(value:") == 2)
check("lobby steppers", MULTI.count("RoomStepper(") == 2)
check("party segmented", APP.count("RoomSegmented(") == 2)
check("lobby segmented", MULTI.count("RoomSegmented(") == 3)

party_room = APP.split("private var roomInfoPanel", 1)[1]
party_room = party_room.split("private var chessmanPanel", 1)[0]
check("party room no system stepper",
      " Stepper(" not in party_room)
check("party room no segmented picker",
      ".pickerStyle(.segmented)" not in party_room)
check("party room no controlSize",
      ".controlSize(" not in party_room)

lobby_room = MULTI.split("private var roomInfoPanel", 1)[1]
lobby_room = lobby_room.split("private func roomInfoRow", 1)[0]
check("lobby room no system stepper",
      " Stepper(" not in lobby_room)
check("lobby room no segmented picker",
      ".pickerStyle(.segmented)" not in lobby_room)
check("lobby room no controlSize",
      ".controlSize(" not in lobby_room)

# EXIT 한 번 나가기 회귀.
for marker in ("width: 124 * phoneUIScale",
               "height: 72 * phoneUIScale",
               "requestExit()",
               "allowsHitTesting(false)"):
    check(f"EXIT {marker!r}", marker in APP)

check("ci registration",
      "python/test_room_badges_icons.py" in BUILD)

# pak이 있으면 원본 항목 존재와 크기를 본다.
pak_path = ROOT.parent / "dice.pak"
if pak_path.exists():
    sys.path.insert(0, str(ROOT / "python"))
    from pack_dice import read_4lpk
    items = read_4lpk(pak_path)
    check("pak D1WaitRoom", len(items.get(
        "Gif/D1WaitRoom.gif", b"")) == 79697)
    check("pak stats", len(items.get(
        "IMG/stats.bmp", b"")) == 21580)
    check("pak avatar fallback", "IMG/avatar.spr" in items)

if failed:
    print("FAIL")
    for line in failed:
        print(" -", line)
    sys.exit(1)
print("OK (배지·아이콘·ROOM INFO 컨트롤 검사)")
