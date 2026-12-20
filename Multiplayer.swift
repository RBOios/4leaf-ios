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
//
// 원본 근거(2026-12-20 대조): 방 만들기 필드는 원본
// Dice/Dialog.pak의 CEdit.gif(337x287: 방제/인원/공개여부
// 공개·비공개/패스워드/최대소환수치/게임스타일 노멀·팀플레이/
// 맵선택 초급·중급·고급/맵정보)와 Dice/Gif.pak의
// D1CBack.gif(404x408: 제목/인원/공개여부/패스워드/최대 소환수치/
// 게임 스타일/맵 선택/맵 정보/만들기·취소), D1Lobby.gif
// (ROOM SELECT 방번호·공개여부·인원·제목, ROOM INFO 방제·방장·
// 인원·MAP·소환수치·스타일 노멀/팀·공개여부 공개/비공개),
// 대기실 D1WaitRoom.gif와 references/room-screen.png의
// PLAYER 팀 열("나홀로")이다. 참고 영상 6개(reference,
// battle-death, dice-roll, battle-light, battle-dice,
// original-gameplay)에는 방 만들기/로비 장면이 없고 게임
// 진행·전투·주사위만 있어, 이 단계의 화면 근거는 위 자원과
// 사진이며 영상은 전투 제출 카드 등 동기화 대상 확인에만 쓴다.
// 패스워드 길이/팀 개수/이름·채팅 길이 상한은 원본에서 확정할
// 수 없어 아래 RoomLimits에 추정값으로 모아뒀다.

// MARK: - 방 프로토콜

enum RoomLimits {
    static let playerName = 16
    static let roomTitle = 24
    static let chatText = 200
    static let password = 16
    static let chatLogLines = 50
    static let maxTeams = 4
    static let maxEnvelopeBytes = 2_000_000

    static func cleaned(_ text: String, maxLength: Int) -> String {
        let noControls = text.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0)
        }
        let trimmed = String(String.UnicodeScalarView(noControls))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(maxLength))
    }

    static func cleanedName(_ text: String) -> String {
        cleaned(text, maxLength: playerName)
    }
}

enum RoomVisibility: String, Codable, Equatable {
    case `public`, `private`
}

enum RoomGameStyle: String, Codable, Equatable {
    case normal, team
}

struct RoomSettings: Codable, Equatable {
    var mapID: Int = 0
    var playerCount: Int = 2 // 전체 2~8명 (호스트+게스트+컴퓨터)
    var budget: Int = PartyRules.defaultBudget
    // 아래는 원본 방 만들기(CEdit/D1CBack) 필드다. 구버전
    // 메시지에 없어도 기본값으로 읽히게 아래에서 직접 디코딩한다.
    var title: String = ""
    var visibility: RoomVisibility = .public
    // 패스워드 자체는 설정으로 전파하지 않는다. 호스트만 들고
    // 있고, 게스트에게는 필요 여부만 알린다.
    var hasPassword: Bool = false
    var style: RoomGameStyle = .normal
    var mapCategory: Int = 0 // 0 초급 / 1 중급 / 2 고급 (CEdit)
    // 슬롯별 팀 번호. -1은 나홀로(노멀 기본), 0...은 팀이다.
    // 길이는 playerCount와 같아야 한다.
    var teamAssignments: [Int] = [-1, -1]
    var roomID: String = ""

    private enum CodingKeys: String, CodingKey {
        case mapID, playerCount, budget, title, visibility
        case hasPassword, style, mapCategory, teamAssignments, roomID
    }

    init(mapID: Int = 0, playerCount: Int = 2,
         budget: Int = PartyRules.defaultBudget,
         title: String = "",
         visibility: RoomVisibility = .public,
         hasPassword: Bool = false,
         style: RoomGameStyle = .normal,
         mapCategory: Int = 0,
         teamAssignments: [Int] = [-1, -1],
         roomID: String = "") {
        self.mapID = mapID
        self.playerCount = playerCount
        self.budget = budget
        self.title = title
        self.visibility = visibility
        self.hasPassword = hasPassword
        self.style = style
        self.mapCategory = mapCategory
        self.teamAssignments = teamAssignments
        self.roomID = roomID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mapID = try c.decodeIfPresent(Int.self, forKey: .mapID) ?? 0
        playerCount = try c.decodeIfPresent(
            Int.self, forKey: .playerCount) ?? 2
        budget = try c.decodeIfPresent(Int.self, forKey: .budget)
            ?? PartyRules.defaultBudget
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        visibility = try c.decodeIfPresent(
            RoomVisibility.self, forKey: .visibility) ?? .public
        hasPassword = try c.decodeIfPresent(
            Bool.self, forKey: .hasPassword) ?? false
        style = try c.decodeIfPresent(
            RoomGameStyle.self, forKey: .style) ?? .normal
        mapCategory = try c.decodeIfPresent(
            Int.self, forKey: .mapCategory) ?? 0
        teamAssignments = try c.decodeIfPresent(
            [Int].self, forKey: .teamAssignments) ?? []
        roomID = try c.decodeIfPresent(String.self, forKey: .roomID) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mapID, forKey: .mapID)
        try c.encode(playerCount, forKey: .playerCount)
        try c.encode(budget, forKey: .budget)
        try c.encode(title, forKey: .title)
        try c.encode(visibility, forKey: .visibility)
        try c.encode(hasPassword, forKey: .hasPassword)
        try c.encode(style, forKey: .style)
        try c.encode(mapCategory, forKey: .mapCategory)
        try c.encode(teamAssignments, forKey: .teamAssignments)
        try c.encode(roomID, forKey: .roomID)
    }

    // 범위 밖 값을 안전한 값으로 접는다. 깨진 설정이 와도
    // 로비가 크래시하거나 이상한 인원으로 시작하지 않게 한다.
    var sanitized: RoomSettings {
        var copy = self
        copy.playerCount = min(8, max(2, playerCount))
        if !PartyRules.budgets.contains(copy.budget) {
            copy.budget = PartyRules.defaultBudget
        }
        copy.mapID = max(0, mapID)
        copy.mapCategory = min(2, max(0, mapCategory))
        copy.title = RoomLimits.cleaned(
            title, maxLength: RoomLimits.roomTitle)
        copy.roomID = RoomLimits.cleaned(roomID, maxLength: 64)
        var teams = teamAssignments.prefix(copy.playerCount)
            .map { min(RoomLimits.maxTeams - 1, max(-1, $0)) }
        while teams.count < copy.playerCount {
            teams.append(copy.style == .team
                         ? teams.count % 2 : -1)
        }
        if copy.style == .normal {
            teams = Array(repeating: -1, count: copy.playerCount)
        }
        copy.teamAssignments = teams
        return copy
    }

    func validationError(validMapIDs: Set<Int>) -> String? {
        let clean = sanitized
        guard clean == self else { return "방 설정 값이 범위를 벗어났어" }
        if !validMapIDs.isEmpty, mapID != 0,
           !validMapIDs.contains(mapID) {
            return "지금 dice.pak에 없는 맵이야"
        }
        if style == .team {
            // 팀플레이는 최소 두 팀이 실제로 갈려야 한다.
            let used = Set(teamAssignments.filter { $0 >= 0 })
            guard used.count >= 2 else {
                return "팀플레이는 팀을 둘 이상 나눠야 해"
            }
        }
        return nil
    }
}

struct RoomGameSetup: Codable, Equatable {
    var mapID: Int
    var seed: UInt64
    var budget: Int
    var parties: [[Int]] // 플레이어별 체스맨 ID (0=호스트, 1=게스트, 2~=컴퓨터)
    var names: [String]
    var title: String = ""
    var style: RoomGameStyle = .normal
    var teamAssignments: [Int] = []
    var roomID: String = ""

    private enum CodingKeys: String, CodingKey {
        case mapID, seed, budget, parties, names
        case title, style, teamAssignments, roomID
    }

    init(mapID: Int, seed: UInt64, budget: Int,
         parties: [[Int]], names: [String],
         title: String = "", style: RoomGameStyle = .normal,
         teamAssignments: [Int] = [], roomID: String = "") {
        self.mapID = mapID
        self.seed = seed
        self.budget = budget
        self.parties = parties
        self.names = names
        self.title = title
        self.style = style
        self.teamAssignments = teamAssignments
        self.roomID = roomID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mapID = try c.decode(Int.self, forKey: .mapID)
        seed = try c.decode(UInt64.self, forKey: .seed)
        budget = try c.decode(Int.self, forKey: .budget)
        parties = try c.decode([[Int]].self, forKey: .parties)
        names = try c.decode([String].self, forKey: .names)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        style = try c.decodeIfPresent(
            RoomGameStyle.self, forKey: .style) ?? .normal
        teamAssignments = try c.decodeIfPresent(
            [Int].self, forKey: .teamAssignments) ?? []
        roomID = try c.decodeIfPresent(String.self, forKey: .roomID) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mapID, forKey: .mapID)
        try c.encode(seed, forKey: .seed)
        try c.encode(budget, forKey: .budget)
        try c.encode(parties, forKey: .parties)
        try c.encode(names, forKey: .names)
        try c.encode(title, forKey: .title)
        try c.encode(style, forKey: .style)
        try c.encode(teamAssignments, forKey: .teamAssignments)
        try c.encode(roomID, forKey: .roomID)
    }

    // 시작 전에 깨진 셋업을 걸러낸다. validChessmanIDs가 비어
    // 있으면 ID 존재 검사는 건너뛰고 구조 검사만 한다.
    func validationError(validMapIDs: Set<Int>,
                         validChessmanIDs: Set<Int>) -> String? {
        guard (2...8).contains(parties.count) else {
            return "인원수가 범위를 벗어났어"
        }
        guard names.count == parties.count else {
            return "이름 수가 인원과 맞지 않아"
        }
        guard PartyRules.budgets.contains(budget) else {
            return "최대 소환수치가 범위를 벗어났어"
        }
        guard mapID > 0 else { return "맵이 정해지지 않았어" }
        if !validMapIDs.isEmpty, !validMapIDs.contains(mapID) {
            return "지금 dice.pak에 없는 맵이야"
        }
        guard names.allSatisfy({
            !$0.isEmpty && $0.count <= RoomLimits.playerName + 8
        }) else { return "이름이 비었거나 너무 길어" }
        var seen: Set<Int> = []
        for party in parties {
            guard (1...PartyRules.maxRoster).contains(party.count)
            else { return "파티 인원이 범위를 벗어났어" }
            for id in party {
                guard id > 0 else { return "체스맨 번호가 깨졌어" }
                if !validChessmanIDs.isEmpty,
                   !validChessmanIDs.contains(id) {
                    return "지금 dice.pak에 없는 체스맨이 들어 있어"
                }
                guard seen.insert(id).inserted else {
                    return "같은 체스맨이 중복돼 있어"
                }
            }
        }
        if !teamAssignments.isEmpty {
            guard teamAssignments.count == parties.count,
                  teamAssignments.allSatisfy({
                      (-1..<RoomLimits.maxTeams).contains($0)
                  })
            else { return "팀 배정이 깨졌어" }
            if style == .team {
                let used = Set(teamAssignments.filter { $0 >= 0 })
                guard used.count >= 2 else {
                    return "팀플레이는 팀을 둘 이상 나눠야 해"
                }
            }
        } else if style == .team {
            return "팀 배정이 없어"
        }
        return nil
    }
}

// 초대 때 게스트가 붙여 보내는 정보. 표시 이름이 같아도
// playerToken으로 같은 기기인지 가리고, 비공개 방 패스워드는
// 연결을 받기 전에 호스트가 여기서 검사한다.
struct RoomJoinContext: Codable {
    var playerToken: String
    var password: String = ""
    var roomID: String = ""
}

enum RoomMessage: Codable {
    case hello(deviceName: String, fingerprint: String, inGame: Bool,
               playerToken: String, roomID: String)
    case settings(RoomSettings)
    case party(rosterIDs: [Int], ready: Bool)
    case start(RoomGameSetup)
    case actionRequest(baseSeq: Int, action: GameAction)
    case actionApplied(seq: Int, action: GameAction, checksum: String)
    case snapshotRequest
    case snapshot(seq: Int, engine: GameEngine, checksum: String)
    case chat(text: String)
    case leave
    // 전송 확인/생존 확인. ack가 안 오면 보낸 쪽이 다시 보낸다.
    case ack(messageID: String)
    case ping(nonce: Int)
    case pong(nonce: Int)

    var needsAck: Bool {
        switch self {
        case .start, .actionRequest, .actionApplied, .snapshot:
            return true
        default:
            return false
        }
    }

    var debugName: String {
        switch self {
        case .hello: return "hello"
        case .settings: return "settings"
        case .party: return "party"
        case .start: return "start"
        case .actionRequest: return "actionRequest"
        case .actionApplied: return "actionApplied"
        case .snapshotRequest: return "snapshotRequest"
        case .snapshot: return "snapshot"
        case .chat: return "chat"
        case .leave: return "leave"
        case .ack: return "ack"
        case .ping: return "ping"
        case .pong: return "pong"
        }
    }
}

struct RoomEnvelope: Codable {
    static let currentVersion = 1
    var version: Int = RoomEnvelope.currentVersion
    // 중복 방지용. 재전송해도 같은 ID라 받는 쪽이 한 번만
    // 처리하고 ack만 다시 보낸다.
    var messageID: String = UUID().uuidString
    var senderSeq: Int = 0
    var message: RoomMessage

    private enum CodingKeys: String, CodingKey {
        case version, messageID, senderSeq, message
    }

    init(message: RoomMessage, messageID: String = UUID().uuidString,
         senderSeq: Int = 0) {
        self.message = message
        self.messageID = messageID
        self.senderSeq = senderSeq
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
        messageID = try c.decodeIfPresent(
            String.self, forKey: .messageID) ?? ""
        senderSeq = try c.decodeIfPresent(
            Int.self, forKey: .senderSeq) ?? 0
        message = try c.decode(RoomMessage.self, forKey: .message)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(messageID, forKey: .messageID)
        try c.encode(senderSeq, forKey: .senderSeq)
        try c.encode(message, forKey: .message)
    }
}

// 스냅샷 구조 검증. 보드 화면이 players[로컬] 같은 인덱스를
// 바로 쓰므로, 깨진 스냅샷은 큐에 넣기 전에 여기서 막는다.
// ID 집합이 비어 있으면 존재 검사는 건너뛴다(연동 지점:
// RoomSession.prepare의 valid* 인자).
enum RoomSnapshotValidator {
    static func validationError(
        seq: Int, engine: GameEngine, checksum: String,
        expectedPlayerCount: Int?,
        validChessmanIDs: Set<Int>,
        validCardIDs: Set<Int>) -> String? {
        guard seq >= 0 else { return "순서 번호가 깨졌어" }
        guard checksum == engine.syncChecksum else {
            return "스냅샷 체크섬이 맞지 않아"
        }
        let players = engine.players
        guard (2...8).contains(players.count) else {
            return "인원수가 범위를 벗어났어"
        }
        if let expectedPlayerCount, expectedPlayerCount > 0,
           players.count != expectedPlayerCount {
            return "인원수가 방 설정과 달라"
        }
        guard engine.turn >= 1 else { return "턴 정보가 깨졌어" }
        guard engine.actionLog.count <= 100_000,
              engine.events.count <= 100_000 else {
            return "스냅샷이 너무 커"
        }
        let graph = engine.graph
        guard !graph.routes.isEmpty,
              graph.routes.allSatisfy({ !$0.isEmpty }) else {
            return "맵 정보가 깨졌어"
        }
        var seenChessmen: Set<Int> = []
        var seenUnitIDs: Set<Int> = []
        for (index, player) in players.enumerated() {
            guard player.id == index else {
                return "플레이어 순서가 깨졌어"
            }
            guard !player.units.isEmpty,
                  player.units.count <= PartyRules.maxRoster,
                  player.units.indices.contains(player.activeUnitIndex)
            else { return "말 정보가 깨졌어" }
            guard player.roster.count <= PartyRules.maxRoster else {
                return "파티 인원이 범위를 벗어났어"
            }
            guard player.displayName.count
                    <= RoomLimits.playerName + 8 else {
                return "이름이 너무 길어"
            }
            for unit in player.units {
                guard (1...PartyRules.maxPartySize)
                        .contains(unit.members.count) else {
                    return "합류 상태가 깨졌어"
                }
                guard seenUnitIDs.insert(
                        index * 1000 + unit.id).inserted else {
                    return "말 번호가 중복돼 있어"
                }
                guard graph.contains(unit.position),
                      unit.history.count <= 10_000,
                      unit.history.allSatisfy({ graph.contains($0) })
                else { return "말 위치가 맵 범위를 벗어났어" }
                for member in unit.members {
                    if !validChessmanIDs.isEmpty,
                       !validChessmanIDs.contains(member.id) {
                        return "지금 dice.pak에 없는 체스맨이 들어 있어"
                    }
                    guard seenChessmen.insert(member.id).inserted else {
                        return "같은 체스맨이 중복돼 있어"
                    }
                }
            }
            for card in player.cards where !validCardIDs.isEmpty {
                guard validCardIDs.contains(card.id) else {
                    return "지금 dice.pak에 없는 카드가 들어 있어"
                }
            }
        }
        for keeper in engine.keepers {
            guard keeper.owner == -1
                    || players.indices.contains(keeper.owner),
                  graph.contains(keeper.position) else {
                return "키퍼 정보가 깨졌어"
            }
        }
        for bomb in engine.bombs {
            guard players.indices.contains(bomb.owner),
                  graph.contains(bomb.position) else {
                return "왕폭탄 정보가 깨졌어"
            }
        }
        switch engine.phase {
        case .awaitingRoll(let player):
            guard players.indices.contains(player) else {
                return "차례 정보가 깨졌어"
            }
        case .awaitingBranch(let player, let unit, let options, _):
            guard players.indices.contains(player),
                  players[player].units.indices.contains(unit),
                  !options.isEmpty,
                  options.allSatisfy({ graph.contains($0) }) else {
                return "분기 정보가 깨졌어"
            }
        case .awaitingJoin(let player, let prompt):
            guard players.indices.contains(player),
                  players.indices.contains(prompt.player) else {
                return "합류 정보가 깨졌어"
            }
        case .awaitingBattle(let player, let context):
            guard players.indices.contains(player),
                  players.indices.contains(context.attacker),
                  players.indices.contains(context.decisionPlayer)
            else { return "전투 정보가 깨졌어" }
            if let defender = context.defenderPlayer {
                guard players.indices.contains(defender) else {
                    return "전투 정보가 깨졌어"
                }
            }
            let attackerUnits = players[context.attacker].units
            guard attackerUnits.contains(
                    where: { $0.id == context.attackerUnitID })
            else { return "전투 말 정보가 깨졌어" }
            if let defender = context.defenderPlayer,
               let defenderUnitID = context.defenderUnitID {
                guard players[defender].units.contains(
                        where: { $0.id == defenderUnitID }) else {
                    return "전투 말 정보가 깨졌어"
                }
            }
            guard context.usedCardPlayers.allSatisfy({
                      players.indices.contains($0)
                  }) else { return "전투 카드 정보가 깨졌어" }
            if let submitted = context.submittedEffects {
                guard submitted.keys.allSatisfy({
                          players.indices.contains($0)
                      }) else { return "전투 제출 카드 정보가 깨졌어" }
            }
        case .finished(let winner):
            guard players.indices.contains(winner) else {
                return "승자 정보가 깨졌어"
            }
        }
        return nil
    }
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

    enum DeliveryState: Equatable {
        case ok
        case retrying(String)
        case failed(String)
    }

    struct FoundHost: Identifiable {
        let id = UUID()
        let peer: MCPeerID
        // 광고 discoveryInfo에서 읽은 방 정보(D1Lobby ROOM INFO).
        var roomID: String = ""
        var title: String = ""
        var visibility: RoomVisibility = .public
        var hasPassword: Bool = false
        var style: RoomGameStyle = .normal
        var playerCount: Int = 2
        var mapCategory: Int = 0
        var name: String { peer.displayName }
        var displayTitle: String {
            title.isEmpty ? "\(name)의 방" : title
        }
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
    // 전송 실패를 조용히 버리지 않기 위한 표시 상태.
    @Published var deliveryState: DeliveryState = .ok
    @Published var heartbeatStale = false

    private(set) var deviceName = UIDevice.current.name
    private(set) var localFingerprint = ""
    private(set) var inGame = false
    private(set) var lastAppliedSeq = 0
    // 이 기기의 고정 식별자. 표시 이름이 같아도 재연결 상대를
    // 이 값으로 가린다. 앱을 지우면 바뀐다.
    private(set) var playerToken: String = {
        let key = "4leaf.room.playerToken"
        if let saved = UserDefaults.standard.string(forKey: key),
           !saved.isEmpty {
            return saved
        }
        let made = UUID().uuidString
        UserDefaults.standard.set(made, forKey: key)
        return made
    }()
    private(set) var peerToken: String?
    private(set) var roomID = ""
    // 호스트만 아는 방 패스워드. 전파하지 않는다.
    var hostPassword: String = "" {
        didSet {
            hostPassword = RoomLimits.cleaned(
                hostPassword, maxLength: RoomLimits.password)
        }
    }

    private var peerID: MCPeerID?
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var inboundQueue: [RoomMessage] = []
    private var wasDisconnectedInGame = false
    private var primaryPeer: MCPeerID?
    // 동시 초대 정원 강제: 먼저 받은 초대가 자리를 예약한다.
    private var reservedGuestToken: String?
    private var reservedAt: Date?
    private var knownGuestToken: String?
    private var validMapIDs: Set<Int> = []
    private var validChessmanIDs: Set<Int> = []
    private var validCardIDs: Set<Int> = []

    // 전송 신뢰성: ack 대기, 중복 방지, 하트비트.
    private struct PendingSend {
        var envelope: RoomEnvelope
        var attempts: Int
        var lastSentAt: Date
    }
    private var pendingAcks: [String: PendingSend] = [:]
    private var seenMessageIDs: [String] = []
    private var seenMessageIDSet: Set<String> = []
    private var senderSeq = 0
    private var lastHeardAt: Date?
    private var heartbeatTask: Task<Void, Never>?
    private var snapshotReRequestCount = 0
    private var joinAttemptID = 0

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
    // 사람 자리는 호스트+게스트 2명뿐이고 나머지는 컴퓨터다.
    var humanCapacity: Int { 2 }
    var connectedHumanCount: Int {
        1 + (session?.connectedPeers.count ?? 0)
    }

    // MARK: 방 만들기 / 찾기

    // valid* 집합을 넘기면 맵/체스맨/카드 존재 검사까지 한다.
    // 연동 지점: 로비 prepare에서 store.maps/chessmen/cardPool
    // ID를 넘겨주면 된다. 안 넘기면 구조 검사만 한다.
    func prepare(deviceName: String, fingerprint: String,
                 validMapIDs: Set<Int> = [],
                 validChessmanIDs: Set<Int> = [],
                 validCardIDs: Set<Int> = []) {
        let name = RoomLimits.cleanedName(deviceName)
        self.deviceName = name.isEmpty
            ? RoomLimits.cleanedName(UIDevice.current.name) : name
        localFingerprint = fingerprint
        self.validMapIDs = validMapIDs
        self.validChessmanIDs = validChessmanIDs
        self.validCardIDs = validCardIDs
    }

    private func makeSession() -> MCSession {
        let peer = MCPeerID(displayName: deviceName)
        peerID = peer
        // 암호화 필수. 양쪽 다 같은 빌드라 .optional로 낮출
        // 이유가 없고, 패스워드/행동이 평문으로 가지 않게 한다.
        let session = MCSession(peer: peer, securityIdentity: nil,
                                encryptionPreference: .required)
        session.delegate = self
        self.session = session
        return session
    }

    private func discoveryInfo() -> [String: String] {
        // discoveryInfo는 짧은 문자열만 실어 보낸다. 방제만
        // 잘라 넣고 패스워드는 절대 넣지 않는다.
        [
            "app": "4LEAF", "ver": "1",
            "room": roomID,
            "title": RoomLimits.cleaned(
                settings.title, maxLength: RoomLimits.roomTitle),
            "vis": settings.visibility.rawValue,
            "pw": settings.hasPassword ? "1" : "0",
            "style": settings.style.rawValue,
            "players": String(settings.playerCount),
            "mapCat": String(settings.mapCategory),
            "inGame": inGame ? "1" : "0",
        ]
    }

    private func startAdvertiser() {
        guard let peerID else { return }
        advertiser?.stopAdvertisingPeer()
        let advertiser = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: discoveryInfo(),
            serviceType: Self.serviceType)
        advertiser.delegate = self
        self.advertiser = advertiser
        advertiser.startAdvertisingPeer()
    }

    func startHosting() {
        stopAll()
        role = .host
        roomID = UUID().uuidString
        knownGuestToken = nil
        reservedGuestToken = nil
        settings = settings.sanitized
        settings.roomID = roomID
        settings.hasPassword = !hostPassword.isEmpty
            || settings.visibility == .private
                && settings.hasPassword
        _ = makeSession()
        startAdvertiser()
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

    func join(_ host: FoundHost, password: String = "") {
        guard let session, let browser else { return }
        guard !isConnected, connection != .connecting else {
            statusMessage = "이미 방에 연결 중이야."
            return
        }
        if host.hasPassword, password.isEmpty {
            statusMessage = "패스워드가 필요한 방이야. 패스워드를 입력해줘."
            return
        }
        connection = .connecting
        peerName = host.name
        roomID = host.roomID
        statusMessage = "\(host.displayTitle) 방에 들어가는 중이야."
        let context = RoomJoinContext(
            playerToken: playerToken,
            password: RoomLimits.cleaned(
                password, maxLength: RoomLimits.password),
            roomID: host.roomID)
        let data = try? JSONEncoder().encode(context)
        browser.invitePeer(host.peer, to: session,
                           withContext: data, timeout: 30)
        // 거절(정원/패스워드/이미 시작)은 게스트에게 이유가
        // 오지 않으므로 시간 초과로 안내한다.
        joinAttemptID += 1
        let attempt = joinAttemptID
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 31_000_000_000)
            guard self.joinAttemptID == attempt,
                  self.connection == .connecting else { return }
            self.connection = .browsing
            self.statusMessage =
                "방에 들어가지 못했어. 정원이 찼거나 패스워드가 다르거나 이미 시작한 방일 수 있어."
        }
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
        peerToken = nil
        knownGuestToken = nil
        reservedGuestToken = nil
        roomID = ""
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
        deliveryState = .ok
        heartbeatStale = false
        snapshotReRequestCount = 0
    }

    private func stopAll() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        advertiser = nil
        browser = nil
        session = nil
        peerID = nil
        primaryPeer = nil
        foundHosts = []
        pendingAcks = [:]
        seenMessageIDs = []
        seenMessageIDSet = []
        lastHeardAt = nil
    }

    // MARK: 로비 상태 전파

    func updateSettings(_ newSettings: RoomSettings) {
        guard isHost else { return }
        var clean = newSettings.sanitized
        clean.roomID = roomID
        clean.hasPassword = !hostPassword.isEmpty
        if let error = clean.validationError(validMapIDs: validMapIDs),
           clean.mapID != 0 {
            statusMessage = error
            return
        }
        settings = clean
        myReady = false
        send(.settings(clean))
        sendPartyUpdate()
        // 방제/공개여부 등이 바뀌면 광고 정보도 새로 낸다.
        if advertiser != nil { startAdvertiser() }
    }

    // 팀 배정만 바꾸는 편의 경로. UI 연동 지점: PLAYER 팀 열.
    func updateTeam(slot: Int, team: Int) {
        guard isHost, settings.teamAssignments.indices.contains(slot)
        else { return }
        var copy = settings
        copy.teamAssignments[slot] = team
        updateSettings(copy)
    }

    func updateParty(rosterIDs: [Int]) {
        let clean = Self.cleanedRoster(
            rosterIDs, validChessmanIDs: validChessmanIDs)
        myPartyIDs = clean
        myReady = false
        sendPartyUpdate()
    }

    func setReady(_ ready: Bool) {
        if ready, myPartyIDs.isEmpty {
            statusMessage = "파티를 먼저 골라줘."
            myReady = false
            sendPartyUpdate()
            return
        }
        myReady = ready
        sendPartyUpdate()
    }

    func sendChat(_ text: String) {
        let trimmed = RoomLimits.cleaned(
            text, maxLength: RoomLimits.chatText)
        guard !trimmed.isEmpty, isConnected else { return }
        appendChat("\(deviceName): \(trimmed)")
        send(.chat(text: trimmed))
    }

    private func appendChat(_ line: String) {
        chatLog.append(line)
        if chatLog.count > RoomLimits.chatLogLines {
            chatLog.removeFirst(chatLog.count - RoomLimits.chatLogLines)
        }
    }

    private func sendPartyUpdate() {
        send(.party(rosterIDs: myPartyIDs, ready: myReady))
    }

    static func cleanedRoster(_ rosterIDs: [Int],
                              validChessmanIDs: Set<Int>) -> [Int] {
        var seen: Set<Int> = []
        var out: [Int] = []
        for id in rosterIDs where id > 0 {
            if !validChessmanIDs.isEmpty,
               !validChessmanIDs.contains(id) { continue }
            if seen.insert(id).inserted { out.append(id) }
            if out.count >= PartyRules.maxRoster { break }
        }
        return out
    }

    // 호스트가 시작을 확정한다. 게스트에게 설정을 보내고 양쪽 다
    // 같은 시드/파티로 보드 화면에 들어간다.
    @discardableResult
    func beginGame(_ setup: RoomGameSetup) -> Bool {
        guard isHost else { return false }
        var setup = setup
        if setup.teamAssignments.isEmpty {
            setup.teamAssignments = settings.teamAssignments
        }
        if setup.title.isEmpty { setup.title = settings.title }
        setup.style = settings.style
        setup.roomID = roomID
        if let error = setup.validationError(
            validMapIDs: validMapIDs,
            validChessmanIDs: validChessmanIDs) {
            statusMessage = "시작할 수 없어. \(error)."
            return false
        }
        self.setup = setup
        inGame = true
        lastAppliedSeq = 0
        snapshotReRequestCount = 0
        send(.start(setup))
        if advertiser != nil { startAdvertiser() }
        return true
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
        snapshotReRequestCount = 0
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

    // MARK: 전송 (ack/재전송/중복 방지)

    @discardableResult
    private func send(_ message: RoomMessage) -> Bool {
        senderSeq += 1
        let envelope = RoomEnvelope(
            message: message, senderSeq: senderSeq)
        return transmit(envelope, isRetry: false)
    }

    @discardableResult
    private func transmit(_ envelope: RoomEnvelope,
                          isRetry: Bool) -> Bool {
        guard let session, !session.connectedPeers.isEmpty else {
            if envelope.message.needsAck {
                // 끊긴 동안의 중요 메시지는 버리지 않고 들고
                // 있다가 재연결 때 다시 보낸다.
                pendingAcks[envelope.messageID] = PendingSend(
                    envelope: envelope, attempts: 0,
                    lastSentAt: Date())
                deliveryState = .retrying(
                    "연결이 없어서 \(envelope.message.debugName) 전송을 기다리는 중이야.")
            }
            return false
        }
        let data: Data
        do {
            data = try JSONEncoder().encode(envelope)
        } catch {
            deliveryState = .failed("메시지를 만들지 못했어.")
            statusMessage = "메시지를 만들지 못했어."
            return false
        }
        guard data.count <= RoomLimits.maxEnvelopeBytes else {
            deliveryState = .failed("메시지가 너무 커서 보내지 못했어.")
            statusMessage = "메시지가 너무 커서 보내지 못했어."
            return false
        }
        do {
            try session.send(data, toPeers: session.connectedPeers,
                             with: .reliable)
        } catch {
            if envelope.message.needsAck {
                pendingAcks[envelope.messageID] = PendingSend(
                    envelope: envelope,
                    attempts: isRetry
                        ? (pendingAcks[envelope.messageID]?.attempts ?? 0)
                        : 0,
                    lastSentAt: Date())
            }
            deliveryState = .failed(
                "전송에 실패했어. 연결을 확인해줘. (\(envelope.message.debugName))")
            statusMessage = "전송에 실패했어. 연결을 확인해줘."
            return false
        }
        if envelope.message.needsAck {
            let attempts = pendingAcks[envelope.messageID]?.attempts ?? 0
            pendingAcks[envelope.messageID] = PendingSend(
                envelope: envelope, attempts: attempts,
                lastSentAt: Date())
        }
        return true
    }

    // 실패한 중요 메시지를 사용자가/화면이 다시 보낼 수 있게 한다.
    func retryPendingSends() {
        for pending in pendingAcks.values {
            var copy = pending
            copy.attempts = 0
            pendingAcks[pending.envelope.messageID] = copy
            transmit(pending.envelope, isRetry: true)
        }
        if pendingAcks.isEmpty { deliveryState = .ok }
    }

    private func startHeartbeat() {
        heartbeatTask?.cancel()
        lastHeardAt = Date()
        heartbeatStale = false
        heartbeatTask = Task { @MainActor in
            var nonce = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, self.isConnected else {
                    continue
                }
                nonce += 1
                if nonce % 3 == 0 {
                    self.send(.ping(nonce: nonce))
                }
                self.retryOverdueSends()
                if let last = self.lastHeardAt,
                   Date().timeIntervalSince(last) > 15 {
                    if !self.heartbeatStale {
                        self.heartbeatStale = true
                        self.statusMessage =
                            "상대 응답이 없어. 와이파이 연결을 확인해줘. 끊기면 자동으로 다시 붙어."
                    }
                }
            }
        }
    }

    private func retryOverdueSends() {
        let now = Date()
        for (id, pending) in pendingAcks {
            // 1, 2, 4, 8, 16초 간격으로 최대 5번 다시 보낸다.
            let wait = pow(2.0, Double(min(pending.attempts, 4)))
            guard now.timeIntervalSince(pending.lastSentAt) >= wait
            else { continue }
            if pending.attempts >= 5 {
                deliveryState = .failed(
                    "\(pending.envelope.message.debugName) 전송 확인이 안 와. 연결을 확인하고 다시 시도해줘.")
                statusMessage =
                    "전송 확인이 안 와. 연결을 확인해줘."
                // 버리지 않는다. 재연결/수동 재시도 때 다시 간다.
                var copy = pending
                copy.lastSentAt = now
                copy.attempts = 5
                pendingAcks[id] = copy
                continue
            }
            var copy = pending
            copy.attempts += 1
            copy.lastSentAt = now
            pendingAcks[id] = copy
            deliveryState = .retrying(
                "\(pending.envelope.message.debugName) 다시 보내는 중이야. (\(copy.attempts)/5)")
            transmit(pending.envelope, isRetry: true)
        }
    }

    private func sendHello() {
        send(.hello(deviceName: deviceName,
                    fingerprint: localFingerprint, inGame: inGame,
                    playerToken: playerToken, roomID: roomID))
    }

    // MARK: 수신 처리 (메인 액터)

    private func handleConnected(peer: MCPeerID) {
        if let primaryPeer, primaryPeer != peer {
            // 정원 밖 세 번째 기기가 어떻게든 붙으면 그쪽
            // 메시지는 무시한다. 세션을 끊으면 원래 상대까지
            // 끊기므로 초대 단계 거절이 1차 방어다.
            statusMessage = "정원 밖 기기 연결을 무시했어."
            return
        }
        primaryPeer = peer
        peerName = peer.displayName
        connection = .connected
        statusMessage = "\(peer.displayName)와(과) 연결됐어."
        appendChat("[안내] \(peer.displayName) 입장")
        startHeartbeat()
        sendHello()
        if isHost {
            // 게스트가 늦게 들어와도 현재 설정을 바로 받게 한다.
            send(.settings(settings))
        }
        // 연결 전에 골라둔 파티도 상대에게 알린다.
        sendPartyUpdate()
        // 끊긴 동안 못 보낸 중요 메시지를 다시 보낸다.
        for pending in pendingAcks.values {
            transmit(pending.envelope, isRetry: true)
        }
        if inGame, wasDisconnectedInGame {
            wasDisconnectedInGame = false
            if !isHost {
                // 재연결한 게스트는 호스트 스냅샷으로 상태를 맞춘다.
                requestSnapshot()
            }
        }
    }

    private func handleDisconnected(peer: MCPeerID) {
        guard primaryPeer == nil || primaryPeer == peer else { return }
        primaryPeer = nil
        peerFingerprint = nil
        peerReady = false
        reservedGuestToken = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        if inGame {
            wasDisconnectedInGame = true
            connection = .disconnected
            statusMessage = isHost
                ? "상대 연결이 끊겼어. 다시 붙으면 이어서 할 수 있어."
                : "호스트 연결이 끊겼어. 다시 붙는 중이야."
            // 호스트는 광고를, 게스트는 탐색을 계속해 자동 재연결한다.
            if isHost, let peerID {
                _ = peerID
                startAdvertiser()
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
                // 표시 이름이 아니라 roomID로 같은 방을 찾는다.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard self.inGame, self.wasDisconnectedInGame,
                          !self.isConnected,
                          let host = self.foundHosts.first(where: {
                              !self.roomID.isEmpty
                                  && $0.roomID == self.roomID
                          }) ?? self.foundHosts.first(where: {
                              self.roomID.isEmpty
                                  && $0.name == self.peerName
                          })
                    else { return }
                    self.join(host)
                }
            }
        } else {
            connection = isHost ? .waiting : .browsing
            statusMessage = "\(peer.displayName) 연결이 끊겼어."
            peerPartyIDs = []
            if isHost { knownGuestToken = nil }
        }
    }

    private func handle(_ message: RoomMessage) {
        switch message {
        case .hello(let name, let fingerprint, _,
                    let token, let helloRoomID):
            let cleanName = RoomLimits.cleanedName(name)
            if !cleanName.isEmpty { peerName = cleanName }
            peerFingerprint = fingerprint
            if !token.isEmpty {
                if token == playerToken {
                    statusMessage = "같은 기기끼리는 방 대전이 안 돼."
                }
                peerToken = token
                if isHost { knownGuestToken = token }
            }
            if !isHost, !helloRoomID.isEmpty {
                roomID = helloRoomID
            }
            if fingerprintMismatch {
                statusMessage = "dice.pak이 서로 달라. 같은 파일로 맞추고 다시 들어와줘."
            }
        case .settings(let newSettings):
            if !isHost {
                let clean = newSettings.sanitized
                if let error = clean.validationError(
                    validMapIDs: validMapIDs), clean.mapID != 0 {
                    statusMessage = "방 설정을 받지 못했어. \(error)."
                    return
                }
                settings = clean
                if !clean.roomID.isEmpty { roomID = clean.roomID }
                myReady = false
                sendPartyUpdate()
            }
        case .party(let rosterIDs, let ready):
            peerPartyIDs = Self.cleanedRoster(
                rosterIDs, validChessmanIDs: validChessmanIDs)
            // 빈 파티로 준비 완료가 될 수는 없다.
            peerReady = ready && !peerPartyIDs.isEmpty
        case .start(let setup):
            if !isHost {
                if let error = setup.validationError(
                    validMapIDs: validMapIDs,
                    validChessmanIDs: validChessmanIDs) {
                    statusMessage = "게임을 시작할 수 없어. \(error)."
                    return
                }
                if !roomID.isEmpty, !setup.roomID.isEmpty,
                   setup.roomID != roomID {
                    statusMessage = "다른 방의 시작 신호를 무시했어."
                    return
                }
                self.setup = setup
                inGame = true
                lastAppliedSeq = 0
                snapshotReRequestCount = 0
            }
        case .actionRequest, .actionApplied, .snapshotRequest:
            enqueue(message)
        case .snapshot(let seq, let engine, let checksum):
            // 깨진/오래된 스냅샷은 보드 화면까지 보내지 않는다.
            if seq < lastAppliedSeq {
                statusMessage = "오래된 스냅샷을 무시했어."
                return
            }
            let expected = setup?.parties.count
                ?? (inGame ? settings.playerCount : nil)
            if let error = RoomSnapshotValidator.validationError(
                seq: seq, engine: engine, checksum: checksum,
                expectedPlayerCount: expected,
                validChessmanIDs: validChessmanIDs,
                validCardIDs: validCardIDs) {
                statusMessage = "스냅샷을 받지 못했어. \(error)."
                if !isHost, snapshotReRequestCount < 3 {
                    snapshotReRequestCount += 1
                    requestSnapshot()
                }
                return
            }
            enqueue(message)
        case .chat(let text):
            let clean = RoomLimits.cleaned(
                text, maxLength: RoomLimits.chatText)
            if !clean.isEmpty {
                appendChat("\(peerName): \(clean)")
            }
        case .leave:
            statusMessage = "상대가 방을 나갔어."
            if inGame {
                connection = .disconnected
                wasDisconnectedInGame = true
            }
        case .ack(let messageID):
            pendingAcks.removeValue(forKey: messageID)
            if pendingAcks.isEmpty { deliveryState = .ok }
        case .ping(let nonce):
            send(.pong(nonce: nonce))
        case .pong:
            heartbeatStale = false
        }
    }

    // 초대 수락 판정. 정원/이미 시작/같은 슬롯 중복/패스워드를
    // 여기서 강제한다. 동시 초대는 먼저 예약한 쪽만 받는다.
    func shouldAcceptInvitation(context: Data?) -> Bool {
        guard isHost else { return false }
        let occupied = !(session?.connectedPeers.isEmpty ?? true)
        if occupied { return false }
        if let reservedAt, reservedGuestToken != nil,
           Date().timeIntervalSince(reservedAt) < 10 {
            return false
        }
        let join = context.flatMap {
            try? JSONDecoder().decode(RoomJoinContext.self, from: $0)
        }
        // 구버전 게스트(컨텍스트 없음)는 공개·시작 전 방만 받는다.
        guard let join, !join.playerToken.isEmpty else {
            return !inGame && !settings.hasPassword
                && settings.visibility == .public
        }
        if join.playerToken == playerToken { return false }
        if !roomID.isEmpty, !join.roomID.isEmpty,
           join.roomID != roomID { return false }
        if settings.hasPassword || settings.visibility == .private {
            guard !hostPassword.isEmpty,
                  join.password == hostPassword else { return false }
        }
        if inGame {
            // 시작 뒤에는 끊겼던 그 게스트만 다시 받는다.
            guard let knownGuestToken,
                  join.playerToken == knownGuestToken
            else { return false }
        } else if let knownGuestToken,
                  join.playerToken != knownGuestToken,
                  peerToken != nil {
            return false
        }
        reservedGuestToken = join.playerToken
        reservedAt = Date()
        knownGuestToken = join.playerToken
        return true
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
                if self.primaryPeer == nil {
                    self.connection = .connecting
                }
            @unknown default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession,
                             didReceive data: Data,
                             fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            guard data.count <= RoomLimits.maxEnvelopeBytes else {
                self.statusMessage = "너무 큰 메시지를 무시했어."
                return
            }
            if let primary = self.primaryPeer, primary != peerID {
                return
            }
            let envelope: RoomEnvelope
            do {
                envelope = try JSONDecoder().decode(
                    RoomEnvelope.self, from: data)
            } catch {
                self.statusMessage = "읽을 수 없는 메시지를 무시했어."
                return
            }
            guard envelope.version == RoomEnvelope.currentVersion
            else {
                self.statusMessage = "상대 앱 버전이 달라. 같은 빌드로 맞춰줘."
                return
            }
            self.lastHeardAt = Date()
            self.heartbeatStale = false
            // 중복 방지: 재전송된 중요 메시지는 ack만 다시
            // 보내고 두 번 처리하지 않는다.
            if !envelope.messageID.isEmpty,
               self.seenMessageIDSet.contains(envelope.messageID) {
                if envelope.message.needsAck {
                    self.send(.ack(messageID: envelope.messageID))
                }
                return
            }
            if !envelope.messageID.isEmpty {
                self.seenMessageIDSet.insert(envelope.messageID)
                self.seenMessageIDs.append(envelope.messageID)
                if self.seenMessageIDs.count > 512 {
                    let drop = self.seenMessageIDs.prefix(
                        self.seenMessageIDs.count - 512)
                    self.seenMessageIDSet.subtract(drop)
                    self.seenMessageIDs.removeFirst(drop.count)
                }
            }
            self.handle(envelope.message)
            if envelope.message.needsAck,
               !envelope.messageID.isEmpty {
                self.send(.ack(messageID: envelope.messageID))
            }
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
            if self.shouldAcceptInvitation(context: context) {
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
            var host = FoundHost(peer: peerID)
            host.roomID = info?["room"] ?? ""
            host.title = RoomLimits.cleaned(
                info?["title"] ?? "",
                maxLength: RoomLimits.roomTitle)
            host.visibility = RoomVisibility(
                rawValue: info?["vis"] ?? "") ?? .public
            host.hasPassword = info?["pw"] == "1"
                || host.visibility == .private
            host.style = RoomGameStyle(
                rawValue: info?["style"] ?? "") ?? .normal
            host.playerCount = min(
                8, max(2, Int(info?["players"] ?? "") ?? 2))
            host.mapCategory = min(
                2, max(0, Int(info?["mapCat"] ?? "") ?? 0))
            // 같은 방(roomID)은 이름이 같아도 하나로, 다른 방은
            // 이름이 같아도 따로 보여준다.
            if let index = self.foundHosts.firstIndex(where: {
                (!host.roomID.isEmpty && $0.roomID == host.roomID)
                    || $0.peer == peerID
            }) {
                self.foundHosts[index] = host
            } else {
                self.foundHosts.append(host)
            }
            // 게임 중 끊겼던 방이 다시 보이면 자동으로 붙는다.
            // 표시 이름이 아니라 roomID가 같을 때만이다.
            if self.inGame, self.wasDisconnectedInGame,
               !self.roomID.isEmpty, host.roomID == self.roomID {
                self.join(host)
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
    @State private var roomTitle = ""
    @State private var roomPassword = ""
    @State private var joinPassword = ""
    // 화면 비율에 따라 넓어지는 설계 폭(800 이상).
    @State private var stageWidthValue: CGFloat =
        StageMetrics.designWidth
    private var stageWidth: CGFloat {
        max(StageMetrics.designWidth, stageWidthValue)
    }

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
        // 방 로비도 보드와 같은 무대(세로 600 설계, 폭은
        // 화면 비율만큼 확장) 안에 둔다.
        // 내비게이션/시트/게임 이동은 무대 밖에 그대로 둔다.
        FourLeafStage(designScaled: true,
                      onDesignWidth: { width in
            if abs(width - stageWidthValue) > 0.5 {
                stageWidthValue = width
            }
        }) {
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
                .frame(width: stageWidth,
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
                        .frame(width: max(463, stageWidth - 337),
                               height: 400)
                }
                .padding(.horizontal, 5)
                .frame(height: 400)
                startRow.frame(height: 50)
                HStack(spacing: 8) {
                    chatPanel.frame(
                        width: max(532, stageWidth - 268))
                    participantPanel.frame(width: 252)
                }
                .padding(.horizontal, 4)
                .frame(height: 100)
            }
        }
        .frame(width: stageWidth,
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
            VStack(alignment: .leading, spacing: 4) {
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
                roomInfoRow(label: "방제") {
                    if session.role == .none || session.isHost {
                        TextField("방제", text: $roomTitle)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13))
                            .foregroundStyle(.black)
                            .frame(width: 200)
                            .onSubmit { applyRoomFields() }
                    } else {
                        pill(settings.title.isEmpty ? "방제 없음" : settings.title,
                             width: 200)
                    }
                }
                roomInfoRow(label: "스타일") {
                    if session.role == .none || session.isHost {
                        Picker("스타일", selection: styleBinding) {
                            Text("노멀").tag(RoomGameStyle.normal)
                            Text("팀플레이").tag(RoomGameStyle.team)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 82)
                        .controlSize(.small)
                    } else {
                        pill(settings.style == .team ? "팀플레이" : "노멀",
                             width: 82)
                    }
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
                    if session.role == .none || session.isHost {
                        Picker("공개여부", selection: visibilityBinding) {
                            Text("공개").tag(RoomVisibility.public)
                            Text("비공개").tag(RoomVisibility.private)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 82)
                        .controlSize(.small)
                        SecureField("패스워드", text: $roomPassword)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13))
                            .foregroundStyle(.black)
                            .frame(width: 118)
                            .onSubmit { applyRoomFields() }
                    } else {
                        pill(settings.visibility == .private
                             ? "비공개" : "공개", width: 82)
                        pill(settings.hasPassword
                             ? "패스워드 있음" : "로컬 와이파이", width: 118)
                    }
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
                SecureField("비공개 방 패스워드", text: $joinPassword)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .foregroundStyle(.black)
                ForEach(session.foundHosts) { host in
                    Button {
                        session.join(host, password: joinPassword)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.2.fill")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(host.displayTitle)
                                    .font(.system(size: 16, weight: .semibold))
                                    .lineLimit(1)
                                Text("\(host.name) · \(host.visibility == .private ? "비공개" : "공개")\(host.hasPassword ? " · 패스워드" : "") · \(host.style == .team ? "팀플레이" : "노멀") · \(host.playerCount)명 · \(["초급", "중급", "고급"][min(2, max(0, host.mapCategory))])")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.8))
                                    .lineLimit(1)
                            }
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
                    applyRoomFields()
                    if settings.visibility == .private,
                       roomPassword.isEmpty {
                        session.statusMessage = "비공개 방은 패스워드를 입력해줘."
                    } else {
                        session.startHosting()
                    }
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
        .frame(width: stageWidth, height: 50)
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
                        if session.heartbeatStale {
                            Text("상대 응답이 없어. 연결을 확인해줘.")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.orange)
                        }
                        switch session.deliveryState {
                        case .ok:
                            EmptyView()
                        case .retrying(let message), .failed(let message):
                            HStack {
                                Text(message)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.orange)
                                Button("다시 보내기") {
                                    session.retryPendingSends()
                                }
                                .font(.system(size: 12, weight: .bold))
                            }
                        }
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
        .frame(width: max(532, stageWidth - 268),
               height: 100, alignment: .topLeading)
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
            if active, session.isHost, settings.style == .team {
                Picker("팀", selection: teamBinding(slot: slot)) {
                    Text("나홀로").tag(-1)
                    ForEach(0..<4, id: \.self) { team in
                        Text("팀 \(team + 1)").tag(team)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 104)
                .controlSize(.small)
            } else {
                HStack {
                    Text(active
                         ? teamLabel(slot: slot) : "")
                    Spacer()
                }
                .frame(width: 104)
            }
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
            if let info = store.maps.first(where: { $0.id == value }) {
                newSettings.mapCategory = info.category
            }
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

    private var styleBinding: Binding<RoomGameStyle> {
        Binding(get: { settings.style }, set: { value in
            var newSettings = settings
            newSettings.style = value
            if session.isHost {
                session.updateSettings(newSettings)
            } else {
                session.settings = newSettings.sanitized
            }
        })
    }

    private var visibilityBinding: Binding<RoomVisibility> {
        Binding(get: { settings.visibility }, set: { value in
            var newSettings = settings
            newSettings.visibility = value
            if session.isHost {
                session.updateSettings(newSettings)
            } else {
                session.settings = newSettings.sanitized
            }
        })
    }

    private func teamBinding(slot: Int) -> Binding<Int> {
        Binding(
            get: {
                settings.teamAssignments.indices.contains(slot)
                    ? settings.teamAssignments[slot] : -1
            },
            set: { session.updateTeam(slot: slot, team: $0) })
    }

    private func teamLabel(slot: Int) -> String {
        guard settings.style == .team,
              settings.teamAssignments.indices.contains(slot),
              settings.teamAssignments[slot] >= 0 else {
            return "나홀로"
        }
        return "팀 \(settings.teamAssignments[slot] + 1)"
    }

    private func applyRoomFields() {
        session.hostPassword = roomPassword
        var newSettings = settings
        newSettings.title = roomTitle
        newSettings.hasPassword = !roomPassword.isEmpty
        if let info = store.maps.first(
            where: { $0.id == newSettings.mapID }) {
            newSettings.mapCategory = info.category
        }
        if session.isHost {
            session.updateSettings(newSettings)
        } else {
            session.settings = newSettings.sanitized
        }
    }

    private func prepare() {
        session.prepare(
            deviceName: deviceName,
            fingerprint: store.archive?.fingerprint ?? "",
            validMapIDs: Set(store.maps.map(\.id)),
            validChessmanIDs: Set(store.chessmen().map(\.id)),
            validCardIDs: Set(store.cardPool().map(\.id)))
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
        // 검증에 실패하면 이동하지 않고 이유를 상태 문구로 보여준다.
        if session.beginGame(setup) {
            navigateToGame = true
        }
    }
}
