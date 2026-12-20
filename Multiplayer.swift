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
// - 사람 자리는 방 설정 humanCount(2...playerCount)까지 늘릴 수
//   있고 나머지는 컴퓨터가 채운다. 호스트가 슬롯을 배정하고
//   참가자(아바타/파티/팀/연결) 상태를 전원에게 전파한다.
// - 채팅은 모두/동맹 채널이 있다. 동맹은 팀플레이 같은 팀에게만
//   전송되며, 게스트 동맹 채팅은 호스트가 같은 팀에게만 중계한다.
// - 스냅샷은 체크섬 계산 전에 구조/맵 범위를 검사하고, 이미 본
//   순서 번호보다 옛 스냅샷/행동은 롤백이라 버린다.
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
    // 원본 치비 아바타 SAva 14종(SAva00~06, SAva80~86).
    static let avatarCount = 14
    static let roomNumberLength = 6

    static func sanitizedAvatar(_ index: Int) -> Int {
        min(avatarCount - 1, max(0, index))
    }

    // 방번호는 로컬 광고에서 눈으로 찾고 입력하는 짧은 코드다.
    // 헷갈리는 0/O, 1/I를 뺀 대문자+숫자로 만든다.
    static func cleanedRoomNumber(_ text: String) -> String {
        let allowed = Set("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String(text.uppercased().filter { allowed.contains($0) }
            .prefix(roomNumberLength))
    }

    static func makeRoomNumber() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<roomNumberLength).map { _ in
            alphabet[Int.random(in: alphabet.indices)]
        })
    }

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

// 게임 중 채팅 채널. 원본 하단 채팅창(chatwnd.bmp 406x152)에
// 모두/동맹 구분을 얹은 프로토콜 모델이다. 동맹은 팀플레이에서
// 같은 팀 슬롯끼리만 오가고, 호스트가 중계할 때도 같은 팀
// 게스트에게만 보낸다(다른 팀 기기에는 전송 자체를 하지 않는다).
enum RoomChatChannel: String, Codable, Equatable {
    case all, alliance

    var label: String { self == .all ? "모두" : "동맹" }
}

struct RoomChatEntry: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var channel: RoomChatChannel = .all
    var senderSlot: Int = -1 // -1은 구버전/안내 메시지
    var senderName: String = ""
    var team: Int = -1
    var text: String = ""
    var isMine: Bool = false

    var displayLine: String {
        let prefix = channel == .alliance ? "[동맹] " : ""
        return senderName.isEmpty
            ? "\(prefix)\(text)"
            : "\(prefix)\(senderName): \(text)"
    }
}

// 로비/보드 UI가 슬롯 단위로 읽는 참가자 상태. 사람 슬롯은
// 호스트 0번 + 게스트 1..<humanCount, 나머지는 컴퓨터다.
struct RoomParticipant: Identifiable, Codable, Equatable {
    var slot: Int
    var name: String = ""
    var avatarIndex: Int = 0
    var partyIDs: [Int] = []
    var ready: Bool = false
    var team: Int = -1
    var connected: Bool = false
    var isHost: Bool = false
    var isComputer: Bool = false
    var id: Int { slot }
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
    // 사람 자리 수(호스트 포함 2...playerCount). 나머지는
    // 컴퓨터가 채운다. 구버전 메시지에는 없어 2로 읽힌다.
    var humanCount: Int = 2
    // 광고/방 찾기에서 쓰는 짧은 방번호. roomID(UUID)와 별개다.
    var roomNumber: String = ""

    private enum CodingKeys: String, CodingKey {
        case mapID, playerCount, budget, title, visibility
        case hasPassword, style, mapCategory, teamAssignments, roomID
        case humanCount, roomNumber
    }

    init(mapID: Int = 0, playerCount: Int = 2,
         budget: Int = PartyRules.defaultBudget,
         title: String = "",
         visibility: RoomVisibility = .public,
         hasPassword: Bool = false,
         style: RoomGameStyle = .normal,
         mapCategory: Int = 0,
         teamAssignments: [Int] = [-1, -1],
         roomID: String = "",
         humanCount: Int = 2,
         roomNumber: String = "") {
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
        self.humanCount = humanCount
        self.roomNumber = roomNumber
    }

    // 슬롯이 사람 자리인지, 컴퓨터 자리인지.
    func isHumanSlot(_ slot: Int) -> Bool {
        slot >= 0 && slot < min(humanCount, playerCount)
    }
    var computerCount: Int { max(0, playerCount - humanCount) }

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
        humanCount = try c.decodeIfPresent(
            Int.self, forKey: .humanCount) ?? 2
        roomNumber = try c.decodeIfPresent(
            String.self, forKey: .roomNumber) ?? ""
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
        try c.encode(humanCount, forKey: .humanCount)
        try c.encode(roomNumber, forKey: .roomNumber)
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
        copy.humanCount = min(copy.playerCount, max(2, humanCount))
        copy.roomNumber = RoomLimits.cleanedRoomNumber(roomNumber)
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
    var parties: [[Int]] // 슬롯별 체스맨 ID (0=호스트, 1..<humanCount=게스트, 나머지=컴퓨터)
    var names: [String]
    var title: String = ""
    var style: RoomGameStyle = .normal
    var teamAssignments: [Int] = []
    var roomID: String = ""
    var humanCount: Int = 2
    // 슬롯별 아바타(SAva) 번호. -1은 UI가 겹치지 않게 배정한다.
    // 구버전 셋업에는 없어 빈 배열로 읽힌다.
    var avatarIndices: [Int] = []
    var roomNumber: String = ""

    private enum CodingKeys: String, CodingKey {
        case mapID, seed, budget, parties, names
        case title, style, teamAssignments, roomID
        case humanCount, avatarIndices, roomNumber
    }

    init(mapID: Int, seed: UInt64, budget: Int,
         parties: [[Int]], names: [String],
         title: String = "", style: RoomGameStyle = .normal,
         teamAssignments: [Int] = [], roomID: String = "",
         humanCount: Int = 2, avatarIndices: [Int] = [],
         roomNumber: String = "") {
        self.mapID = mapID
        self.seed = seed
        self.budget = budget
        self.parties = parties
        self.names = names
        self.title = title
        self.style = style
        self.teamAssignments = teamAssignments
        self.roomID = roomID
        self.humanCount = humanCount
        self.avatarIndices = avatarIndices
        self.roomNumber = roomNumber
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
        humanCount = try c.decodeIfPresent(
            Int.self, forKey: .humanCount) ?? 2
        avatarIndices = try c.decodeIfPresent(
            [Int].self, forKey: .avatarIndices) ?? []
        roomNumber = try c.decodeIfPresent(
            String.self, forKey: .roomNumber) ?? ""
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
        try c.encode(humanCount, forKey: .humanCount)
        try c.encode(avatarIndices, forKey: .avatarIndices)
        try c.encode(roomNumber, forKey: .roomNumber)
    }

    // 시작 전에 깨진 셋업을 걸러낸다. chessmenByID가 비어
    // 있으면 존재/예산 검사는 건너뛰고 구조 검사만 한다.
    // 호스트가 프로토콜로 받은 파티도 소환수치 예산과
    // 선택 가능 여부를 여기서 강제한다.
    func validationError(validMapIDs: Set<Int>,
                         chessmenByID: [Int: Chessman]) -> String? {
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
                if !chessmenByID.isEmpty,
                   chessmenByID[id] == nil {
                    return "지금 dice.pak에 없는 체스맨이 들어 있어"
                }
                guard seen.insert(id).inserted else {
                    return "같은 체스맨이 중복돼 있어"
                }
            }
            if !chessmenByID.isEmpty {
                guard PartyRules.isValid(
                    rosterIDs: party, catalog: chessmenByID,
                    budget: budget) else {
                    return "파티가 소환수치 제한을 넘었거나 선택할 수 없는 체스맨이 들어 있어"
                }
            }
        }
        guard (2...parties.count).contains(humanCount) else {
            return "사람 인원이 범위를 벗어났어"
        }
        if !avatarIndices.isEmpty {
            guard avatarIndices.count == parties.count,
                  avatarIndices.allSatisfy({
                      (-1..<RoomLimits.avatarCount).contains($0)
                  })
            else { return "아바타 배정이 깨졌어" }
        }
        guard roomNumber.isEmpty
                || roomNumber == RoomLimits.cleanedRoomNumber(roomNumber)
        else { return "방번호가 깨졌어" }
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
    var roomNumber: String = ""
    var avatarIndex: Int = 0
    var deviceName: String = ""

    private enum CodingKeys: String, CodingKey {
        case playerToken, password, roomID, roomNumber
        case avatarIndex, deviceName
    }

    init(playerToken: String, password: String = "",
         roomID: String = "", roomNumber: String = "",
         avatarIndex: Int = 0, deviceName: String = "") {
        self.playerToken = playerToken
        self.password = password
        self.roomID = roomID
        self.roomNumber = roomNumber
        self.avatarIndex = avatarIndex
        self.deviceName = deviceName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playerToken = try c.decode(String.self, forKey: .playerToken)
        password = try c.decodeIfPresent(
            String.self, forKey: .password) ?? ""
        roomID = try c.decodeIfPresent(
            String.self, forKey: .roomID) ?? ""
        roomNumber = try c.decodeIfPresent(
            String.self, forKey: .roomNumber) ?? ""
        avatarIndex = try c.decodeIfPresent(
            Int.self, forKey: .avatarIndex) ?? 0
        deviceName = try c.decodeIfPresent(
            String.self, forKey: .deviceName) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(playerToken, forKey: .playerToken)
        try c.encode(password, forKey: .password)
        try c.encode(roomID, forKey: .roomID)
        try c.encode(roomNumber, forKey: .roomNumber)
        try c.encode(avatarIndex, forKey: .avatarIndex)
        try c.encode(deviceName, forKey: .deviceName)
    }
}

// 메시지 코딩은 직접 한다. 합성 코딩 모양({"chat":{"text":...}})
// 을 그대로 유지하면서 새 필드(channel/avatarIndex 등)만 더해,
// 구버전 페이로드는 기본값으로 읽히고 신버전 페이로드의 모르는
// 키는 구버전 디코더가 무시한다. 새 케이스(slotAssigned 등)는
// 구버전이 못 읽으므로 사람 3명 이상/팀 요청처럼 구버전에 없는
// 기능에서만 보낸다.
enum RoomMessage: Codable {
    case hello(deviceName: String, fingerprint: String, inGame: Bool,
               playerToken: String, roomID: String,
               avatarIndex: Int, slot: Int)
    case settings(RoomSettings)
    case party(rosterIDs: [Int], ready: Bool, avatarIndex: Int)
    case start(RoomGameSetup)
    case actionRequest(baseSeq: Int, action: GameAction)
    // 슬롯 2번 이상 게스트의 행동 요청. 슬롯 1번은 구버전과 같은
    // actionRequest로 보내 보드 화면 분기를 그대로 둔다.
    case actionRequestFrom(slot: Int, baseSeq: Int, action: GameAction)
    case actionApplied(seq: Int, action: GameAction, checksum: String)
    case snapshotRequest
    case snapshot(seq: Int, engine: GameEngine, checksum: String)
    case chat(text: String, channel: RoomChatChannel,
              senderSlot: Int, senderName: String, team: Int)
    case leave
    // 호스트가 게스트에게 배정한 슬롯. 사람 3명 이상이거나
    // 슬롯이 1번이 아닐 때만 보낸다.
    case slotAssigned(slot: Int, humanCount: Int, roomNumber: String)
    // 호스트가 전원에게 전파하는 참가자 상태(아바타/파티/팀/연결).
    case participant(RoomParticipant)
    // 게스트가 자기 팀 변경을 호스트에게 요청한다. 확정은 호스트가
    // settings(teamAssignments) 전파로 한다.
    case teamRequest(slot: Int, team: Int)
    // 전송 확인/생존 확인. ack가 안 오면 보낸 쪽이 다시 보낸다.
    case ack(messageID: String)
    case ping(nonce: Int)
    case pong(nonce: Int)

    var needsAck: Bool {
        switch self {
        case .start, .actionRequest, .actionRequestFrom,
             .actionApplied, .snapshot, .slotAssigned:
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
        case .actionRequestFrom: return "actionRequestFrom"
        case .actionApplied: return "actionApplied"
        case .snapshotRequest: return "snapshotRequest"
        case .snapshot: return "snapshot"
        case .chat: return "chat"
        case .leave: return "leave"
        case .slotAssigned: return "slotAssigned"
        case .participant: return "participant"
        case .teamRequest: return "teamRequest"
        case .ack: return "ack"
        case .ping: return "ping"
        case .pong: return "pong"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case hello, settings, party, start, actionRequest
        case actionRequestFrom, actionApplied, snapshotRequest
        case snapshot, chat, leave, slotAssigned, participant
        case teamRequest, ack, ping, pong
    }

    private enum PayloadKeys: String, CodingKey {
        case deviceName, fingerprint, inGame, playerToken, roomID
        case avatarIndex, slot, rosterIDs, ready, baseSeq, action
        case seq, checksum, engine, text, channel, senderSlot
        case senderName, team, humanCount, roomNumber, messageID
        case nonce
        case unlabeled = "_0"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let key = container.allKeys.first else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath,
                      debugDescription: "빈 방 메시지"))
        }
        func payload() throws -> KeyedDecodingContainer<PayloadKeys> {
            try container.nestedContainer(
                keyedBy: PayloadKeys.self, forKey: key)
        }
        switch key {
        case .hello:
            let c = try payload()
            self = .hello(
                deviceName: try c.decode(String.self, forKey: .deviceName),
                fingerprint: try c.decode(String.self, forKey: .fingerprint),
                inGame: try c.decode(Bool.self, forKey: .inGame),
                playerToken: try c.decode(String.self, forKey: .playerToken),
                roomID: try c.decodeIfPresent(
                    String.self, forKey: .roomID) ?? "",
                avatarIndex: try c.decodeIfPresent(
                    Int.self, forKey: .avatarIndex) ?? -1,
                slot: try c.decodeIfPresent(Int.self, forKey: .slot) ?? -1)
        case .settings:
            let c = try payload()
            self = .settings(try c.decode(
                RoomSettings.self, forKey: .unlabeled))
        case .party:
            let c = try payload()
            self = .party(
                rosterIDs: try c.decode([Int].self, forKey: .rosterIDs),
                ready: try c.decode(Bool.self, forKey: .ready),
                avatarIndex: try c.decodeIfPresent(
                    Int.self, forKey: .avatarIndex) ?? -1)
        case .start:
            let c = try payload()
            self = .start(try c.decode(
                RoomGameSetup.self, forKey: .unlabeled))
        case .actionRequest:
            let c = try payload()
            self = .actionRequest(
                baseSeq: try c.decode(Int.self, forKey: .baseSeq),
                action: try c.decode(GameAction.self, forKey: .action))
        case .actionRequestFrom:
            let c = try payload()
            self = .actionRequestFrom(
                slot: try c.decode(Int.self, forKey: .slot),
                baseSeq: try c.decode(Int.self, forKey: .baseSeq),
                action: try c.decode(GameAction.self, forKey: .action))
        case .actionApplied:
            let c = try payload()
            self = .actionApplied(
                seq: try c.decode(Int.self, forKey: .seq),
                action: try c.decode(GameAction.self, forKey: .action),
                checksum: try c.decode(String.self, forKey: .checksum))
        case .snapshotRequest:
            self = .snapshotRequest
        case .snapshot:
            let c = try payload()
            self = .snapshot(
                seq: try c.decode(Int.self, forKey: .seq),
                engine: try c.decode(GameEngine.self, forKey: .engine),
                checksum: try c.decode(String.self, forKey: .checksum))
        case .chat:
            let c = try payload()
            self = .chat(
                text: try c.decode(String.self, forKey: .text),
                channel: try c.decodeIfPresent(
                    RoomChatChannel.self, forKey: .channel) ?? .all,
                senderSlot: try c.decodeIfPresent(
                    Int.self, forKey: .senderSlot) ?? -1,
                senderName: try c.decodeIfPresent(
                    String.self, forKey: .senderName) ?? "",
                team: try c.decodeIfPresent(Int.self, forKey: .team) ?? -1)
        case .leave:
            self = .leave
        case .slotAssigned:
            let c = try payload()
            self = .slotAssigned(
                slot: try c.decode(Int.self, forKey: .slot),
                humanCount: try c.decode(Int.self, forKey: .humanCount),
                roomNumber: try c.decodeIfPresent(
                    String.self, forKey: .roomNumber) ?? "")
        case .participant:
            let c = try payload()
            self = .participant(try c.decode(
                RoomParticipant.self, forKey: .unlabeled))
        case .teamRequest:
            let c = try payload()
            self = .teamRequest(
                slot: try c.decode(Int.self, forKey: .slot),
                team: try c.decode(Int.self, forKey: .team))
        case .ack:
            let c = try payload()
            self = .ack(messageID: try c.decode(
                String.self, forKey: .messageID))
        case .ping:
            let c = try payload()
            self = .ping(nonce: try c.decode(Int.self, forKey: .nonce))
        case .pong:
            let c = try payload()
            self = .pong(nonce: try c.decode(Int.self, forKey: .nonce))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        func payload(_ key: CodingKeys)
            -> KeyedEncodingContainer<PayloadKeys> {
            container.nestedContainer(keyedBy: PayloadKeys.self,
                                      forKey: key)
        }
        switch self {
        case .hello(let deviceName, let fingerprint, let inGame,
                    let playerToken, let roomID, let avatarIndex,
                    let slot):
            var c = payload(.hello)
            try c.encode(deviceName, forKey: .deviceName)
            try c.encode(fingerprint, forKey: .fingerprint)
            try c.encode(inGame, forKey: .inGame)
            try c.encode(playerToken, forKey: .playerToken)
            try c.encode(roomID, forKey: .roomID)
            try c.encode(avatarIndex, forKey: .avatarIndex)
            try c.encode(slot, forKey: .slot)
        case .settings(let settings):
            var c = payload(.settings)
            try c.encode(settings, forKey: .unlabeled)
        case .party(let rosterIDs, let ready, let avatarIndex):
            var c = payload(.party)
            try c.encode(rosterIDs, forKey: .rosterIDs)
            try c.encode(ready, forKey: .ready)
            try c.encode(avatarIndex, forKey: .avatarIndex)
        case .start(let setup):
            var c = payload(.start)
            try c.encode(setup, forKey: .unlabeled)
        case .actionRequest(let baseSeq, let action):
            var c = payload(.actionRequest)
            try c.encode(baseSeq, forKey: .baseSeq)
            try c.encode(action, forKey: .action)
        case .actionRequestFrom(let slot, let baseSeq, let action):
            var c = payload(.actionRequestFrom)
            try c.encode(slot, forKey: .slot)
            try c.encode(baseSeq, forKey: .baseSeq)
            try c.encode(action, forKey: .action)
        case .actionApplied(let seq, let action, let checksum):
            var c = payload(.actionApplied)
            try c.encode(seq, forKey: .seq)
            try c.encode(action, forKey: .action)
            try c.encode(checksum, forKey: .checksum)
        case .snapshotRequest:
            _ = payload(.snapshotRequest)
        case .snapshot(let seq, let engine, let checksum):
            var c = payload(.snapshot)
            try c.encode(seq, forKey: .seq)
            try c.encode(engine, forKey: .engine)
            try c.encode(checksum, forKey: .checksum)
        case .chat(let text, let channel, let senderSlot,
                   let senderName, let team):
            var c = payload(.chat)
            try c.encode(text, forKey: .text)
            try c.encode(channel, forKey: .channel)
            try c.encode(senderSlot, forKey: .senderSlot)
            try c.encode(senderName, forKey: .senderName)
            try c.encode(team, forKey: .team)
        case .leave:
            _ = payload(.leave)
        case .slotAssigned(let slot, let humanCount, let roomNumber):
            var c = payload(.slotAssigned)
            try c.encode(slot, forKey: .slot)
            try c.encode(humanCount, forKey: .humanCount)
            try c.encode(roomNumber, forKey: .roomNumber)
        case .participant(let participant):
            var c = payload(.participant)
            try c.encode(participant, forKey: .unlabeled)
        case .teamRequest(let slot, let team):
            var c = payload(.teamRequest)
            try c.encode(slot, forKey: .slot)
            try c.encode(team, forKey: .team)
        case .ack(let messageID):
            var c = payload(.ack)
            try c.encode(messageID, forKey: .messageID)
        case .ping(let nonce):
            var c = payload(.ping)
            try c.encode(nonce, forKey: .nonce)
        case .pong(let nonce):
            var c = payload(.pong)
            try c.encode(nonce, forKey: .nonce)
        }
    }
}

struct RoomEnvelope: Codable {
    // 로그 상한/카운터 도입으로 구 빌드와 체크섬이
    // 어긋나므로 봉투 버전을 올려 명시적으로 거부한다.
    static let currentVersion = 2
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

// 동기화 체크섬 보강. 엔진 syncChecksum은 이름/종류, 체스맨
// 능력치, 키퍼 이름/방어/OBS, 폭탄 설치자, 이벤트/행동 내용,
// 그래프/카드풀, 다음 ID 등을 빼고 계산한다. 그래서 엔진 전체
// Codable 인코딩을 정규화(딕셔너리/집합 순서 정렬)해 해시한
// 값을 붙인 v2 체크섬을 쓴다. 구버전 체크섬(syncChecksum 단독)도
// 구조 검증을 통과한 뒤에만 비교해 그대로 받는다.
//
// 주의: syncChecksum은 tileOverrides 키로 graph.node를 바로
// 인덱싱하므로, 맵 범위 밖 키가 든 스냅샷은 체크섬 계산 자체가
// 크래시다. 그래서 아래 검증/계산은 인코딩된 tileOverrides를
// 먼저 범위 검사하고, 통과한 뒤에만 syncChecksum을 부른다.
enum RoomSyncChecksum {
    static func compute(engine: GameEngine) -> String? {
        guard let root = encodedRoot(engine),
              tileOverridesError(root: root, graph: engine.graph) == nil,
              let hash = canonicalHash(root: root) else { return nil }
        return "v2:\(engine.syncChecksum):\(hash)"
    }

    // 보드 화면이 행동 적용 체크섬을 비교할 때 쓰는 진입점.
    // 타일 범위 검사를 먼저 하므로 깨진 엔진에서도 크래시하지 않는다.
    static func matches(_ checksum: String,
                        engine: GameEngine) -> Bool {
        guard let root = encodedRoot(engine),
              tileOverridesError(root: root, graph: engine.graph) == nil
        else { return false }
        return matches(checksum, engine: engine, root: root)
    }

    static func matches(_ checksum: String, engine: GameEngine,
                        root: [String: Any]) -> Bool {
        // 호출 전에 tileOverrides 범위 검사를 마쳐야 한다.
        if checksum == engine.syncChecksum { return true }
        guard checksum.hasPrefix("v2:"),
              let hash = canonicalHash(root: root) else { return false }
        return checksum == "v2:\(engine.syncChecksum):\(hash)"
    }

    static func encodedRoot(_ engine: GameEngine) -> [String: Any]? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(engine),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else { return nil }
        return root
    }

    // 인코딩된 tileOverrides([키,값,키,값...] 교대 배열)의 키가
    // 전부 맵 안에 있는지 본다. 엔진 private 필드라 인코딩으로만
    // 읽을 수 있다.
    static func tileOverridesError(root: [String: Any],
                                   graph: RouteGraph) -> String? {
        guard let raw = root["tileOverrides"] else {
            return "타일 정보가 없어"
        }
        guard let pairs = raw as? [Any], pairs.count % 2 == 0,
              pairs.count / 2 <= graph.routes.reduce(0, { $0 + $1.count })
        else { return "타일 정보가 깨졌어" }
        var seen: Set<String> = []
        for index in stride(from: 0, to: pairs.count, by: 2) {
            guard let key = pairs[index] as? [String: Any],
                  let route = (key["route"] as? NSNumber)?.intValue,
                  let node = (key["index"] as? NSNumber)?.intValue,
                  graph.contains(NodeRef(route: route, index: node)),
                  seen.insert("\(route)-\(node)").inserted
            else { return "타일 위치가 맵 범위를 벗어났어" }
        }
        return nil
    }

    private static func canonicalHash(root: [String: Any]) -> String? {
        let canonical = canonicalizedRoot(root)
        guard JSONSerialization.isValidJSONObject(canonical),
              let data = try? JSONSerialization.data(
                withJSONObject: canonical, options: [.sortedKeys])
        else { return nil }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return String(format: "%016llx", hash)
    }

    // 순서가 정해지지 않은 컬렉션만 정렬한다. 나머지 배열
    // (행동/이벤트/후속 처리 순서 등)은 의미가 있어 그대로 둔다.
    private static func canonicalizedRoot(
        _ root: [String: Any]) -> [String: Any] {
        var root = root
        root["tileOverrides"] = sortedPairs(root["tileOverrides"])
        root["declinedJoins"] = sortedStrings(root["declinedJoins"])
        if (root["armageddonTurnsLeft"] as? NSNumber)?.intValue == 0 {
            root.removeValue(forKey: "armageddonTurnsLeft")
            root.removeValue(forKey: "armageddonUser")
        }
        if var players = root["players"] as? [[String: Any]] {
            for index in players.indices {
                // 조작 권한은 기기마다 다를 수 있어 종류는
                // 체크섬에서 고정값으로 접는다.
                players[index]["kind"] = "human"
                if (players[index]["memberGauges"] as? [Any])?
                    .isEmpty == true {
                    players[index].removeValue(
                        forKey: "memberGauges")
                }
                players[index]["memberGauges"] =
                    sortedPairs(players[index]["memberGauges"])
                if var units = players[index]["units"]
                    as? [[String: Any]] {
                    for unit in units.indices {
                        units[unit]["permanentDicePenalty"] =
                            sortedPairs(
                                units[unit]["permanentDicePenalty"])
                    }
                    players[index]["units"] = units
                }
            }
            root["players"] = players
        }
        if var phase = root["phase"] as? [String: Any],
           var battle = phase["awaitingBattle"] as? [String: Any],
           var context = battle["context"] as? [String: Any] {
            context["usedCardPlayers"] =
                sortedNumbers(context["usedCardPlayers"])
            context["triggeredEffects"] =
                sortedStrings(context["triggeredEffects"])
            context["submittedEffects"] =
                sortedPairs(context["submittedEffects"])
            context["submittedCardIDs"] =
                sortedPairs(context["submittedCardIDs"])
            context["pendingGaugeCharges"] =
                sortedPairs(context["pendingGaugeCharges"])
            context["appliedBattleCardIDs"] =
                sortedPairs(context["appliedBattleCardIDs"])
            battle["context"] = context
            phase["awaitingBattle"] = battle
            root["phase"] = phase
        }
        return root
    }

    private static func sortKey(_ value: Any) -> String {
        if let number = value as? NSNumber {
            return String(format: "%020lld", number.int64Value)
        }
        if let string = value as? String { return string }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(
            withJSONObject: value, options: [.sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "\(value)"
    }

    private static func sortedPairs(_ value: Any?) -> Any? {
        guard let pairs = value as? [Any], pairs.count % 2 == 0
        else { return value }
        let chunks = stride(from: 0, to: pairs.count, by: 2)
            .map { (pairs[$0], pairs[$0 + 1]) }
            .sorted { sortKey($0.0) < sortKey($1.0) }
        return chunks.flatMap { [$0.0, $0.1] }
    }

    private static func sortedStrings(_ value: Any?) -> Any? {
        (value as? [String])?.sorted() ?? value
    }

    private static func sortedNumbers(_ value: Any?) -> Any? {
        (value as? [NSNumber])?
            .sorted { $0.int64Value < $1.int64Value } ?? value
    }
}

// 스냅샷 구조 검증. 보드 화면이 players[로컬] 같은 인덱스를
// 바로 쓰므로, 깨진 스냅샷은 큐에 넣기 전에 여기서 막는다.
// ID 집합이 비어 있으면 존재 검사는 건너뛴다(연동 지점:
// RoomSession.prepare의 valid* 인자).
// 순서가 중요하다: 체크섬(syncChecksum) 계산 전에 그래프/타일/
// 위치 범위를 전부 검사한다.
enum RoomSnapshotValidator {
    static func validationError(
        seq: Int, engine: GameEngine, checksum: String,
        expectedPlayerCount: Int?,
        validChessmanIDs: Set<Int>,
        validCardIDs: Set<Int>,
        expectedHumanCount: Int? = nil,
        chessmenByID: [Int: Chessman] = [:]) -> String? {
        guard seq >= 0 else { return "순서 번호가 깨졌어" }
        let players = engine.players
        guard (2...8).contains(players.count) else {
            return "인원수가 범위를 벗어났어"
        }
        if let expectedPlayerCount, expectedPlayerCount > 0,
           players.count != expectedPlayerCount {
            return "인원수가 방 설정과 달라"
        }
        if let expectedHumanCount,
           !(2...players.count).contains(expectedHumanCount) {
            return "사람 인원이 범위를 벗어났어"
        }
        guard (1...1_000_000).contains(engine.turn) else {
            return "턴 정보가 깨졌어"
        }
        guard engine.actionLog.count
                <= GameEngine.maxRetainedActions,
              engine.events.count <= GameEngine.maxRetainedEvents,
              (0...10_000_000).contains(engine.totalActionCount),
              (0...10_000_000).contains(engine.nextEventID),
              engine.events.allSatisfy({ $0.id < engine.nextEventID })
        else { return "스냅샷이 너무 커" }
        let graph = engine.graph
        let nodeCount = graph.routes.reduce(0) { $0 + $1.count }
        guard !graph.routes.isEmpty, nodeCount <= 100_000,
              graph.routes.allSatisfy({ !$0.isEmpty }) else {
            return "맵 정보가 깨졌어"
        }
        // 체크섬 계산 전에 private 필드(tileOverrides 등)를
        // 인코딩으로 읽어 범위부터 검사한다.
        guard let root = RoomSyncChecksum.encodedRoot(engine) else {
            return "스냅샷을 읽을 수 없어"
        }
        if let error = RoomSyncChecksum.tileOverridesError(
            root: root, graph: graph) {
            return error
        }
        if let error = privateFieldsError(
            root: root, playerCount: players.count, engine: engine) {
            return error
        }
        var seenChessmen: Set<Int> = []
        var seenUnitIDs: Set<Int> = []
        for (index, player) in players.enumerated() {
            guard player.id == index else {
                return "플레이어 순서가 깨졌어"
            }
            if let expectedHumanCount {
                let shouldBeHuman = index < expectedHumanCount
                guard shouldBeHuman
                        ? player.kind != .computer
                        : player.kind == .computer
                else { return "사람/컴퓨터 배정이 방 설정과 달라" }
            }
            guard !player.units.isEmpty,
                  player.units.count <= PartyRules.maxRoster,
                  player.units.indices.contains(player.activeUnitIndex)
            else { return "말 정보가 깨졌어" }
            guard player.roster.count <= PartyRules.maxRoster,
                  player.cards.count <= 20 else {
                return "파티 인원이 범위를 벗어났어"
            }
            guard player.displayName.count
                    <= RoomLimits.playerName + 8 else {
                return "이름이 너무 길어"
            }
            let rosterIDs = Set(player.roster.map(\.id))
            for (memberID, gauge) in player.memberGauges ?? [:] {
                guard rosterIDs.contains(memberID),
                      (0...500).contains(gauge) else {
                    return "게이지 정보가 깨졌어"
                }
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
                      unit.history.allSatisfy({ graph.contains($0) }),
                      (-100...100).contains(unit.jailedTurns),
                      (-10...10).contains(unit.nextRollBias)
                else { return "말 위치가 맵 범위를 벗어났어" }
                for effect in unit.effects {
                    guard (-100...1000).contains(effect.remainingTurns),
                          (-1000...1000).contains(effect.magnitude),
                          (effect.position.map { graph.contains($0) }
                              ?? true)
                    else { return "지속 효과 정보가 깨졌어" }
                }
                for (memberID, penalty)
                    in unit.permanentDicePenalty {
                    guard rosterIDs.contains(memberID),
                          (0...12).contains(penalty) else {
                        return "주사위 감소 정보가 깨졌어"
                    }
                }
                for member in unit.members {
                    guard member.id > 0, member.name.count <= 64,
                          (0...12).contains(member.attackDice),
                          (0...12).contains(member.defenseDice),
                          (0...12).contains(member.moveDice),
                          (-10...30).contains(member.intellect)
                    else { return "체스맨 정보가 깨졌어" }
                    if !validChessmanIDs.isEmpty,
                       !validChessmanIDs.contains(member.id) {
                        return "지금 dice.pak에 없는 체스맨이 들어 있어"
                    }
                    // 능력치 위조 방지: 카탈로그 원본과
                    // 체스맨 값이 정확히 같아야 한다.
                    if !chessmenByID.isEmpty,
                       chessmenByID[member.id] != member {
                        return "체스맨 정보가 원본과 달라"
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
        var keeperIDs: Set<Int> = []
        for keeper in engine.keepers {
            guard keeper.owner == -1
                    || players.indices.contains(keeper.owner),
                  graph.contains(keeper.position),
                  keeperIDs.insert(keeper.id).inserted,
                  (0...12).contains(keeper.defenseDice),
                  keeper.name.count <= 64 else {
                return "키퍼 정보가 깨졌어"
            }
        }
        var bombIDs: Set<Int> = []
        for bomb in engine.bombs {
            guard players.indices.contains(bomb.owner),
                  graph.contains(bomb.position),
                  bombIDs.insert(bomb.id).inserted,
                  (bomb.justInstalledBy.map {
                      players.indices.contains($0)
                  } ?? true) else {
                return "왕폭탄 정보가 깨졌어"
            }
        }
        switch engine.phase {
        case .awaitingRoll(let player):
            guard players.indices.contains(player) else {
                return "차례 정보가 깨졌어"
            }
        case .awaitingBranch(let player, let unit, let options,
                             let remaining):
            guard players.indices.contains(player),
                  players[player].units.indices.contains(unit),
                  !options.isEmpty, options.count <= 8,
                  options.allSatisfy({ graph.contains($0) }),
                  (-1000...10_000).contains(remaining) else {
                return "분기 정보가 깨졌어"
            }
        case .awaitingJoin(let player, let prompt):
            guard players.indices.contains(player),
                  players.indices.contains(prompt.player),
                  players[prompt.player].units.contains(
                      where: { $0.id == prompt.activeUnitID }),
                  players[prompt.player].units.contains(
                      where: { $0.id == prompt.candidateUnitID }),
                  prompt.activeNames.count <= PartyRules.maxPartySize,
                  prompt.candidateNames.count
                      <= PartyRules.maxPartySize else {
                return "합류 정보가 깨졌어"
            }
        case .awaitingBattle(let player, let context):
            guard players.indices.contains(player),
                  players.indices.contains(context.attacker),
                  players.indices.contains(context.decisionPlayer),
                  context.attackRolls.count <= 24,
                  context.defenseRolls.count <= 24,
                  context.attackRolls.allSatisfy({ (1...6).contains($0) }),
                  context.defenseRolls.allSatisfy({ (1...6).contains($0) }),
                  (-100...1000).contains(context.attackTotal),
                  (-100...1000).contains(context.defenseTotal),
                  (0...12).contains(context.keeperDefenseDice)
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
            if let submittedIDs = context.submittedCardIDs {
                guard submittedIDs.keys.allSatisfy({
                          players.indices.contains($0)
                      }) else { return "전투 제출 카드 정보가 깨졌어" }
            }
        case .finished(let winner):
            guard players.indices.contains(winner) else {
                return "승자 정보가 깨졌어"
            }
        }
        // 구조 검증을 다 통과한 뒤에야 체크섬을 계산한다.
        guard RoomSyncChecksum.matches(
            checksum, engine: engine, root: root) else {
            return "스냅샷 체크섬이 맞지 않아"
        }
        return nil
    }

    // 인코딩으로만 읽히는 private 필드의 범위 검사. 후속 처리
    // 스택이 깨져 있으면 재개 시 크래시/무한 루프가 되므로
    // 깊이와 개수를 제한한다.
    private static func privateFieldsError(
        root: [String: Any], playerCount: Int,
        engine: GameEngine) -> String? {
        func intValue(_ key: String) -> Int? {
            (root[key] as? NSNumber)?.intValue
        }
        if let next = intValue("nextKeeperID") {
            guard next >= 0, next <= 1_000_000,
                  engine.keepers.allSatisfy({ $0.id < next })
            else { return "키퍼 번호가 깨졌어" }
        }
        if let next = intValue("nextBombID") {
            guard next >= 0, next <= 1_000_000,
                  engine.bombs.allSatisfy({ $0.id < next })
            else { return "왕폭탄 번호가 깨졌어" }
        }
        if let resume = intValue("battleResumeMovement") {
            guard (-1000...10_000).contains(resume) else {
                return "전투 재개 정보가 깨졌어"
            }
        }
        if let declined = root["declinedJoins"] as? [Any] {
            guard declined.count <= 10_000,
                  declined.allSatisfy({
                      ($0 as? String).map { $0.count <= 128 } ?? false
                  }) else { return "합류 거절 정보가 깨졌어" }
        }
        var budget = 10_000
        func checkContinuations(_ value: Any?, depth: Int) -> Bool {
            guard depth <= 100 else { return false }
            guard let items = value as? [[String: Any]] else {
                return value == nil
            }
            for item in items {
                budget -= 1
                guard budget >= 0,
                      let player = (item["player"] as? NSNumber)?
                        .intValue,
                      (0..<playerCount).contains(player)
                else { return false }
                if let steps = (item["remainingSteps"] as? NSNumber)?
                    .intValue,
                   !(-1000...10_000).contains(steps) {
                    return false
                }
                if let rest = item["rest"],
                   !checkContinuations(rest, depth: depth + 1) {
                    return false
                }
            }
            return true
        }
        guard checkContinuations(root["pendingContinuation"], depth: 0),
              checkContinuations(root["battleContinuation"], depth: 0)
        else { return "후속 처리 정보가 깨졌어" }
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
        var roomNumber: String = ""
        var humanCount: Int = 2
        var joinedHumanCount: Int = 1
        var inGame: Bool = false
        var name: String { peer.displayName }
        var displayTitle: String {
            title.isEmpty ? "\(name)의 방" : title
        }
        var isJoinable: Bool {
            !inGame && joinedHumanCount < humanCount
        }
        // 방제/방장 이름/방번호로 찾는다. 방번호는 대소문자와
        // 하이픈/공백을 무시하고 부분 일치도 받는다.
        func matches(query: String) -> Bool {
            let trimmed = query.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return true }
            if displayTitle.localizedCaseInsensitiveContains(trimmed)
                || name.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            let code = RoomLimits.cleanedRoomNumber(trimmed)
            return !code.isEmpty && roomNumber.contains(code)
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
    // 구조화된 채팅(모두/동맹). chatLog는 구버전 화면용 문자열이다.
    @Published var chatEntries: [RoomChatEntry] = []
    // 슬롯별 참가자(호스트/게스트/컴퓨터). 로비 PLAYER 열과
    // 보드 아바타/팀 표시가 이걸 읽으면 된다.
    @Published var participants: [RoomParticipant] = []
    @Published var myAvatarIndex: Int = 0
    @Published var peerAvatarIndex: Int = 0
    // 호스트가 배정한 내 슬롯. 게스트 기본값은 1번이다.
    @Published var assignedSlot: Int = 1
    // 마지막 스냅샷 요청을 보낸 게스트 슬롯(호스트 전용).
    @Published var lastSnapshotRequestSlot: Int = 1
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
    private(set) var roomNumber = ""
    // 수신한 행동/스냅샷 중 가장 큰 순서 번호. 화면이 아직
    // 적용하지 않았어도 이보다 옛 스냅샷은 롤백이라 버린다.
    private(set) var highestSeenSeq = 0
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
    // 슬롯 <-> 피어. 게스트 쪽에서는 호스트가 슬롯 0이다.
    private var peersBySlot: [Int: MCPeerID] = [:]
    private var slotByPeer: [MCPeerID: Int] = [:]
    private var invalidPeers: Set<MCPeerID> = []
    // 동시 초대 정원 강제: 먼저 받은 초대가 슬롯을 예약한다.
    private var reservedSlots: [String: (slot: Int, at: Date)] = [:]
    // 끊겼다 다시 붙을 때 같은 슬롯으로 돌려주기 위한 토큰 기록.
    private var knownGuestSlots: [String: Int] = [:]
    private var guestStates: [Int: RoomParticipant] = [:]
    private var guestFingerprints: [Int: String] = [:]
    private var disconnectedSlots: Set<Int> = []
    // 보드 화면이 끊긴 사람 차례를 대신 진행할 때 읽는다.
    @Published private(set) var disconnectedHumanSlots: Set<Int> = []
    // 게스트가 입력한 패스워드. 자동 재연결 때 다시 쓴다.
    // 방을 떠나면 지운다. 전파/저장하지 않는다.
    private var guestPassword: String = ""
    // 스냅샷 요청자 큐. 요청이 여러 개 쌓여도 요청한
    // 슬롯마다 하나씩 보내게 한다.
    private var pendingSnapshotSlots: [Int] = []
    private var validMapIDs: Set<Int> = []
    private var validChessmanIDs: Set<Int> = []
    private var chessmenByID: [Int: Chessman] = [:]
    private var validCardIDs: Set<Int> = []

    // 전송 신뢰성: ack 대기, 중복 방지, 하트비트.
    private struct PendingSend {
        var envelope: RoomEnvelope
        var attempts: Int
        var lastSentAt: Date
        // ack를 기다리는 슬롯들. 전원 ack가 와야 지운다.
        var targetSlots: Set<Int> = []
        var ackedSlots: Set<Int> = []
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
    var localPlayerIndex: Int { isHost ? 0 : assignedSlot }
    var myTeam: Int {
        let teams = setup?.teamAssignments ?? settings.teamAssignments
        return teams.indices.contains(localPlayerIndex)
            ? teams[localPlayerIndex] : -1
    }
    var canUseAllianceChat: Bool {
        (setup?.style ?? settings.style) == .team && myTeam >= 0
    }
    var isConnected: Bool { connection == .connected }
    var fingerprintMismatch: Bool {
        guard let peerFingerprint, !localFingerprint.isEmpty else {
            return false
        }
        return peerFingerprint != localFingerprint
    }
    var fingerprintKnown: Bool { peerFingerprint != nil }
    // 사람 자리는 설정의 humanCount까지고 나머지는 컴퓨터다.
    var humanCapacity: Int { settings.sanitized.humanCount }
    var connectedHumanCount: Int {
        1 + peersBySlot.keys.filter { $0 > 0 }.count
    }
    var allHumansConnected: Bool {
        !isHost || connectedHumanCount >= humanCapacity
    }
    // 준비 완료는 예산/선택가능까지 통과한 파티만이다.
    func partyIsValid(_ ids: [Int]) -> Bool {
        PartyRules.isValid(rosterIDs: ids,
                           catalog: chessmenByID,
                           budget: settings.budget)
    }

    var allHumansReady: Bool {
        guard myReady, partyIsValid(myPartyIDs) else { return false }
        return (1..<humanCapacity).allSatisfy { slot in
            let fingerprintOK = localFingerprint.isEmpty
                || guestFingerprints[slot] == localFingerprint
            return fingerprintOK && (guestStates[slot].map {
                $0.connected && $0.ready
                    && partyIsValid($0.partyIDs)
            } ?? false)
        }
    }

    // MARK: 방 만들기 / 찾기

    // valid* 집합을 넘기면 맵/체스맨/카드 존재 검사까지 한다.
    // 연동 지점: 로비 prepare에서 store.maps/chessmen/cardPool
    // ID를 넘겨주면 된다. 안 넘기면 구조 검사만 한다.
    func prepare(deviceName: String, fingerprint: String,
                 validMapIDs: Set<Int> = [],
                 validChessmanIDs: Set<Int> = [],
                 chessmenByID: [Int: Chessman] = [:],
                 validCardIDs: Set<Int> = [],
                 avatarIndex: Int? = nil) {
        let name = RoomLimits.cleanedName(deviceName)
        self.deviceName = name.isEmpty
            ? RoomLimits.cleanedName(UIDevice.current.name) : name
        localFingerprint = fingerprint
        self.validMapIDs = validMapIDs
        self.validChessmanIDs = validChessmanIDs
        self.chessmenByID = chessmenByID
        self.validCardIDs = validCardIDs
        // 아바타 선택은 파티 화면이 @AppStorage("avatarIndex")에
        // 저장하므로, 연동 전에도 그 값을 읽어 동기화한다.
        myAvatarIndex = RoomLimits.sanitizedAvatar(
            avatarIndex
                ?? UserDefaults.standard.integer(forKey: "avatarIndex"))
        rebuildParticipants()
    }

    func updateAvatar(index: Int) {
        myAvatarIndex = RoomLimits.sanitizedAvatar(index)
        rebuildParticipants()
        sendPartyUpdate()
        broadcastParticipant(slot: localPlayerIndex)
    }

    private func refreshAvatarFromDefaults() {
        myAvatarIndex = RoomLimits.sanitizedAvatar(
            UserDefaults.standard.integer(forKey: "avatarIndex"))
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
            "roomNo": roomNumber,
            "humans": String(settings.humanCount),
            "joined": String(connectedHumanCount),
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
        assignedSlot = 0
        roomID = UUID().uuidString
        roomNumber = RoomLimits.makeRoomNumber()
        knownGuestSlots = [:]
        reservedSlots = [:]
        guestStates = [:]
        settings = settings.sanitized
        settings.roomID = roomID
        settings.roomNumber = roomNumber
        settings.hasPassword = !hostPassword.isEmpty
            || settings.visibility == .private
                && settings.hasPassword
        _ = makeSession()
        startAdvertiser()
        connection = .waiting
        rebuildParticipants()
        statusMessage = "방번호 \(roomNumber). 상대가 들어오길 기다리는 중이야. 같은 와이파이에 붙어 있어야 해."
    }

    func startBrowsing() {
        stopAll()
        role = .guest
        assignedSlot = 1
        guestStates = [:]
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
        // 게임 중 끊겼던 같은 방 재연결만 예외로 받는다.
        let rejoining = inGame && !roomID.isEmpty
            && host.roomID == roomID
        if host.inGame, !rejoining {
            statusMessage = "이미 시작한 방이야."
            return
        }
        if !host.isJoinable, !rejoining {
            statusMessage = "사람 자리가 다 찬 방이야."
            return
        }
        guestPassword = RoomLimits.cleaned(
            password, maxLength: RoomLimits.password)
        connection = .connecting
        peerName = host.name
        roomID = host.roomID
        roomNumber = host.roomNumber
        refreshAvatarFromDefaults()
        statusMessage = "\(host.displayTitle) 방에 들어가는 중이야."
        let context = RoomJoinContext(
            playerToken: playerToken,
            password: RoomLimits.cleaned(
                password, maxLength: RoomLimits.password),
            roomID: host.roomID,
            roomNumber: host.roomNumber,
            avatarIndex: myAvatarIndex,
            deviceName: deviceName)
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

    // 방제/방장/방번호 검색. 방번호가 정확히 맞는 방을 먼저 둔다.
    func filteredHosts(query: String,
                       onlyJoinable: Bool = false) -> [FoundHost] {
        let code = RoomLimits.cleanedRoomNumber(query)
        return foundHosts
            .filter { $0.matches(query: query)
                && (!onlyJoinable || $0.isJoinable) }
            .sorted { lhs, rhs in
                let leftExact = !code.isEmpty && lhs.roomNumber == code
                let rightExact = !code.isEmpty && rhs.roomNumber == code
                if leftExact != rightExact { return leftExact }
                return lhs.displayTitle < rhs.displayTitle
            }
    }

    // 방번호를 직접 입력해 들어간다.
    @discardableResult
    func join(roomNumber code: String,
              password: String = "") -> Bool {
        let cleaned = RoomLimits.cleanedRoomNumber(code)
        guard cleaned.count == RoomLimits.roomNumberLength,
              let host = foundHosts.first(where: {
                  $0.roomNumber == cleaned
              }) else {
            statusMessage = "그 방번호의 방을 찾지 못했어. 방 목록을 확인해줘."
            return false
        }
        join(host, password: password)
        return connection == .connecting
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
        knownGuestSlots = [:]
        reservedSlots = [:]
        guestStates = [:]
        guestFingerprints = [:]
        disconnectedSlots = []
        disconnectedHumanSlots = []
        guestPassword = ""
        pendingSnapshotSlots = []
        roomID = ""
        roomNumber = ""
        assignedSlot = 1
        myPartyIDs = []
        myReady = false
        peerPartyIDs = []
        peerReady = false
        peerAvatarIndex = 0
        setup = nil
        chatLog = []
        chatEntries = []
        participants = []
        inGame = false
        lastAppliedSeq = 0
        highestSeenSeq = 0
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
        peersBySlot = [:]
        slotByPeer = [:]
        invalidPeers = []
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
        clean.roomNumber = roomNumber
        clean.hasPassword = !hostPassword.isEmpty
        // 이미 들어온 사람을 설정 변경으로 내쫓지 않는다.
        if clean.humanCount < connectedHumanCount
            || clean.playerCount < connectedHumanCount {
            statusMessage = "이미 들어온 사람보다 인원을 줄일 수 없어."
            return
        }
        if let error = clean.validationError(validMapIDs: validMapIDs),
           clean.mapID != 0 {
            statusMessage = error
            return
        }
        settings = clean
        myReady = false
        // 팀/인원이 바뀌면 전원 준비를 풀어 다시 확인하게 한다.
        for slot in guestStates.keys {
            guestStates[slot]?.ready = false
        }
        mirrorPeerState()
        rebuildParticipants()
        send(.settings(clean))
        sendPartyUpdate()
        broadcastAllParticipants()
        // 방제/공개여부 등이 바뀌면 광고 정보도 새로 낸다.
        if advertiser != nil { startAdvertiser() }
    }

    // 팀 배정만 바꾸는 편의 경로. UI 연동 지점: PLAYER 팀 열.
    // 호스트는 어느 슬롯이든, 게스트는 자기 슬롯만 요청할 수 있다.
    func updateTeam(slot: Int, team: Int) {
        let cleanTeam = min(RoomLimits.maxTeams - 1, max(-1, team))
        if isHost {
            guard settings.teamAssignments.indices.contains(slot)
            else { return }
            var copy = settings
            if copy.style == .normal, cleanTeam >= 0 {
                copy.style = .team
            }
            copy.teamAssignments[slot] = cleanTeam
            updateSettings(copy)
        } else if slot == assignedSlot {
            send(.teamRequest(slot: slot, team: cleanTeam))
        }
    }

    func updateParty(rosterIDs: [Int]) {
        let clean = Self.cleanedRoster(
            rosterIDs, validChessmanIDs: validChessmanIDs)
        myPartyIDs = clean
        myReady = false
        sendPartyUpdate()
    }

    func setReady(_ ready: Bool) {
        if ready, !partyIsValid(myPartyIDs) {
            statusMessage = myPartyIDs.isEmpty
                ? "파티를 먼저 골라줘."
                : "파티가 소환수치 제한을 넘었어."
            myReady = false
            sendPartyUpdate()
            return
        }
        myReady = ready
        sendPartyUpdate()
    }

    // 게임 중/로비 채팅. 동맹 채널은 팀플레이 같은 팀에게만 간다.
    // 게스트 동맹 채팅은 호스트가 같은 팀 게스트에게만 중계한다.
    @discardableResult
    func sendChat(_ text: String,
                  channel: RoomChatChannel = .all) -> Bool {
        let trimmed = RoomLimits.cleaned(
            text, maxLength: RoomLimits.chatText)
        guard !trimmed.isEmpty, isConnected else { return false }
        if channel == .alliance, !canUseAllianceChat {
            statusMessage = "동맹 채팅은 팀플레이에서 팀이 정해진 뒤 쓸 수 있어."
            return false
        }
        let entry = RoomChatEntry(
            channel: channel, senderSlot: localPlayerIndex,
            senderName: deviceName, team: myTeam,
            text: trimmed, isMine: true)
        appendChat(entry)
        let message = RoomMessage.chat(
            text: trimmed, channel: channel,
            senderSlot: localPlayerIndex, senderName: deviceName,
            team: myTeam)
        if channel == .alliance, isHost {
            // 호스트는 같은 팀 게스트에게만 직접 보낸다.
            let targets = peersBySlot.keys.filter {
                team(ofSlot: $0) == myTeam
            }
            return targets.isEmpty
                || send(message, toSlots: Set(targets))
        }
        return send(message)
    }

    func team(ofSlot slot: Int) -> Int {
        let teams = setup?.teamAssignments ?? settings.teamAssignments
        return teams.indices.contains(slot) ? teams[slot] : -1
    }

    private func appendChat(_ line: String) {
        appendChat(RoomChatEntry(text: line))
    }

    private func appendChat(_ entry: RoomChatEntry) {
        GameLogStore.record("채팅: \(entry.displayLine)")
        chatEntries.append(entry)
        if chatEntries.count > RoomLimits.chatLogLines {
            chatEntries.removeFirst(
                chatEntries.count - RoomLimits.chatLogLines)
        }
        chatLog.append(entry.displayLine)
        if chatLog.count > RoomLimits.chatLogLines {
            chatLog.removeFirst(chatLog.count - RoomLimits.chatLogLines)
        }
    }

    private func sendPartyUpdate() {
        refreshAvatarFromDefaults()
        send(.party(rosterIDs: myPartyIDs, ready: myReady,
                    avatarIndex: myAvatarIndex))
        rebuildParticipants()
    }

    // 슬롯 1번(구버전 화면이 읽는 peer*)에 게스트 상태를 비춘다.
    private func mirrorPeerState() {
        if isHost {
            let guest = guestStates[1]
            peerName = guest?.name ?? peerName
            peerPartyIDs = guest?.partyIDs ?? []
            peerReady = guest?.ready ?? false
            peerAvatarIndex = guest?.avatarIndex ?? 0
            peerFingerprint = guestFingerprints[1]
        } else {
            let host = guestStates[0]
            peerPartyIDs = host?.partyIDs ?? peerPartyIDs
            peerReady = host?.ready ?? peerReady
            peerAvatarIndex = host?.avatarIndex ?? peerAvatarIndex
        }
    }

    private func rebuildParticipants() {
        let clean = settings.sanitized
        participants = (0..<clean.playerCount).map { slot in
            if slot == localPlayerIndex, role != .none {
                return RoomParticipant(
                    slot: slot, name: deviceName,
                    avatarIndex: myAvatarIndex, partyIDs: myPartyIDs,
                    ready: myReady, team: team(ofSlot: slot),
                    connected: true, isHost: slot == 0,
                    isComputer: false)
            }
            if slot < clean.humanCount {
                var participant = guestStates[slot]
                    ?? RoomParticipant(slot: slot)
                participant.team = team(ofSlot: slot)
                participant.isHost = slot == 0
                participant.isComputer = false
                if participant.name.isEmpty {
                    participant.name = slot == 0 ? peerName : "대기 중"
                }
                return participant
            }
            return RoomParticipant(
                slot: slot, name: "컴퓨터 \(slot - clean.humanCount + 1)",
                avatarIndex: -1, team: team(ofSlot: slot),
                connected: false, isHost: false, isComputer: true)
        }
    }

    private func broadcastParticipant(slot: Int) {
        guard isHost else { return }
        rebuildParticipants()
        guard participants.indices.contains(slot) else { return }
        send(.participant(participants[slot]))
    }

    private func broadcastAllParticipants() {
        guard isHost else { return }
        rebuildParticipants()
        for participant in participants where !participant.isComputer {
            send(.participant(participant))
        }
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
        setup.humanCount = settings.humanCount
        setup.roomNumber = roomNumber
        if setup.avatarIndices.count != setup.parties.count {
            refreshAvatarFromDefaults()
            setup.avatarIndices = setup.parties.indices.map { slot in
                if slot == 0 { return myAvatarIndex }
                if slot < settings.humanCount {
                    return guestStates[slot]?.avatarIndex ?? 0
                }
                return -1 // 컴퓨터는 UI가 겹치지 않게 배정
            }
        }
        // 사람 자리가 다 차고 전원 준비됐을 때만 시작한다.
        // 모자란 사람을 컴퓨터로 조용히 바꾸지 않는다.
        guard setup.parties.count == settings.playerCount else {
            statusMessage = "시작할 수 없어. 인원수가 방 설정과 달라."
            return false
        }
        guard setup.budget == settings.budget,
              setup.mapID == settings.mapID,
              setup.humanCount == settings.humanCount else {
            statusMessage = "시작할 수 없어. 방 설정과 달라."
            return false
        }
        guard allHumansConnected, allHumansReady else {
            statusMessage = "시작할 수 없어. 사람 \(settings.humanCount)명이 다 들어와 준비해야 해."
            return false
        }
        if setup.parties[0] != myPartyIDs {
            statusMessage = "시작할 수 없어. 내 파티가 로비와 달라."
            return false
        }
        for slot in 1..<settings.humanCount
        where setup.parties[slot] != (guestStates[slot]?.partyIDs ?? []) {
            statusMessage = "시작할 수 없어. \(slot + 1)P 파티가 로비와 달라."
            return false
        }
        if let error = setup.validationError(
            validMapIDs: validMapIDs,
            chessmenByID: chessmenByID) {
            statusMessage = "시작할 수 없어. \(error)."
            return false
        }
        self.setup = setup
        inGame = true
        lastAppliedSeq = 0
        highestSeenSeq = 0
        snapshotReRequestCount = 0
        rebuildParticipants()
        send(.start(setup))
        if advertiser != nil { startAdvertiser() }
        return true
    }

    // MARK: 게임 동기화

    func requestAction(_ action: GameAction) {
        if assignedSlot <= 1 {
            send(.actionRequest(baseSeq: lastAppliedSeq, action: action))
        } else {
            send(.actionRequestFrom(slot: assignedSlot,
                                    baseSeq: lastAppliedSeq,
                                    action: action))
        }
    }

    // 호스트가 적용한 행동을 전파한다. 순서 번호는 여기서 매긴다.
    func broadcastApplied(action: GameAction, checksum: String) {
        lastAppliedSeq += 1
        highestSeenSeq = max(highestSeenSeq, lastAppliedSeq)
        send(.actionApplied(seq: lastAppliedSeq, action: action,
                            checksum: checksum))
    }

    // 엔진까지 넘기면 누락 필드까지 덮는 v2 체크섬으로 전파한다.
    // 연동 지점: 보드 화면이 probe.syncChecksum 대신 이걸 쓰면 된다.
    func broadcastApplied(action: GameAction, engine: GameEngine) {
        // 계산이 안 되면 syncChecksum을 부르지 않는다(타일 범위
        // 밖이면 그 자체가 크래시다). 틀린 체크섬을 보내 상대가
        // 스냅샷을 요청하게 한다.
        broadcastApplied(
            action: action,
            checksum: RoomSyncChecksum.compute(engine: engine)
                ?? "invalid")
    }

    func noteApplied(seq: Int) {
        lastAppliedSeq = max(lastAppliedSeq, seq)
        highestSeenSeq = max(highestSeenSeq, seq)
    }

    // 스냅샷으로 맞출 때는 호스트 번호를 그대로 따른다.
    // 이미 본 더 큰 번호보다 옛 번호로는 되돌리지 않는다.
    func resetAppliedSeq(_ seq: Int) {
        guard seq >= highestSeenSeq else { return }
        lastAppliedSeq = seq
        highestSeenSeq = seq
        snapshotReRequestCount = 0
    }

    func requestSnapshot() {
        send(.snapshotRequest)
    }

    // 스냅샷 요청을 큐에 넣는다(호스트 전용).
    private func enqueueSnapshotRequest(slot: Int) {
        pendingSnapshotSlots.append(slot)
        lastSnapshotRequestSlot = slot
        enqueue(.snapshotRequest)
    }

    // 보드 화면이 스냅샷 요청 하나를 처리할 때 요청자
    // 슬롯을 꺼낸다. 큐가 비면 마지막 요청자를 쓴다.
    func nextSnapshotRequestSlot() -> Int {
        if pendingSnapshotSlots.isEmpty {
            return lastSnapshotRequestSlot
        }
        return pendingSnapshotSlots.removeFirst()
    }

    private func syncDisconnectedSlots() {
        disconnectedHumanSlots = disconnectedSlots
    }

    func sendSnapshot(engine: GameEngine) {
        sendSnapshot(engine: engine, toSlot: nil)
    }

    // 요청한 게스트에게만 보낸다. 다른 게스트 상태를 옛
    // 스냅샷으로 되돌리지 않기 위해서다.
    func sendSnapshot(engine: GameEngine, toSlot slot: Int?) {
        guard let checksum = RoomSyncChecksum.compute(engine: engine)
        else {
            statusMessage = "스냅샷을 만들지 못했어. 상태가 깨졌을 수 있어."
            return
        }
        let message = RoomMessage.snapshot(
            seq: lastAppliedSeq, engine: engine, checksum: checksum)
        if let slot {
            send(message, toSlots: [slot])
        } else {
            send(message)
        }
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
    private func send(_ message: RoomMessage,
                      toSlots slots: Set<Int>? = nil) -> Bool {
        senderSeq += 1
        let envelope = RoomEnvelope(
            message: message, senderSeq: senderSeq)
        return transmit(envelope, isRetry: false, toSlots: slots)
    }

    // 보낼 슬롯을 정한다. nil이면 연결된 전원, 게스트 쪽에서는
    // 호스트(슬롯 0) 한 명이다.
    private func targetPeers(for slots: Set<Int>?)
        -> [(slot: Int, peer: MCPeerID)] {
        guard let session else { return [] }
        let connected = Set(session.connectedPeers)
        return peersBySlot
            .filter { entry in
                connected.contains(entry.value)
                    && (slots?.contains(entry.key) ?? true)
                    && !invalidPeers.contains(entry.value)
            }
            .map { (slot: $0.key, peer: $0.value) }
            .sorted { $0.slot < $1.slot }
    }

    @discardableResult
    private func transmit(_ envelope: RoomEnvelope,
                          isRetry: Bool,
                          toSlots slots: Set<Int>? = nil) -> Bool {
        let existing = pendingAcks[envelope.messageID]
        // 재전송은 아직 ack 안 한 슬롯에게만 간다.
        let wanted: Set<Int>? = slots ?? existing.map {
            $0.targetSlots.subtracting($0.ackedSlots)
        }
        let targets = targetPeers(for: wanted)
        guard !targets.isEmpty else {
            if envelope.message.needsAck {
                // 끊긴 동안의 중요 메시지는 버리지 않고 들고
                // 있다가 재연결 때 다시 보낸다.
                var pending = existing ?? PendingSend(
                    envelope: envelope, attempts: 0,
                    lastSentAt: Date(),
                    targetSlots: slots ?? defaultTargetSlots())
                if let slots { pending.targetSlots = slots }
                pendingAcks[envelope.messageID] = pending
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
            try session?.send(data, toPeers: targets.map(\.peer),
                              with: .reliable)
        } catch {
            if envelope.message.needsAck {
                var pending = existing ?? PendingSend(
                    envelope: envelope, attempts: 0,
                    lastSentAt: Date(),
                    targetSlots: Set(targets.map(\.slot)))
                pending.lastSentAt = Date()
                pendingAcks[envelope.messageID] = pending
            }
            deliveryState = .failed(
                "전송에 실패했어. 연결을 확인해줘. (\(envelope.message.debugName))")
            statusMessage = "전송에 실패했어. 연결을 확인해줘."
            return false
        }
        if envelope.message.needsAck {
            var pending = existing ?? PendingSend(
                envelope: envelope, attempts: 0, lastSentAt: Date(),
                targetSlots: slots ?? Set(targets.map(\.slot)))
            if !isRetry, let slots {
                pending.targetSlots = slots
            } else if pending.targetSlots.isEmpty {
                pending.targetSlots = Set(targets.map(\.slot))
            }
            pending.lastSentAt = Date()
            pendingAcks[envelope.messageID] = pending
        }
        return true
    }

    private func defaultTargetSlots() -> Set<Int> {
        if isHost {
            return Set((1..<humanCapacity).filter {
                peersBySlot[$0] != nil || inGame
            })
        }
        return [0]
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

    private func sendHello(toSlot slot: Int? = nil) {
        refreshAvatarFromDefaults()
        let message = RoomMessage.hello(
            deviceName: deviceName, fingerprint: localFingerprint,
            inGame: inGame, playerToken: playerToken, roomID: roomID,
            avatarIndex: myAvatarIndex, slot: localPlayerIndex)
        if let slot {
            send(message, toSlots: [slot])
        } else {
            send(message)
        }
    }

    // MARK: 수신 처리 (메인 액터)

    private func handleConnected(peer: MCPeerID) {
        let slot: Int
        if isHost {
            if let assigned = slotByPeer[peer] {
                slot = assigned
            } else if let free = (1..<humanCapacity).first(where: {
                peersBySlot[$0] == nil
            }) {
                slot = free
            } else {
                invalidPeers.insert(peer)
                statusMessage = "정원 밖 기기 연결을 무시했어."
                return
            }
            guard (1..<humanCapacity).contains(slot),
                  peersBySlot[slot] == nil || peersBySlot[slot] == peer
            else {
                invalidPeers.insert(peer)
                statusMessage = "정원 밖 기기 연결을 무시했어."
                return
            }
        } else {
            slot = 0
        }
        peersBySlot[slot] = peer
        slotByPeer[peer] = slot
        invalidPeers.remove(peer)
        let wasDisconnected = disconnectedSlots.remove(slot) != nil
        syncDisconnectedSlots()
        var state = guestStates[slot] ?? RoomParticipant(slot: slot)
        state.connected = true
        if state.name.isEmpty || state.name == "대기 중" {
            state.name = peer.displayName
        }
        guestStates[slot] = state
        if slot == 1 || !isHost { peerName = state.name }
        connection = .connected
        statusMessage = "\(peer.displayName)와(과) 연결됐어."
        appendChat("[안내] \(peer.displayName) 입장")
        startHeartbeat()
        sendHello(toSlot: slot)
        if isHost {
            // 게스트가 늦게 들어와도 현재 설정을 바로 받게 한다.
            send(.settings(settings), toSlots: [slot])
            if slot != 1 || humanCapacity > 2 {
                send(.slotAssigned(slot: slot,
                                   humanCount: humanCapacity,
                                   roomNumber: roomNumber),
                     toSlots: [slot])
            }
            rebuildParticipants()
            for participant in participants
            where !participant.isComputer {
                send(.participant(participant), toSlots: [slot])
            }
            if advertiser != nil { startAdvertiser() }
        }
        // 연결 전에 골라둔 파티도 상대에게 알린다.
        sendPartyUpdate()
        mirrorPeerState()
        rebuildParticipants()
        if isHost { broadcastParticipant(slot: slot) }
        // 끊긴 동안 못 보낸 중요 메시지를 다시 보낸다.
        for pending in pendingAcks.values
        where pending.targetSlots.contains(slot)
            || pending.targetSlots.isEmpty {
            transmit(pending.envelope, isRetry: true)
        }
        if inGame, wasDisconnected || wasDisconnectedInGame {
            wasDisconnectedInGame = false
            if !isHost {
                // 재연결한 게스트는 호스트 스냅샷으로 상태를 맞춘다.
                requestSnapshot()
            } else {
                // 보드 화면이 이 슬롯에게 스냅샷을 보내게 한다.
                enqueueSnapshotRequest(slot: slot)
            }
        }
    }

    private func handleDisconnected(peer: MCPeerID) {
        if invalidPeers.remove(peer) != nil {
            slotByPeer.removeValue(forKey: peer)
            return
        }
        guard let slot = slotByPeer.removeValue(forKey: peer) else {
            return
        }
        peersBySlot.removeValue(forKey: slot)
        disconnectedSlots.insert(slot)
        syncDisconnectedSlots()
        if var state = guestStates[slot] {
            state.connected = false
            state.ready = false
            guestStates[slot] = state
        }
        if isHost { guestFingerprints.removeValue(forKey: slot) }
        mirrorPeerState()
        rebuildParticipants()
        if isHost {
            broadcastParticipant(slot: slot)
            if advertiser != nil { startAdvertiser() }
        }
        if !peersBySlot.isEmpty {
            connection = .connected
            statusMessage = "\(peer.displayName) 연결이 끊겼어. 다시 붙으면 이어서 할 수 있어."
            return
        }
        heartbeatTask?.cancel()
        heartbeatTask = nil
        if inGame {
            wasDisconnectedInGame = true
            connection = .disconnected
            statusMessage = isHost
                ? "상대 연결이 끊겼어. 다시 붙으면 이어서 할 수 있어."
                : "호스트 연결이 끊겼어. 다시 붙는 중이야."
            // 호스트는 광고를, 게스트는 탐색을 계속해 자동 재연결한다.
            if isHost {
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
                    self.join(host, password: self.guestPassword)
                }
            }
        } else {
            connection = isHost ? .waiting : .browsing
            statusMessage = "\(peer.displayName) 연결이 끊겼어."
            if isHost {
                // 로비에서 나간 슬롯은 다른 사람이 쓸 수 있게 비운다.
                knownGuestSlots = knownGuestSlots.filter {
                    $0.value != slot
                }
                reservedSlots = reservedSlots.filter {
                    $0.value.slot != slot
                }
                guestStates.removeValue(forKey: slot)
                disconnectedSlots.remove(slot)
                mirrorPeerState()
                rebuildParticipants()
                broadcastAllParticipants()
            } else {
                peerPartyIDs = []
                peerReady = false
                peerFingerprint = nil
            }
        }
    }

    private func handle(_ message: RoomMessage, from peer: MCPeerID) {
        guard !invalidPeers.contains(peer) else { return }
        let senderSlot = slotByPeer[peer] ?? (isHost ? -1 : 0)
        switch message {
        case .hello(let name, let fingerprint, _,
                    let token, let helloRoomID, let avatarIndex, _):
            guard senderSlot >= 0 else { return }
            let cleanName = RoomLimits.cleanedName(name)
            var state = guestStates[senderSlot]
                ?? RoomParticipant(slot: senderSlot)
            if !cleanName.isEmpty { state.name = cleanName }
            if avatarIndex >= 0 {
                state.avatarIndex = RoomLimits.sanitizedAvatar(
                    avatarIndex)
            }
            state.connected = true
            guestStates[senderSlot] = state
            guestFingerprints[senderSlot] = fingerprint
            if senderSlot == 1 || !isHost {
                if !cleanName.isEmpty { peerName = cleanName }
                peerFingerprint = fingerprint
                peerAvatarIndex = state.avatarIndex
            }
            if !token.isEmpty {
                if token == playerToken {
                    statusMessage = "같은 기기끼리는 방 대전이 안 돼."
                    invalidPeers.insert(peer)
                    return
                }
                if senderSlot == 1 || !isHost { peerToken = token }
                if isHost {
                    if let known = knownGuestSlots[token],
                       known != senderSlot {
                        invalidPeers.insert(peer)
                        statusMessage = "슬롯이 맞지 않는 연결을 무시했어."
                        return
                    }
                    knownGuestSlots[token] = senderSlot
                    reservedSlots.removeValue(forKey: token)
                }
            }
            if !isHost, senderSlot == 0, !helloRoomID.isEmpty {
                roomID = helloRoomID
            }
            mirrorPeerState()
            rebuildParticipants()
            if isHost { broadcastParticipant(slot: senderSlot) }
            if !localFingerprint.isEmpty,
               fingerprint != localFingerprint {
                statusMessage = "dice.pak이 서로 달라. 같은 파일로 맞추고 다시 들어와줘."
            }
        case .settings(let newSettings):
            if !isHost, senderSlot == 0 {
                let clean = newSettings.sanitized
                if let error = clean.validationError(
                    validMapIDs: validMapIDs), clean.mapID != 0 {
                    statusMessage = "방 설정을 받지 못했어. \(error)."
                    return
                }
                settings = clean
                if !clean.roomID.isEmpty { roomID = clean.roomID }
                if !clean.roomNumber.isEmpty {
                    roomNumber = clean.roomNumber
                }
                myReady = false
                rebuildParticipants()
                sendPartyUpdate()
            }
        case .party(let rosterIDs, let ready, let avatarIndex):
            guard senderSlot >= 0 else { return }
            var state = guestStates[senderSlot]
                ?? RoomParticipant(slot: senderSlot)
            state.partyIDs = Self.cleanedRoster(
                rosterIDs, validChessmanIDs: validChessmanIDs)
            // 빈 파티로 준비 완료가 될 수는 없다.
            state.ready = ready && partyIsValid(state.partyIDs)
            if avatarIndex >= 0 {
                state.avatarIndex = RoomLimits.sanitizedAvatar(
                    avatarIndex)
            }
            state.connected = true
            guestStates[senderSlot] = state
            mirrorPeerState()
            rebuildParticipants()
            if isHost { broadcastParticipant(slot: senderSlot) }
        case .participant(let participant):
            // 참가자 전파는 호스트만 한다. 내 슬롯 에코는 팀만 받는다.
            guard !isHost, senderSlot == 0,
                  (0..<settings.playerCount).contains(participant.slot)
            else { return }
            if participant.slot == assignedSlot {
                rebuildParticipants()
                return
            }
            var clean = participant
            clean.name = RoomLimits.cleanedName(participant.name)
            clean.avatarIndex = participant.avatarIndex < 0
                ? -1 : RoomLimits.sanitizedAvatar(participant.avatarIndex)
            clean.partyIDs = Self.cleanedRoster(
                participant.partyIDs,
                validChessmanIDs: validChessmanIDs)
            clean.ready = participant.ready && partyIsValid(clean.partyIDs)
            clean.team = team(ofSlot: participant.slot)
            guestStates[participant.slot] = clean
            mirrorPeerState()
            rebuildParticipants()
        case .slotAssigned(let slot, let humanCount, let number):
            guard !isHost, senderSlot == 0,
                  (1..<max(2, humanCount)).contains(slot) else { return }
            assignedSlot = slot
            if !number.isEmpty { roomNumber = number }
            rebuildParticipants()
            sendHello(toSlot: 0)
            sendPartyUpdate()
        case .teamRequest(let slot, let team):
            guard isHost, slot == senderSlot else { return }
            updateTeam(slot: slot, team: team)
        case .start(let setup):
            if !isHost, senderSlot == 0 {
                if let error = setup.validationError(
                    validMapIDs: validMapIDs,
                    chessmenByID: chessmenByID) {
                    statusMessage = "게임을 시작할 수 없어. \(error)."
                    return
                }
                if !roomID.isEmpty, !setup.roomID.isEmpty,
                   setup.roomID != roomID {
                    statusMessage = "다른 방의 시작 신호를 무시했어."
                    return
                }
                guard assignedSlot < setup.humanCount else {
                    statusMessage = "내 슬롯이 시작 인원에 없어. 방에 다시 들어와줘."
                    return
                }
                self.setup = setup
                settings.humanCount = setup.humanCount
                settings.playerCount = setup.parties.count
                settings.teamAssignments = setup.teamAssignments
                settings.style = setup.style
                if !setup.roomNumber.isEmpty {
                    roomNumber = setup.roomNumber
                }
                inGame = true
                lastAppliedSeq = 0
                highestSeenSeq = 0
                snapshotReRequestCount = 0
                rebuildParticipants()
            }
        case .actionRequest(let baseSeq, let action):
            guard isHost, senderSlot >= 1 else { return }
            if senderSlot == 1 {
                enqueue(message)
            } else {
                enqueue(.actionRequestFrom(
                    slot: senderSlot, baseSeq: baseSeq, action: action))
            }
        case .actionRequestFrom(let slot, _, _):
            guard isHost, slot == senderSlot else { return }
            enqueue(message)
        case .actionApplied(let seq, _, _):
            guard !isHost, senderSlot == 0 else { return }
            // 이미 본 번호 이하의 적용 메시지는 롤백이라 버린다.
            guard seq > highestSeenSeq else {
                statusMessage = "오래된 행동을 무시했어."
                return
            }
            highestSeenSeq = seq
            enqueue(message)
        case .snapshotRequest:
            guard isHost, senderSlot >= 1 else { return }
            enqueueSnapshotRequest(slot: senderSlot)
        case .snapshot(let seq, let engine, let checksum):
            guard !isHost, senderSlot == 0 else { return }
            // 화면이 아직 적용 안 한 행동까지 포함해, 이미 본
            // 번호보다 옛 스냅샷은 상태를 되돌리므로 버린다.
            if seq < highestSeenSeq {
                statusMessage = "오래된 스냅샷을 무시했어."
                return
            }
            let expected = setup?.parties.count
                ?? (inGame ? settings.playerCount : nil)
            let expectedHumans = setup?.humanCount
                ?? (inGame ? settings.humanCount : nil)
            if let error = RoomSnapshotValidator.validationError(
                seq: seq, engine: engine, checksum: checksum,
                expectedPlayerCount: expected,
                validChessmanIDs: validChessmanIDs,
                validCardIDs: validCardIDs,
                expectedHumanCount: expectedHumans,
                chessmenByID: chessmenByID) {
                statusMessage = "스냅샷을 받지 못했어. \(error)."
                if snapshotReRequestCount < 3 {
                    snapshotReRequestCount += 1
                    requestSnapshot()
                }
                return
            }
            highestSeenSeq = max(highestSeenSeq, seq)
            enqueue(message)
        case .chat(let text, let channel, let claimedSlot,
                   let claimedName, _):
            handleChat(text: text, channel: channel,
                       claimedSlot: claimedSlot,
                       claimedName: claimedName,
                       senderSlot: senderSlot)
        case .leave:
            statusMessage = "상대가 방을 나갔어."
            if senderSlot >= 0, var state = guestStates[senderSlot] {
                state.connected = false
                state.ready = false
                guestStates[senderSlot] = state
            }
            if inGame {
                disconnectedSlots.insert(senderSlot)
                syncDisconnectedSlots()
                if peersBySlot.count <= 1 {
                    connection = .disconnected
                    wasDisconnectedInGame = true
                }
            } else if isHost, senderSlot >= 1 {
                knownGuestSlots = knownGuestSlots.filter {
                    $0.value != senderSlot
                }
            }
            mirrorPeerState()
            rebuildParticipants()
        case .ack(let messageID):
            if var pending = pendingAcks[messageID] {
                if senderSlot >= 0 {
                    pending.ackedSlots.insert(senderSlot)
                }
                if senderSlot < 0
                    || pending.targetSlots.isEmpty
                    || pending.targetSlots.isSubset(
                        of: pending.ackedSlots) {
                    pendingAcks.removeValue(forKey: messageID)
                } else {
                    pendingAcks[messageID] = pending
                }
            }
            if pendingAcks.isEmpty { deliveryState = .ok }
        case .ping(let nonce):
            if senderSlot >= 0 {
                send(.pong(nonce: nonce), toSlots: [senderSlot])
            }
        case .pong:
            heartbeatStale = false
        }
    }

    private func handleChat(text: String, channel: RoomChatChannel,
                            claimedSlot: Int, claimedName: String,
                            senderSlot: Int) {
        let clean = RoomLimits.cleaned(
            text, maxLength: RoomLimits.chatText)
        guard !clean.isEmpty, senderSlot >= 0 else { return }
        // 호스트가 직접 받은 채팅은 보낸 슬롯을 속일 수 없다.
        // 게스트가 호스트에게서 받는 중계 채팅만 원래 슬롯을 쓴다.
        let originSlot: Int
        if isHost {
            guard claimedSlot < 0 || claimedSlot == senderSlot
            else { return }
            originSlot = senderSlot
        } else {
            guard senderSlot == 0 else { return }
            originSlot = (0..<settings.humanCount).contains(claimedSlot)
                ? claimedSlot : 0
        }
        let originTeam = team(ofSlot: originSlot)
        if channel == .alliance {
            // 동맹 채팅은 같은 팀일 때만 표시/중계한다. 팀 번호는
            // 메시지 주장이 아니라 방 설정으로 판정한다.
            guard settings.style == .team
                    || setup?.style == .team,
                  originTeam >= 0 else { return }
        }
        let knownName = participants.first {
            $0.slot == originSlot
        }?.name
        let name = RoomLimits.cleanedName(
            knownName.flatMap { $0 == "대기 중" ? nil : $0 }
                ?? claimedName)
        let entry = RoomChatEntry(
            channel: channel, senderSlot: originSlot,
            senderName: name.isEmpty ? peerName : name,
            team: originTeam, text: clean, isMine: false)
        let mine = channel == .all || originTeam == myTeam
        if mine { appendChat(entry) }
        if isHost {
            // 다른 게스트에게 중계한다. 동맹은 같은 팀에게만.
            let targets = peersBySlot.keys.filter { slot in
                slot != senderSlot
                    && (channel == .all
                        || team(ofSlot: slot) == originTeam)
            }
            if !targets.isEmpty {
                send(.chat(text: clean, channel: channel,
                           senderSlot: originSlot,
                           senderName: entry.senderName,
                           team: originTeam),
                     toSlots: Set(targets))
            }
        }
    }

    // 초대 수락 판정. 정원/이미 시작/같은 슬롯 중복/패스워드를
    // 여기서 강제한다. 동시 초대는 먼저 예약한 쪽이 슬롯을 잡는다.
    func shouldAcceptInvitation(context: Data?,
                                from peer: MCPeerID? = nil) -> Bool {
        guard isHost else { return false }
        let join = context.flatMap {
            try? JSONDecoder().decode(RoomJoinContext.self, from: $0)
        }
        // 구버전 게스트(컨텍스트 없음)는 사람 2명·공개·시작 전
        // 방의 1번 슬롯만 받는다.
        guard let join, !join.playerToken.isEmpty else {
            guard !inGame, humanCapacity == 2,
                  !settings.hasPassword,
                  settings.visibility == .public,
                  peersBySlot[1] == nil,
                  !isSlotReserved(1) else { return false }
            if let peer { slotByPeer[peer] = 1 }
            reservedSlots["legacy-\(peer?.displayName ?? "")"] =
                (slot: 1, at: Date())
            return true
        }
        if join.playerToken == playerToken { return false }
        if !roomID.isEmpty, !join.roomID.isEmpty,
           join.roomID != roomID { return false }
        if !roomNumber.isEmpty, !join.roomNumber.isEmpty,
           join.roomNumber != roomNumber { return false }
        if settings.hasPassword || settings.visibility == .private {
            guard !hostPassword.isEmpty,
                  join.password == hostPassword else { return false }
        }
        let knownSlot = knownGuestSlots[join.playerToken]
        if inGame, knownSlot == nil { return false }
        let slot: Int?
        if let knownSlot, (1..<humanCapacity).contains(knownSlot),
           peersBySlot[knownSlot] == nil {
            slot = knownSlot
        } else if inGame {
            slot = nil
        } else {
            slot = (1..<humanCapacity).first {
                peersBySlot[$0] == nil && !isSlotReserved($0)
            }
        }
        guard let slot else { return false }
        reservedSlots[join.playerToken] = (slot: slot, at: Date())
        knownGuestSlots[join.playerToken] = slot
        if let peer { slotByPeer[peer] = slot }
        var state = guestStates[slot] ?? RoomParticipant(slot: slot)
        let name = RoomLimits.cleanedName(join.deviceName)
        if !name.isEmpty { state.name = name }
        state.avatarIndex = RoomLimits.sanitizedAvatar(
            join.avatarIndex)
        guestStates[slot] = state
        return true
    }

    private func isSlotReserved(_ slot: Int) -> Bool {
        reservedSlots.values.contains {
            $0.slot == slot
                && Date().timeIntervalSince($0.at) < 10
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
                if self.peersBySlot.isEmpty {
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
            if self.invalidPeers.contains(peerID) { return }
            // 슬롯이 정해지지 않은 피어의 메시지는 받지 않는다.
            // 게스트 쪽 호스트는 연결 때 슬롯 0으로 등록된다.
            if self.slotByPeer[peerID] == nil { return }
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
            self.handle(envelope.message, from: peerID)
            if envelope.message.needsAck,
               !envelope.messageID.isEmpty,
               let slot = self.slotByPeer[peerID] {
                self.send(.ack(messageID: envelope.messageID),
                          toSlots: [slot])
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
            if self.shouldAcceptInvitation(context: context,
                                           from: peerID) {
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
            host.roomNumber = RoomLimits.cleanedRoomNumber(
                info?["roomNo"] ?? "")
            host.humanCount = min(
                host.playerCount,
                max(2, Int(info?["humans"] ?? "") ?? 2))
            host.joinedHumanCount = min(
                host.humanCount,
                max(1, Int(info?["joined"] ?? "") ?? 1))
            host.inGame = info?["inGame"] == "1"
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
                self.join(host, password: self.guestPassword)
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
    @State private var roomSearch = ""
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
        // 사람 전원이 들어와 준비하고 파티가 서로 겹치지 않을 때만.
        guard session.isHost, canReady, session.myReady,
              session.allHumansConnected, session.allHumansReady,
              settings.mapID != 0 else { return false }
        let humans = session.participants.filter { !$0.isComputer }
        guard humans.count == settings.humanCount else { return false }
        var seen = Set<Int>()
        for participant in humans {
            let ids = participant.slot == 0
                ? myRoster.map(\.id) : participant.partyIDs
            guard !ids.isEmpty,
                  PartyRules.isValid(
                    roster: ids.compactMap { id in
                        store.chessmen().first { $0.id == id }
                    }, budget: settings.budget),
                  seen.isDisjoint(with: ids) else { return false }
            seen.formUnion(ids)
        }
        return true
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
        // 방 대전 파티 선택도 전체 화면으로 띄운다(시트면
        // 아이패드에서 가운데 작은 창이 된다).
        .fullScreenCover(isPresented: $showingPartySelection) {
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
                .scaledToFit()
                .frame(width: 800, height: 540)
                .offset(y: 25)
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
                roomInfoRow(label: "사람") {
                    pill("\(settings.humanCount)명", width: 82)
                    if session.role == .none || session.isHost {
                        Stepper("", value: humanCountBinding,
                                in: 2...max(2, settings.playerCount))
                            .labelsHidden()
                            .controlSize(.small)
                    }
                    if !settings.roomNumber.isEmpty {
                        pill("방번호 \(settings.roomNumber)",
                             width: 118)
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
                TextField("방제·방장·방번호 검색", text: $roomSearch)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .foregroundStyle(.black)
                SecureField("비공개 방 패스워드", text: $joinPassword)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .foregroundStyle(.black)
                ForEach(session.filteredHosts(query: roomSearch)) { host in
                    Button {
                        session.join(host, password: joinPassword)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.2.fill")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(host.displayTitle)
                                    .font(.system(size: 16, weight: .semibold))
                                    .lineLimit(1)
                                Text("\(host.name) · 방번호 \(host.roomNumber) · 사람 \(host.joinedHumanCount)/\(host.humanCount) · \(host.visibility == .private ? "비공개" : "공개")\(host.hasPassword ? " · 패스워드" : "") · \(host.style == .team ? "팀플레이" : "노멀") · \(host.playerCount)명 · \(["초급", "중급", "고급"][min(2, max(0, host.mapCategory))])")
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
            newSettings.humanCount = min(
                newSettings.playerCount,
                max(2, newSettings.humanCount))
            if session.isHost {
                session.updateSettings(newSettings)
            } else {
                session.settings = newSettings.sanitized
            }
        })
    }

    private var humanCountBinding: Binding<Int> {
        Binding(get: { settings.humanCount }, set: { value in
            var newSettings = settings
            newSettings.humanCount = min(
                newSettings.playerCount, max(2, value))
            if session.isHost {
                session.updateSettings(newSettings)
            } else {
                session.settings = newSettings.sanitized
            }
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
            chessmenByID: Dictionary(
                uniqueKeysWithValues: store.chessmen().map {
                    ($0.id, $0)
                }),
            validCardIDs: Set(store.cardPool().map(\.id)))
    }

    private func startGame() {
        guard canStart else { return }
        let seed = UInt64.random(in: 1...UInt64.max)
        // 사람 슬롯은 참가자 파티 그대로, 나머지는 컴퓨터가 채운다.
        let humans = session.participants
            .filter { !$0.isComputer }
            .sorted { $0.slot < $1.slot }
        var parties: [[Int]] = humans.map {
            $0.slot == 0 ? myRoster.map(\.id) : $0.partyIDs
        }
        var usedIDs = Set(parties.flatMap { $0 })
        let computerCount = settings.playerCount - parties.count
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
        var names = humans.map(\.name)
        if Set(names).count != names.count {
            names = humans.map { "\($0.name) (\($0.slot + 1)P)" }
        }
        names += (0..<max(0, computerCount)).map {
            "컴퓨터 \($0 + 1)"
        }
        let setup = RoomGameSetup(
            mapID: settings.mapID, seed: seed,
            budget: settings.budget, parties: parties, names: names,
            humanCount: settings.humanCount,
            roomNumber: settings.roomNumber)
        // 검증에 실패하면 이동하지 않고 이유를 상태 문구로 보여준다.
        if session.beginGame(setup) {
            navigateToGame = true
        }
    }
}
