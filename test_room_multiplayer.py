#!/usr/bin/env python3
"""로컬 방 대전(MultipeerConnectivity) 정적/프로토콜 검증.

Swift 컴파일러가 로컬에 없어 Swift 코드는 실행하지 못한다.
대신 (1) project.yml의 Bonjour/권한/소스 포함이 Swift 쪽
서비스 타입과 맞는지, (2) 프로토콜 메시지/델리게이트/동기화
가드가 소스에 있는지, (3) 시드+행동 로그 동기화의 순서 번호
규칙(게스트 요청 검증, 적용 전파, 어긋나면 스냅샷)을 같은
규칙으로 재현해 확인한다.
"""
from pathlib import Path

ROOT = Path(__file__).parent


def read(name):
    return (ROOT / name).read_text(encoding="utf-8")


def test_project_config():
    yml = read("project.yml")
    swift = read("Multiplayer.swift")
    assert 'serviceType = "4leaf-room"' in swift
    assert "_4leaf-room._tcp" in yml and "_4leaf-room._udp" in yml
    assert "NSLocalNetworkUsageDescription" in yml
    assert "NSBonjourServices" in yml
    assert "path: Multiplayer.swift" in yml
    assert "MultipeerConnectivity.framework" in yml
    # 서비스 타입 규칙: 1~15자, 소문자/숫자/하이픈
    service = "4leaf-room"
    assert 1 <= len(service) <= 15
    assert all(c.islower() or c.isdigit() or c == "-" for c in service)


def test_protocol_surface():
    swift = read("Multiplayer.swift")
    for case in ("hello", "settings", "party", "start",
                 "actionRequest", "actionApplied",
                 "snapshotRequest", "snapshot", "chat", "leave"):
        assert f"case {case}" in swift, case
    for symbol in ("MCNearbyServiceAdvertiser", "MCNearbyServiceBrowser",
                   "MCSessionDelegate", "MCNearbyServiceAdvertiserDelegate",
                   "MCNearbyServiceBrowserDelegate",
                   "startAdvertisingPeer", "startBrowsingForPeers",
                   "invitePeer", "didReceiveInvitationFromPeer",
                   "foundPeer", "lostPeer", ".reliable",
                   "fingerprintMismatch", "requestSnapshot",
                   "sendSnapshot", "broadcastApplied",
                   "PLAYER", "ROOM INFO", "CHESSMAN INFO", "START",
                   "나홀로", "사용량", "채팅"):
        assert symbol in swift, symbol
    app = read("FourLeafApp.swift")
    for symbol in ("RoomLobbyView", "localPlayerID", "canDecide",
                   "pendingGuestAction", "pendingRoomMessages",
                   "drainRoomMessages", "processPendingRoomMessages",
                   "startRoomGame", "roomMode"):
        assert symbol in app, symbol
    engine = read("GameEngine.swift")
    assert "syncChecksum" in engine and "stateValue" in engine


class Host:
    """호스트 권위 동기화 규칙 재현."""

    def __init__(self):
        self.seq = 0
        self.log = []
        self.current = 0  # 결정 차례 플레이어

    def apply_authoritative(self, action):
        self.seq += 1
        self.log.append(action)
        return ("applied", self.seq, action)

    def guest_request(self, base_seq, action):
        if self.current != 1 or base_seq != self.seq:
            return ("snapshot", self.seq, list(self.log))
        return self.apply_authoritative(action)


class Guest:
    def __init__(self):
        self.seq = 0
        self.log = []

    def on_applied(self, seq, action):
        if seq != self.seq + 1:
            return "snapshotRequest"
        self.seq = seq
        self.log.append(action)
        return "ok"

    def on_snapshot(self, seq, log):
        self.seq = seq
        self.log = list(log)


def test_sync_rules():
    host, guest = Host(), Guest()
    # 호스트 행동 전파
    kind, seq, action = host.apply_authoritative("roll")
    assert guest.on_applied(seq, action) == "ok"
    # 게스트 차례가 아닌데 요청하면 스냅샷으로 맞춘다
    kind, seq, log = host.guest_request(guest.seq, "roll")
    assert kind == "snapshot"
    guest.on_snapshot(seq, log)
    # 게스트 차례 + 순서 맞으면 적용/전파
    host.current = 1
    kind, seq, action = host.guest_request(guest.seq, "branch0")
    assert kind == "applied"
    assert guest.on_applied(seq, action) == "ok"
    # 순서가 어긋난 적용 메시지는 스냅샷 요청
    assert guest.on_applied(seq + 5, "roll") == "snapshotRequest"
    # 오래된 baseSeq 요청은 거절되고 스냅샷으로 복구
    kind, seq, log = host.guest_request(0, "roll")
    assert kind == "snapshot"
    guest.on_snapshot(seq, log)
    assert guest.log == host.log and guest.seq == host.seq


def main():
    test_project_config()
    test_protocol_surface()
    test_sync_rules()
    print("방 대전 프로토콜/설정 검증 통과")


if __name__ == "__main__":
    main()
