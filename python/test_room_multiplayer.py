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

ROOT = Path(__file__).resolve().parent


def read(name):
    # CI 체크아웃 루트, repo/, ios-port/tools/ 배치에서 찾는다.
    for path in (ROOT.parent / name, ROOT / name,
                 ROOT.parents[1] / "repo" / name):
        if path.exists():
            return path.read_text(encoding="utf-8")
    raise FileNotFoundError(name)


def test_project_config():
    yml = read("project.yml")
    swift = read("Multiplayer.swift")
    assert 'serviceType = "fourleaf-room"' in swift
    # 라그나로크 배틀 오프라인(RBOFFios)처럼 명시 Info.plist를 쓴다.
    plist = read("Info.plist")
    assert "_fourleaf-room._tcp" in plist and "_fourleaf-room._udp" in plist
    assert "NSLocalNetworkUsageDescription" in plist
    assert "NSBonjourServices" in plist
    # RBOFFios처럼 파일앱에 앱 폴더가 생기고 로그를 볼 수 있게
    # Documents 공유를 켠다. 없으면 Documents/logs/4leaf-log.txt가
    # 있어도 파일앱에 폴더 자체가 안 뜬다(실기기 확인).
    assert "<key>UIFileSharingEnabled</key><true/>" in plist
    assert "<key>LSSupportsOpeningDocumentsInPlace</key><true/>" in plist
    assert "INFOPLIST_FILE: Info.plist" in yml
    assert 'GENERATE_INFOPLIST_FILE: "NO"' in yml
    # -72008이면 설정 열기·다시 시도를 보여준다.
    for marker in ("localNetworkError", "retryRoomNetwork",
                   "UIApplication.openSettingsURLString",
                   "설정 열기", "다시 시도", "-72008",
                   "Bonjour 선언"):
        assert marker in swift, marker
    assert "path: Multiplayer.swift" in yml
    assert "MultipeerConnectivity.framework" in yml
    # 서비스 타입 규칙: 1~15자, 소문자/숫자/하이픈, 첫 글자는
    # 문자여야 한다. 숫자로 시작하면 광고·탐색이 시작 단계에서
    # 실패해 방이 서로 안 보인다(실기기 확인).
    service = "fourleaf-room"
    assert 1 <= len(service) <= 15
    assert service[0].isalpha()
    assert all(c.islower() or c.isdigit() or c == "-" for c in service)
    # 입력칸은 흰 바탕·검은 글자 고정(roomInputField). 다크 모드
    # 검은 바탕에 검은 글자면 방제·패스워드 입력이 안 보인다.
    assert swift.count(".roomInputField()") >= 6
    assert "environment(\\.colorScheme, .light)" in swift
    # 방 광고·탐색 시작/실패/발견은 진단 로그에 남긴다.
    for marker in ("방 만들기 시작", "방 찾기 시작",
                   "방 광고 시작 실패", "방 탐색 시작 실패",
                   "방 발견"):
        assert marker in swift, marker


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
                   "나홀로", "채팅"):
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


def test_hardening_surface():
    swift = read("Multiplayer.swift")
    for symbol in (
        # 방 만들기 필드(원본 CEdit/D1CBack/D1Lobby)
        "RoomVisibility", "RoomGameStyle", "teamAssignments",
        "hasPassword", "mapCategory", "title", "CEdit.gif",
        "D1CBack.gif", "D1Lobby.gif",
        # 검증
        "RoomSnapshotValidator", "validationError", "sanitized",
        "chessmenByID", "PartyRules.isValid",
        "cleanedRoster", "maxEnvelopeBytes",
        # 전송 복구/중복 방지/하트비트
        "needsAck", "pendingAcks", "seenMessageIDSet",
        "retryOverdueSends", "retryPendingSends", "heartbeatStale",
        "case ack", "case ping", "case pong", "messageID",
        # 정원/재연결 식별/암호화
        "shouldAcceptInvitation", "reservedSlots",
        "knownGuestSlots", "playerToken", "roomID",
        "encryptionPreference: .required", "RoomJoinContext",
        "RoomLimits", "cleanedName",
    ):
        assert symbol in swift, symbol
    assert "encryptionPreference: .optional" not in swift
    # 패스워드는 광고/설정으로 전파하지 않는다.
    assert '"pw": settings.hasPassword' in swift
    assert "hostPassword" not in swift.split("private func discoveryInfo()")[1].split("private func startAdvertiser")[0]


def cleaned(text, limit):
    return "".join(c for c in text if ord(c) >= 32).strip()[:limit]


def test_limits_and_settings_model():
    assert cleaned("  " + "가" * 30, 16) == "가" * 16
    assert cleaned("안녕\x00하세요", 200) == "안녕하세요"
    # 인원/예산/분류/팀 접기 규칙 재현
    def sanitize(player_count, budget, category, style, teams):
        player_count = min(8, max(2, player_count))
        budget = budget if budget in (400, 500, 600) else 500
        category = min(2, max(0, category))
        teams = [min(3, max(-1, x)) for x in teams[:player_count]]
        while len(teams) < player_count:
            teams.append(len(teams) % 2 if style == "team" else -1)
        if style == "normal":
            teams = [-1] * player_count
        return player_count, budget, category, teams
    assert sanitize(99, 123, 9, "normal", [0, 1]) == (8, 500, 2, [-1] * 8)
    assert sanitize(4, 400, 1, "team", [0, 1]) == (4, 400, 1, [0, 1, 0, 1])
    assert sanitize(1, 600, -1, "team", []) == (2, 600, 0, [0, 1])


def test_setup_and_snapshot_validation_model():
    def setup_error(parties, names, budget=500, map_id=10):
        if not 2 <= len(parties) <= 8:
            return "count"
        if len(names) != len(parties):
            return "names"
        if budget not in (400, 500, 600) or map_id <= 0:
            return "budget/map"
        seen = set()
        for party in parties:
            if not 1 <= len(party) <= 4:
                return "roster"
            for cid in party:
                if cid <= 0 or cid in seen:
                    return "dup"
                seen.add(cid)
        return None
    assert setup_error([[1], [2]], ["a", "b"]) is None
    assert setup_error([[1], [1]], ["a", "b"]) == "dup"
    assert setup_error([[1]], ["a"]) == "count"
    assert setup_error([[1, 2, 3, 4, 5], [6]], ["a", "b"]) == "roster"
    assert setup_error([[1], [2]], ["a"]) == "names"
    # 스냅샷: 체크섬/인원/인덱스 범위 중 하나라도 깨지면 거절
    def snapshot_error(seq, checksum, actual, players, active):
        if seq < 0 or checksum != actual:
            return "checksum"
        if not 2 <= players <= 8:
            return "count"
        if not 0 <= active < 1:  # 말 1개 기준 activeUnitIndex
            return "index"
        return None
    assert snapshot_error(3, "abc", "abc", 2, 0) is None
    assert snapshot_error(3, "abc", "xyz", 2, 0) == "checksum"
    assert snapshot_error(3, "abc", "abc", 9, 0) == "count"
    assert snapshot_error(3, "abc", "abc", 2, 5) == "index"


class InvitationGate:
    """호스트 초대 판정 재현: 정원/예약/패스워드/재연결 토큰."""

    def __init__(self, in_game=False, password="", private=False):
        self.occupied = False
        self.reserved = None
        self.known_guest = None
        self.in_game = in_game
        self.password = password
        self.private = private

    def accept(self, token, password=""):
        if self.occupied or self.reserved is not None:
            return False
        if token == "host-token":
            return False
        if self.private or self.password:
            if not self.password or password != self.password:
                return False
        if self.in_game and token != self.known_guest:
            return False
        self.reserved = token
        self.known_guest = token
        return True


def test_invitation_gate_model():
    gate = InvitationGate()
    assert gate.accept("guest-a")
    # 동시 초대: 세 번째 기기는 예약 때문에 거절된다.
    assert not gate.accept("guest-b")
    gate.occupied = True
    gate.reserved = None
    assert not gate.accept("guest-b")
    # 비공개 방 패스워드
    gate = InvitationGate(password="1234", private=True)
    assert not gate.accept("guest-a", password="0000")
    assert gate.accept("guest-a", password="1234")
    # 시작 뒤에는 끊겼던 그 게스트만
    gate = InvitationGate(in_game=True)
    gate.known_guest = "guest-a"
    assert not gate.accept("guest-b")
    assert gate.accept("guest-a")
    # 같은 기기 토큰 거절
    assert not InvitationGate().accept("host-token")


def test_ack_dedupe_retry_model():
    seen = set()
    processed = []

    def receive(message_id, needs_ack=True):
        if message_id in seen:
            return "ack-only" if needs_ack else "drop"
        seen.add(message_id)
        processed.append(message_id)
        return "ack" if needs_ack else "ok"

    assert receive("m1") == "ack"
    assert receive("m1") == "ack-only"  # 재전송은 두 번 처리 안 함
    assert processed == ["m1"]
    # 재전송 간격 1,2,4,8,16초, 최대 5회 뒤 실패 표시(버리지 않음)
    waits = [2 ** min(attempt, 4) for attempt in range(5)]
    assert waits == [1, 2, 4, 8, 16]

def test_no_baked_waitroom_background():
    # D1WaitRoom.gif는 표가 찍힌 완성 화면이라 배경으로
    # 깔면 패널 뒤 잔상이 비친다(빌드 #81 실기기).
    for name in ("FourLeafApp.swift", "Multiplayer.swift"):
        swift = read(name)
        assert 'DiceResourceImage(entry: "Gif/D1WaitRoom.gif")' not in swift, name
    app = read("FourLeafApp.swift")
    # 방 패널은 불투명해야 뒤가 비치지 않는다.
    assert ".fill(DiceTheme.panel))" in app
    assert "DiceTheme.panel.opacity(0.82)" not in app


def test_audit_hardening_surface():
    swift = read("Multiplayer.swift")
    for symbol in (
        # 긴 게임 이력 trim 뒤에도 스냅샷이 거부되지 않음
        "trimHistory",
        # 체크섬 정규화/검증 강화
        "skipEncounterKeys",
        "randomOnceKinds",
        "attackSupportTotal",
        "submittedEffects",
        # 세션 복구/보안
        "RoomPasswordKeychain",
        "rejectedMessageIDSet",
        "half-open",
    ):
        assert symbol in swift, symbol
    assert "defaults.set(guestPassword" not in swift
    # 게스트 팀 요청은 팀플레이 방에서만 받는다.
    assert "settings.style == .team" in swift


def test_room_info_rows_fit_panel():
    # 방 만들기 뒤 ROOM INFO가 왼쪽으로 쏠리고 맵 이름이
    # 두 줄로 접히던 실기기 사진 회귀 검증.
    # 왼쪽 패널 317, RoomPanel padding 8 -> 내용 폭 301.
    # 라벨 72 + 간격 8을 빼면 행 내용은 221 이하여야 하고,
    # 각 행 합계는 288로 맞춘다.
    swift = read("Multiplayer.swift")
    panel = swift.split("private var roomInfoPanel", 1)[1]
    panel = panel.split("private func roomInfoRow", 1)[0]
    # MAP: 분류 62 + 간격 8 + 맵 이름 138 = 208, 한 줄 고정
    assert "pill(mapCategoryLabel, width: 62)" in panel
    assert ".frame(width: 138, height: 24)" in panel
    assert ".lineLimit(1)" in panel
    # 사람 행에 방번호까지 넣으면 390으로 넘쳐 패널이
    # 가운데 정렬로 왼쪽으로 밀린다. 방번호는 아래 행으로.
    human = panel.split('roomInfoRow(label: "사람")', 1)[1]
    human = human.split('roomInfoRow(label: "방제")', 1)[0]
    assert "방번호" not in human
    assert 'pill("방번호' in panel.split("다시만들기", 1)[0].split(
        'roomInfoRow(label: "공개여부")', 1)[1]
    # 스타일/공개 행도 92 + 8 + 118/108로 288 안에 둔다.
    assert ".frame(width: 150)" not in panel
    assert panel.count(".frame(width: 92)") == 2
    # 왼쪽 열은 왼쪽 기준으로 고정하고 넘침을 자른다.
    assert ".frame(width: 317, alignment: .leading)" in swift


def test_no_chessman_panel_before_entering_room():
    # 방 만들기·찾기 단계에서는 체스맨 화면을 없앤다.
    # 원본 로비(D1Lobby)는 ROOM SELECT/ROOM INFO/CREATE/JOIN/
    # CHAT이고, CHESSMAN INFO는 대기실(D1WaitRoom)에만 있다.
    swift = read("Multiplayer.swift")
    panel = swift.split("private var showsChessmanPanel", 1)[1]
    panel = panel.split("private var sortedChessmen", 1)[0]
    # 만들거나(호스트) 찾아 들어가 연결된(게스트) 뒤에만
    # 체스맨 인포 패널이 나온다.
    assert "session.isHost" in panel
    assert "session.role == .guest && session.isConnected" in panel
    assert "if showsChessmanPanel" in panel
    assert 'roomPanel(title: "CHESSMAN INFO")' in panel
    assert "chessmanContent" in panel
    # 찾는 동안에만 ROOM SELECT 목록이 뜨고, 그 전에는
    # 오른쪽에 아무 패널도 두지 않는다.
    assert "else if session.role == .guest, !session.isConnected" in panel
    assert 'roomPanel(title: "ROOM SELECT")' in panel
    assert "foundRoomsContent" in panel
    assert "Color.clear" in panel
    select = panel.split('roomPanel(title: "ROOM SELECT")', 1)[1]
    for symbol in ("ChessmanTableHeader", "ChessmanTableRow",
                   "SelectedPartyRows", "showingPartySelection"):
        assert symbol not in select, symbol
    # 체스맨 내용 쪽에 찾은 방 목록이 섞여 있지 않다.
    chessman = swift.split("private var chessmanContent", 1)[1]
    chessman = chessman.split("private var foundRoomsContent", 1)[0]
    assert "foundRoomsContent" not in chessman
    assert "ChessmanTableHeader(layout: layout.listLayout)" in chessman
    # 방 안 체스맨 패널에도 사용량 표시와 오른쪽 선택 버튼은
    # 두지 않는다. 파티는 체스맨 행을 눌러 로비에서 바로
    # 고르고(별도 화면을 밑에서 올리지 않는다), 준비는
    # 원본 READY 버튼으로 남는다.
    assert 'Text("사용량")' not in chessman
    assert 'Text("선택")' not in chessman
    assert "showingPartySelection" not in swift
    assert "toggleLobbyChessman(chessman)" in chessman
    assert "canAddToLobby(chessman)" in chessman
    assert "onRemove: { toggleLobbyChessman($0) }" in chessman
    assert "onLeader: { makeLobbyLeader($0) }" in chessman
    # 로비 토글도 최대 인원·소환수치 제한을 지키고 고를
    # 때마다 상대에게 파티를 보낸다.
    toggle = swift.split("private func toggleLobbyChessman", 1)[1]
    toggle = toggle.split("private func makeLobbyLeader", 1)[0]
    assert "myRoster.remove(at: index)" in toggle
    assert "myRoster.append(chessman)" in toggle
    assert "session.updateParty(rosterIDs: myRoster.map(\\.id))" in toggle
    can_add = swift.split("private func canAddToLobby", 1)[1]
    can_add = can_add.split("private func toggleLobbyChessman", 1)[0]
    assert "PartyRules.maxRoster" in can_add
    assert "settings.budget" in can_add
    assert "Gif/D1BtnReady.gif" in chessman
    assert "readyBlockReason" in chessman


def test_hello_retry_and_ready_reason():
    swift = read("Multiplayer.swift")
    # 연결 직후 hello가 슬롯 배정 전에 도착해 버려지면 지문
    # 확인이 안 끝나 준비가 잠긴다(빌드 #106 실기기: 접속·
    # 파티 표시는 되는데 준비와 START가 안 켜짐). hello는
    # ack 재전송 대상이고 로비 heartbeat에서도 다시 보낸다.
    needs_ack = swift.split("var needsAck", 1)[1].split("}", 1)[0]
    assert ".hello" in needs_ack
    heartbeat = swift.split("private func startHeartbeat()", 1)[1]
    heartbeat = heartbeat.split("private func sendHello(toSlot", 1)[0]
    assert "sendHello()" in heartbeat
    assert "!self.inGame" in heartbeat
    # 준비가 왜 안 켜지는지 사유를 화면에 적는다.
    for marker in ("readyBlockReason", "상대 dice.pak 확인 중이야",
                   "READY를 눌러 준비해줘",
                   "상대 준비를 기다리는 중이야"):
        assert marker in swift, marker


def test_room_party_overlap_allowed():
    swift = read("Multiplayer.swift")
    # 방 대전에서도 플레이어끼리 같은 체스맨을 중복 선택할
    # 수 있다(빌드 #108 실기기: 상대와 겹치면 READY가
    # 잠기고 "상대와 겹치는 체스맨이 있어 바꿔줘."가 떴다).
    # 한 파티 안 중복만 막는다.
    assert "상대와 겹치는 체스맨" not in swift
    assert "overlapIDs" not in swift
    assert "let overlaps" not in swift
    can_ready = swift.split("private var canReady", 1)[1]
    can_ready = can_ready.split("private var canStart", 1)[0]
    assert "rosterValid" in can_ready
    can_start = swift.split("private var canStart", 1)[1]
    can_start = can_start.split("private var readyBlockReason", 1)[0]
    assert "isDisjoint" not in can_start
    assert "PartyRules.isValid" in can_start


def test_wide_phone_layout_and_start_light():
    # 스마트폰 와이드(stageWidth 약 1120) 실기기 사진 회귀 검증.
    # 표 고정 폭 421이 넓어진 패널 가운데에 떠 양옆 여백이
    # 비고, ROOM INFO 행 높이보다 컨트롤이 커서 박스가
    # 겹치고, 로비 아래 메뉴(다시만들기)가 가려졌다.
    app = read("FourLeafApp.swift")
    swift = read("Multiplayer.swift")
    # 표 폭은 아이패드 mini 폭에서도 패널 안쪽을 채우고
    # (179회차 18번, 800에서는 기존 421), 행 높이는
    # 와이드(950 초과)에서만 30으로 키운다.
    assert "let panelWidth = max(463, stageWidth - 337)" in app
    assert "tableWidth: max(421, panelWidth - 16 - 26)," in app
    assert "rowHeight: stageWidth > 950 ? 30 : 25)" in app
    # 표 레이아웃 1곳 + START 글자 크기 1곳이다.
    assert app.count("ChessmanTableLayout.forStageWidth(stageWidth)") == 2
    assert swift.count("ChessmanTableLayout.forStageWidth(stageWidth)") == 1
    # 목록 표 길이는 선택 파티 창 전체(표+간격 2+✕ 24)와
    # 같아야 한다(실기기 사진: 목록이 더 짧았다).
    assert "copy.tableWidth += 26" in app
    assert app.count("layout: layout.listLayout") == 2
    assert swift.count("layout: layout.listLayout") == 2
    # 목록 스크롤 높이는 행 경계에 정확히 맞춘다. 와이드
    # 6행=6*30+5*2=190이라 잘리던 다음 행(살라딘)이 온전히
    # 보이고, 태블릿 파티 7행=187, 로비 8행=214다.
    assert ".frame(height: layout.isWide ? 190 : 187)" in app
    assert ".frame(height: layout.isWide ? 190 : 214)" in swift
    # 파티 선택 와이드는 상단·START 40+가운데 420+하단
    # 100=600, 왼쪽 197+8+215=420이다(204·210회차 재배분).
    for marker in ("? 197 : 186)", "? 215 : 205)",
                   "? 420 : 400)", "? 40 : 50)"):
        assert marker in app, marker
    # ROOM INFO 겹침: 로비는 행 27+간격 2=pitch 29가
    # 컨트롤 고유 높이(약 29)와 같고, 입력칸은
    # roundedBorder(약 34) 대신 흰 바탕을 직접 그려
    # 높이 24로 고정한다. 파티 선택은 내용 전체가
    # 패널 안에 들어가게 행 24+간격 1로 줄였다
    # (180회차 17번, 205회차 20번에서 24로).
    assert ".frame(height: 24)" in app
    assert "VStack(alignment: .leading, spacing: 1)" in app
    assert ".frame(height: 27)" in swift
    assert ".textFieldStyle(.plain)" in swift
    assert ".textFieldStyle(.roundedBorder)" not in swift
    assert app.count(".controlSize(.mini)") == 0  # 225~236 싱글 mini 전부 상향, 방 전용은 Multiplayer에 남음
    # ROOM INFO 작은 컨트롤 교체(2026-12-29)로 mini는 팀 피커 1곳만 남는다.
    assert swift.count(".controlSize(.mini)") == 1
    # 로비 높이 합계 40+452+32+76=600, 왼쪽 204+8+240=452라
    # PLAYER 8행과 ROOM INFO 다시만들기가 가려지지 않는다.
    for marker in ("topBar.frame(height: 40)",
                   "playerPanel.frame(height: 204)",
                   "roomInfoPanel.frame(height: 240)",
                   ".frame(height: 452)",
                   "startRow.frame(height: 32)",
                   ".frame(height: 76)"):
        assert marker in swift, marker
    # 상대가 들어와 레디하면 방장 READY 없이도 START가 켜지고,
    # 누르는 것 자체가 방장 준비로 처리된다.
    assert "var allGuestsReady" in swift
    can_start = swift.split("private var canStart", 1)[1]
    can_start = can_start.split("private var readyBlockReason", 1)[0]
    assert "session.allGuestsReady" in can_start
    assert "session.myReady" not in can_start
    start = swift.split("private func startGame()", 1)[1]
    assert "session.setReady(true)" in start



def test_bottom_boxes_equal_width():
    # 하단 검색 박스와 내 아바타 박스는 반반 같은 길이.
    swift = read("FourLeafApp.swift")
    assert "private var bottomBoxWidth" in swift
    assert "(stageWidth - 16) / 2" in swift
    assert swift.count("width: bottomBoxWidth") == 2
    assert "stageWidth - 268" not in swift


def main():
    test_project_config()
    test_protocol_surface()
    test_sync_rules()
    test_hardening_surface()
    test_limits_and_settings_model()
    test_setup_and_snapshot_validation_model()
    test_invitation_gate_model()
    test_ack_dedupe_retry_model()
    test_no_baked_waitroom_background()
    test_audit_hardening_surface()
    test_room_info_rows_fit_panel()
    test_no_chessman_panel_before_entering_room()
    test_hello_retry_and_ready_reason()
    test_room_party_overlap_allowed()
    test_wide_phone_layout_and_start_light()
    test_bottom_boxes_equal_width()
    print("방 대전 프로토콜/설정 검증 통과")


if __name__ == "__main__":
    main()
