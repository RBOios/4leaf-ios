import SwiftUI
import MultipeerConnectivity
import UIKit

// 같은 와이파이 로컬 방 대전 (MultipeerConnectivity, 서버 없음).
//
// 동기화 방식: 시드 + 행동 로그. 호스트가 권위를 가진다.
// - 시작할 때 호스트가 시드와 전원 파티(체스맨 ID)를 보내고,
//   양쪽이 같은 시드로 엔진을 만들어 같은 상태로 출발한다.
// - 게스트는 자기 차례 결정만 행동 요청으로 보내고, 호스트가
//   검증/적용한 뒤 행동 적용 메시지를 전파한다. 컴퓨터 행동도
//   호스트만 굴려서 전파하므로 주사위/연출이 양쪽에서 같다.
// - 행동마다 순서 번호와 상태 체크섬을 붙인다. 번호가 어긋나거나
//   체크섬이 다르면 게스트가 스냅샷을 요청해 호스트 상태로 맞춘다.
// - 연결이 끊기면 호스트는 계속 광고하고 게스트는 계속 탐색해,
//   같은 상대가 다시 보이면 자동으로 재연결하고 스냅샷으로 이어간다.

// MARK: - 방 프로토콜

struct RoomSettings: Codable, Equatable {
    var mapID: Int = 0
    var playerCount: Int = 2 // 전체 2~8명 (호스트+게스트+컴퓨터)
    var budget: Int = PartyRules.defaultBudget
}

struct RoomGameSetup: Codable, Equatable {
    var mapID: Int
    var seed: UInt64
    var budget: Int
    var parties: [[Int]] // 플레이어별 체스맨 ID (0=호스트, 1=게스트, 2~=컴퓨터)
    var names: [String]
}

enum RoomMessage: Codable {
    case hello(deviceName: String, fingerprint: String, inGame: Bool)
    case settings(RoomSettings)
    case party(rosterIDs: [Int], ready: Bool)
    case start(RoomGameSetup)
    case actionRequest(baseSeq: Int, action: GameAction)
    case actionApplied(seq: Int, action: GameAction, checksum: String)
    case snapshotRequest
    case snapshot(seq: Int, engine: GameEngine, checksum: String)
    case chat(text: String)
    case leave
}

struct RoomEnvelope: Codable {
    static let currentVersion = 1
    var version: Int = RoomEnvelope.currentVersion
    var message: RoomMessage
}

// MARK: - 방 세션

@MainActor
final class RoomSession: NSObject, ObservableObject {
    static let serviceType = "4leaf-room"
    // 오프라인 보드 화면이 관찰만 하고 쓰지 않는 빈 세션.
    static let inert = RoomSession()

    enum Role {
        case none, host, guest
    }

    enum Connection {
        case idle, waiting, browsing, connecting, connected, disconnected
    }

    struct FoundHost: Identifiable {
        let id = UUID()
        let peer: MCPeerID
        var name: String { peer.displayName }
    }

    @Published var role: Role = .none
    @Published var connection: Connection = .idle
    @Published var statusMessage = ""
    @Published var foundHosts: [FoundHost] = []
    @Published var peerName = ""
    @Published var peerFingerprint: String?
    @Published var settings = RoomSettings()
    @Published var myPartyIDs: [Int] = []
    @Published var myReady = false
    @Published var peerPartyIDs: [Int] = []
    @Published var peerReady = false
    @Published var setup: RoomGameSetup?
    @Published var chatLog: [String] = []
    // 보드 화면이 가져갈 게임 메시지 큐. 버전이 바뀔 때 화면이 비운다.
    @Published var inboundVersion = 0

    private(set) var deviceName = UIDevice.current.name
    private(set) var localFingerprint = ""
    private(set) var inGame = false
    private(set) var lastAppliedSeq = 0

    private var peerID: MCPeerID?
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var inboundQueue: [RoomMessage] = []
    private var wasDisconnectedInGame = false

    var isHost: Bool { role == .host }
    var localPlayerIndex: Int { isHost ? 0 : 1 }
    var isConnected: Bool { connection == .connected }
    var fingerprintMismatch: Bool {
        guard let peerFingerprint, !localFingerprint.isEmpty else {
            return false
        }
        return peerFingerprint != localFingerprint
    }
    var fingerprintKnown: Bool { peerFingerprint != nil }

    // MARK: 방 만들기 / 찾기

    func prepare(deviceName: String, fingerprint: String) {
        let trimmed = deviceName.trimmingCharacters(in: .whitespaces)
        self.deviceName = trimmed.isEmpty ? UIDevice.current.name : trimmed
        localFingerprint = fingerprint
    }

    private func makeSession() -> MCSession {
        let peer = MCPeerID(displayName: deviceName)
        peerID = peer
        let session = MCSession(peer: peer, securityIdentity: nil,
                                encryptionPreference: .optional)
        session.delegate = self
        self.session = session
        return session
    }

    func startHosting() {
        stopAll()
        role = .host
        let session = makeSession()
        guard let peerID else { return }
        let advertiser = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: ["app": "4LEAF", "ver": "1"],
            serviceType: Self.serviceType)
        advertiser.delegate = self
        self.advertiser = advertiser
        advertiser.startAdvertisingPeer()
        _ = session
        connection = .waiting
        statusMessage = "상대가 들어오길 기다리는 중이야. 같은 와이파이에 붙어 있어야 해."
    }

    func startBrowsing() {
        stopAll()
        role = .guest
        _ = makeSession()
        guard let peerID else { return }
        let browser = MCNearbyServiceBrowser(
            peer: peerID, serviceType: Self.serviceType)
        browser.delegate = self
        self.browser = browser
        browser.startBrowsingForPeers()
        connection = .browsing
        statusMessage = "방을 찾는 중이야. 상대 기기에서 방을 먼저 만들어줘."
    }

    func join(_ host: FoundHost) {
        guard let session, let browser else { return }
        connection = .connecting
        peerName = host.name
        statusMessage = "\(host.name) 방에 들어가는 중이야."
        browser.invitePeer(host.peer, to: session,
                           withContext: nil, timeout: 30)
    }

    // 방/게임을 완전히 떠난다. 로비로 돌아오면 처음 상태다.
    func leave() {
        if isConnected { send(.leave) }
        stopAll()
        role = .none
        connection = .idle
        statusMessage = ""
        peerName = ""
        peerFingerprint = nil
        myPartyIDs = []
        myReady = false
        peerPartyIDs = []
        peerReady = false
        setup = nil
        chatLog = []
        inGame = false
        lastAppliedSeq = 0
        inboundQueue = []
        wasDisconnectedInGame = false
    }

    private func stopAll() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        advertiser = nil
        browser = nil
        session = nil
        peerID = nil
        foundHosts = []
    }

    // MARK: 로비 상태 전파

    func updateSettings(_ newSettings: RoomSettings) {
        guard isHost else { return }
        settings = newSettings
        myReady = false
        send(.settings(newSettings))
        sendPartyUpdate()
    }

    func updateParty(rosterIDs: [Int]) {
        myPartyIDs = rosterIDs
        myReady = false
        sendPartyUpdate()
    }

    func setReady(_ ready: Bool) {
        myReady = ready
        sendPartyUpdate()
    }

    func sendChat(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, isConnected else { return }
        chatLog.append("\(deviceName): \(trimmed)")
        send(.chat(text: trimmed))
    }

    private func sendPartyUpdate() {
        send(.party(rosterIDs: myPartyIDs, ready: myReady))
    }

    // 호스트가 시작을 확정한다. 게스트에게 설정을 보내고 양쪽 다
    // 같은 시드/파티로 보드 화면에 들어간다.
    func beginGame(_ setup: RoomGameSetup) {
        guard isHost else { return }
        self.setup = setup
        inGame = true
        lastAppliedSeq = 0
        send(.start(setup))
    }

    // MARK: 게임 동기화

    func requestAction(_ action: GameAction) {
        send(.actionRequest(baseSeq: lastAppliedSeq, action: action))
    }

    // 호스트가 적용한 행동을 전파한다. 순서 번호는 여기서 매긴다.
    func broadcastApplied(action: GameAction, checksum: String) {
        lastAppliedSeq += 1
        send(.actionApplied(seq: lastAppliedSeq, action: action,
                            checksum: checksum))
    }

    func noteApplied(seq: Int) {
        lastAppliedSeq = max(lastAppliedSeq, seq)
    }

    // 스냅샷으로 맞출 때는 호스트 번호를 그대로 따른다.
    func resetAppliedSeq(_ seq: Int) {
        lastAppliedSeq = seq
    }

    func requestSnapshot() {
        send(.snapshotRequest)
    }

    func sendSnapshot(engine: GameEngine) {
        send(.snapshot(seq: lastAppliedSeq, engine: engine,
                       checksum: engine.syncChecksum))
    }

    func takeInbound() -> [RoomMessage] {
        let messages = inboundQueue
        inboundQueue = []
        return messages
    }

    private func enqueue(_ message: RoomMessage) {
        inboundQueue.append(message)
        inboundVersion += 1
    }

    private func send(_ message: RoomMessage) {
        guard let session, !session.connectedPeers.isEmpty else { return }
        let envelope = RoomEnvelope(message: message)
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        try? session.send(data, toPeers: session.connectedPeers,
                          with: .reliable)
    }

    private func sendHello() {
        send(.hello(deviceName: deviceName,
                    fingerprint: localFingerprint, inGame: inGame))
    }

    // MARK: 수신 처리 (메인 액터)

    private func handleConnected(peer: MCPeerID) {
        peerName = peer.displayName
        connection = .connected
        statusMessage = "\(peer.displayName)와(과) 연결됐어."
        chatLog.append("[안내] \(peer.displayName) 입장")
        sendHello()
        if isHost {
            // 게스트가 늦게 들어와도 현재 설정을 바로 받게 한다.
            send(.settings(settings))
        }
        // 연결 전에 골라둔 파티도 상대에게 알린다.
        sendPartyUpdate()
        if inGame, wasDisconnectedInGame {
            wasDisconnectedInGame = false
            if !isHost {
                // 재연결한 게스트는 호스트 스냅샷으로 상태를 맞춘다.
                requestSnapshot()
            }
        }
    }

    private func handleDisconnected(peer: MCPeerID) {
        peerFingerprint = nil
        peerReady = false
        if inGame {
            wasDisconnectedInGame = true
            connection = .disconnected
            statusMessage = isHost
                ? "상대 연결이 끊겼어. 다시 붙으면 이어서 할 수 있어."
                : "호스트 연결이 끊겼어. 다시 붙는 중이야."
            // 호스트는 광고를, 게스트는 탐색을 계속해 자동 재연결한다.
            if isHost, advertiser == nil, let peerID {
                let advertiser = MCNearbyServiceAdvertiser(
                    peer: peerID,
                    discoveryInfo: ["app": "4LEAF", "ver": "1"],
                    serviceType: Self.serviceType)
                advertiser.delegate = self
                self.advertiser = advertiser
                advertiser.startAdvertisingPeer()
            }
            if !isHost, browser == nil, let peerID {
                let browser = MCNearbyServiceBrowser(
                    peer: peerID, serviceType: Self.serviceType)
                browser.delegate = self
                self.browser = browser
                browser.startBrowsingForPeers()
            }
            if !isHost {
                // 탐색이 계속 돌고 있으면 foundPeer가 다시 오지 않을
                // 수 있어, 이미 본 호스트에게 잠시 뒤 다시 초대한다.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard self.inGame, self.wasDisconnectedInGame,
                          !self.isConnected,
                          let host = self.foundHosts.first(where: {
                              $0.name == self.peerName
                          })
                    else { return }
                    self.join(host)
                }
            }
        } else {
            connection = isHost ? .waiting : .browsing
            statusMessage = "\(peer.displayName) 연결이 끊겼어."
            peerPartyIDs = []
        }
    }

    private func handle(_ message: RoomMessage) {
        switch message {
        case .hello(let name, let fingerprint, _):
            peerName = name
            peerFingerprint = fingerprint
            if fingerprintMismatch {
                statusMessage = "dice.pak이 서로 달라. 같은 파일로 맞추고 다시 들어와줘."
            }
        case .settings(let newSettings):
            if !isHost {
                settings = newSettings
                myReady = false
                sendPartyUpdate()
            }
        case .party(let rosterIDs, let ready):
            peerPartyIDs = rosterIDs
            peerReady = ready
        case .start(let setup):
            if !isHost {
                self.setup = setup
                inGame = true
                lastAppliedSeq = 0
            }
        case .actionRequest, .actionApplied,
             .snapshotRequest, .snapshot:
            enqueue(message)
        case .chat(let text):
            chatLog.append("\(peerName): \(text)")
            if chatLog.count > 50 { chatLog.removeFirst(chatLog.count - 50) }
        case .leave:
            statusMessage = "상대가 방을 나갔어."
            if inGame {
                connection = .disconnected
                wasDisconnectedInGame = true
            }
        }
    }
}

// MARK: - MultipeerConnectivity 델리게이트
// 콜백은 임의 스레드에서 오므로 전부 메인 액터로 넘긴다.

extension RoomSession: MCSessionDelegate {
    nonisolated func session(_ session: MCSession,
                             peer peerID: MCPeerID,
                             didChange state: MCSessionState) {
        Task { @MainActor in
            switch state {
            case .connected:
                self.handleConnected(peer: peerID)
            case .notConnected:
                self.handleDisconnected(peer: peerID)
            case .connecting:
                self.connection = .connecting
            @unknown default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession,
                             didReceive data: Data,
                             fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            guard let envelope = try? JSONDecoder().decode(
                RoomEnvelope.self, from: data),
                  envelope.version == RoomEnvelope.currentVersion
            else { return }
            self.handle(envelope.message)
        }
    }

    nonisolated func session(_ session: MCSession,
                             didReceive stream: InputStream,
                             withName streamName: String,
                             fromPeer peerID: MCPeerID) {}

    nonisolated func session(_ session: MCSession,
                             didStartReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID,
                             with progress: Progress) {}

    nonisolated func session(_ session: MCSession,
                             didFinishReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID,
                             at localURL: URL?,
                             withError error: Error?) {}
}

extension RoomSession: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        Task { @MainActor in
            // 방에 이미 상대가 있으면 새 초대는 거절한다.
            // 게임 중 끊겼던 상대의 재초대는 받아준다.
            let occupied = !(self.session?.connectedPeers.isEmpty ?? true)
            if self.isHost, !occupied {
                invitationHandler(true, self.session)
            } else {
                invitationHandler(false, nil)
            }
        }
    }

    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor in
            self.statusMessage = "방을 열 수 없어. 로컬 네트워크 권한과 와이파이를 확인해줘."
        }
    }
}

extension RoomSession: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser,
                             foundPeer peerID: MCPeerID,
                             withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in
            guard info?["app"] == "4LEAF" else { return }
            if !self.foundHosts.contains(where: { $0.peer == peerID }) {
                self.foundHosts.append(FoundHost(peer: peerID))
            }
            // 게임 중 끊겼던 호스트가 다시 보이면 자동으로 붙는다.
            if self.inGame, self.wasDisconnectedInGame,
               peerID.displayName == self.peerName {
                self.join(FoundHost(peer: peerID))
            }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser,
                             lostPeer peerID: MCPeerID) {
        Task { @MainActor in
            self.foundHosts.removeAll { $0.peer == peerID }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser,
                             didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in
            self.statusMessage = "방을 찾을 수 없어. 로컬 네트워크 권한과 와이파이를 확인해줘."
        }
    }
}

// MARK: - 로비 화면

struct RoomLobbyView: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = RoomSession()
    @State private var deviceName = UIDevice.current.name
    @State private var myRoster: [Chessman] = []
    @State private var showingPartySelection = false
    @State private var navigateToGame = false
    @State private var chatText = ""

    private var settings: RoomSettings { session.settings }
    private var rosterValid: Bool {
        PartyRules.isValid(roster: myRoster, budget: settings.budget)
    }
    private var overlapIDs: Set<Int> {
        Set(myRoster.map(\.id)).intersection(session.peerPartyIDs)
    }
    private var canReady: Bool {
        session.isConnected && rosterValid && overlapIDs.isEmpty
            && !session.fingerprintMismatch && session.fingerprintKnown
    }
    private var canStart: Bool {
        session.isHost && canReady && session.myReady
            && session.peerReady
            && PartyRules.isValid(
                roster: peerRoster, budget: settings.budget)
            && settings.mapID != 0
    }
    private var peerRoster: [Chessman] {
        let byID = Dictionary(uniqueKeysWithValues:
            store.chessmen().map { ($0.id, $0) })
        return session.peerPartyIDs.compactMap { byID[$0] }
    }

    var body: some View {
        // 방 로비도 보드와 같은 4:3 무대(800x600 설계) 안에 둔다.
        // 내비게이션/시트/게임 이동은 무대 밖에 그대로 둔다.
        FourLeafStage(designScaled: true) {
            lobbyStage
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $navigateToGame) {
            if let setup = session.setup,
               let info = store.maps.first(where: { $0.id == setup.mapID }) {
                BoardView(info: info, room: session, roomSetup: setup)
            }
        }
        .sheet(isPresented: $showingPartySelection) {
            PartySelectionView(
                initialRoster: myRoster,
                initialBudget: settings.budget,
                initialPlayerCount: settings.playerCount,
                initialSlot: 1,
                roomMode: true) { roster, _, _, _ in
                myRoster = roster
                session.updateParty(rosterIDs: roster.map(\.id))
            }
        }
        .onAppear {
            // 게임이 끝나고 돌아온 경우 이전 파티 표시를 비운다.
            if session.role == .none { myRoster = [] }
            if settings.mapID == 0, let first = store.maps.first {
                var initial = settings
                initial.mapID = first.id
                // 호스트가 되기 전 기본값이라 전파는 하지 않는다.
                session.settings = initial
            }
        }
        .onChange(of: session.setup) { setup in
            if setup != nil { navigateToGame = true }
        }
        .onDisappear {
            // 보드 화면으로 넘어가는 중이면 세션을 유지한다.
            if !navigateToGame, session.role != .none, !session.inGame {
                session.leave()
            }
        }
    }

    // MARK: 무대 안 배치 (원작 방 화면 구도, 설계 크기 800x600)
    //
    // 왼쪽 PLAYER / 왼쪽 아래 ROOM INFO / 오른쪽 CHESSMAN INFO /
    // 그 아래 START / 하단 채팅+참가자. 방 만들기·찾기 전 상태와
    // 찾은 방 목록도 같은 무대 안에서 상태만 바꿔 보여준다.

    private var lobbyStage: some View {
        ZStack {
            DiceTheme.deep
            // 원작 대기실 배경(D1WaitRoom.gif). 없으면 보라색 폴백.
            DiceResourceImage(entry: "Gif/D1WaitRoom.gif")
                .scaledToFill()
                .frame(width: StageMetrics.designWidth,
                       height: StageMetrics.designHeight)
                .clipped()
                .opacity(0.85)
            Rectangle().fill(DiceTheme.deep.opacity(0.18))
            VStack(spacing: 0) {
                topBar.frame(height: 50)
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 8) {
                        playerPanel.frame(height: 205)
                        roomInfoPanel.frame(height: 187)
                    }
                    .frame(width: 317)
                    rightPanel
                        .frame(width: 463, height: 400)
                }
                .padding(.horizontal, 5)
                .frame(height: 400)
                startRow.frame(height: 50)
                HStack(spacing: 8) {
                    chatPanel.frame(width: 532)
                    participantPanel.frame(width: 252)
                }
                .padding(.horizontal, 4)
                .frame(height: 100)
            }
        }
        .frame(width: StageMetrics.designWidth,
               height: StageMetrics.designHeight)
        .clipped()
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    // 보라색 패널 틀. 제목 + 내용. 파티 선택과 같은 공통 틀.
    private func roomPanel<PanelContent: View>(
        title: String,
        @ViewBuilder content: @escaping () -> PanelContent
    ) -> some View {
        RoomPanel(title: title, content: content)
    }

    private var connectionStatus: String {
        switch session.role {
        case .none:
            return "대기실"
        case .host:
            return session.isConnected
                ? "\(session.peerName) 연결됨" : "상대 대기 중"
        case .guest:
            switch session.connection {
            case .connected:
                return "\(session.peerName) 연결됨"
            case .connecting:
                return "연결 중"
            case .disconnected:
                return "연결 끊김"
            default:
                return "방 찾는 중"
            }
        }
    }

    private var topBar: some View {
        RoomTopBar(status: connectionStatus) {
            if session.role != .none {
                session.leave()
                myRoster = []
            } else {
                dismiss()
            }
        }
    }

    private var playerPanel: some View {
        roomPanel(title: "PLAYER") {
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Text("ID").frame(width: 132, alignment: .leading)
                    Text("소환").frame(width: 58)
                    Text("팀").frame(width: 104, alignment: .leading)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(DiceTheme.accent)
                .frame(height: 16)
                ForEach(0..<8, id: \.self) { slot in
                    playerRow(slot: slot)
                }
            }
        }
    }

    private var mapCategoryLabel: String {
        guard let info = store.maps.first(
            where: { $0.id == settings.mapID }) else { return "초급" }
        return ["초급", "중급", "고급"][min(2, max(0, info.category))]
    }

    private var roomInfoPanel: some View {
        roomPanel(title: "ROOM INFO") {
            VStack(alignment: .leading, spacing: 7) {
                roomInfoRow(label: "MAP") {
                    pill(mapCategoryLabel, width: 82)
                    if session.isHost {
                        Picker("MAP", selection: mapBinding) {
                            ForEach(store.maps) { info in
                                Text(info.name).tag(info.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 118, height: 24)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(DiceTheme.panelDark.opacity(0.85)))
                    } else {
                        pill(session.role == .none
                             ? "방을 만들면 설정" : mapName, width: 118)
                    }
                }
                roomInfoRow(label: "인원") {
                    pill("\(settings.playerCount)", width: 82)
                    if session.isHost {
                        Stepper("", value: playerCountBinding, in: 2...8)
                            .labelsHidden()
                            .controlSize(.small)
                    } else if session.role == .none {
                        TextField("내 이름", text: $deviceName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13))
                            .frame(width: 118)
                    }
                }
                roomInfoRow(label: "스타일") {
                    pill("NORM.", width: 82)
                    if session.isHost {
                        Picker("소환 제한", selection: budgetBinding) {
                            ForEach(PartyRules.budgets, id: \.self) {
                                Text("\($0)").tag($0)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                        .controlSize(.small)
                    } else {
                        pill("소환 \(settings.budget)", width: 118)
                    }
                }
                roomInfoRow(label: "공개여부") {
                    pill("공개", width: 82)
                    pill("로컬 와이파이", width: 118)
                }
                HStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "house.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(.orange)
                    Button("다시만들기") {
                        myRoster = []
                        if session.role != .none {
                            session.updateParty(rosterIDs: [])
                            session.setReady(false)
                        }
                    }
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(DiceTheme.accent)
                    .buttonStyle(.plain)
                    Spacer()
                }
                .frame(height: 42)
            }
        }
    }

    @ViewBuilder
    private func roomInfoRow<RowContent: View>(
        label: String,
        @ViewBuilder content: () -> RowContent
    ) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Circle().fill(DiceTheme.pink)
                    .frame(width: 7, height: 7)
                Text(label)
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(DiceTheme.accent)
            }
            .frame(width: 72, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
        .frame(height: 24)
    }

    private func pill(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(width: width, height: 24)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(DiceTheme.panelDark.opacity(0.85)))
    }

    // 오른쪽 큰 패널은 상태와 무관하게 CHESSMAN INFO 표 구도를
    // 유지한다. 방 찾기 중에는 표 자리에 찾은 방 목록이 뜬다.
    private var rightPanel: some View {
        roomPanel(title: "CHESSMAN INFO") {
            chessmanContent
        }
    }

    private var sortedChessmen: [Chessman] {
        store.chessmen().sorted { $0.summonPoint > $1.summonPoint }
    }

    private var chessmanContent: some View {
        VStack(spacing: 4) {
            ChessmanTableHeader()
            Group {
                if session.role == .guest, !session.isConnected {
                    foundRoomsContent
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(sortedChessmen) { chessman in
                                Button {
                                    showingPartySelection = true
                                } label: {
                                    ChessmanTableRow(
                                        chessman: chessman,
                                        abilityName: store
                                            .abilityNames()[
                                                chessman.abilityID]
                                            ?? "없음",
                                        selected: myRoster
                                            .contains(chessman),
                                        leader: myRoster.first
                                            == chessman)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .frame(height: 216)
            HStack(spacing: 10) {
                Text("사용량")
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(DiceTheme.pink)
                Text("\(PartyRules.totalSummonPoint(myRoster))/\(settings.budget)")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 110, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8)
                        .fill(DiceTheme.panelDark.opacity(0.9)))
                if session.role != .none, session.isConnected {
                    Toggle(isOn: readyBinding) {
                        Text("준비")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .fixedSize()
                    .controlSize(.small)
                    .disabled(!canReady && !session.myReady)
                }
                Spacer()
                Button {
                    showingPartySelection = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.down")
                        Text("선택")
                    }
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(DiceTheme.accent)
                    .frame(width: 92, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8)
                        .fill(DiceTheme.panelDark.opacity(0.9)))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke(DiceTheme.accent.opacity(0.8),
                                lineWidth: 1.5))
                }
                .buttonStyle(.plain)
            }
            .frame(height: 30)
            SelectedPartyRows(roster: myRoster)
            if session.fingerprintMismatch {
                Text("dice.pak이 서로 달라. 같은 파일로 맞추고 다시 들어와줘.")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            } else if session.isConnected {
                Text(peerPartyText)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            } else if session.role == .none {
                Text("같은 와이파이에서 방을 만들거나 찾아 들어가줘.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
        }
    }

    private var foundRoomsContent: some View {
        ScrollView {
            VStack(spacing: 6) {
                if session.foundHosts.isEmpty {
                    Text("아직 방이 없어. 상대가 방을 만들면 여기 떠.")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                }
                ForEach(session.foundHosts) { host in
                    Button {
                        session.join(host)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.2.fill")
                            Text(host.name)
                                .font(.system(size: 17, weight: .semibold))
                                .lineLimit(1)
                            Spacer()
                            Text(session.connection == .connecting
                                 ? "연결 중" : "들어가기")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(DiceTheme.accent)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(DiceTheme.panelDark.opacity(0.8),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(DiceTheme.panelLight.opacity(0.6),
                                    lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(session.connection == .connecting)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // CHESSMAN INFO 아래 START 자리. 사진처럼 주사위 두 개와
    // 분홍 START를 가운데 둔다. 상태에 따라 방 만들기/찾기,
    // START, 대기 안내로 바뀐다.
    private var startRow: some View {
        HStack(spacing: 14) {
            if session.role == .none {
                Button {
                    prepare()
                    session.startHosting()
                } label: {
                    Text("방 만들기")
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: 150, height: 42)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(DiceTheme.pink.opacity(0.9)))
                }
                .buttonStyle(.plain)
                Button {
                    prepare()
                    session.startBrowsing()
                } label: {
                    Text("방 찾기")
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: 150, height: 42)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(DiceTheme.panelLight.opacity(0.9)))
                }
                .buttonStyle(.plain)
            } else {
                Text(startHint)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 2)
                    .lineLimit(2)
                    .frame(width: 300, alignment: .leading)
                Spacer()
                DieView(value: 1, size: 38)
                Button {
                    startGame()
                } label: {
                    ZStack {
                        DiceResourceImage(
                            entry: "Gif/D1BtnStart.gif",
                            crop: CGRect(x: canStart ? 380 : 0,
                                         y: 0, width: 190,
                                         height: 36))
                            .scaledToFit()
                            .frame(width: 150, height: 34)
                        if store.uiImage(entry: "Gif/D1BtnStart.gif")
                            == nil {
                            Text("START")
                                .font(.system(size: 34, weight: .heavy,
                                              design: .rounded).italic())
                                .foregroundStyle(DiceTheme.pink)
                                .shadow(color: .white, radius: 1)
                                .shadow(color: .black, radius: 2)
                        }
                    }
                    .frame(width: 160, height: 44)
                    .opacity(session.isHost
                             ? (canStart ? 1 : 0.45) : 0.65)
                }
                .buttonStyle(.plain)
                .disabled(!canStart)
                DieView(value: 5, size: 38)
            }
        }
        .padding(.horizontal, 18)
        .frame(width: StageMetrics.designWidth, height: 50)
    }

    private var startHint: String {
        if session.isHost {
            if canStart { return "둘 다 준비됐어. START를 눌러줘." }
            if session.isConnected {
                return "둘 다 파티를 고르고 준비를 누르면 시작할 수 있어."
            }
            return "상대가 들어오길 기다리는 중이야."
        }
        if session.isConnected {
            return session.myReady
                ? "호스트가 START를 누르길 기다리는 중이야."
                : "파티를 고르고 준비를 눌러줘."
        }
        return session.connection == .connecting
            ? "방에 들어가는 중이야."
            : "찾은 방에서 방을 골라 들어가줘."
    }

    // 하단 왼쪽 채팅 창. 사진처럼 흰 바탕에 검은 글자다.
    private var chatPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if !session.statusMessage.isEmpty {
                            Text(session.statusMessage)
                                .font(.system(size: 13))
                                .foregroundStyle(
                                    session.fingerprintMismatch
                                        ? .orange : .black.opacity(0.75))
                        }
                        if session.chatLog.isEmpty,
                           session.statusMessage.isEmpty {
                            Text(session.role == .none
                                 ? "컴퓨터1 : [안내] 같은 와이파이에서 방을 만들거나 찾아줘."
                                 : "아직 채팅이 없어.")
                                .font(.system(size: 13))
                                .foregroundStyle(.black.opacity(0.75))
                        }
                        ForEach(Array(session.chatLog.suffix(20)
                                        .enumerated()),
                                id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 14))
                                .foregroundStyle(.black)
                        }
                        Color.clear
                            .frame(height: 1)
                            .id("chatBottom")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear {
                    proxy.scrollTo("chatBottom", anchor: .bottom)
                }
                .onChange(of: session.chatLog.count) { _ in
                    proxy.scrollTo("chatBottom", anchor: .bottom)
                }
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 8) {
                TextField("채팅 입력", text: $chatText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 14))
                    .foregroundStyle(.black)
                    .disabled(!session.isConnected)
                    .onSubmit { sendChat() }
                Button("보내기") { sendChat() }
                    .buttonStyle(.borderedProminent)
                    .tint(DiceTheme.panelLight)
                    .font(.system(size: 13, weight: .bold))
                    .disabled(!session.isConnected || chatText.isEmpty)
            }
            .frame(height: 30)
        }
        .padding(10)
        .frame(width: 532, height: 100, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 6).fill(.white))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .stroke(DiceTheme.panelLight, lineWidth: 1.5))
        .clipped()
    }

    private var displayPlayerCount: Int {
        min(8, max(2, settings.playerCount))
    }

    private var participantNames: [String] {
        (0..<displayPlayerCount).map { playerRowData(slot: $0).name }
    }

    // 하단 오른쪽 접속자 목록. 사진처럼 흰 바탕 2열이다.
    private var participantPanel: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), alignment: .leading),
                      GridItem(.flexible(), alignment: .leading)],
            alignment: .leading, spacing: 4) {
            ForEach(Array(participantNames.enumerated()),
                    id: \.offset) { _, name in
                Text(name)
                    .font(.system(size: 14))
                    .foregroundStyle(.black)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .frame(width: 252, height: 100, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 6).fill(.white))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .stroke(DiceTheme.panelLight, lineWidth: 1.5))
        .clipped()
    }

    // PLAYER 목록 한 줄: 1P 호스트, 2P 게스트, 나머지는 컴퓨터.
    // 방 만들기/찾기 전에는 내가 1P 자리에 이름 입력값으로 뜬다.
    private func playerRowData(slot: Int)
        -> (name: String, summon: String, ready: Bool?) {
        let isMe = session.role == .none
            ? slot == 0 : slot == session.localPlayerIndex
        switch slot {
        case 0, 1:
            if isMe {
                let trimmed = deviceName
                    .trimmingCharacters(in: .whitespaces)
                let myName = session.role == .none && !trimmed.isEmpty
                    ? trimmed : session.deviceName
                return (myName + " (나)",
                        session.role == .none || myRoster.isEmpty
                            ? "-" : "\(PartyRules.totalSummonPoint(myRoster))",
                        session.role == .none ? nil : session.myReady)
            } else if session.isConnected {
                return (session.peerName,
                        peerRoster.isEmpty
                            ? "-" : "\(PartyRules.totalSummonPoint(peerRoster))",
                        session.peerReady)
            } else {
                return ("대기 중", "-", nil)
            }
        default:
            return ("컴퓨터\(slot - 1)", "-", nil)
        }
    }

    @ViewBuilder
    private func playerRow(slot: Int) -> some View {
        let active = slot < displayPlayerCount
        let row = playerRowData(slot: slot)
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                ZStack {
                    DiceResourceImage(entry: "IMG/avatar.spr",
                                      frame: slot)
                        .scaledToFit()
                    if store.uiFrame(entry: "IMG/avatar.spr",
                                     frame: slot) == nil {
                        Text("\(slot + 1)P")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 32, height: 18)
                Text(active ? row.name : "")
                    .lineLimit(1)
                if active, let ready = row.ready {
                    Image(systemName: ready
                          ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12))
                        .foregroundStyle(ready
                                         ? .green
                                         : .white.opacity(0.5))
                }
            }
            .frame(width: 132, alignment: .leading)
            Text(active ? row.summon : "")
                .frame(width: 58)
            HStack {
                Text(active ? "나홀로" : "")
                Spacer()
                if active {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .frame(width: 104)
            Spacer(minLength: 0)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .frame(height: 19)
        .background(RoundedRectangle(cornerRadius: 5)
            .fill(DiceTheme.panelDark.opacity(active ? 0.78 : 0.45)))
    }

    private func sendChat() {
        session.sendChat(chatText)
        chatText = ""
    }

    private var mapName: String {
        store.maps.first { $0.id == settings.mapID }?.name ?? "-"
    }

    private var peerPartyText: String {
        let ready = session.peerReady ? "준비 완료" : "준비 중"
        if peerRoster.isEmpty {
            return "\(session.peerName): 파티 고르는 중 · \(ready)"
        }
        return "\(session.peerName): \(peerRoster.map(\.name).joined(separator: ", ")) · \(ready)"
    }

    private var mapBinding: Binding<Int> {
        Binding(get: { settings.mapID }, set: { value in
            var newSettings = settings
            newSettings.mapID = value
            session.updateSettings(newSettings)
        })
    }

    private var playerCountBinding: Binding<Int> {
        Binding(get: { settings.playerCount }, set: { value in
            var newSettings = settings
            newSettings.playerCount = min(8, max(2, value))
            session.updateSettings(newSettings)
        })
    }

    private var budgetBinding: Binding<Int> {
        Binding(get: { settings.budget }, set: { value in
            var newSettings = settings
            newSettings.budget = value
            session.updateSettings(newSettings)
        })
    }

    private var readyBinding: Binding<Bool> {
        Binding(get: { session.myReady }, set: { session.setReady($0) })
    }

    private func prepare() {
        session.prepare(
            deviceName: deviceName,
            fingerprint: store.archive?.fingerprint ?? "")
    }

    private func startGame() {
        guard canStart else { return }
        let seed = UInt64.random(in: 1...UInt64.max)
        var usedIDs = Set(myRoster.map(\.id))
            .union(session.peerPartyIDs)
        var parties: [[Int]] = [myRoster.map(\.id),
                                session.peerPartyIDs]
        let computerCount = settings.playerCount - 2
        if computerCount > 0 {
            for index in 0..<computerCount {
                let computer = PartyRules.computerRoster(
                    from: store.chessmen(), budget: settings.budget,
                    seed: seed &+ UInt64(index + 2) &* 0x9E37_79B9,
                    excluding: usedIDs)
                usedIDs.formUnion(computer.map(\.id))
                parties.append(computer.map(\.id))
            }
        }
        var hostName = session.deviceName
        var guestName = session.peerName
        if hostName == guestName {
            hostName += " (호스트)"
            guestName += " (게스트)"
        }
        let names = [hostName, guestName]
            + (0..<computerCount).map { "컴퓨터 \($0 + 1)" }
        let setup = RoomGameSetup(
            mapID: settings.mapID, seed: seed,
            budget: settings.budget, parties: parties, names: names)
        session.beginGame(setup)
        navigateToGame = true
    }
}
