import SwiftUI
import MultipeerConnectivity
import UIKit
import Compression
import CryptoKit
import Security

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
    // 압축을 풀어도 이보다 큰 봉투는 받지 않는다(스냅샷 폭탄 방지).
    static let maxDecodedEnvelopeBytes = 20_000_000
    static let maxPendingAcks = 128
    static let maxInboundQueue = 128
    static let maxSeenMessageIDs = 4096
    static let maxSeq = 10_000_000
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

    // 제어문자뿐 아니라 방향 전환/제로폭 등 표시 속임 문자도
    // 지우고, 줄바꿈은 공백으로 접어 로그 위조를 막는다.
    static func cleaned(_ text: String, maxLength: Int) -> String {
        var scalars: [UnicodeScalar] = []
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if value == 0x0A || value == 0x0D || value == 0x09
                || value == 0x2028 || value == 0x2029 {
                scalars.append(" ")
                continue
            }
            if CharacterSet.controlCharacters.contains(scalar)
                || (0x200B...0x200F).contains(value)
                || (0x202A...0x202E).contains(value)
                || (0x2060...0x2064).contains(value)
                || (0x2066...0x2069).contains(value)
                || value == 0xFEFF || value == 0x00AD
                || value == 0x061C || value == 0x180E {
                continue
            }
            scalars.append(scalar)
        }
        let trimmed = String(String.UnicodeScalarView(scalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(maxLength))
    }

    // 초대 컨텍스트(암호화 세션 전)에는 토큰 원문 대신 해시만
    // 싣는다. 호스트는 암호화된 hello의 토큰 해시와 대조한다.
    static func tokenHash(_ token: String) -> String {
        let digest = SHA256.hash(data: Data(token.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func isValidToken(_ token: String) -> Bool {
        (8...64).contains(token.count)
            && token == cleaned(token, maxLength: 64)
            && token.allSatisfy {
                $0.isLetter || $0.isNumber || $0 == "-"
            }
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
        } else {
            // 팀플레이로 바꾸면 나홀로(-1)를 번갈아 두 팀으로
            // 나눠 시작 가능한 상태로 만든다. 세부 조정은 로비에서.
            teams = teams.enumerated().map { index, team in
                team >= 0 ? team : index % 2
            }
        }
        copy.teamAssignments = teams
        return copy
    }

    // 수신 설정은 접어서 받지 않고 원본 그대로 검사한다.
    // mapCategories를 넘기면 맵 분류 일치까지 본다(연동 지점:
    // RoomSession.prepare의 mapCategories 인자).
    func validationError(validMapIDs: Set<Int>,
                         mapCategories: [Int: Int] = [:]) -> String? {
        let clean = sanitized
        guard clean == self else { return "방 설정 값이 범위를 벗어났어" }
        if mapID != 0, !validMapIDs.isEmpty,
           !validMapIDs.contains(mapID) {
            return "지금 dice.pak에 없는 맵이야"
        }
        if let category = mapCategories[mapID],
           category != mapCategory {
            return "맵 분류가 방 설정과 달라"
        }
        // 비공개인데 패스워드가 없으면 아무도 못 들어온다.
        if visibility == .private, !hasPassword {
            return "비공개 방은 패스워드가 필요해"
        }
        if style == .team {
            // 팀플레이는 전원이 팀에 속하고 최소 두 팀으로 갈려야 한다.
            guard teamAssignments.allSatisfy({ $0 >= 0 }) else {
                return "팀플레이는 전원 팀이 정해져야 해"
            }
            let used = Set(teamAssignments)
            guard used.count >= 2 else {
                return "팀플레이는 팀을 둘 이상 나눠야 해"
            }
        } else if teamAssignments.contains(where: { $0 >= 0 }) {
            return "노멀 방에 팀 배정이 들어 있어"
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
        guard (2...parties.count).contains(humanCount) else {
            return "사람 인원이 범위를 벗어났어"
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
                && $0 == RoomLimits.cleaned(
                    $0, maxLength: RoomLimits.playerName + 8)
        }) else { return "이름이 비었거나 너무 길어" }
        guard Set(names).count == names.count else {
            return "이름이 중복돼 있어"
        }
        // 사람 이름이 컴퓨터 슬롯 이름과 겹치면 표시에서 못 가른다.
        for index in 0..<humanCount {
            for computer in humanCount..<names.count
            where names[index] == names[computer] {
                return "사람 이름이 컴퓨터 이름과 겹쳐"
            }
        }
        guard title.count <= RoomLimits.roomTitle,
              title == RoomLimits.cleaned(
                title, maxLength: RoomLimits.roomTitle),
              roomID.count <= 64,
              roomID == RoomLimits.cleaned(roomID, maxLength: 64)
        else { return "방제나 방 ID가 깨졌어" }
        for party in parties {
            // 플레이어끼리는 같은 체스맨을 중복 선택할 수
            // 있어 중복 검사는 파티 안에서만 한다.
            var seen: Set<Int> = []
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
                guard teamAssignments.allSatisfy({ $0 >= 0 }) else {
                    return "팀플레이는 전원 팀이 정해져야 해"
                }
                let used = Set(teamAssignments)
                guard used.count >= 2 else {
                    return "팀플레이는 팀을 둘 이상 나눠야 해"
                }
            } else if teamAssignments.contains(where: { $0 >= 0 }) {
                return "노멀 방에 팀 배정이 들어 있어"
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
    // 신버전은 초대 컨텍스트에 토큰 원문/패스워드를 싣지 않는다.
    // tokenHash로 슬롯을 예약하고, 토큰과 패스워드는 암호화된
    // hello로 확인한다. playerToken/password는 구버전 호환용이다.
    var playerToken: String = ""
    var tokenHash: String = ""
    var password: String = ""
    var roomID: String = ""
    var roomNumber: String = ""
    var avatarIndex: Int = 0
    var deviceName: String = ""

    private enum CodingKeys: String, CodingKey {
        case playerToken, tokenHash, password, roomID, roomNumber
        case avatarIndex, deviceName
    }

    init(playerToken: String = "", tokenHash: String = "",
         password: String = "",
         roomID: String = "", roomNumber: String = "",
         avatarIndex: Int = 0, deviceName: String = "") {
        self.playerToken = playerToken
        self.tokenHash = tokenHash
        self.password = password
        self.roomID = roomID
        self.roomNumber = roomNumber
        self.avatarIndex = avatarIndex
        self.deviceName = deviceName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playerToken = try c.decodeIfPresent(
            String.self, forKey: .playerToken) ?? ""
        tokenHash = try c.decodeIfPresent(
            String.self, forKey: .tokenHash) ?? ""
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
        try c.encode(tokenHash, forKey: .tokenHash)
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
               avatarIndex: Int, slot: Int, password: String = "")
    // 패스워드/토큰 확인에 실패한 게스트에게 이유를 알린다.
    // 신버전 게스트(tokenHash 초대)에게만 보낸다.
    case joinRejected(reason: String)
    case settings(RoomSettings)
    case party(rosterIDs: [Int], ready: Bool, avatarIndex: Int)
    case start(RoomGameSetup)
    case actionRequest(baseSeq: Int, action: GameAction)
    // 슬롯 2번 이상 게스트의 행동 요청. 슬롯 1번은 구버전과 같은
    // actionRequest로 보내 보드 화면 분기를 그대로 둔다.
    case actionRequestFrom(slot: Int, baseSeq: Int, action: GameAction)
    case actionApplied(seq: Int, action: GameAction, checksum: String)
    case snapshotRequest
    // 251-2: 제로 마지막 가로 방향("플레이어:말" 키)을
    // 함께 실어 재입장 쪽 기본 자세도 호스트와 맞춘다.
    // 구버전은 이 키를 무시하고, 구버전 호스트가 보낸
    // 스냅샷은 nil로 읽힌다.
    case snapshot(seq: Int, engine: GameEngine, checksum: String,
                  zeroLastHorizontalIsLeft: [String: Bool]?)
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
        // hello도 ack를 받아야 한다. 연결 직후 슬롯 배정
        // 전에 도착해 버려지면 ack가 없어 재전송되고,
        // 지문 확인이 끝나 준비가 잠기지 않는다.
        case .hello, .start, .actionRequest, .actionRequestFrom,
             .actionApplied, .snapshot, .slotAssigned,
             .snapshotRequest:
            return true
        default:
            return false
        }
    }

    var debugName: String {
        switch self {
        case .hello: return "hello"
        case .joinRejected: return "joinRejected"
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
        case hello, joinRejected, settings, party, start, actionRequest
        case actionRequestFrom, actionApplied, snapshotRequest
        case snapshot, chat, leave, slotAssigned, participant
        case teamRequest, ack, ping, pong
    }

    private enum PayloadKeys: String, CodingKey {
        case deviceName, fingerprint, inGame, playerToken, roomID
        case avatarIndex, slot, rosterIDs, ready, baseSeq, action
        case seq, checksum, engine, text, channel, senderSlot
        case senderName, team, humanCount, roomNumber, messageID
        case nonce, password, reason, zeroLastHorizontalIsLeft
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
                slot: try c.decodeIfPresent(Int.self, forKey: .slot) ?? -1,
                password: try c.decodeIfPresent(
                    String.self, forKey: .password) ?? "")
        case .joinRejected:
            let c = try payload()
            self = .joinRejected(reason: try c.decodeIfPresent(
                String.self, forKey: .reason) ?? "")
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
                checksum: try c.decode(String.self, forKey: .checksum),
                zeroLastHorizontalIsLeft: try c.decodeIfPresent(
                    [String: Bool].self,
                    forKey: .zeroLastHorizontalIsLeft))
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
                    let slot, let password):
            var c = payload(.hello)
            try c.encode(deviceName, forKey: .deviceName)
            try c.encode(fingerprint, forKey: .fingerprint)
            try c.encode(inGame, forKey: .inGame)
            try c.encode(playerToken, forKey: .playerToken)
            try c.encode(roomID, forKey: .roomID)
            try c.encode(avatarIndex, forKey: .avatarIndex)
            try c.encode(slot, forKey: .slot)
            try c.encode(password, forKey: .password)
        case .joinRejected(let reason):
            var c = payload(.joinRejected)
            try c.encode(reason, forKey: .reason)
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
        case .snapshot(let seq, let engine, let checksum,
                       let zeroLastHorizontalIsLeft):
            var c = payload(.snapshot)
            try c.encode(seq, forKey: .seq)
            try c.encode(engine, forKey: .engine)
            try c.encode(checksum, forKey: .checksum)
            try c.encodeIfPresent(zeroLastHorizontalIsLeft,
                                  forKey: .zeroLastHorizontalIsLeft)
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

// 큰 봉투(긴 게임 스냅샷)는 zlib로 압축해 보낸다. 상한을
// 넘는 스냅샷이 조용히 버려져 복구가 막히지 않게 하기 위함이다.
// 작은 메시지는 기존 JSON 그대로라 구버전과 모양이 같다.
enum RoomTransport {
    private struct Wrapper: Codable {
        var compressed: String
        var originalBytes: Int
    }

    static func wrap(_ data: Data) -> Data? {
        guard data.count > 900_000,
              data.count <= RoomLimits.maxDecodedEnvelopeBytes,
              let squeezed = compressed(data) else { return nil }
        let wrapper = Wrapper(
            compressed: squeezed.base64EncodedString(),
            originalBytes: data.count)
        guard let wrapped = try? JSONEncoder().encode(wrapper),
              wrapped.count < data.count else { return nil }
        return wrapped
    }

    // 압축 봉투면 풀어서, 아니면 원본을 그대로 돌려준다.
    // 풀 수 없으면 nil이다.
    static func unwrap(_ data: Data) -> Data? {
        // 압축 봉투가 아니면 전체를 다시 파싱하지 않는다.
        let head = String(decoding: data.prefix(64), as: UTF8.self)
        guard head.contains("\"compressed\"") else { return data }
        guard let wrapper = try? JSONDecoder().decode(
                Wrapper.self, from: data),
              !wrapper.compressed.isEmpty else {
            return nil
        }
        guard (1...RoomLimits.maxDecodedEnvelopeBytes)
                .contains(wrapper.originalBytes),
              let squeezed = Data(
                base64Encoded: wrapper.compressed) else { return nil }
        return decompressed(squeezed,
                            originalBytes: wrapper.originalBytes)
    }

    private static func compressed(_ data: Data) -> Data? {
        var destination = [UInt8](repeating: 0, count: data.count)
        let source = [UInt8](data)
        let written = destination.withUnsafeMutableBufferPointer {
            dest in
            source.withUnsafeBufferPointer { src in
                compression_encode_buffer(
                    dest.baseAddress!, dest.count,
                    src.baseAddress!, src.count,
                    nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return Data(destination.prefix(written))
    }

    private static func decompressed(_ data: Data,
                                     originalBytes: Int) -> Data? {
        var destination = [UInt8](repeating: 0, count: originalBytes)
        let source = [UInt8](data)
        let written = destination.withUnsafeMutableBufferPointer {
            dest in
            source.withUnsafeBufferPointer { src in
                compression_decode_buffer(
                    dest.baseAddress!, dest.count,
                    src.baseAddress!, src.count,
                    nil, COMPRESSION_ZLIB)
            }
        }
        guard written == originalBytes else { return nil }
        return Data(destination)
    }
}

// 동기화 체크섬 보강. 엔진 syncChecksum은 이름/종류, 체스맨
// 능력치, 키퍼 이름/방어/OBS, 폭탄 설치자, 이벤트/행동 내용,
// 그래프/카드풀, 다음 ID 등을 빼고 계산한다. 그래서 엔진 전체
// Codable 인코딩을 정규화(딕셔너리/집합 순서 정렬)해 해시한
// 값을 붙인 v2 체크섬을 쓴다. syncChecksum 단독(구버전)은
// 누락 필드가 많아 받지 않는다. 행동/이벤트 로그 내용은
// 체크섬에서 빼서, 큰 스냅샷에서 로그를 줄여 보내도 이후
// 행동 체크섬이 어긋나지 않게 한다.
//
// 주의: syncChecksum은 tileOverrides 키로 graph.node를 바로
// 인덱싱하므로, 맵 범위 밖 키가 든 스냅샷은 체크섬 계산 자체가
// 크래시다. 그래서 아래 검증/계산은 인코딩된 tileOverrides를
// 먼저 범위 검사하고, 통과한 뒤에만 syncChecksum을 부른다.
enum RoomSyncChecksum {
    static func compute(engine: GameEngine) -> String? {
        guard let root = encodedRoot(engine),
              tileOverridesError(root: root, graph: engine.graph) == nil,
              let hash = canonicalHash(root: root, graph: engine.graph) else { return nil }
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
        guard checksum.hasPrefix("v2:"),
              let hash = canonicalHash(root: root, graph: engine.graph)
        else { return false }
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
        var seenCells: Set<String> = []
        for index in stride(from: 0, to: pairs.count, by: 2) {
            guard let key = pairs[index] as? [String: Any],
                  let route = (key["route"] as? NSNumber)?.intValue,
                  let node = (key["index"] as? NSNumber)?.intValue,
                  graph.contains(NodeRef(route: route, index: node)),
                  seen.insert("\(route)-\(node)").inserted
            else { return "타일 위치가 맵 범위를 벗어났어" }
            // 같은 좌표의 다른 NodeRef 키가 겹치면 진입 경로별로
            // 타일이 갈리므로 좌표 중복도 막는다.
            let cell = graph.node(NodeRef(route: route, index: node))
            guard seenCells.insert("\(cell.x),\(cell.y)").inserted
            else { return "같은 칸 타일이 중복돼 있어" }
            let value = pairs[index + 1] as? String ?? ""
            guard let tile = TileKind(rawValue: value)
            else { return "타일 종류가 깨졌어" }
            // 정상 오버라이드는 랜덤한번 칸의 변환(16종)과
            // 저주 변환뿐이다. 임의 칸 종료/종료 칸 저주를 막는다.
            let original = cell.tile
            let randomOnceKinds: Set<TileKind> = [
                .forward3, .forward4, .jail, .box, .cup, .sword,
                .wand, .disk, .ability, .soulPool, .blessing,
                .curse, .clover, .misfortune, .doa, .arena]
            if tile == .curse {
                guard original != .start, original != .goal,
                      original != .curse
                else { return "타일 종류가 깨졌어" }
            } else {
                guard original == .randomOnce,
                      randomOnceKinds.contains(tile)
                else { return "타일 종류가 깨졌어" }
            }
        }
        return nil
    }

    private static func canonicalHash(root: [String: Any],
                                      graph: RouteGraph) -> String? {
        let canonical = canonicalizedRoot(root, graph: graph)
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
        _ root: [String: Any], graph: RouteGraph) -> [String: Any] {
        var root = root
        // 로그 내용은 상태 판정에 쓰이지 않는다. 큰 스냅샷에서
        // 줄여 보내도 체크섬이 유지되게 해시에서 뺀다.
        root.removeValue(forKey: "actionLog")
        root.removeValue(forKey: "events")
        // 타일 오버라이드는 NodeRef가 아니라 좌표로 정규화한다.
        // 같은 좌표 66쌍 중 어느 키로 들어왔든 같은 해시가 된다.
        if let pairs = root["tileOverrides"] as? [Any],
           pairs.count % 2 == 0 {
            var cells: [String] = []
            for index in stride(from: 0, to: pairs.count, by: 2) {
                if let key = pairs[index] as? [String: Any],
                   let route = (key["route"] as? NSNumber)?.intValue,
                   let node = (key["index"] as? NSNumber)?.intValue,
                   graph.contains(NodeRef(route: route, index: node)) {
                    let cell = graph.node(
                        NodeRef(route: route, index: node))
                    cells.append(
                        "\(cell.x),\(cell.y)=\(pairs[index + 1])")
                }
            }
            root["tileOverrides"] = cells.sorted()
        } else {
            root["tileOverrides"] = sortedPairs(root["tileOverrides"])
        }
        root["declinedJoins"] = sortedStrings(root["declinedJoins"])
        root["skipEncounterKeys"] =
            sortedStrings(root["skipEncounterKeys"])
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
    // setup을 넘기면 셋업(맵 파티/예산/팀/이름) 일치까지 본다.
    // expectedGraph를 넘기면 맵 그래프 자체가 같은지도 본다.
    // 연동 지점: RoomSession이 들고 있는 setup과, prepare로 받은
    // 그래프를 넘긴다.
    static func validationError(
        seq: Int, engine: GameEngine, checksum: String,
        expectedPlayerCount: Int?,
        validChessmanIDs: Set<Int>,
        validCardIDs: Set<Int>,
        expectedHumanCount: Int? = nil,
        chessmenByID: [Int: Chessman] = [:],
        setup: RoomGameSetup? = nil,
        expectedGraph: RouteGraph? = nil,
        expectedCardPoolIDs: [Int] = [],
        placedKeepers: [KeeperState]? = nil) -> String? {
        guard (0...RoomLimits.maxSeq).contains(seq) else {
            return "순서 번호가 깨졌어"
        }
        let players = engine.players
        guard (2...8).contains(players.count) else {
            return "인원수가 범위를 벗어났어"
        }
        if let expectedPlayerCount, expectedPlayerCount > 0,
           players.count != expectedPlayerCount {
            return "인원수가 방 설정과 달라"
        }
        if let setup, players.count != setup.parties.count {
            return "인원수가 시작 셋업과 달라"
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
              (0...RoomLimits.maxSeq).contains(engine.totalActionCount),
              (0...RoomLimits.maxSeq).contains(engine.nextEventID)
        else { return "스냅샷이 너무 커" }
        // 이벤트 ID는 음수/중복/역행이 없어야 하고, 연출 필드가
        // 맵/플레이어 범위를 벗어나면 재생에서 크래시한다.
        var lastEventID = -1
        for event in engine.events {
            guard event.id > lastEventID,
                  event.id < engine.nextEventID,
                  event.text.count <= 500 else {
                return "이벤트 정보가 깨졌어"
            }
            lastEventID = event.id
            if let show = event.presentation {
                guard players.indices.contains(show.player),
                      show.rolls.count <= 24,
                      show.secondaryRolls.count <= 24,
                      show.rolls.allSatisfy({ (1...6).contains($0) }),
                      show.secondaryRolls.allSatisfy({
                          (1...6).contains($0)
                      }),
                      show.sides == 4 || show.sides == 6,
                      (show.label?.count ?? 0) <= 100,
                      (show.primaryTotal.map {
                          (-50...200).contains($0)
                      } ?? true),
                      (show.secondaryTotal.map {
                          (-50...200).contains($0)
                      } ?? true),
                      (show.battleDefenderPlayer.map {
                          players.indices.contains($0)
                      } ?? true),
                      (show.battleKeeperDefenseDice.map {
                          (0...12).contains($0)
                      } ?? true),
                      (show.primaryFixedDiceCount.map {
                          (0...6).contains($0)
                      } ?? true),
                      (show.secondaryFixedDiceCount.map {
                          (0...6).contains($0)
                      } ?? true),
                      (show.battleDefenderUnitID.map {
                          (0...1000).contains($0)
                      } ?? true),
                      (show.battleKeeperID.map {
                          (0...1_000_000).contains($0)
                      } ?? true),
                      (show.battleKeeperName?.count ?? 0) <= 100,
                      (show.battleKeeperObjectID.map {
                          (0...10000).contains($0)
                      } ?? true),
                      (show.battleRollSide.map {
                          (0...1).contains($0)
                      } ?? true)
                else { return "이벤트 연출 정보가 깨졌어" }
            }
        }
        for action in engine.actionLog {
            switch action {
            case .roll(let unit):
                guard (0...7).contains(unit) else {
                    return "행동 기록이 깨졌어"
                }
            case .chooseBranch(let index):
                guard (0...7).contains(index) else {
                    return "행동 기록이 깨졌어"
                }
            case .chooseJoin:
                break
            case .useCard(let cardID, let unit, let parameter):
                guard cardID > 0, cardID <= 1000,
                      (0...7).contains(unit),
                      (-12...12).contains(parameter) else {
                    return "행동 기록이 깨졌어"
                }
            case .useAbility(let memberID, let unit, let parameter):
                guard memberID > 0, memberID <= 1000,
                      (0...7).contains(unit),
                      (-12...12).contains(parameter) else {
                    return "행동 기록이 깨졌어"
                }
            case .battleCard(let cardID):
                guard cardID > 0, cardID <= 1000 else {
                    return "행동 기록이 깨졌어"
                }
            case .passBattle:
                break
            }
        }
        let graph = engine.graph
        let nodeCount = graph.routes.reduce(0) { $0 + $1.count }
        // 원본 맵 25개는 노드 합계 2,945개다. 맵당 상한을 넉넉히
        // 잡아도 거대 그래프는 여기서 막힌다.
        guard !graph.routes.isEmpty, graph.routes.count <= 64,
              nodeCount <= 2_000,
              graph.routes.allSatisfy({ !$0.isEmpty && $0.count <= 500 })
        else { return "맵 정보가 깨졌어" }
        if let expectedGraph, graph != expectedGraph {
            return "맵 정보가 방 설정과 달라"
        }
        for route in graph.routes {
            for node in route {
                guard (-10_000...10_000).contains(node.x),
                      (-10_000...10_000).contains(node.y),
                      (-1...100).contains(node.linkType),
                      (-1...1_000).contains(node.linkRoute),
                      (-1...1_000).contains(node.linkNode) else {
                    return "맵 노드 정보가 깨졌어"
                }
            }
        }
        // 카드풀은 원본 CardList 21종, 가중치 최대 4다.
        guard engine.cardPool.count == 21 else {
            return "카드 정보가 깨졌어"
        }
        var seenPoolIDs: Set<Int> = []
        for card in engine.cardPool {
            guard card.id > 0, card.id <= 1000,
                  card.name.count <= 50,
                  seenPoolIDs.insert(card.id).inserted,
                  (card.weight.map { (1...4).contains($0) } ?? true),
                  (card.category.map { (0...20).contains($0) } ?? true),
                  (card.effectID.map { (0...50).contains($0) } ?? true)
            else { return "카드 정보가 깨졌어" }
            if !validCardIDs.isEmpty,
               !validCardIDs.contains(card.id) {
                return "지금 dice.pak에 없는 카드가 들어 있어"
            }
        }
        if !validCardIDs.isEmpty, seenPoolIDs != validCardIDs {
            return "카드 정보가 깨졌어"
        }
        // 순서까지 원본 CardList와 같아야 한다. 첫 카드만
        // 뽑기 확률이 1/65 더 붙는다(44회차).
        if !expectedCardPoolIDs.isEmpty,
           engine.cardPool.map(\.id) != expectedCardPoolIDs {
            return "카드 정보가 깨졌어"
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
        // 팀 필드: 전원 없음(노멀)이거나 전원 팀 번호여야 한다.
        let teams = players.map { $0.team }
        if teams.contains(where: { $0 != nil }) {
            guard teams.allSatisfy({
                $0.map { (0..<RoomLimits.maxTeams).contains($0) }
                    ?? false
            }), Set(teams.compactMap { $0 }).count >= 2 else {
                return "팀 정보가 깨졌어"
            }
        }
        if let setup {
            let setupTeams = setup.teamAssignments
            if setup.style == .team {
                guard setupTeams.count == players.count,
                      teams.map({ $0 ?? -1 }) == setupTeams else {
                    return "팀 정보가 시작 셋업과 달라"
                }
            } else {
                guard teams.allSatisfy({ $0 == nil }) else {
                    return "팀 정보가 시작 셋업과 달라"
                }
            }
        }
        for (index, player) in players.enumerated() {
            // 플레이어끼리는 같은 체스맨을 중복 선택할 수
            // 있어 중복 검사는 플레이어 안에서만 한다.
            var seenChessmen: Set<Int> = []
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
            // 손패 상한은 엔진 maxCards와 같아야 한다. 넘으면
            // 축복/상자 뽑기에서 음수 범위가 된다.
            guard player.roster.count <= PartyRules.maxRoster,
                  player.cards.count <= GameEngine.maxCards else {
                return "파티 인원이 범위를 벗어났어"
            }
            guard player.displayName.count
                    <= RoomLimits.playerName + 8,
                  player.displayName == RoomLimits.cleaned(
                    player.displayName,
                    maxLength: RoomLimits.playerName + 8) else {
                return "이름이 너무 길어"
            }
            if let setup, setup.names.indices.contains(index) {
                let expected = setup.names[index]
                guard player.displayName == expected
                        || player.displayName
                            == "\(expected) (\(index + 1)P)"
                else { return "이름이 시작 셋업과 달라" }
            }
            let rosterIDs = Set(player.roster.map(\.id))
            if let setup, setup.parties.indices.contains(index) {
                guard rosterIDs == Set(setup.parties[index]) else {
                    return "파티가 시작 셋업과 달라"
                }
                if !chessmenByID.isEmpty {
                    // 합산 전에 범위를 봐야 Int.max 조작값이
                    // 검증 자체를 오버플로로 터뜨리지 않는다.
                    guard player.roster.allSatisfy({
                        (0...1000).contains($0.summonPoint)
                    }) else {
                        return "체스맨 정보가 깨졌어"
                    }
                    let total = player.roster.reduce(0) {
                        $0 + $1.summonPoint
                    }
                    guard total <= setup.budget else {
                        return "파티가 소환수치 제한을 넘었어"
                    }
                }
            }
            for (memberID, gauge) in player.memberGauges ?? [:] {
                // 게이지 상한은 어빌리티별 cap(30~74)이다.
                let cap = player.roster.first {
                    $0.id == memberID
                }?.ability?.gaugeCap ?? 50
                guard rosterIDs.contains(memberID),
                      (0...cap).contains(gauge) else {
                    return "게이지 정보가 깨졌어"
                }
            }
            var seenUnitIDs: Set<Int> = []
            for unit in player.units {
                guard (1...PartyRules.maxPartySize)
                        .contains(unit.members.count) else {
                    return "합류 상태가 깨졌어"
                }
                // 말 번호는 플레이어 안에서만 유일하면 된다.
                guard (0...1000).contains(unit.id),
                      seenUnitIDs.insert(unit.id).inserted else {
                    return "말 번호가 중복돼 있어"
                }
                guard graph.contains(unit.position),
                      !unit.history.isEmpty,
                      unit.history.count <= 10_000,
                      unit.history.allSatisfy({ graph.contains($0) }),
                      // 이력은 최근 128개만 남기므로(trimHistory)
                      // 첫 원소가 시작 칸이 아닐 수 있다. 긴 게임
                      // 정상 스냅샷을 거부하지 않게 마지막만 본다.
                      unit.history.last.map({
                          graph.sameCell($0, unit.position)
                      }) ?? false,
                      (0...3).contains(unit.jailedTurns),
                      (-1...1).contains(unit.nextRollBias)
                else { return "말 위치가 맵 범위를 벗어났어" }
                guard unit.effects.count <= 512 else {
                    return "지속 효과 정보가 깨졌어"
                }
                let unitMemberIDs = Set(unit.members.map(\.id))
                // 종류별 출처·크기·지속 사양 대조(48회차).
                guard GameEngine.timedEffectCountsAreValid(unit)
                else { return "지속 효과 정보가 깨졌어" }
                for effect in unit.effects {
                    guard GameEngine.timedEffectIsValid(
                        effect, unit: unit, graph: graph)
                    else { return "지속 효과 정보가 깨졌어" }
                }
                for (memberID, penalty)
                    in unit.permanentDicePenalty {
                    guard unitMemberIDs.contains(memberID),
                          (0...100).contains(penalty) else {
                        return "주사위 감소 정보가 깨졌어"
                    }
                }
                for member in unit.members {
                    guard member.id > 0, member.id <= 1000,
                          member.name.count <= 50,
                          member.obsID.count <= 20,
                          (0...12).contains(member.attackDice),
                          (0...12).contains(member.defenseDice),
                          (0...4).contains(member.moveDice),
                          (-10...30).contains(member.intellect),
                          (0...1000).contains(member.summonPoint),
                          (0...1000).contains(member.abilityID),
                          (0...10).contains(member.category)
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
            for card in player.cards {
                guard seenPoolIDs.contains(card.id),
                      engine.cardPool.first(where: {
                          $0.id == card.id
                      }) == card else {
                    return "카드풀에 없는 카드를 들고 있어"
                }
                if !validCardIDs.isEmpty {
                    guard validCardIDs.contains(card.id) else {
                        return "지금 dice.pak에 없는 카드가 들어 있어"
                    }
                }
            }
        }
        // 연출 이벤트의 말/칸 참조도 범위 안이어야 한다.
        for event in engine.events {
            guard let show = event.presentation else { continue }
            if let unitID = show.unitID {
                // 합류로 사라진 말의 옛 이벤트도 있을 수 있어
                // 존재가 아니라 범위만 본다.
                guard (0...1000).contains(unitID) else {
                    return "이벤트 연출 정보가 깨졌어"
                }
            }
            if let from = show.from, !graph.contains(from) {
                return "이벤트 연출 정보가 깨졌어"
            }
            if let to = show.to, !graph.contains(to) {
                return "이벤트 연출 정보가 깨졌어"
            }
        }
        guard GameEngine.mapAttributeIsValid(
            engine.mapAttribute, graph: graph) else {
            return "맵 속성 정보가 깨졌어"
        }
        if let placedKeepers {
            guard GameEngine.placedKeepersAreValid(
                engine.keepers, expected: placedKeepers)
            else { return "배치 몬스터 정보가 깨졌어" }
        }
        guard engine.keepers.count <= 10_000,
              engine.bombs.count <= 10_000 else {
            return "키퍼 정보가 깨졌어"
        }
        var keeperIDs: Set<Int> = []
        for keeper in engine.keepers {
            // 배치 몬스터는 objectID 필수, 소환 키퍼는 원본
            // 소환 표의 이름/방어/속성과 맞아야 한다.
            let summonOK: Bool = {
                if keeper.owner == -1 {
                    return keeper.objectID != nil
                }
                guard let objectID =
                        KeeperState.summonObjectIDs[keeper.name],
                      let attribute =
                        KeeperState.summonAttributeRaws[keeper.name]
                else { return false }
                let defenseOK: Bool
                switch keeper.name {
                case "마장기": defenseOK = keeper.defenseDice == 6
                case "해골 선장": defenseOK = keeper.defenseDice == 4
                case "고렘", "리치", "아지다하카":
                    defenseOK = keeper.defenseDice == 3
                case "좀비", "해골병사":
                    defenseOK = keeper.defenseDice == 2
                default: defenseOK = keeper.defenseDice == 1
                }
                return defenseOK
                    && (keeper.objectID == nil
                        || keeper.objectID == objectID)
                    && (keeper.attributeRaw == nil
                        || keeper.attributeRaw == attribute)
            }()
            guard keeper.id >= 0, keeper.id <= 1_000_000,
                  summonOK,
                  keeper.owner == -1
                    || players.indices.contains(keeper.owner),
                  graph.contains(keeper.position),
                  keeperIDs.insert(keeper.id).inserted,
                  (0...6).contains(keeper.defenseDice),
                  !keeper.name.isEmpty,
                  keeper.name.count <= 64,
                  (keeper.objectID.map { (0...10000).contains($0) }
                      ?? true),
                  (keeper.attributeRaw.map {
                      ChessmanAttribute(rawValue: $0) != nil
                  } ?? true) else {
                return "키퍼 정보가 깨졌어"
            }
        }
        var bombIDs: Set<Int> = []
        for bomb in engine.bombs {
            let justInstalledOK: Bool = {
                guard let by = bomb.justInstalledBy else {
                    return bomb.justInstalledUnitID == nil
                }
                guard by == bomb.owner,
                      let unitID = bomb.justInstalledUnitID,
                      players.indices.contains(by),
                      let unit = players[by].units.first(
                        where: { $0.id == unitID })
                else { return false }
                return graph.sameCell(unit.position, bomb.position)
            }()
            guard bomb.id >= 0, bomb.id <= 1_000_000,
                  justInstalledOK,
                  players.indices.contains(bomb.owner),
                  graph.contains(bomb.position),
                  bombIDs.insert(bomb.id).inserted else {
                return "왕폭탄 정보가 깨졌어"
            }
        }
        // 키퍼·왕폭탄 같은 칸 겹침 금지(50회차).
        var occupiedCells: Set<String> = []
        for keeper in engine.keepers {
            let node = graph.node(keeper.position)
            guard occupiedCells.insert(
                "\(node.x),\(node.y)").inserted
            else { return "키퍼/왕폭탄 정보가 깨졌어" }
        }
        for bomb in engine.bombs {
            let node = graph.node(bomb.position)
            guard occupiedCells.insert(
                "\(node.x),\(node.y)").inserted
            else { return "키퍼/왕폭탄 정보가 깨졌어" }
        }
        // 종료되지 않은 게임의 종료 칸 주차 금지(50회차).
        if case .finished = engine.phase {
        } else {
            for player in players {
                for unit in player.units
                where graph.node(unit.position).tile == .goal {
                    return "말 위치가 맵 범위를 벗어났어"
                }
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
                  unit == players[player].activeUnitIndex,
                  options.count == 2,
                  Set(options) == Set(graph.successors(
                    of: players[player].units[unit].position)),
                  (1...32).contains(remaining) else {
                return "분기 정보가 깨졌어"
            }
        case .awaitingJoin(let player, let prompt):
            guard players.indices.contains(player),
                  prompt.player == player,
                  prompt.activeUnitID != prompt.candidateUnitID,
                  let active = players[player].units.first(
                    where: { $0.id == prompt.activeUnitID }),
                  let candidate = players[player].units.first(
                    where: { $0.id == prompt.candidateUnitID }),
                  active.id == players[player].activeUnit.id,
                  graph.sameCell(active.position, candidate.position),
                  !graph.sameCell(active.position, graph.start),
                  active.members.count + candidate.members.count
                      <= PartyRules.maxPartySize,
                  prompt.activeNames == active.members.map(\.name),
                  prompt.candidateNames
                      == candidate.members.map(\.name),
                  (prompt.resultingNames.map {
                      Set($0) == Set(prompt.activeNames
                                     + prompt.candidateNames)
                          && $0.count == prompt.activeNames.count
                              + prompt.candidateNames.count
                  } ?? true) else {
                return "합류 정보가 깨졌어"
            }
        case .awaitingBattle(let player, let context):
            var sides: Set<Int> = [context.attacker]
            if let defender = context.defenderPlayer {
                sides.insert(defender)
            }
            guard players.indices.contains(player),
                  players.indices.contains(context.attacker),
                  player == context.decisionPlayer,
                  sides.contains(context.decisionPlayer),
                  context.attacker != context.defenderPlayer,
                  // 정상 전투 주사위는 발키리 포함 최대
                  // 6개다(46회차).
                  context.attackRolls.count <= 6,
                  context.defenseRolls.count <= 6,
                  context.attackRolls.allSatisfy({ (1...6).contains($0) }),
                  context.defenseRolls.allSatisfy({ (1...6).contains($0) }),
                  (0...100).contains(context.attackTotal),
                  (0...100).contains(context.defenseTotal),
                  (context.attackSupportTotal.map {
                      (0...40).contains($0)
                  } ?? true),
                  (context.defenseSupportTotal.map {
                      (0...40).contains($0)
                  } ?? true),
                  (0...6).contains(context.keeperDefenseDice),
                  (context.effectiveKeeperDefenseDice.map {
                      (0...6).contains($0)
                  } ?? true),
                  (context.attackerFixedDiceCount.map {
                      (0...6).contains($0)
                  } ?? true),
                  (context.defenderFixedDiceCount.map {
                      (0...6).contains($0)
                  } ?? true),
                  context.gaugeCharged != true
                    || context.pendingGaugeCharges == nil,
                  context.nullifiedBy == nil
                    || context.selfDestructBy == -2,
                  context.fixedDiceCancelled != true
                    || (context.attackerFixedDice == true
                        && context.defenderFixedDice == true)
            else { return "전투 정보가 깨졌어" }
            // 방어 측이 플레이어면 키퍼 필드가 비어야 하고,
            // 키퍼전이면 실제 키퍼와 일치해야 한다.
            if let defender = context.defenderPlayer {
                guard players.indices.contains(defender),
                      context.keeperID == nil,
                      let defenderUnitID = context.defenderUnitID,
                      let defenderUnit = players[defender].units
                        .first(where: { $0.id == defenderUnitID })
                else { return "전투 정보가 깨졌어" }
                let attackerUnit = players[context.attacker].units
                    .first(where: { $0.id == context.attackerUnitID })
                guard let attackerUnit,
                      graph.sameCell(attackerUnit.position,
                                     defenderUnit.position)
                else { return "전투 말 정보가 깨졌어" }
            } else {
                guard context.defenderUnitID == nil,
                      let keeperID = context.keeperID,
                      let keeper = engine.keepers.first(
                        where: { $0.id == keeperID }),
                      keeper.defenseDice == context.keeperDefenseDice,
                      keeper.name == context.keeperName,
                      context.keeperObjectID
                          == keeper.resolvedObjectID,
                      context.keeperAttributeRaw
                          == keeper.attributeRaw,
                      context.keeperOwner == keeper.owner,
                      context.effectiveKeeperDefenseDice
                          == engine.effectiveKeeperDefenseDice(
                              keeper),
                      let attackerUnit = players[context.attacker]
                        .units.first(where: {
                            $0.id == context.attackerUnitID
                        }),
                      graph.sameCell(attackerUnit.position,
                                     keeper.position)
                else { return "전투 키퍼 정보가 깨졌어" }
            }
            let attackerUnits = players[context.attacker].units
            guard attackerUnits.contains(
                    where: { $0.id == context.attackerUnitID }),
                  context.attackerUnitID
                      == players[context.attacker].activeUnit.id
            else { return "전투 말 정보가 깨졌어" }
            guard context.usedCardPlayers.isSubset(of: sides),
                  (context.submittedEffects?.keys.allSatisfy {
                      sides.contains($0)
                  } ?? true),
                  (context.submittedEffects?.values.allSatisfy {
                      $0.count <= 32
                  } ?? true),
                  (context.submittedCardIDs?.keys.allSatisfy {
                      sides.contains($0)
                  } ?? true),
                  (context.submittedCardIDs?.values.allSatisfy {
                      seenPoolIDs.contains($0)
                  } ?? true),
                  (context.appliedBattleCardIDs?.keys.allSatisfy {
                      sides.contains($0)
                  } ?? true),
                  (context.appliedBattleCardIDs?.values.allSatisfy {
                      seenPoolIDs.contains($0)
                  } ?? true),
                  (context.pendingGaugeCharges?.keys.allSatisfy {
                      sides.contains($0)
                  } ?? true),
                  (context.pendingGaugeCharges?.values.allSatisfy {
                      (0...60).contains($0)
                  } ?? true),
                  (context.selfDestructBy.map {
                      $0 == -2 || sides.contains($0)
                  } ?? true),
                  context.triggeredEffects.count <= 64,
                  context.triggeredEffects.allSatisfy({ marker in
                      if marker == "curseDestroyed-attack"
                          || marker == "curseDestroyed-defense" {
                          return true
                      }
                      let parts = marker.split(separator: "-")
                      guard parts.count == 2,
                            ["valkyrie", "duckFeet", "change",
                             "oddCurse", "evenCurse",
                             "selfDestruct", "reroll",
                             "wisdomRing"]
                                .contains(String(parts[0])),
                            let owner = Int(parts[1])
                      else { return false }
                      return sides.contains(owner)
                  })
            else { return "전투 카드 정보가 깨졌어" }
            // 제출/적용 카드 관계: 쓴 플레이어 기록 없이 공짜
            // 효과가 발동하거나 엉뚱한 카드가 반환되지 않게 한다.
            // 동점 재대결 뒤에는 used만 남고 제출/적용은 비므로
            // used가 상위집합인 것까지만 요구한다.
            let submittedEffects = context.submittedEffects ?? [:]
            let submittedCardIDs = context.submittedCardIDs ?? [:]
            let appliedCardIDs = context.appliedBattleCardIDs ?? [:]
            guard Set(submittedEffects.keys)
                    == Set(submittedCardIDs.keys),
                  Set(submittedEffects.keys)
                    .isDisjoint(with: appliedCardIDs.keys),
                  Set(submittedEffects.keys)
                    .union(appliedCardIDs.keys)
                    .isSubset(of: context.usedCardPlayers)
            else { return "전투 카드 정보가 깨졌어" }
            for (owner, rawEffect) in submittedEffects {
                guard let effect = CardKind.Effect(
                        rawValue: rawEffect),
                      [.wisdomRing, .duckFeet, .change,
                       .oddCurse, .evenCurse].contains(effect),
                      let cardID = submittedCardIDs[owner],
                      engine.cardPool.first(where: {
                          $0.id == cardID
                      })?.effect == effect
                else { return "전투 카드 정보가 깨졌어" }
            }
            for (owner, cardID) in appliedCardIDs {
                guard let effect = engine.cardPool.first(where: {
                        $0.id == cardID
                      })?.effect,
                      effect == .valkyrie
                        || effect == .selfDestruct,
                      effect != .valkyrie
                        || (owner == context.attacker
                            ? context.attackerValkyrie
                            : context.defenderValkyrie),
                      effect != .selfDestruct
                        || context.selfDestructBy == owner
                else { return "전투 카드 정보가 깨졌어" }
            }
            // 발키리·자폭 플래그 출처 검사(50회차).
            func appliedEffect(_ owner: Int)
                -> CardKind.Effect? {
                appliedCardIDs[owner].flatMap { cardID in
                    engine.cardPool.first {
                        $0.id == cardID
                    }?.effect
                }
            }
            if context.attackerValkyrie {
                guard appliedEffect(context.attacker)
                        == .valkyrie
                    || context.triggeredEffects.contains(
                        "valkyrie-\(context.attacker)")
                else { return "전투 정보가 깨졌어" }
            }
            if context.defenderValkyrie {
                guard let defender = context.defenderPlayer,
                      appliedEffect(defender) == .valkyrie
                        || context.triggeredEffects.contains(
                            "valkyrie-\(defender)")
                else { return "전투 정보가 깨졌어" }
            }
            if let by = context.selfDestructBy, by >= 0 {
                guard appliedEffect(by) == .selfDestruct
                    || context.triggeredEffects.contains(
                        "selfDestruct-\(by)")
                else { return "전투 정보가 깨졌어" }
            }
            // 단계별 총합 관계. 굴리기 전에는 시작(0=0)이나
            // 동점 재대결이라 양쪽 총합이 같고, 굴린 뒤(response)
            // 에는 제출 효과가 아직 적용 전이라 주사위+보정+지원과
            // 정확히 같아야 한다.
            if context.stage == .preRoll {
                guard context.attackTotal == context.defenseTotal
                else { return "전투 정보가 깨졌어" }
            } else {
                // 지원 합계 재계산(키퍼전 방어 지원은 0)과
                // 게이지 예정량 총합 절반 대조.
                if let attackUnit = players[context.attacker]
                    .units.first(where: {
                        $0.id == context.attackerUnitID
                    }) {
                    var support = attackUnit.intellectSupport(
                            attacking: true,
                            mapAttribute: engine.mapAttribute)
                        + attackUnit.wisdomRingBonus(
                            attacking: true)
                    if attackUnit.members.count == 1 {
                        support = min(
                            support,
                            max(0, 9
                                - attackUnit.members[0].intellect))
                    }
                    guard context.attackSupportTotal
                            .map({ $0 == support }) ?? true
                    else { return "전투 정보가 깨졌어" }
                }
                if let defender = context.defenderPlayer,
                   let defenderUnitID = context.defenderUnitID,
                   let defenseUnit = players[defender].units
                    .first(where: { $0.id == defenderUnitID }) {
                    var support = defenseUnit.intellectSupport(
                            attacking: false,
                            mapAttribute: engine.mapAttribute)
                        + defenseUnit.wisdomRingBonus(
                            attacking: false)
                    if defenseUnit.members.count == 1 {
                        support = min(
                            support,
                            max(0, 9
                                - defenseUnit.members[0]
                                    .intellect))
                    }
                    guard context.defenseSupportTotal
                            .map({ $0 == support }) ?? true
                    else { return "전투 정보가 깨졌어" }
                } else {
                    guard (context.defenseSupportTotal ?? 0) == 0
                    else { return "전투 정보가 깨졌어" }
                }
                if context.gaugePendingLocked != true,
                   let pending = context.pendingGaugeCharges {
                    guard pending[context.attacker]
                            == max(0, context.attackTotal / 2),
                          context.defenderPlayer.map({
                              pending[$0]
                                == max(0,
                                       context.defenseTotal / 2)
                          }) ?? (pending.count == 1)
                    else { return "전투 정보가 깨졌어" }
                }
                guard let attackUnit = players[context.attacker]
                        .units.first(where: {
                            $0.id == context.attackerUnitID
                        })
                else { return "전투 말 정보가 깨졌어" }
                let attackMain = max(0,
                    context.attackRolls.reduce(0, +)
                    + GameEngine.attributeBonus(
                        member: attackUnit.members[0], role: .sword,
                        mapAttribute: engine.mapAttribute)
                    + attackUnit.effectMagnitude(.attackFinal))
                guard context.attackTotal == attackMain
                        + (context.attackSupportTotal ?? 0)
                else { return "전투 정보가 깨졌어" }
                if let defender = context.defenderPlayer,
                   let defenderUnitID = context.defenderUnitID,
                   let defenseUnit = players[defender].units
                    .first(where: { $0.id == defenderUnitID }) {
                    let participant = defenseUnit.members.count > 1
                        ? defenseUnit.members[1]
                        : defenseUnit.members[0]
                    let defenseMain = max(0,
                        context.defenseRolls.reduce(0, +)
                        + GameEngine.attributeBonus(
                            member: participant, role: .wand,
                            mapAttribute: engine.mapAttribute)
                        + defenseUnit.effectMagnitude(.defenseFinal))
                    guard context.defenseTotal == defenseMain
                            + (context.defenseSupportTotal ?? 0)
                    else { return "전투 정보가 깨졌어" }
                } else {
                    var keeperBonus = 0
                    if let raw = context.keeperAttributeRaw,
                       let keeperAttribute =
                        ChessmanAttribute(rawValue: raw),
                       keeperAttribute == .wand {
                        if engine.mapAttribute == .wand {
                            keeperBonus = 2
                        } else if engine.mapAttribute == .disk {
                            keeperBonus = -2
                        }
                    }
                    guard context.defenseTotal == max(0,
                            context.defenseRolls.reduce(0, +)
                                + keeperBonus)
                            + (context.defenseSupportTotal ?? 0)
                    else { return "전투 정보가 깨졌어" }
                }
            }
        case .finished(let winner):
            guard players.indices.contains(winner),
                  players[winner].units.contains(where: {
                      graph.node($0.position).tile == .goal
                  }) else {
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
            guard (0...32).contains(resume) else {
                return "전투 재개 정보가 깨졌어"
            }
        }
        // 일시 상태 플래그는 현재 단계와 맞아야 한다. 단계와
        // 어긋난 플래그는 다음 이동/분기/합류에서 게이지 충전이나
        // 텔레포트 처리를 바꿀 수 있다.
        func boolValue(_ key: String) -> Bool? {
            (root[key] as? NSNumber)?.boolValue
        }
        let isBattlePhase: Bool = {
            if case .awaitingBattle = engine.phase { return true }
            return false
        }()
        let isBranchPhase: Bool = {
            if case .awaitingBranch = engine.phase { return true }
            return false
        }()
        let isJoinPhase: Bool = {
            if case .awaitingJoin = engine.phase { return true }
            return false
        }()
        let isRollPhase: Bool = {
            if case .awaitingRoll = engine.phase { return true }
            return false
        }()
        if let chain = intValue("landChainCount") {
            guard (0...32).contains(chain),
                  !isRollPhase || chain == 0
            else { return "진행 정보가 깨졌어" }
        }
        if boolValue("branchTeleport") == true {
            guard isBranchPhase,
                  boolValue("branchChargesGauge") == false
            else { return "진행 정보가 깨졌어" }
        }
        if isBranchPhase {
            guard boolValue("branchChargesGauge") != nil
            else { return "진행 정보가 깨졌어" }
        }
        if boolValue("pendingStepGaugeCharge") == true {
            guard isJoinPhase else { return "진행 정보가 깨졌어" }
        }
        if isBattlePhase {
            // 전투 재개 게이지 충전 여부는 후속 처리 첫 항목이
            // 이동일 때 그 chargesGauge와 같고, 아니면 없어야 한다.
            let first = (root["battleContinuation"]
                as? [[String: Any]])?.first
            if let first, first["kind"] as? String == "movement" {
                let charges = (first["chargesGauge"] as? NSNumber)?
                    .boolValue ?? true
                guard boolValue("battleResumeChargesGauge") == charges
                else { return "진행 정보가 깨졌어" }
            } else {
                guard boolValue("battleResumeChargesGauge") == nil
                else { return "진행 정보가 깨졌어" }
            }
        }
        if let warp = intValue("consecutiveWarpCount") {
            guard (0...16).contains(warp),
                  !isRollPhase || warp == 0 else {
                return "워프 정보가 깨졌어"
            }
        }
        if let turns = intValue("armageddonTurnsLeft") {
            guard (0...3).contains(turns) else {
                return "아마게돈 정보가 깨졌어"
            }
            if turns > 0 {
                guard let user = intValue("armageddonUser"),
                      (0..<playerCount).contains(user) else {
                    return "아마게돈 정보가 깨졌어"
                }
            }
        }
        if let skips = root["skipEncounterKeys"] as? [Any] {
            guard skips.count <= 64 else {
                return "조우 정보가 깨졌어"
            }
            for item in skips {
                guard let skip = item as? String else {
                    return "조우 정보가 깨졌어"
                }
                let parts = skip.split(separator: ":").map(String.init)
                let valid: Bool
                if parts.count == 3, parts[0] == "keeper",
                   let id = Int(parts[1]),
                   let attacker = Int(parts[2]),
                   engine.players.indices.contains(attacker) {
                    valid = engine.keepers.contains { $0.id == id }
                } else if parts.count == 4, parts[0] == "unit",
                          let player = Int(parts[1]),
                          let unitID = Int(parts[2]),
                          let attacker = Int(parts[3]),
                          engine.players.indices.contains(player),
                          engine.players.indices.contains(attacker) {
                    valid = engine.players[player].units.contains {
                        $0.id == unitID
                    }
                } else {
                    valid = false
                }
                guard valid else { return "조우 정보가 깨졌어" }
            }
        }
        if let skip = root["skipEncounterKey"] as? String {
            let parts = skip.split(separator: ":").map(String.init)
            let valid: Bool
            if parts.count == 2, parts[0] == "keeper",
               let id = Int(parts[1]) {
                valid = engine.keepers.contains { $0.id == id }
            } else if parts.count == 3, parts[0] == "unit",
                      let player = Int(parts[1]),
                      let unitID = Int(parts[2]),
                      engine.players.indices.contains(player) {
                valid = engine.players[player].units.contains {
                    $0.id == unitID
                }
            } else {
                valid = false
            }
            guard valid else { return "조우 정보가 깨졌어" }
        }
        if let declined = root["declinedJoins"] as? [Any] {
            guard declined.count <= 64 else {
                return "합류 거절 정보가 깨졌어"
            }
            for item in declined {
                guard let text = item as? String, text.count <= 32
                else { return "합류 거절 정보가 깨졌어" }
                let parts = text.split(separator: ":")
                    .compactMap { Int($0) }
                guard parts.count == 3,
                      (0..<playerCount).contains(parts[0]),
                      parts[1] != parts[2],
                      engine.players[parts[0]].units.contains(
                        where: { $0.id == parts[1] }),
                      engine.players[parts[0]].units.contains(
                        where: { $0.id == parts[2] }) else {
                    return "합류 거절 정보가 깨졌어"
                }
            }
        }
        var budget = 10_000
        func checkContinuations(_ value: Any?, depth: Int) -> Bool {
            guard depth <= 64 else { return false }
            guard let items = value as? [[String: Any]] else {
                return value == nil
            }
            guard items.count <= 1000 else { return false }
            for item in items {
                budget -= 1
                guard budget >= 0,
                      let kind = item["kind"] as? String,
                      ["movement", "teleportMovement", "encounter",
                       "afterWarp", "afterLandMerge", "battleAndEnd",
                       "retreat", "endTurn"].contains(kind),
                      let player = (item["player"] as? NSNumber)?
                        .intValue,
                      (0..<playerCount).contains(player)
                else { return false }
                // 종류별 정상 칸수 상한. 음수는 허용하지 않는다.
                let steps = (item["remainingSteps"] as? NSNumber)?
                    .intValue
                switch kind {
                case "movement":
                    guard let steps, (0...32).contains(steps)
                    else { return false }
                case "teleportMovement":
                    guard let steps, (0...15).contains(steps)
                    else { return false }
                case "retreat":
                    guard let steps, (0...100).contains(steps)
                    else { return false }
                default:
                    break
                }
                if let rest = item["rest"],
                   !checkContinuations(rest, depth: depth + 1) {
                    return false
                }
            }
            return true
        }
        guard checkContinuations(root["pendingContinuation"], depth: 0),
              checkContinuations(root["battleContinuation"], depth: 0),
              checkContinuations(
                root["battleLoserContinuation"], depth: 0)
        else { return "후속 처리 정보가 깨졌어" }
        // 후속 처리 스택은 해당 단계에서만 살아 있어야 한다.
        func continuationItems(_ key: String) -> [[String: Any]] {
            root[key] as? [[String: Any]] ?? []
        }
        let pending = continuationItems("pendingContinuation")
        if !pending.isEmpty {
            let firstPlayer = (pending[0]["player"] as? NSNumber)?
                .intValue
            guard case .awaitingJoin(let joinPlayer, _) =
                    engine.phase,
                  firstPlayer == joinPlayer
            else { return "후속 처리 정보가 깨졌어" }
        }
        if isJoinPhase, pending.isEmpty {
            return "후속 처리 정보가 깨졌어"
        }
        if isBattlePhase,
           continuationItems("battleContinuation").isEmpty,
           root["battleLoserContinuation"] == nil {
            return "후속 처리 정보가 깨졌어"
        }
        if !continuationItems("battleContinuation").isEmpty {
            guard isBattlePhase
            else { return "후속 처리 정보가 깨졌어" }
        }
        if root["battleLoserContinuation"] != nil {
            guard isBattlePhase
            else { return "후속 처리 정보가 깨졌어" }
        }
        // 전투 재개 칸수는 후속 처리 첫 이동 칸수와 같거나
        // 없어야 한다(50회차).
        let resume = intValue("battleResumeMovement")
        if isBattlePhase {
            let first = continuationItems(
                "battleContinuation").first
            let expected: Int? = {
                guard let first,
                      first["kind"] as? String == "movement"
                else { return nil }
                return (first["remainingSteps"] as? NSNumber)?
                    .intValue
            }()
            guard resume == expected
            else { return "전투 재개 정보가 깨졌어" }
        } else {
            guard resume == nil
            else { return "전투 재개 정보가 깨졌어" }
        }
        return nil
    }
}

// 재입장용 게스트 패스워드는 UserDefaults 평문이 아니라
// 키체인에 방 ID별로 둔다. 키체인을 못 쓰면 저장 없이
// 재입장 때 다시 입력받는 쪽으로 떨어진다.
enum RoomPasswordKeychain {
    private static let service = "4leaf.room.rejoin"

    static func save(_ password: String, roomID: String) {
        delete(roomID: roomID)
        guard !password.isEmpty, !roomID.isEmpty,
              let data = password.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: roomID,
            kSecValueData as String: data,
            kSecAttrAccessible as String:
                kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load(roomID: String) -> String {
        guard !roomID.isEmpty else { return "" }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: roomID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary,
                                  &item) == errSecSuccess,
              let data = item as? Data,
              let password = String(data: data, encoding: .utf8)
        else { return "" }
        return password
    }

    static func delete(roomID: String) {
        guard !roomID.isEmpty else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: roomID,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - 방 세션

@MainActor
final class RoomSession: NSObject, ObservableObject {
    // Bonjour 서비스 타입은 첫 글자가 문자여야 한다. 숫자로
    // 시작하는 "4leaf-room"은 광고·탐색이 시작 단계에서
    // 실패해(didNotStart) 방이 서로 안 보였다.
    static let serviceType = "fourleaf-room"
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
        // 광고 갱신으로 항목이 교체돼도 행 식별자가
        // 바뀌지 않게 roomID 기준 안정 식별자를 쓴다
        // (51회차).
        var id: String {
            roomID.isEmpty
                ? "peer:\(peer.displayName):\(roomNumber)"
                : "room:\(roomID)"
        }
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
        var protocolVersion: Int = 1
        var name: String { peer.displayName }
        var displayTitle: String {
            title.isEmpty ? "\(name)의 방" : title
        }
        var isJoinable: Bool {
            protocolVersion == RoomEnvelope.currentVersion
                && !inGame && joinedHumanCount < humanCount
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
    // -72008(필수 설정/로컬 네트워크 권한) 실패 시 설정 열기·다시 시도 표시.
    @Published var localNetworkError = false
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
    // 방을 떠나면 지운다. 전파하지 않고, 재입장 복원용으로는
    // 키체인에만 둔다(UserDefaults 평문 금지).
    private var guestPassword: String = ""
    // 스냅샷 요청자 큐. 요청이 여러 개 쌓여도 요청한
    // 슬롯마다 하나씩 보내게 한다.
    private var pendingSnapshotSlots: [Int] = []
    private var validMapIDs: Set<Int> = []
    private var mapCategories: [Int: Int] = [:]
    private var expectedGraph: RouteGraph?
    // 초대 때 예약한 토큰 해시(슬롯별). hello 토큰과 대조한다.
    private var reservedTokenHashes: [Int: String] = [:]
    // 패스워드를 hello로 확인해야 하는 슬롯(신버전 초대).
    private var unverifiedSlots: Set<Int> = []
    private var lastSenderSeqBySlot: [Int: Int] = [:]
    private var lastHeardBySlot: [Int: Date] = [:]
    private var inboundWindow: [MCPeerID: (start: Date, count: Int)] = [:]
    private var lastSnapshotRequestAt: Date?
    private var sceneActive = true
    private var validChessmanIDs: Set<Int> = []
    private var chessmenByID: [Int: Chessman] = [:]
    private var validCardIDs: Set<Int> = []
    private var expectedCardPoolIDs: [Int] = []
    // 맵 ID -> 내 dice.pak 그래프. 스냅샷 그래프 대조용
    // (46회차). 맵이 로비에서 바뀌어도 그때그때 조회한다.
    private var graphProvider: (@MainActor (Int) -> RouteGraph?)?
    // 맵 ID -> 내 dice.pak 원본 DMO 배치 몬스터(48회차).
    private var placedKeepersProvider:
        (@MainActor (Int) -> [KeeperState]?)?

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
    // 거절한 중요 메시지. 더 큰 senderSeq가 먼저 수락돼도
    // 재전송을 순서 역전으로 버리지 않고 다시 처리하기 위함이다.
    private var rejectedMessageIDs: [String] = []
    private var rejectedMessageIDSet: Set<String> = []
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

    // 상대(게스트) 전원이 들어와 준비했는지. 방장은 START를
    // 누르는 것 자체가 준비라, START 점등에는 방장 READY를
    // 요구하지 않는다.
    var allGuestsReady: Bool {
        (1..<humanCapacity).allSatisfy { slot in
            let fingerprintOK = localFingerprint.isEmpty
                || guestFingerprints[slot] == localFingerprint
            return fingerprintOK && (guestStates[slot].map {
                $0.connected && $0.ready
                    && partyIsValid($0.partyIDs)
            } ?? false)
        }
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
    // mapCategories/expectedGraph를 넘기면 설정 맵 분류와
    // 스냅샷 맵 그래프 일치까지 검사한다(연동 지점).
    func prepare(deviceName: String, fingerprint: String,
                 validMapIDs: Set<Int> = [],
                 validChessmanIDs: Set<Int> = [],
                 chessmenByID: [Int: Chessman] = [:],
                 validCardIDs: Set<Int> = [],
                 avatarIndex: Int? = nil,
                 mapCategories: [Int: Int] = [:],
                 expectedGraph: RouteGraph? = nil,
                 expectedCardPoolIDs: [Int] = [],
                 graphProvider: (@MainActor (Int) -> RouteGraph?)? = nil,
                 placedKeepersProvider:
                    (@MainActor (Int) -> [KeeperState]?)? = nil) {
        let name = RoomLimits.cleanedName(deviceName)
        // 기기 모델명(iPhone/iPad)은 양쪽이 겹치므로, 이름을
        // 안 정했으면 토큰 앞자리로 구분되는 기본 이름을 쓴다.
        self.deviceName = name.isEmpty
            ? "플레이어 \(playerToken.prefix(4))" : name
        if !self.deviceName.isEmpty {
            UserDefaults.standard.set(
                self.deviceName, forKey: "4leaf.room.deviceName")
        }
        localFingerprint = RoomLimits.cleaned(
            fingerprint, maxLength: 128)
        self.validMapIDs = validMapIDs
        self.mapCategories = mapCategories
        if let expectedGraph { self.expectedGraph = expectedGraph }
        self.validChessmanIDs = validChessmanIDs
        self.chessmenByID = chessmenByID
        self.validCardIDs = validCardIDs
        if !expectedCardPoolIDs.isEmpty {
            self.expectedCardPoolIDs = expectedCardPoolIDs
        }
        if let graphProvider { self.graphProvider = graphProvider }
        if let placedKeepersProvider {
            self.placedKeepersProvider = placedKeepersProvider
        }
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
            "app": "4LEAF",
            "ver": String(RoomEnvelope.currentVersion),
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

    // 라그나로크 배틀 오프라인(RBOFFios)과 같은
    // MultipeerConnectivity 방식이다. -72008은
    // NSNetServicesMissingRequiredConfigurationError로,
    // Info.plist 선언이 없거나 로컬 네트워크 권한이
    // 꺼져 있을 때 난다. 선언은 빌드에서 검증하고,
    // 권한이 꺼진 경우 설정으로 보내고 다시 시도한다.
    func retryRoomNetwork() {
        localNetworkError = false
        if isHost {
            guard session != nil else { startHosting(); return }
            startAdvertiser()
            connection = .waiting
            statusMessage = "방번호 \(roomNumber). 상대가 들어오길 기다리는 중이야. 같은 와이파이에 붙어 있어야 해."
        } else if role == .guest {
            startBrowsing()
        }
        GameLogStore.record("방 네트워크 다시 시도: 역할 \(role)")
    }

    private func logBonjourConfig() {
        let services = Bundle.main.object(
            forInfoDictionaryKey: "NSBonjourServices") as? [String] ?? []
        GameLogStore.record(
            "Bonjour 선언: \(services.joined(separator: ",")) 서비스 \(Self.serviceType)")
    }

    func startHosting() {
        if settings.visibility == .private, hostPassword.isEmpty {
            statusMessage = "비공개 방은 패스워드를 입력해줘."
            return
        }
        stopAll()
        localNetworkError = false
        clearPersistedRejoin()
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
        _ = makeSession()
        logBonjourConfig()
        startAdvertiser()
        GameLogStore.record(
            "방 만들기 시작: 서비스 \(Self.serviceType) 방번호 \(roomNumber)")
        connection = .waiting
        rebuildParticipants()
        statusMessage = "방번호 \(roomNumber). 상대가 들어오길 기다리는 중이야. 같은 와이파이에 붙어 있어야 해."
    }

    func startBrowsing() {
        let rejoining = inGame && setup != nil
        stopAll()
        localNetworkError = false
        role = .guest
        if !rejoining {
            assignedSlot = 1
            guestStates = [:]
        }
        _ = makeSession()
        guard let peerID else { return }
        let browser = MCNearbyServiceBrowser(
            peer: peerID, serviceType: Self.serviceType)
        browser.delegate = self
        self.browser = browser
        logBonjourConfig()
        browser.startBrowsingForPeers()
        GameLogStore.record(
            "방 찾기 시작: 서비스 \(Self.serviceType)")
        connection = .browsing
        statusMessage = "방을 찾는 중이야. 상대 기기에서 방을 먼저 만들어줘."
    }

    func join(_ host: FoundHost, password: String = "") {
        guard let session, let browser else { return }
        guard !isConnected, connection != .connecting else {
            statusMessage = "이미 방에 연결 중이야."
            return
        }
        if host.protocolVersion != RoomEnvelope.currentVersion {
            statusMessage = "상대 앱 버전이 달라. 같은 빌드로 맞춰줘."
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
        // 초대 컨텍스트는 암호화 세션 전이라 토큰 원문과
        // 패스워드를 싣지 않는다. 해시로 예약하고 hello로 확인한다.
        let context = RoomJoinContext(
            tokenHash: RoomLimits.tokenHash(playerToken),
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
        hostPassword = ""
        clearPersistedRejoin()
        pendingSnapshotSlots = []
        reservedTokenHashes = [:]
        unverifiedSlots = []
        lastSenderSeqBySlot = [:]
        lastHeardBySlot = [:]
        inboundWindow = [:]
        lastSnapshotRequestAt = nil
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
        rejectedMessageIDs = []
        rejectedMessageIDSet = []
        lastHeardAt = nil
        lastHeardBySlot = [:]
        inboundWindow = [:]
    }

    // MARK: 재입장 복원 / 장면 상태

    // 게스트가 앱 재시작 뒤에도 시작된 방에 다시 들어갈 수 있게
    // 셋업/방 ID/슬롯만 기기에 남긴다. 방을 떠나면 지운다.
    private func persistRejoin() {
        guard !isHost, let setup, !roomID.isEmpty else { return }
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(setup) {
            defaults.set(data, forKey: "4leaf.room.rejoinSetup")
        }
        defaults.set(roomID, forKey: "4leaf.room.rejoinRoomID")
        defaults.set(assignedSlot, forKey: "4leaf.room.rejoinSlot")
        // 패스워드는 키체인에만. 구버전 평문 키는 지운다.
        defaults.removeObject(forKey: "4leaf.room.rejoinPassword")
        RoomPasswordKeychain.save(guestPassword, roomID: roomID)
    }

    private func clearPersistedRejoin() {
        let defaults = UserDefaults.standard
        if let savedRoomID = defaults.string(
            forKey: "4leaf.room.rejoinRoomID") {
            RoomPasswordKeychain.delete(roomID: savedRoomID)
        }
        RoomPasswordKeychain.delete(roomID: roomID)
        defaults.removeObject(forKey: "4leaf.room.rejoinSetup")
        defaults.removeObject(forKey: "4leaf.room.rejoinRoomID")
        defaults.removeObject(forKey: "4leaf.room.rejoinSlot")
        defaults.removeObject(forKey: "4leaf.room.rejoinPassword")
    }

    // 로비 진입 때 호출한다. 복원되면 true를 돌려 화면이 보드로
    // 이동하고 탐색을 재개하게 한다.
    @discardableResult
    func restoreRejoinIfNeeded() -> Bool {
        guard role == .none, !inGame else { return false }
        let defaults = UserDefaults.standard
        guard let data = defaults.data(
                forKey: "4leaf.room.rejoinSetup"),
              let saved = try? JSONDecoder().decode(
                RoomGameSetup.self, from: data),
              saved.validationError(
                validMapIDs: validMapIDs,
                chessmenByID: chessmenByID) == nil,
              let savedRoomID = defaults.string(
                forKey: "4leaf.room.rejoinRoomID"),
              !savedRoomID.isEmpty else { return false }
        let slot = defaults.integer(forKey: "4leaf.room.rejoinSlot")
        guard (1..<saved.humanCount).contains(slot) else {
            clearPersistedRejoin()
            return false
        }
        setup = saved
        roomID = savedRoomID
        roomNumber = saved.roomNumber
        assignedSlot = slot
        defaults.removeObject(forKey: "4leaf.room.rejoinPassword")
        guestPassword = RoomPasswordKeychain.load(
            roomID: savedRoomID)
        settings.humanCount = saved.humanCount
        settings.playerCount = saved.parties.count
        settings.mapID = saved.mapID
        settings.budget = saved.budget
        settings.style = saved.style
        settings.teamAssignments = saved.teamAssignments
        settings.title = saved.title
        inGame = true
        wasDisconnectedInGame = true
        statusMessage = "이전 방 대전으로 돌아가는 중이야."
        rebuildParticipants()
        return true
    }

    func resumeRejoinBrowsing() {
        guard inGame, setup != nil, !isConnected else { return }
        role = .guest
        wasDisconnectedInGame = true
        if session == nil { _ = makeSession() }
        if browser == nil, let peerID {
            let browser = MCNearbyServiceBrowser(
                peer: peerID, serviceType: Self.serviceType)
            browser.delegate = self
            self.browser = browser
            browser.startBrowsingForPeers()
        }
        connection = .disconnected
    }

    // 백그라운드 복귀 때 하트비트 stale 오탐을 막는다.
    // 보드 화면도 scenePhase에서 이걸 호출하면 된다(연동 지점).
    func handleScenePhase(active: Bool) {
        sceneActive = active
        if active {
            lastHeardAt = Date()
            for slot in lastHeardBySlot.keys {
                lastHeardBySlot[slot] = Date()
            }
            heartbeatStale = false
        }
    }

    // MARK: 로비 상태 전파

    func updateSettings(_ newSettings: RoomSettings) {
        guard isHost else { return }
        var clean = newSettings.sanitized
        clean.roomID = roomID
        clean.roomNumber = roomNumber
        clean.hasPassword = !hostPassword.isEmpty
        // 초대만 받고 연결되지 않은 채 만료된 게스트가 인원
        // 축소를 막지 않게 먼저 정리한다.
        pruneExpiredReservations()
        // 이미 들어온 사람을 설정 변경으로 내쫓지 않는다.
        // 연결된 가장 큰 슬롯보다 인원을 줄일 수도 없다.
        let maxConnectedSlot = peersBySlot.keys.max() ?? 0
        let maxKnownSlot = knownGuestSlots.values.max() ?? 0
        if clean.humanCount < connectedHumanCount
            || clean.playerCount < connectedHumanCount
            || clean.humanCount <= maxConnectedSlot
            || clean.humanCount <= maxKnownSlot {
            statusMessage = "이미 들어온 사람보다 인원을 줄일 수 없어."
            return
        }
        if clean.visibility == .private, hostPassword.isEmpty {
            statusMessage = "비공개 방은 패스워드를 입력해줘."
            return
        }
        // 맵 미선택(mapID 0)이라고 팀 검증 등을 건너뛰지 않는다.
        if let error = clean.validationError(
            validMapIDs: validMapIDs,
            mapCategories: mapCategories) {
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
        let message = RoomMessage.chat(
            text: trimmed, channel: channel,
            senderSlot: localPlayerIndex, senderName: deviceName,
            team: myTeam)
        let sent: Bool
        if channel == .alliance, isHost {
            // 호스트는 같은 팀 게스트에게만 직접 보낸다.
            let targets = peersBySlot.keys.filter {
                team(ofSlot: $0) == myTeam
            }
            if targets.isEmpty {
                statusMessage = "같은 팀 상대가 연결돼 있지 않아."
                return false
            }
            sent = send(message, toSlots: Set(targets))
        } else {
            sent = send(message)
        }
        // 전송에 실패하면 보낸 것처럼 남기지 않는다.
        if sent { appendChat(entry) }
        return sent
    }

    func team(ofSlot slot: Int) -> Int {
        let teams = setup?.teamAssignments ?? settings.teamAssignments
        return teams.indices.contains(slot) ? teams[slot] : -1
    }

    private func appendChat(_ line: String) {
        appendChat(RoomChatEntry(text: line))
    }

    private func appendChat(_ entry: RoomChatEntry) {
        // 진단 로그에는 채팅 원문/이름을 남기지 않는다.
        GameLogStore.record(
            "채팅 수신: 채널=\(entry.channel.rawValue) "
                + "슬롯=\(entry.senderSlot) 길이=\(entry.text.count)")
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
              setup.humanCount == settings.humanCount,
              setup.style == settings.style,
              setup.teamAssignments == settings.teamAssignments else {
            statusMessage = "시작할 수 없어. 방 설정과 달라."
            return false
        }
        if inGame {
            statusMessage = "이미 시작한 게임이야."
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
        // 시작 전 큐에 쌓인 게임 메시지는 버린다.
        inboundQueue = []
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
        guard lastAppliedSeq < RoomLimits.maxSeq else {
            statusMessage = "행동 순서 번호가 상한에 닿았어."
            return
        }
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
        // 검증 실패/불일치가 반복돼도 요청 폭풍이 되지 않게
        // 최소 간격을 둔다. 요청 자체는 ack 재전송으로 보장된다.
        if let last = lastSnapshotRequestAt,
           Date().timeIntervalSince(last) < 2 {
            return
        }
        lastSnapshotRequestAt = Date()
        send(.snapshotRequest)
    }

    // 스냅샷 요청을 큐에 넣는다(호스트 전용).
    private func enqueueSnapshotRequest(slot: Int) {
        // 같은 슬롯 요청은 하나로 합친다. 큐가 어긋나 다른
        // 요청자에게 스냅샷이 가지 않게 한다.
        if !pendingSnapshotSlots.contains(slot) {
            pendingSnapshotSlots.append(slot)
            enqueue(.snapshotRequest)
        }
        lastSnapshotRequestSlot = slot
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
    func sendSnapshot(
        engine: GameEngine, toSlot slot: Int?,
        zeroLastHorizontalIsLeft: [String: Bool]? = nil) {
        // 큰 스냅샷은 로그를 줄인 사본으로 보낸다. 체크섬은
        // 로그를 빼고 계산하므로 이후 행동과도 어긋나지 않는다.
        // 그래도 크면 전송 단계에서 압축한다.
        var snapshotEngine = engine
        if let data = try? JSONEncoder().encode(engine),
           data.count > 1_500_000,
           let stripped = Self.engineStrippingLogs(engine) {
            snapshotEngine = stripped
        }
        guard let checksum = RoomSyncChecksum.compute(
            engine: snapshotEngine) else {
            statusMessage = "스냅샷을 만들지 못했어. 상태가 깨졌을 수 있어."
            return
        }
        let message = RoomMessage.snapshot(
            seq: lastAppliedSeq, engine: snapshotEngine,
            checksum: checksum,
            zeroLastHorizontalIsLeft: zeroLastHorizontalIsLeft)
        if let slot {
            pendingSnapshotSlots.removeAll { $0 == slot }
            send(message, toSlots: [slot])
        } else {
            pendingSnapshotSlots = []
            send(message)
        }
    }

    private static func engineStrippingLogs(
        _ engine: GameEngine) -> GameEngine? {
        guard var root = RoomSyncChecksum.encodedRoot(engine) else {
            return nil
        }
        root["events"] = [Any]()
        root["actionLog"] = [Any]()
        guard let data = try? JSONSerialization.data(
                withJSONObject: root),
              let stripped = try? JSONDecoder().decode(
                GameEngine.self, from: data) else { return nil }
        return stripped
    }

    func takeInbound() -> [RoomMessage] {
        let messages = inboundQueue
        inboundQueue = []
        return messages
    }

    private func enqueue(_ message: RoomMessage) {
        if inboundQueue.count >= RoomLimits.maxInboundQueue {
            // 큐가 넘치면 가장 오래된 행동부터 버리고 스냅샷으로
            // 복구한다. 무제한으로 쌓지 않는다.
            inboundQueue.removeFirst(
                inboundQueue.count - RoomLimits.maxInboundQueue + 1)
            statusMessage = "메시지가 밀려 스냅샷으로 다시 맞출게."
            if !isHost, inGame { requestSnapshot() }
        }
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

    // ack 대기 큐 상한. 스냅샷/스냅샷 요청은 최신 것만 남기고,
    // 그래도 넘치면 가장 오래된 행동 적용부터 버린다(재연결 때
    // 스냅샷으로 복구한다). 시작 메시지는 버리지 않는다.
    private func storePending(_ pending: PendingSend) {
        let message = pending.envelope.message
        if case .snapshot = message {
            pendingAcks = pendingAcks.filter { entry in
                if case .snapshot = entry.value.envelope.message {
                    return entry.value.targetSlots
                        != pending.targetSlots
                }
                return true
            }
        }
        if case .snapshotRequest = message {
            pendingAcks = pendingAcks.filter { entry in
                if case .snapshotRequest
                    = entry.value.envelope.message {
                    return false
                }
                return true
            }
        }
        pendingAcks[pending.envelope.messageID] = pending
        while pendingAcks.count > RoomLimits.maxPendingAcks {
            let droppable = pendingAcks.values
                .filter { entry in
                    if case .start = entry.envelope.message {
                        return false
                    }
                    return true
                }
                .min { $0.envelope.senderSeq < $1.envelope.senderSeq }
            guard let droppable else { break }
            pendingAcks.removeValue(
                forKey: droppable.envelope.messageID)
            deliveryState = .retrying(
                "전송 대기가 많아 오래된 메시지를 스냅샷 복구로 바꿨어.")
        }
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
                storePending(pending)
                deliveryState = .retrying(
                    "연결이 없어서 \(envelope.message.debugName) 전송을 기다리는 중이야.")
            }
            return false
        }
        let data: Data
        do {
            let raw = try JSONEncoder().encode(envelope)
            data = RoomTransport.wrap(raw) ?? raw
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
                storePending(pending)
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
            storePending(pending)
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
        // 보낸 순서대로 다시 보낸다. 역순 도착을 막기 위함이다.
        for pending in pendingAcks.values.sorted(
            by: { $0.envelope.senderSeq < $1.envelope.senderSeq }) {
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
                // 연결 직후 hello가 슬롯 배정보다 먼저 도착하면
                // 버려지고, 재전송이 없으면 dice.pak 지문
                // 확인이 영원히 안 끝나 준비가 잠긴다
                // (빌드 #106 실기기: 파티는 서로 보이는데
                // 준비와 START가 안 켜짐). 로비에서는 ping과
                // 함께 hello를 다시 보내 어느 방향으로
                // 버려졌든 지문 확인이 끝나게 한다.
                if nonce % 3 == 0, !self.inGame {
                    self.sendHello()
                }
                self.retryOverdueSends()
                guard self.sceneActive else { continue }
                let now = Date()
                let staleSlots = self.lastHeardBySlot.filter {
                    self.peersBySlot[$0.key] != nil
                        && now.timeIntervalSince($0.value) > 15
                }.map(\.key)
                if !staleSlots.isEmpty {
                    if !self.heartbeatStale {
                        self.heartbeatStale = true
                        self.statusMessage =
                            "상대 응답이 없어. 와이파이 연결을 확인해줘. 끊기면 자동으로 다시 붙어."
                    }
                } else if self.heartbeatStale {
                    self.heartbeatStale = false
                }
                // 30초 넘게 응답이 없으면 half-open으로 보고
                // 재연결 경로를 탄다. 표시만 바꾸고 멈추지 않는다.
                let deadSlots = self.lastHeardBySlot.filter {
                    self.peersBySlot[$0.key] != nil
                        && now.timeIntervalSince($0.value) > 30
                }.map(\.key)
                if !deadSlots.isEmpty {
                    if self.isHost {
                        // half-open 옛 피어를 슬롯에서 실제로
                        // 비워야 같은 게스트 재입장이 거부되지
                        // 않는다. 알려진 슬롯/게스트 상태는
                        // 게임 중 재입장용으로 남긴다.
                        for slot in deadSlots {
                            if let peer = self.peersBySlot[slot] {
                                self.slotByPeer.removeValue(
                                    forKey: peer)
                                self.invalidPeers.insert(peer)
                            }
                            self.peersBySlot.removeValue(forKey: slot)
                            self.lastHeardBySlot.removeValue(
                                forKey: slot)
                            self.lastSenderSeqBySlot.removeValue(
                                forKey: slot)
                            self.guestFingerprints.removeValue(
                                forKey: slot)
                            if self.inGame {
                                self.disconnectedSlots.insert(slot)
                                if var state =
                                    self.guestStates[slot] {
                                    state.connected = false
                                    state.ready = false
                                    self.guestStates[slot] = state
                                }
                            } else {
                                self.guestStates.removeValue(
                                    forKey: slot)
                                self.knownGuestSlots =
                                    self.knownGuestSlots.filter {
                                        $0.value != slot
                                    }
                                self.reservedSlots =
                                    self.reservedSlots.filter {
                                        $0.value.slot != slot
                                    }
                                self.reservedTokenHashes
                                    .removeValue(forKey: slot)
                                self.unverifiedSlots.remove(slot)
                                self.disconnectedSlots.remove(slot)
                            }
                        }
                        self.syncDisconnectedSlots()
                        self.mirrorPeerState()
                        self.rebuildParticipants()
                        if self.advertiser != nil {
                            self.startAdvertiser()
                        }
                    } else {
                        self.wasDisconnectedInGame = self.inGame
                        self.session?.disconnect()
                        self.resumeRejoinBrowsing()
                    }
                }
            }
        }
    }

    private func retryOverdueSends() {
        let now = Date()
        let ordered = pendingAcks.sorted {
            $0.value.envelope.senderSeq < $1.value.envelope.senderSeq
        }
        for (id, pending) in ordered {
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
            avatarIndex: myAvatarIndex, slot: localPlayerIndex,
            password: isHost ? "" : guestPassword)
        if let slot {
            send(message, toSlots: [slot])
        } else {
            send(message)
        }
    }

    // MARK: 수신 처리 (메인 액터)

    // 슬롯 배정 없이 직접 보낸다(거절 안내용).
    private func sendDirect(_ message: RoomMessage, to peer: MCPeerID) {
        senderSeq += 1
        let envelope = RoomEnvelope(
            message: message, senderSeq: senderSeq)
        guard let raw = try? JSONEncoder().encode(envelope) else {
            return
        }
        let data = RoomTransport.wrap(raw) ?? raw
        try? session?.send(data, toPeers: [peer], with: .reliable)
    }

    // 토큰/패스워드 확인 실패 등으로 피어를 무효화한다. 슬롯
    // 상태까지 비워 유령 게스트가 준비 완료로 계산되지 않게 한다.
    private func invalidatePeer(_ peer: MCPeerID, slot: Int?,
                                reason: String,
                                notify: Bool = false) {
        if notify {
            sendDirect(.joinRejected(reason: reason), to: peer)
        }
        invalidPeers.insert(peer)
        if let slot {
            if peersBySlot[slot] == peer {
                peersBySlot.removeValue(forKey: slot)
            }
            if inGame {
                disconnectedSlots.insert(slot)
                if var state = guestStates[slot] {
                    state.connected = false
                    state.ready = false
                    guestStates[slot] = state
                }
            } else {
                guestStates.removeValue(forKey: slot)
                disconnectedSlots.remove(slot)
                knownGuestSlots = knownGuestSlots.filter {
                    $0.value != slot
                }
                reservedSlots = reservedSlots.filter {
                    $0.value.slot != slot
                }
            }
            reservedTokenHashes.removeValue(forKey: slot)
            unverifiedSlots.remove(slot)
            guestFingerprints.removeValue(forKey: slot)
            lastHeardBySlot.removeValue(forKey: slot)
            lastSenderSeqBySlot.removeValue(forKey: slot)
            syncDisconnectedSlots()
        }
        slotByPeer.removeValue(forKey: peer)
        statusMessage = reason
        mirrorPeerState()
        rebuildParticipants()
        if isHost, let slot { broadcastParticipant(slot: slot) }
        if peersBySlot.isEmpty {
            connection = isHost ? .waiting
                : (inGame ? .disconnected : .browsing)
        }
    }

    private func handleConnected(peer: MCPeerID) {
        let slot: Int
        if isHost {
            // 초대 판정에서 슬롯을 예약한 피어만 받는다. 초대 없이
            // 붙은 기기에 빈 슬롯을 주지 않는다.
            guard let assigned = slotByPeer[peer],
                  (1..<humanCapacity).contains(assigned),
                  peersBySlot[assigned] == nil
                    || peersBySlot[assigned] == peer else {
                invalidatePeer(peer, slot: slotByPeer[peer],
                               reason: "정원 밖 기기 연결을 무시했어.",
                               notify: true)
                return
            }
            slot = assigned
        } else {
            // 이미 붙은 호스트가 있는데 제3자가 슬롯 0을 덮지 못하게 한다.
            if let existing = peersBySlot[0], existing != peer {
                invalidatePeer(peer, slot: nil,
                               reason: "다른 기기 연결을 무시했어.")
                return
            }
            slot = 0
        }
        peersBySlot[slot] = peer
        slotByPeer[peer] = slot
        invalidPeers.remove(peer)
        // 재연결/재시작한 상대는 senderSeq가 처음부터일 수 있다.
        lastSenderSeqBySlot.removeValue(forKey: slot)
        lastHeardBySlot[slot] = Date()
        snapshotReRequestCount = 0
        let wasDisconnected = disconnectedSlots.remove(slot) != nil
        syncDisconnectedSlots()
        var state = guestStates[slot] ?? RoomParticipant(slot: slot)
        state.connected = true
        if state.name.isEmpty || state.name == "대기 중" {
            state.name = RoomLimits.cleanedName(peer.displayName)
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
            if slot != 1 || humanCapacity > 2 || inGame {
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
            if inGame, let setup {
                // 재입장한 게스트에게 셋업을 다시 보내고 스냅샷으로
                // 맞춘다. 게스트는 중복 시작을 seq 초기화 없이 받는다.
                send(.start(setup), toSlots: [slot])
                enqueueSnapshotRequest(slot: slot)
            }
            if advertiser != nil { startAdvertiser() }
        }
        // 연결 전에 골라둔 파티도 상대에게 알린다.
        sendPartyUpdate()
        mirrorPeerState()
        rebuildParticipants()
        if isHost { broadcastParticipant(slot: slot) }
        // 끊긴 동안 못 보낸 중요 메시지를 보낸 순서대로 다시 보낸다.
        for pending in pendingAcks.values.sorted(
            by: { $0.envelope.senderSeq < $1.envelope.senderSeq })
        where pending.targetSlots.contains(slot)
            || pending.targetSlots.isEmpty {
            transmit(pending.envelope, isRetry: true)
        }
        if inGame, wasDisconnected || wasDisconnectedInGame {
            wasDisconnectedInGame = false
            if !isHost {
                // 재연결한 게스트는 호스트 스냅샷으로 상태를 맞춘다.
                lastSnapshotRequestAt = nil
                requestSnapshot()
            } else if setup == nil {
                enqueueSnapshotRequest(slot: slot)
            }
        }
    }

    private func handleDisconnected(peer: MCPeerID) {
        if invalidPeers.remove(peer) != nil {
            // half-open 해제 뒤 같은 피어로 재연결한 경우 옛
            // 끊김 콜백이 새 슬롯 배정을 지우면 안 된다.
            if let slot = slotByPeer[peer],
               peersBySlot[slot] == peer {
                return
            }
            slotByPeer.removeValue(forKey: peer)
            return
        }
        guard let slot = slotByPeer.removeValue(forKey: peer) else {
            return
        }
        peersBySlot.removeValue(forKey: slot)
        lastHeardBySlot.removeValue(forKey: slot)
        lastSenderSeqBySlot.removeValue(forKey: slot)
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
            if !isHost {
                resumeRejoinBrowsing()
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
                reservedTokenHashes.removeValue(forKey: slot)
                unverifiedSlots.remove(slot)
                guestStates.removeValue(forKey: slot)
                disconnectedSlots.remove(slot)
                syncDisconnectedSlots()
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

    // 처리했으면 true. 거절한 메시지는 ack/중복 기록을 남기지
    // 않아 보낸 쪽이 실패를 알 수 있게 한다.
    @discardableResult
    private func handle(_ message: RoomMessage,
                        from peer: MCPeerID) -> Bool {
        guard !invalidPeers.contains(peer),
              let senderSlot = slotByPeer[peer] else { return false }
        switch message {
        case .hello(let name, let fingerprint, _,
                    let token, let helloRoomID, let avatarIndex,
                    let helloSlot, let helloPassword):
            let cleanFingerprint = RoomLimits.cleaned(
                fingerprint, maxLength: 128)
            guard fingerprint == cleanFingerprint else { return false }
            if isHost {
                // 토큰/패스워드는 암호화된 hello로 확인한다.
                guard RoomLimits.isValidToken(token) else {
                    invalidatePeer(
                        peer, slot: senderSlot,
                        reason: "연결 확인에 실패했어.", notify: true)
                    return false
                }
                if token == playerToken {
                    invalidatePeer(
                        peer, slot: senderSlot,
                        reason: "같은 기기끼리는 방 대전이 안 돼.",
                        notify: true)
                    return false
                }
                let hash = RoomLimits.tokenHash(token)
                if let reserved = reservedTokenHashes[senderSlot],
                   reserved != hash {
                    invalidatePeer(
                        peer, slot: senderSlot,
                        reason: "슬롯이 맞지 않는 연결을 무시했어.",
                        notify: true)
                    return false
                }
                if let known = knownGuestSlots[hash],
                   known != senderSlot {
                    invalidatePeer(
                        peer, slot: senderSlot,
                        reason: "슬롯이 맞지 않는 연결을 무시했어.",
                        notify: true)
                    return false
                }
                if unverifiedSlots.contains(senderSlot),
                   (settings.hasPassword
                       || settings.visibility == .private),
                   helloPassword != hostPassword {
                    invalidatePeer(
                        peer, slot: senderSlot,
                        reason: "패스워드가 달라 방에 들어가지 못했어.",
                        notify: true)
                    return false
                }
                knownGuestSlots[hash] = senderSlot
                reservedSlots.removeValue(forKey: hash)
                reservedTokenHashes[senderSlot] = hash
                unverifiedSlots.remove(senderSlot)
                if helloSlot != senderSlot {
                    send(.slotAssigned(
                        slot: senderSlot,
                        humanCount: humanCapacity,
                        roomNumber: roomNumber),
                         toSlots: [senderSlot])
                }
            } else {
                guard senderSlot == 0 else { return false }
                if !token.isEmpty {
                    guard RoomLimits.isValidToken(token),
                          token != playerToken else { return false }
                    peerToken = token
                }
                if !helloRoomID.isEmpty {
                    if !roomID.isEmpty, helloRoomID != roomID {
                        return false
                    }
                    roomID = helloRoomID
                }
            }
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
            guestFingerprints[senderSlot] = cleanFingerprint
            if senderSlot == 1 || !isHost {
                if !cleanName.isEmpty { peerName = cleanName }
                peerFingerprint = cleanFingerprint
                peerAvatarIndex = state.avatarIndex
            }
            mirrorPeerState()
            rebuildParticipants()
            if isHost { broadcastParticipant(slot: senderSlot) }
            if !localFingerprint.isEmpty,
               cleanFingerprint != localFingerprint {
                statusMessage = "dice.pak이 서로 달라. 같은 파일로 맞추고 다시 들어와줘."
            }
            return true
        case .joinRejected(let reason):
            guard !isHost, senderSlot == 0 else { return false }
            statusMessage = RoomLimits.cleaned(reason, maxLength: 100)
            // 거절당한 연결을 정리하고 방 찾기로 돌아간다.
            let wasInGame = inGame
            stopAll()
            role = .guest
            connection = .browsing
            if !wasInGame {
                setup = nil
                roomID = ""
                roomNumber = ""
                assignedSlot = 1
            }
            _ = makeSession()
            if let peerID {
                let browser = MCNearbyServiceBrowser(
                    peer: peerID, serviceType: Self.serviceType)
                browser.delegate = self
                self.browser = browser
                browser.startBrowsingForPeers()
            }
            return true
        case .settings(let newSettings):
            // 게임 중 로비 설정으로 상태를 바꾸지 않는다.
            guard !isHost, senderSlot == 0, !inGame else {
                return false
            }
            // 접어서 받지 않는다. 범위 밖 설정은 거부한다.
            if let error = newSettings.validationError(
                validMapIDs: validMapIDs,
                mapCategories: mapCategories) {
                statusMessage = "방 설정을 받지 못했어. \(error)."
                return false
            }
            if !roomID.isEmpty, !newSettings.roomID.isEmpty,
               newSettings.roomID != roomID {
                statusMessage = "다른 방 설정을 무시했어."
                return false
            }
            settings = newSettings
            if !newSettings.roomID.isEmpty {
                roomID = newSettings.roomID
            }
            if !newSettings.roomNumber.isEmpty {
                roomNumber = newSettings.roomNumber
            }
            myReady = false
            if !myPartyIDs.isEmpty, !partyIsValid(myPartyIDs) {
                statusMessage = "방 설정이 바뀌어 파티를 다시 골라줘."
            }
            rebuildParticipants()
            sendPartyUpdate()
            return true
        case .party(let rosterIDs, let ready, let avatarIndex):
            guard !inGame, senderSlot >= 0,
                  rosterIDs.count <= PartyRules.maxRoster else {
                return false
            }
            var state = guestStates[senderSlot]
                ?? RoomParticipant(slot: senderSlot)
            state.partyIDs = Self.cleanedRoster(
                rosterIDs, validChessmanIDs: validChessmanIDs)
            // 플레이어끼리는 같은 체스맨을 중복 선택할 수
            // 있어 상대 파티와 겹쳐도 준비 완료가 된다.
            // 한 파티 안 중복은 cleanedRoster가 이미 거른다.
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
            return true
        case .participant(let participant):
            // 참가자 전파는 호스트만 한다.
            guard !isHost, senderSlot == 0,
                  (0..<settings.sanitized.playerCount)
                    .contains(participant.slot)
            else { return false }
            if participant.slot == assignedSlot {
                rebuildParticipants()
                return true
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
            clean.isHost = participant.slot == 0
            clean.isComputer = participant.slot >= settings.humanCount
            guestStates[participant.slot] = clean
            mirrorPeerState()
            rebuildParticipants()
            return true
        case .slotAssigned(let slot, let humanCount, let number):
            guard !isHost, senderSlot == 0,
                  (2...8).contains(humanCount),
                  (1..<humanCount).contains(slot),
                  humanCount <= settings.sanitized.playerCount
                    || inGame,
                  !inGame || slot == assignedSlot
            else { return false }
            assignedSlot = slot
            settings.humanCount = humanCount
            if !number.isEmpty {
                roomNumber = RoomLimits.cleanedRoomNumber(number)
            }
            rebuildParticipants()
            sendHello(toSlot: 0)
            sendPartyUpdate()
            if inGame { persistRejoin() }
            return true
        case .teamRequest(let slot, let team):
            // 게스트 요청으로 노멀 방을 팀플레이로 바꾸거나
            // 팀플레이에서 나홀로로 빠질 수 없다. 스타일 변경은
            // 호스트 설정으로만 한다.
            guard isHost, !inGame, slot == senderSlot,
                  settings.style == .team,
                  (0..<RoomLimits.maxTeams).contains(team)
            else { return false }
            updateTeam(slot: slot, team: team)
            return true
        case .start(let setup):
            guard !isHost, senderSlot == 0 else { return false }
            if let error = setup.validationError(
                validMapIDs: validMapIDs,
                chessmenByID: chessmenByID) {
                statusMessage = "게임을 시작할 수 없어. \(error)."
                return false
            }
            if !roomID.isEmpty, !setup.roomID.isEmpty,
               setup.roomID != roomID {
                statusMessage = "다른 방의 시작 신호를 무시했어."
                return false
            }
            guard assignedSlot < setup.humanCount else {
                statusMessage = "내 슬롯이 시작 인원에 없어. 방에 다시 들어와줘."
                return false
            }
            if inGame {
                // 재입장 때 다시 온 시작 신호는 seq를 초기화하지 않는다.
                guard self.setup == setup
                        || self.setup?.roomID == setup.roomID else {
                    statusMessage = "이미 시작한 게임과 다른 시작 신호를 무시했어."
                    return false
                }
                self.setup = setup
                persistRejoin()
                lastSnapshotRequestAt = nil
                requestSnapshot()
                return true
            }
            // 로비 설정과 셋업이 어긋나면 시작하지 않는다.
            if settings.mapID != 0 {
                guard setup.mapID == settings.mapID,
                      setup.budget == settings.budget,
                      setup.humanCount == settings.humanCount,
                      setup.parties.count == settings.playerCount,
                      setup.style == settings.style,
                      setup.teamAssignments
                          == settings.teamAssignments
                else {
                    statusMessage = "시작 셋업이 방 설정과 달라."
                    return false
                }
            }
            if !myPartyIDs.isEmpty,
               setup.parties[assignedSlot] != myPartyIDs {
                statusMessage = "시작 셋업의 내 파티가 로비와 달라."
                return false
            }
            self.setup = setup
            settings.humanCount = setup.humanCount
            settings.playerCount = setup.parties.count
            settings.mapID = setup.mapID
            settings.budget = setup.budget
            settings.teamAssignments = setup.teamAssignments
            settings.style = setup.style
            settings.title = setup.title
            if !setup.roomNumber.isEmpty {
                roomNumber = setup.roomNumber
            }
            if roomID.isEmpty { roomID = setup.roomID }
            inGame = true
            lastAppliedSeq = 0
            highestSeenSeq = 0
            snapshotReRequestCount = 0
            // 시작 전 큐에 쌓인 게임 메시지는 버린다.
            inboundQueue = []
            rebuildParticipants()
            persistRejoin()
            return true
        case .actionRequest(let baseSeq, let action):
            guard isHost, inGame, senderSlot >= 1,
                  (0...RoomLimits.maxSeq).contains(baseSeq)
            else { return false }
            if senderSlot == 1 {
                enqueue(message)
            } else {
                enqueue(.actionRequestFrom(
                    slot: senderSlot, baseSeq: baseSeq, action: action))
            }
            return true
        case .actionRequestFrom(let slot, let baseSeq, _):
            guard isHost, inGame, slot == senderSlot,
                  (0...RoomLimits.maxSeq).contains(baseSeq)
            else { return false }
            enqueue(message)
            return true
        case .actionApplied(let seq, _, _):
            guard !isHost, senderSlot == 0, inGame else {
                return false
            }
            guard (1...RoomLimits.maxSeq).contains(seq) else {
                return false
            }
            // 이미 본 번호 이하는 롤백이라 버린다.
            guard seq > highestSeenSeq else {
                statusMessage = "오래된 행동을 무시했어."
                return false
            }
            // 번호가 건너뛰면 highestSeenSeq를 오염시키지 않고
            // 스냅샷으로 복구한다. 정상 스냅샷이 옛것으로
            // 버려지는 일을 막기 위함이다.
            guard seq == highestSeenSeq + 1 else {
                statusMessage = "행동 순서가 어긋나 스냅샷을 요청했어."
                requestSnapshot()
                return false
            }
            highestSeenSeq = seq
            enqueue(message)
            return true
        case .snapshotRequest:
            guard isHost, inGame, senderSlot >= 1 else {
                return false
            }
            enqueueSnapshotRequest(slot: senderSlot)
            return true
        case .snapshot(let seq, let engine, let checksum, _):
            guard !isHost, senderSlot == 0,
                  inGame || setup != nil else { return false }
            // 화면이 아직 적용 안 한 행동까지 포함해, 이미 본
            // 번호보다 옛 스냅샷은 상태를 되돌리므로 버린다.
            if seq < highestSeenSeq {
                statusMessage = "오래된 스냅샷을 무시했어."
                return false
            }
            let expected = setup?.parties.count
                ?? settings.playerCount
            let expectedHumans = setup?.humanCount
                ?? settings.humanCount
            if let error = RoomSnapshotValidator.validationError(
                seq: seq, engine: engine, checksum: checksum,
                expectedPlayerCount: expected,
                validChessmanIDs: validChessmanIDs,
                validCardIDs: validCardIDs,
                expectedHumanCount: expectedHumans,
                chessmenByID: chessmenByID,
                setup: setup,
                expectedGraph: expectedGraph
                    ?? graphProvider?(setup?.mapID
                                       ?? settings.mapID),
                expectedCardPoolIDs: expectedCardPoolIDs,
                placedKeepers: placedKeepersProvider?(
                    setup?.mapID ?? settings.mapID)) {
                statusMessage = "스냅샷을 받지 못했어. \(error)."
                // 상한으로 영구히 잠그지 않는다. 간격을 두고
                // 계속 다시 요청하고, 재연결 때 카운터를 푼다.
                snapshotReRequestCount += 1
                if snapshotReRequestCount > 3 {
                    deliveryState = .failed(
                        "스냅샷 확인이 계속 실패해. 연결을 확인해줘.")
                }
                requestSnapshot()
                return false
            }
            snapshotReRequestCount = 0
            highestSeenSeq = max(highestSeenSeq, seq)
            enqueue(message)
            return true
        case .chat(let text, let channel, let claimedSlot,
                   let claimedName, _):
            return handleChat(text: text, channel: channel,
                              claimedSlot: claimedSlot,
                              claimedName: claimedName,
                              senderSlot: senderSlot)
        case .leave:
            statusMessage = "상대가 방을 나갔어."
            if var state = guestStates[senderSlot] {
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
                reservedSlots = reservedSlots.filter {
                    $0.value.slot != senderSlot
                }
                reservedTokenHashes.removeValue(forKey: senderSlot)
                unverifiedSlots.remove(senderSlot)
                guestStates.removeValue(forKey: senderSlot)
            }
            mirrorPeerState()
            rebuildParticipants()
            if isHost { broadcastAllParticipants() }
            return true
        case .ack(let messageID):
            guard !messageID.isEmpty, messageID.count <= 64 else {
                return false
            }
            if var pending = pendingAcks[messageID] {
                pending.ackedSlots.insert(senderSlot)
                if pending.targetSlots.isEmpty
                    || pending.targetSlots.isSubset(
                        of: pending.ackedSlots) {
                    pendingAcks.removeValue(forKey: messageID)
                } else {
                    pendingAcks[messageID] = pending
                }
            }
            if pendingAcks.isEmpty { deliveryState = .ok }
            return true
        case .ping(let nonce):
            guard (0...RoomLimits.maxSeq).contains(nonce) else {
                return false
            }
            send(.pong(nonce: nonce), toSlots: [senderSlot])
            return true
        case .pong(let nonce):
            guard (0...RoomLimits.maxSeq).contains(nonce) else {
                return false
            }
            heartbeatStale = false
            return true
        }
    }

    @discardableResult
    private func handleChat(text: String, channel: RoomChatChannel,
                            claimedSlot: Int, claimedName: String,
                            senderSlot: Int) -> Bool {
        let clean = RoomLimits.cleaned(
            text, maxLength: RoomLimits.chatText)
        guard !clean.isEmpty, senderSlot >= 0 else { return false }
        // 호스트가 직접 받은 채팅은 보낸 슬롯을 속일 수 없다.
        // 게스트가 호스트에게서 받는 중계 채팅만 원래 슬롯을 쓴다.
        let originSlot: Int
        if isHost {
            guard claimedSlot < 0 || claimedSlot == senderSlot
            else { return false }
            originSlot = senderSlot
        } else {
            guard senderSlot == 0 else { return false }
            originSlot = (0..<settings.humanCount).contains(claimedSlot)
                ? claimedSlot : 0
        }
        let originTeam = team(ofSlot: originSlot)
        if channel == .alliance {
            // 동맹 채팅은 같은 팀일 때만 표시/중계한다. 팀 번호는
            // 메시지 주장이 아니라 방 설정으로 판정한다.
            guard settings.style == .team
                    || setup?.style == .team,
                  originTeam >= 0 else { return false }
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
        return true
    }

    // 초대 수락 판정. 정원/이미 시작/같은 슬롯 중복을 여기서
    // 강제한다. 동시 초대는 먼저 예약한 쪽이 슬롯을 잡는다.
    // 패스워드/토큰 원문은 초대 컨텍스트에 실리지 않으므로
    // 신버전 게스트는 임시로 받고 hello에서 확인한다.
    func shouldAcceptInvitation(context: Data?,
                                from peer: MCPeerID? = nil) -> Bool {
        guard isHost else { return false }
        pruneExpiredReservations()
        let join = context.flatMap { data -> RoomJoinContext? in
            guard data.count <= 4096 else { return nil }
            return try? JSONDecoder().decode(
                RoomJoinContext.self, from: data)
        }
        // 구버전 게스트(컨텍스트 없음)는 사람 2명·공개·시작 전
        // 방의 1번 슬롯만 받는다.
        guard let join,
              !join.tokenHash.isEmpty || !join.playerToken.isEmpty
        else {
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
        // 신버전은 해시, 구버전은 토큰 원문에서 해시를 만든다.
        let identity: String
        let provisional: Bool
        if !join.tokenHash.isEmpty {
            guard join.tokenHash.count == 64,
                  join.tokenHash.allSatisfy({ $0.isHexDigit }),
                  join.tokenHash
                      != RoomLimits.tokenHash(playerToken)
            else { return false }
            identity = join.tokenHash
            provisional = true
        } else {
            guard RoomLimits.isValidToken(join.playerToken),
                  join.playerToken != playerToken else { return false }
            identity = RoomLimits.tokenHash(join.playerToken)
            provisional = false
            // 구버전은 초대 컨텍스트 패스워드로 여기서 확인한다.
            if settings.hasPassword
                || settings.visibility == .private {
                guard !hostPassword.isEmpty,
                      join.password == hostPassword else {
                    return false
                }
            }
        }
        if !roomID.isEmpty {
            guard join.roomID == roomID else { return false }
        }
        if !roomNumber.isEmpty, !join.roomNumber.isEmpty,
           join.roomNumber != roomNumber { return false }
        let knownSlot = knownGuestSlots[identity]
        if inGame, knownSlot == nil { return false }
        let slot: Int?
        if let knownSlot, (1..<humanCapacity).contains(knownSlot),
           peersBySlot[knownSlot] == nil,
           !isSlotReserved(knownSlot, except: identity) {
            slot = knownSlot
        } else if inGame {
            slot = nil
        } else {
            slot = (1..<humanCapacity).first {
                peersBySlot[$0] == nil && !isSlotReserved($0)
            }
        }
        guard let slot else { return false }
        reservedSlots[identity] = (slot: slot, at: Date())
        knownGuestSlots[identity] = slot
        reservedTokenHashes[slot] = identity
        if provisional,
           settings.hasPassword || settings.visibility == .private {
            unverifiedSlots.insert(slot)
        } else {
            unverifiedSlots.remove(slot)
        }
        if let peer { slotByPeer[peer] = slot }
        var state = guestStates[slot] ?? RoomParticipant(slot: slot)
        let name = RoomLimits.cleanedName(join.deviceName)
        if !name.isEmpty { state.name = name }
        state.avatarIndex = RoomLimits.sanitizedAvatar(
            join.avatarIndex)
        // 확인 전에는 준비 완료로 계산되지 않게 한다.
        if provisional { state.ready = false }
        guestStates[slot] = state
        return true
    }

    private func pruneExpiredReservations() {
        // 초대 제한 시간(30초)과 같은 기간만 예약이 유효하다.
        let expired = reservedSlots.filter {
            Date().timeIntervalSince($0.value.at) >= 30
        }
        reservedSlots = reservedSlots.filter {
            Date().timeIntervalSince($0.value.at) < 30
        }
        // 초대만 받고 연결이 성립하지 않은 게스트는 끊김 콜백이
        // 오지 않는다. 로비에서는 알려진 슬롯/게스트 상태까지
        // 비워 인원 축소·준비·시작이 막히지 않게 한다. 게임 중
        // 재입장용 알려진 슬롯은 유지한다.
        guard !inGame else { return }
        for (identity, reservation) in expired {
            let slot = reservation.slot
            guard peersBySlot[slot] == nil else { continue }
            if knownGuestSlots[identity] == slot {
                knownGuestSlots.removeValue(forKey: identity)
            }
            if guestStates[slot]?.connected != true {
                guestStates.removeValue(forKey: slot)
            }
            if reservedTokenHashes[slot] == identity {
                reservedTokenHashes.removeValue(forKey: slot)
            }
            unverifiedSlots.remove(slot)
            disconnectedSlots.remove(slot)
        }
        if !expired.isEmpty {
            syncDisconnectedSlots()
            mirrorPeerState()
            rebuildParticipants()
        }
    }

    private func isSlotReserved(_ slot: Int,
                                except identity: String? = nil) -> Bool {
        reservedSlots.contains { key, value in
            value.slot == slot && key != identity
                && Date().timeIntervalSince(value.at) < 30
        }
    }

    // 디코딩 전 원본 검사: 중첩 깊이와 맵 노드 수 상한.
    // 거대 그래프/후속 처리 중첩이 검증 전에 메인 액터를
    // 오래 붙잡거나 재귀 디코딩에서 터지지 않게 한다.
    static func rawPayloadIsSafe(_ data: Data) -> Bool {
        var depth = 0
        var inString = false
        var escaped = false
        for byte in data {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == 0x5C { // backslash
                    escaped = true
                } else if byte == 0x22 { // quote
                    inString = false
                }
                continue
            }
            switch byte {
            case 0x22:
                inString = true
            case 0x7B, 0x5B: // { [
                depth += 1
                if depth > 256 { return false }
            case 0x7D, 0x5D: // } ]
                depth -= 1
                if depth < 0 { return false }
            default:
                break
            }
        }
        // 맵 노드마다 linkType이 하나씩 있다. 원본 맵은 수백 개
        // 이하라 1,000개를 넘으면 거대 그래프로 본다.
        let needle = Data("\"linkType\"".utf8)
        var count = 0
        var searchStart = data.startIndex
        while searchStart < data.endIndex,
              let found = data.range(
                of: needle,
                in: searchStart..<data.endIndex) {
            count += 1
            if count > 1000 { return false }
            searchStart = found.upperBound
        }
        return depth == 0
    }
}

// MARK: - MultipeerConnectivity 델리게이트
// 콜백은 임의 스레드에서 오므로 전부 메인 액터로 넘긴다.
// 옛 세션/광고자/탐색기의 콜백은 동일성 검사로 버린다.

extension RoomSession: MCSessionDelegate {
    nonisolated func session(_ session: MCSession,
                             peer peerID: MCPeerID,
                             didChange state: MCSessionState) {
        Task { @MainActor in
            guard session === self.session else { return }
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
            guard session === self.session else { return }
            guard data.count <= RoomLimits.maxEnvelopeBytes else {
                self.statusMessage = "너무 큰 메시지를 무시했어."
                return
            }
            if self.invalidPeers.contains(peerID) { return }
            // 슬롯이 정해지지 않은 피어의 메시지는 받지 않는다.
            guard let senderSlot = self.slotByPeer[peerID] else {
                return
            }
            // 속도 제한: 피어당 10초에 300개까지만 받는다.
            let now = Date()
            var window = self.inboundWindow[peerID]
                ?? (start: now, count: 0)
            if now.timeIntervalSince(window.start) >= 10 {
                window = (start: now, count: 0)
            }
            window.count += 1
            self.inboundWindow[peerID] = window
            guard window.count <= 300 else {
                self.statusMessage = "메시지가 너무 빨라 일부를 무시했어."
                return
            }
            guard let raw = RoomTransport.unwrap(data),
                  raw.count <= RoomLimits.maxDecodedEnvelopeBytes,
                  Self.rawPayloadIsSafe(raw) else {
                self.statusMessage = "읽을 수 없는 메시지를 무시했어."
                return
            }
            let envelope: RoomEnvelope
            do {
                envelope = try JSONDecoder().decode(
                    RoomEnvelope.self, from: raw)
            } catch {
                self.statusMessage = "읽을 수 없는 메시지를 무시했어."
                return
            }
            guard envelope.version == RoomEnvelope.currentVersion
            else {
                self.statusMessage = "상대 앱 버전이 달라. 같은 빌드로 맞춰줘."
                return
            }
            // 빈 ID로는 중복 방지를 우회할 수 없다.
            guard !envelope.messageID.isEmpty,
                  envelope.messageID.count <= 64,
                  (0...RoomLimits.maxSeq).contains(envelope.senderSeq)
            else { return }
            self.lastHeardAt = now
            self.lastHeardBySlot[senderSlot] = now
            self.heartbeatStale = false
            self.disconnectedSlots.remove(senderSlot)
            self.syncDisconnectedSlots()
            // 중복 방지: 재전송된 중요 메시지는 ack만 다시
            // 보내고 두 번 처리하지 않는다.
            if self.seenMessageIDSet.contains(envelope.messageID) {
                if envelope.message.needsAck {
                    self.send(.ack(messageID: envelope.messageID),
                              toSlots: [senderSlot])
                }
                return
            }
            // 보낸 순서가 거꾸로 온 재전송(중복 기록에서 밀려난
            // 옛 메시지 포함)은 처리하지 않는다. 단, 거절했던
            // 메시지의 재전송은 다시 처리한다(더 큰 senderSeq가
            // 먼저 수락돼도 영원히 버려지지 않게).
            let wasRejected = self.rejectedMessageIDSet
                .contains(envelope.messageID)
            // 이미 스냅샷/행동으로 대체된 거부 메시지는 ack해
            // 보낸 쪽이 전송 실패 상태에 빠지지 않게 한다.
            if wasRejected {
                let superseded: Bool = {
                    switch envelope.message {
                    case .actionApplied(let seq, _, _):
                        return seq <= self.highestSeenSeq
                    case .snapshot(let seq, _, _, _):
                        return seq <= self.highestSeenSeq
                    default:
                        return false
                    }
                }()
                if superseded {
                    self.rejectedMessageIDSet.remove(
                        envelope.messageID)
                    self.rejectedMessageIDs.removeAll {
                        $0 == envelope.messageID
                    }
                    if envelope.message.needsAck {
                        self.send(
                            .ack(messageID: envelope.messageID),
                            toSlots: [senderSlot])
                    }
                    return
                }
            }
            if envelope.senderSeq > 0,
               let last = self.lastSenderSeqBySlot[senderSlot],
               envelope.senderSeq <= last, !wasRejected {
                if envelope.message.needsAck {
                    self.send(.ack(messageID: envelope.messageID),
                              toSlots: [senderSlot])
                }
                return
            }
            let accepted = self.handle(envelope.message, from: peerID)
            guard accepted else {
                if envelope.message.needsAck, !wasRejected {
                    self.rejectedMessageIDSet.insert(
                        envelope.messageID)
                    self.rejectedMessageIDs.append(
                        envelope.messageID)
                    if self.rejectedMessageIDs.count
                        > RoomLimits.maxSeenMessageIDs {
                        let drop = self.rejectedMessageIDs.prefix(
                            self.rejectedMessageIDs.count
                                - RoomLimits.maxSeenMessageIDs)
                        self.rejectedMessageIDSet.subtract(drop)
                        self.rejectedMessageIDs.removeFirst(
                            drop.count)
                    }
                }
                return
            }
            if wasRejected {
                self.rejectedMessageIDSet.remove(envelope.messageID)
                self.rejectedMessageIDs.removeAll {
                    $0 == envelope.messageID
                }
            }
            if envelope.senderSeq > 0,
               envelope.senderSeq
                > (self.lastSenderSeqBySlot[senderSlot] ?? 0) {
                self.lastSenderSeqBySlot[senderSlot] =
                    envelope.senderSeq
            }
            self.seenMessageIDSet.insert(envelope.messageID)
            self.seenMessageIDs.append(envelope.messageID)
            if self.seenMessageIDs.count
                > RoomLimits.maxSeenMessageIDs {
                let drop = self.seenMessageIDs.prefix(
                    self.seenMessageIDs.count
                        - RoomLimits.maxSeenMessageIDs)
                self.seenMessageIDSet.subtract(drop)
                self.seenMessageIDs.removeFirst(drop.count)
            }
            if envelope.message.needsAck,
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
            guard advertiser === self.advertiser else {
                invitationHandler(false, nil)
                return
            }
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
            guard advertiser === self.advertiser else { return }
            let nsError = error as NSError
            GameLogStore.record(
                "방 광고 시작 실패: \(nsError.domain) \(nsError.code) \(nsError.localizedDescription)")
            self.localNetworkError = nsError.code == -72008
            self.statusMessage = nsError.code == -72008
                ? "로컬 네트워크 권한이 꺼져 있어 방을 열 수 없어. 설정 > 개인정보 보호 및 보안 > 로컬 네트워크에서 4LEAF를 켜고 다시 시도해줘. (오류 -72008)"
                : "방을 열 수 없어. 로컬 네트워크 권한과 와이파이를 확인해줘. (오류 \(nsError.code))"
        }
    }
}

extension RoomSession: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser,
                             foundPeer peerID: MCPeerID,
                             withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in
            guard browser === self.browser,
                  info?["app"] == "4LEAF" else { return }
            var host = FoundHost(peer: peerID)
            host.protocolVersion = Int(info?["ver"] ?? "") ?? 1
            host.roomID = RoomLimits.cleaned(
                info?["room"] ?? "", maxLength: 64)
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
            GameLogStore.record(
                "방 발견: 방번호 \(host.roomNumber) 목록 \(self.foundHosts.count)개")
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
            guard browser === self.browser else { return }
            self.foundHosts.removeAll { $0.peer == peerID }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser,
                             didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in
            guard browser === self.browser else { return }
            let nsError = error as NSError
            GameLogStore.record(
                "방 탐색 시작 실패: \(nsError.domain) \(nsError.code) \(nsError.localizedDescription)")
            self.localNetworkError = nsError.code == -72008
            self.statusMessage = nsError.code == -72008
                ? "로컬 네트워크 권한이 꺼져 있어 방을 찾을 수 없어. 설정 > 개인정보 보호 및 보안 > 로컬 네트워크에서 4LEAF를 켜고 다시 시도해줘. (오류 -72008)"
                : "방을 찾을 수 없어. 로컬 네트워크 권한과 와이파이를 확인해줘. (오류 \(nsError.code))"
        }
    }
}

// MARK: - 로비 화면

// 입력칸은 흰 바탕에 검은 글자로 고정한다. 앱 전체가 다크
// 모드라 roundedBorder 바탕이 검게 나오는데 글자까지 검정으로
// 강제하면 방제·패스워드 입력이 안 보인다.
private struct RoomInputField: ViewModifier {
    func body(content: Content) -> some View {
        // roundedBorder는 고유 높이가 약 34라 행 pitch보다
        // 커서 위아래 박스가 겹쳤다(실기기 사진). 흰 바탕을
        // 직접 그려 높이를 글자+여백 24로 고정한다.
        content
            .textFieldStyle(.plain)
            .foregroundStyle(.black)
            .tint(.black)
            .environment(\.colorScheme, .light)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .stroke(Color.gray.opacity(0.45), lineWidth: 1))
    }
}

private extension View {
    func roomInputField() -> some View {
        modifier(RoomInputField())
    }
}

struct RoomLobbyView: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = RoomSession()
    // 이름은 기기에 저장해 로비 재진입마다 초기화되지 않게 한다.
    // 기기 모델명(iPhone/iPad)만으로 겹치지 않게 수정값을 쓴다.
    @State private var deviceName =
        UserDefaults.standard.string(forKey: "4leaf.room.deviceName")
        ?? ""
    @State private var myRoster: [Chessman] = []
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
    private var canReady: Bool {
        // 상대와 같은 체스맨을 골라도 준비할 수 있다.
        // 중복 검사는 한 파티 안에서만 한다.
        session.isConnected && rosterValid
            && !session.fingerprintMismatch && session.fingerprintKnown
    }
    private var canStart: Bool {
        // 상대가 들어와 레디하면 START에 불이 들어와 누를 수
        // 있다. 방장은 START를 누르는 것 자체가 준비라 따로
        // READY를 누르지 않아도 된다(누를 때 준비 처리).
        // 파티끼리 같은 체스맨이 겹쳐도 시작할 수 있다.
        guard session.isHost, canReady,
              session.allHumansConnected, session.allGuestsReady,
              settings.mapID != 0 else { return false }
        let humans = session.participants.filter { !$0.isComputer }
        guard humans.count == settings.humanCount else { return false }
        for participant in humans {
            let ids = participant.slot == 0
                ? myRoster.map(\.id) : participant.partyIDs
            guard !ids.isEmpty,
                  PartyRules.isValid(
                    roster: ids.compactMap { id in
                        store.chessmen().first { $0.id == id }
                    }, budget: settings.budget) else { return false }
        }
        return true
    }
    // 준비 버튼이 왜 안 켜지는지 화면에 그대로 적는다.
    private var readyBlockReason: String {
        if session.fingerprintMismatch {
            return "dice.pak이 서로 달라 준비할 수 없어."
        }
        if !session.fingerprintKnown {
            return "상대 dice.pak 확인 중이야. 잠시만 기다려줘."
        }
        if myRoster.isEmpty {
            return "파티를 먼저 골라줘."
        }
        if !rosterValid {
            return "파티가 소환수치 제한을 넘었어."
        }
        return "연결을 확인해줘."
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
                BoardView(info: info, room: session,
                          roomSetup: setup,
                          onExit: { navigateToGame = false })
            }
        }
        // 방 대전 파티는 별도 화면을 띄우지 않는다. 원본
        // 대기실(D1WaitRoom)처럼 CHESSMAN INFO 목록에서
        // 체스맨 행을 눌러 같은 화면에서 바로 고른다.
        // 전체 화면을 밑에서 올리면 누른 체스맨을 그
        // 화면에서 다시 눌러야 했다(빌드 #107 실기기).
        .onAppear {
            if session.role == .none { prepare() }
            // 앱 재시작 뒤 시작된 방으로 돌아간다.
            if session.restoreRejoinIfNeeded() {
                session.resumeRejoinBrowsing()
                navigateToGame = true
                return
            }
            // 게임이 끝나고 돌아온 경우 이전 파티 표시를 비운다.
            if session.role == .none { myRoster = [] }
            if settings.mapID == 0, let first = store.maps.first {
                var initial = settings
                initial.mapID = first.id
                if let info = store.maps.first(
                    where: { $0.id == first.id }) {
                    initial.mapCategory = info.category
                }
                // 호스트가 되기 전 기본값이라 전파는 하지 않는다.
                session.settings = initial
            }
        }
        .onChange(of: scenePhase) { phase in
            session.handleScenePhase(active: phase == .active)
        }
        .onChange(of: deviceName) { name in
            let clean = RoomLimits.cleanedName(name)
            if !clean.isEmpty {
                UserDefaults.standard.set(
                    clean, forKey: "4leaf.room.deviceName")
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
    // 왼쪽 PLAYER / 왼쪽 아래 ROOM INFO / 오른쪽 패널 /
    // 그 아래 START / 하단 채팅+참가자. 원본 로비(D1Lobby)는
    // ROOM SELECT/ROOM INFO/CREATE/JOIN/CHAT이라 체스맨이 없고,
    // CHESSMAN INFO는 방에 들어간 대기실(D1WaitRoom)에만 있다.
    // 그래서 방을 만들거나 찾아 들어가기 전에는 오른쪽 패널
    // 자체를 두지 않고, 찾는 동안만 ROOM SELECT 목록을 띄우며,
    // 방을 만들었거나 연결된 뒤에만 체스맨 화면을 연다.

    private var lobbyStage: some View {
        ZStack {
            // Gif/D1WaitRoom.gif는 표가 이미 찍힌 완성
            // 화면이라 배경으로 깔면 패널 뒤로 잔상이
            // 비친다(빌드 #81 실기기, 파티 선택과 동일).
            DiceTheme.deep
            VStack(spacing: 0) {
                topBar.frame(height: 40)
                HStack(alignment: .top, spacing: 10) {
                    // ROOM INFO 행 pitch를 컨트롤 높이(약 29)에
                    // 맞추려면 패널이 240 필요하다. PLAYER를
                    // 204로 줄이고 START·하단에서 16을 가져와
                    // 가운데를 452로 넓힌다(40+452+32+76=600).
                    VStack(spacing: 8) {
                        playerPanel.frame(height: 204)
                        roomInfoPanel.frame(height: 240)
                    }
                    .frame(width: 317, alignment: .leading)
                    .clipped()
                    rightPanel
                        .frame(width: max(463, stageWidth - 337),
                               height: 452)
                }
                .padding(.horizontal, 5)
                .frame(height: 452)
                startRow.frame(height: 32)
                HStack(spacing: 8) {
                    chatPanel.frame(
                        width: max(532, stageWidth - 268))
                    participantPanel.frame(width: 252)
                }
                .padding(.horizontal, 4)
                .frame(height: 76)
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
        RoomTopBar(status: connectionStatus, height: 40) {
            if session.role != .none {
                session.leave()
                myRoster = []
                roomPassword = ""
                joinPassword = ""
            } else {
                dismiss()
            }
        }
    }

    private var playerPanel: some View {
        roomPanel(title: "PLAYER") {
            VStack(spacing: 1) {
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
            VStack(alignment: .leading, spacing: 2) {
                roomInfoRow(label: "MAP") {
                    pill(mapCategoryLabel, width: 62)
                    if session.isHost {
                        Picker("MAP", selection: mapBinding) {
                            ForEach(store.maps) { info in
                                Text(info.name).tag(info.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .font(.system(size: 13,
                                      weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: 138, height: 24)
                        .clipped()
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(DiceTheme.panelDark.opacity(0.85)))
                        // 원본 콤보박스 화살표(D1CmbBtn.gif
                        // 64x17 상태 셀) 첫 셀을 겹친다
                        // (43회차). 입력은 Picker가 받는다.
                        .overlay(alignment: .trailing) {
                            DiceResourceImage(
                                entry: "Gif/D1CmbBtn.gif",
                                crop: CGRect(
                                    x: 0, y: 0,
                                    width: 16, height: 17))
                                .frame(width: 16, height: 17)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    } else {
                        pill(session.role == .none
                             ? "방을 만들면 설정" : mapName, width: 138)
                    }
                }
                roomInfoRow(label: "인원") {
                    pill("\(settings.playerCount)", width: 82)
                    if session.isHost {
                        RoomStepper(value: playerCountBinding,
                                    range: 2...8,
                                    label: "전체 인원")
                            .accessibilityValue(
                                "\(settings.playerCount)명")
                            .frame(width: 118, alignment: .leading)
                    } else if session.role == .none {
                        TextField("내 이름", text: $deviceName)
                            .roomInputField()
                            .autocorrectionDisabled(true)
                            .font(.system(size: 13))
                            .frame(width: 118, height: 24)
                    }
                }
                roomInfoRow(label: "사람") {
                    pill("\(settings.humanCount)명", width: 82)
                    if session.role == .none || session.isHost {
                        RoomStepper(
                            value: humanCountBinding,
                            range: 2...max(2, settings.playerCount),
                            label: "사람 수")
                            .accessibilityValue(
                                "\(settings.humanCount)명")
                            .frame(width: 118, alignment: .leading)
                    }
                }
                roomInfoRow(label: "방제") {
                    if session.role == .none || session.isHost {
                        TextField("방제", text: $roomTitle)
                            .roomInputField()
                            .autocorrectionDisabled(true)
                            .font(.system(size: 13))
                            .frame(width: 208, height: 24)
                            .onSubmit { applyRoomFields() }
                    } else {
                        pill(settings.title.isEmpty ? "방제 없음" : settings.title,
                             width: 208)
                    }
                }
                roomInfoRow(label: "스타일") {
                    if session.role == .none || session.isHost {
                        RoomSegmented(
                            selection: styleBinding,
                            options: [
                                (value: RoomGameStyle.normal,
                                 label: "노멀"),
                                (value: RoomGameStyle.team,
                                 label: "팀플레이"),
                            ],
                            width: 92, label: "스타일")
                        .frame(width: 92)
                    } else {
                        pill(settings.style == .team ? "팀플레이" : "노멀",
                             width: 92)
                    }
                    if session.isHost {
                        RoomSegmented(
                            selection: budgetBinding,
                            options: PartyRules.budgets.map {
                                (value: $0, label: "\($0)")
                            },
                            width: 118, label: "소환 제한")
                        .frame(width: 118)
                    } else {
                        pill("소환 \(settings.budget)", width: 118)
                    }
                }
                roomInfoRow(label: "공개여부") {
                    if session.role == .none || session.isHost {
                        RoomSegmented(
                            selection: visibilityBinding,
                            options: [
                                (value: RoomVisibility.public,
                                 label: "공개"),
                                (value: RoomVisibility.private,
                                 label: "비공개"),
                            ],
                            width: 92, label: "공개여부")
                        .frame(width: 92)
                        SecureField("패스워드", text: $roomPassword)
                            .roomInputField()
                            .autocorrectionDisabled(true)
                            .font(.system(size: 13))
                            .frame(width: 108, height: 24)
                            .onSubmit { applyRoomFields() }
                    } else {
                        pill(settings.visibility == .private
                             ? "비공개" : "공개", width: 92)
                        pill(settings.hasPassword
                             ? "패스워드 있음" : "로컬 와이파이", width: 108)
                    }
                }
                HStack(spacing: 8) {
                    if !settings.roomNumber.isEmpty {
                        pill("방번호 \(settings.roomNumber)",
                             width: 118)
                    }
                    Spacer()
                    Image(systemName: "house.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Button("다시만들기") {
                        myRoster = []
                        // 방 만들기/찾기 전에도 세션 파티를
                        // 비운다(49회차). 안 그러면 연결
                        // 직후 이전 파티가 상대에게 전송된다.
                        session.updateParty(rosterIDs: [])
                        session.setReady(false)
                    }
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(DiceTheme.accent)
                    .buttonStyle(.plain)
                    .accessibilityLabel("파티 다시 만들기")
                    Spacer()
                }
                .frame(height: 22)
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
        // Stepper/세그먼트/메뉴 피커 고유 높이가 약 29라
        // 행 22+간격 2에서는 박스가 겹쳤다(실기기 사진).
        // 행 27+간격 2로 pitch를 29로 맞춘다.
        .frame(height: 27)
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

    // 체스맨 인포 패널은 방을 만들거나 찾아 들어가 연결된
    // 뒤에만 나온다. 그 전에는 패널 자체가 없고, 방을 찾는
    // 동안에만 원본 로비처럼 ROOM SELECT 목록을 띄운다.
    private var showsChessmanPanel: Bool {
        session.isHost
            || (session.role == .guest && session.isConnected)
    }

    @ViewBuilder
    private var rightPanel: some View {
        if showsChessmanPanel {
            roomPanel(title: "CHESSMAN INFO") {
                chessmanContent
            }
        } else if session.role == .guest, !session.isConnected {
            roomPanel(title: "ROOM SELECT") {
                foundRoomsContent
                    .frame(maxHeight: .infinity)
            }
        } else {
            // 방 만들기·찾기를 누르기 전에는 오른쪽에
            // 아무 패널도 두지 않는다. 자리 크기는 무대
            // 배치가 고정해 왼쪽 패널이 흔들리지 않는다.
            Color.clear
        }
    }

    private var sortedChessmen: [Chessman] {
        store.chessmen().sorted { $0.summonPoint > $1.summonPoint }
    }

    // 로비에서 바로 고르는 파티 규칙은 파티 선택 화면과
    // 같다: 최대 4명, 소환수치 합계가 방 제한 안.
    private func canAddToLobby(_ chessman: Chessman) -> Bool {
        !myRoster.contains(chessman)
            && myRoster.count < PartyRules.maxRoster
            && PartyRules.totalSummonPoint(myRoster)
                + chessman.summonPoint <= settings.budget
    }

    private func toggleLobbyChessman(_ chessman: Chessman) {
        if let index = myRoster.firstIndex(of: chessman) {
            myRoster.remove(at: index)
        } else if canAddToLobby(chessman) {
            myRoster.append(chessman)
        } else {
            return
        }
        session.updateParty(rosterIDs: myRoster.map(\.id))
    }

    private func makeLobbyLeader(_ chessman: Chessman) {
        guard myRoster.contains(chessman),
              myRoster.first != chessman else { return }
        myRoster.removeAll { $0 == chessman }
        myRoster.insert(chessman, at: 0)
        session.updateParty(rosterIDs: myRoster.map(\.id))
    }

    private var chessmanContent: some View {
        // 파티 선택과 같은 와이드 표 확대. 목록 길이는 선택
        // 파티 창 전체(✕ 칸 포함)에 맞추고, 스크롤 높이는
        // 행 경계에 정확히 맞춰(와이드 6행 190, 태블릿 원본
        // 대기실처럼 8행 214) 다음 행이 잘려 보이지 않게 한다.
        let layout = ChessmanTableLayout.forStageWidth(stageWidth)
        return VStack(alignment: .leading, spacing: 4) {
            ChessmanTableHeader(layout: layout.listLayout)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(sortedChessmen) { chessman in
                        Button {
                            toggleLobbyChessman(chessman)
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
                                    == chessman,
                                dimmed: !myRoster
                                    .contains(chessman)
                                    && !canAddToLobby(chessman),
                                layout: layout.listLayout)
                        }
                        .buttonStyle(.plain)
                        .disabled(!myRoster.contains(chessman)
                                  && !canAddToLobby(chessman))
                    }
                }
            }
            .frame(height: layout.isWide ? 190 : 214)
            // 사용량 표시와 오른쪽 선택 버튼은 두지 않는다.
            // 파티는 체스맨 행을 눌러 이 화면에서 바로
            // 고르고, 못 고르는 행은 흐리게 잠근다. 이
            // 행에는 준비 버튼만 남기고 높이는 유지해
            // 아래 파티 행이 흔들리지 않게 한다.
            HStack(spacing: 10) {
                if session.role != .none, session.isConnected {
                    // 원본 대기실 READY 버튼(D1BtnReady 상태
                    // 4개: 0 어두움/1 분홍 테두리/2 흰 글자)을
                    // 그대로 쓴다. 작은 토글은 켜졌는지와
                    // 왜 안 켜지는지가 안 보였다(빌드 #106).
                    Button {
                        session.setReady(!session.myReady)
                    } label: {
                        ZStack {
                            DiceResourceImage(
                                entry: "Gif/D1BtnReady.gif",
                                crop: CGRect(
                                    x: session.myReady ? 380
                                        : (canReady ? 190 : 0),
                                    y: 0, width: 190, height: 36),
                                upscale2x: true)
                                .scaledToFit()
                                .frame(width: 150, height: 30)
                            if store.uiImage(
                                entry: "Gif/D1BtnReady.gif") == nil {
                                Text(session.myReady
                                     ? "READY 완료" : "READY")
                                    .font(.system(
                                        size: 16, weight: .heavy,
                                        design: .rounded).italic())
                                    .foregroundStyle(
                                        session.myReady
                                            ? .white : DiceTheme.pink)
                            }
                        }
                        .frame(width: 160, height: 34)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canReady && !session.myReady)
                    .accessibilityLabel(
                        session.myReady ? "준비 취소" : "준비 완료")
                    if !canReady, !session.myReady {
                        Text(readyBlockReason)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                }
                Spacer()
            }
            .frame(height: 34)
            SelectedPartyRows(
                roster: myRoster,
                onRemove: { toggleLobbyChessman($0) },
                onLeader: { makeLobbyLeader($0) },
                layout: layout)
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
                    .roomInputField()
                            .autocorrectionDisabled(true)
                    .font(.system(size: 13))
                SecureField("비공개 방 패스워드", text: $joinPassword)
                    .roomInputField()
                            .autocorrectionDisabled(true)
                    .font(.system(size: 13))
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
                        .frame(width: 150, height: 30)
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
                        .frame(width: 150, height: 30)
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
                DieView(value: 1, size: 30)
                Button {
                    startGame()
                } label: {
                    ZStack {
                        DiceResourceImage(
                            entry: "Gif/D1BtnStart.gif",
                            crop: CGRect(x: canStart ? 380 : 0,
                                         y: 0, width: 190,
                                         height: 36),
                            upscale2x: true)
                            .scaledToFit()
                            .frame(width: 150, height: 30)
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
                    .frame(width: 160, height: 38)
                }
                .buttonStyle(.plain)
                .disabled(!canStart)
                .accessibilityLabel("게임 시작")
                DieView(value: 5, size: 34)
            }
        }
        .padding(.horizontal, 18)
        .frame(width: stageWidth, height: 40)
    }

    private var startHint: String {
        if session.isHost {
            if canStart {
                return "사람 \(settings.humanCount)명 전원 준비됐어. START를 눌러줘."
            }
            if session.isConnected {
                if !canReady {
                    return readyBlockReason
                }
                if !session.allGuestsReady {
                    return "상대 준비를 기다리는 중이야. 상대가 레디하면 START가 켜져."
                }
                return "사람 \(settings.humanCount)명이 다 들어와 파티를 고르고 준비를 누르면 시작할 수 있어."
            }
            return "상대가 들어오길 기다리는 중이야."
        }
        if session.isConnected {
            if session.myReady {
                return "호스트가 START를 누르길 기다리는 중이야."
            }
            return canReady
                ? "READY를 눌러 준비해줘."
                : readyBlockReason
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
                        if session.localNetworkError {
                            HStack(spacing: 8) {
                                Button("설정 열기") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        UIApplication.shared.open(url)
                                    }
                                }
                                Button("다시 시도") {
                                    session.retryRoomNetwork()
                                }
                            }
                            .font(.system(size: 13, weight: .bold))
                        }
                        if session.chatEntries.isEmpty,
                           session.statusMessage.isEmpty {
                            Text(session.role == .none
                                 ? "컴퓨터1 : [안내] 같은 와이파이에서 방을 만들거나 찾아줘."
                                 : "아직 채팅이 없어.")
                                .font(.system(size: 13))
                                .foregroundStyle(.black.opacity(0.75))
                        }
                        ForEach(session.chatEntries) { entry in
                            Text(entry.displayLine)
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
                .onChange(of: session.chatEntries.last?.id) { _ in
                    proxy.scrollTo("chatBottom", anchor: .bottom)
                }
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 8) {
                TextField("채팅 입력", text: $chatText)
                    .roomInputField()
                            .autocorrectionDisabled(true)
                    .font(.system(size: 14))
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
        .padding(8)
        .frame(width: max(532, stageWidth - 268),
               height: 76, alignment: .topLeading)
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
            alignment: .leading, spacing: 2) {
            ForEach(Array(participantNames.enumerated()),
                    id: \.offset) { _, name in
                Text(name)
                    .font(.system(size: 12))
                    .foregroundStyle(.black)
                    .lineLimit(1)
            }
        }
        .padding(6)
        .frame(width: 252, height: 76, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 6).fill(.white))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .stroke(DiceTheme.panelLight, lineWidth: 1.5))
        .clipped()
    }

    // PLAYER 목록 한 줄: 1P 호스트, 2P 게스트, 나머지는 컴퓨터.
    // 방 만들기/찾기 전에는 내가 1P 자리에 이름 입력값으로 뜬다.
    private func playerRowData(slot: Int)
        -> (name: String, summon: String, ready: Bool?) {
        let byID = Dictionary(uniqueKeysWithValues:
            store.chessmen().map { ($0.id, $0) })
        func summonText(_ ids: [Int]) -> String {
            let total = ids.compactMap { byID[$0]?.summonPoint }
                .reduce(0, +)
            return ids.isEmpty ? "-" : "\(total)"
        }
        if session.role == .none {
            if slot == 0 {
                let trimmed = deviceName
                    .trimmingCharacters(in: .whitespaces)
                return (trimmed.isEmpty ? "나" : trimmed + " (나)",
                        myRoster.isEmpty
                            ? "-"
                            : "\(PartyRules.totalSummonPoint(myRoster))",
                        nil)
            }
            if slot < settings.humanCount {
                return ("대기 중", "-", nil)
            }
            return ("컴퓨터 \(slot - settings.humanCount + 1)",
                    "-", nil)
        }
        if slot == session.localPlayerIndex {
            return (session.deviceName + " (나)",
                    myRoster.isEmpty
                        ? "-"
                        : "\(PartyRules.totalSummonPoint(myRoster))",
                    session.myReady)
        }
        if let participant = session.participants.first(
            where: { $0.slot == slot }) {
            if participant.isComputer {
                return (participant.name, "-", nil)
            }
            let waiting = !participant.connected
                && participant.partyIDs.isEmpty
            return (waiting ? "대기 중" : participant.name,
                    summonText(participant.partyIDs),
                    waiting ? nil : participant.ready)
        }
        if slot < settings.humanCount {
            return ("대기 중", "-", nil)
        }
        return ("컴퓨터 \(slot - settings.humanCount + 1)", "-", nil)
    }

    @ViewBuilder
    private func playerRow(slot: Int) -> some View {
        let active = slot < displayPlayerCount
        let row = playerRowData(slot: slot)
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                ZStack {
                    // 원본 대기실 색 배지(D1WaitRoom.gif).
                    PlayerBadgeImage(slot: slot)
                    if store.uiImage(
                        entry: "Gif/D1WaitRoom.gif",
                        crop: PlayerBadgeImage.cropRect(
                            slot: slot),
                        chromaKey: .waitRoomBadge) == nil,
                       store.uiFrame(entry: "IMG/avatar.spr",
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
            if active, settings.style == .team,
               slot < settings.humanCount,
               session.isHost || slot == session.localPlayerIndex {
                Picker("팀", selection: teamBinding(slot: slot)) {
                    Text("나홀로").tag(-1)
                    ForEach(0..<4, id: \.self) { team in
                        Text("팀 \(team + 1)").tag(team)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 104, height: 17)
                .clipped()
                .controlSize(.mini)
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
        .frame(height: 17)
        .background(RoundedRectangle(cornerRadius: 5)
            .fill(DiceTheme.panelDark.opacity(active ? 0.78 : 0.45)))
    }

    private func sendChat() {
        // 전송 실패 시 초안을 지우지 않는다.
        if session.sendChat(chatText) {
            chatText = ""
        }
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
        let archiveStore = store
        session.prepare(
            deviceName: deviceName,
            fingerprint: store.archive?.fingerprint ?? "",
            validMapIDs: Set(store.maps.map(\.id)),
            validChessmanIDs: Set(store.chessmen().map(\.id)),
            chessmenByID: Dictionary(
                uniqueKeysWithValues: store.chessmen().map {
                    ($0.id, $0)
                }),
            validCardIDs: Set(store.cardPool().map(\.id)),
            mapCategories: Dictionary(
                uniqueKeysWithValues: store.maps.map {
                    ($0.id, $0.category)
                }),
            expectedCardPoolIDs: store.cardPool().map(\.id),
            graphProvider: { mapID in
                // 셋업 맵 그래프를 내 dice.pak에서 다시
                // 만들어 스냅샷 그래프와 대조한다(46회차).
                guard let info = archiveStore.maps.first(
                    where: { $0.id == mapID }),
                      let data = try? archiveStore.mapData(
                        for: info)
                else { return nil }
                return try? archiveStore.routeGraph(
                    for: info, map: data)
            },
            placedKeepersProvider: { mapID in
                // 스냅샷 배치 몬스터를 내 dice.pak 원본
                // DMO 배치와 대조한다(48회차).
                archiveStore.placedMonsterKeepers(mapID: mapID)
            })
    }

    private func startGame() {
        guard canStart else { return }
        // START를 누르는 것 자체가 방장 준비다.
        if !session.myReady {
            session.setReady(true)
        }
        guard session.myReady else { return }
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
        for index in 0..<max(0, computerCount) {
            var computerName = "컴퓨터 \(index + 1)"
            if names.contains(computerName) {
                computerName += " (\(names.count + 1)P)"
            }
            names.append(computerName)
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
