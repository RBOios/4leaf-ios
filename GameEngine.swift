import Foundation

// 주사위의 잔영 규칙 엔진. UI에 의존하지 않는 순수 Swift 코어다.
// 규칙 근거와 채택 기본값은 RULES.md 참고.
// 동기화는 시드 + 행동 로그 재현 방식을 염두에 둔다.

enum PlayerKind: String, Codable {
    case human
    case computer
    case remote
}

enum ChessmanAttribute: Int, Codable {
    case disk = 0
    case sword = 1
    case wand = 2
    case cup = 3
    case none = 4

    var displayName: String {
        switch self {
        case .disk: return "DISK"
        case .sword: return "SWORD"
        case .wand: return "WAND"
        case .cup: return "CUP"
        case .none: return "NONE"
        }
    }
}

struct Chessman: Identifiable, Hashable, Codable {
    let id: Int          // CHR 파일 번호
    let name: String
    let obsID: String
    let category: Int    // 플래그[0] 분류 추정값
    let defenseDice: Int // 능력치[2]
    let attribute: ChessmanAttribute // 능력치[3]
    let abilityID: Int   // 능력치[4], ABL 번호
    let attackDice: Int  // 능력치[6]
    let moveDice: Int    // 능력치[7]
    let summonPoint: Int // 능력치[8]
    let intellect: Int   // 능력치[9]
    // 어빌리티 타일 성공 눈 마스크. CHR 오프셋 392의 u32 플래그
    // 6개가 눈 1~6에 대응한다(Dice.dll 로더 0x21c0).
    // 구버전 저장에는 없어 옵셔널로 둔다.
    var successMask: Int? = nil

    // 이동 주사위 면수. 원본은 이동 1개=네모(6면체),
    // 2개 이상=삼각(4면체)이다. 시라노(CHR 512)는
    // 사용자 지정으로 네모 주사위 2개라 예외로 6면체다.
    var moveDiceSides: Int {
        id == 512 || moveDice <= 1 ? 6 : 4
    }
}

enum TileKind: String, Codable {
    case start, goal, dummy, practice
    case forward3, forward4, jail
    case randomOnce, randomEvery
    case box, cup, sword, wand, disk
    case ability, soulPool, blessing, curse
    case clover, misfortune, doa, arena
    case warp1, warp3, warp4
    case unknown

    init(tileName: String) {
        switch tileName {
        case "시작": self = .start
        case "종료": self = .goal
        case "더미": self = .dummy
        case "연습": self = .practice
        case "3칸전진": self = .forward3
        case "4칸전진": self = .forward4
        case "감옥": self = .jail
        case "랜덤한번": self = .randomOnce
        case "바뀌는랜덤": self = .randomEvery
        case "상자": self = .box
        case "컵": self = .cup
        case "검": self = .sword
        case "완드": self = .wand
        case "디스크": self = .disk
        case "어빌리티": self = .ability
        case "소울풀": self = .soulPool
        case "신의축복": self = .blessing
        case "신의저주": self = .curse
        case "4리프": self = .clover
        case "불운": self = .misfortune
        case "사느냐죽느냐": self = .doa
        case "싸움": self = .arena
        case "워프1": self = .warp1
        case "워프3": self = .warp3
        case "워프4": self = .warp4
        default: self = .unknown
        }
    }

    var isWarp: Bool { self == .warp1 || self == .warp3 || self == .warp4 }
}

struct CardKind: Identifiable, Hashable, Codable {
    let id: Int // CRD 파일 번호
    let name: String
    // CRD 헤더 +324 분류(사용 타이밍), +328 효과 ID, +332 뽑기
    // 가중치(Dice.dll 로더 0x15b60). 구버전 저장에는 없어
    // 옵셔널이며, 없으면 파일 번호 표로 대신한다.
    var category: Int? = nil
    var effectID: Int? = nil
    var weight: Int? = nil

    // 원본 가중 뽑기 가중치(CRD +332 전수값).
    var drawWeight: Int {
        // 조작된 저장/데이터의 거대한 가중치가 합산에서
        // 오버플로하지 않게 상한을 둔다(원본 최대 4).
        if let weight, weight > 0 { return min(weight, 100) }
        switch id {
        case 11, 33: return 1
        case 14, 39: return 2
        case 9, 13, 15, 30, 35, 38, 40: return 4
        default: return 3
        }
    }

    // CardList 풀 21종의 효과 분류. 파일 번호가 효과 ID 역할을 한다.
    enum Effect: String, Codable {
        case valkyrie, wisdomRing, selfDestruct, wing, fourStep, duckFeet
        case gaugePlus50, gaugePlus25, armageddon, dove, change
        case oddCurse, evenCurse, curseTile, kingBomb
        case keeperA, keeperB, keeperC
        case gaugeMinus25, gaugeMinus50, goddessShoes, unknown

        var isBattleOnly: Bool {
            switch self {
            case .valkyrie, .wisdomRing, .selfDestruct, .duckFeet,
                 .change, .oddCurse, .evenCurse:
                return true
            default:
                return false
            }
        }

        var displayName: String {
            switch self {
            case .wisdomRing: return "지혜의반지"
            case .oddCurse: return "홀수저주"
            case .evenCurse: return "짝수저주"
            case .duckFeet: return "오리발"
            case .change: return "체인지"
            default: return rawValue
            }
        }

        var parameterRange: ClosedRange<Int>? {
            switch self {
            case .wing: return 1...12
            case .fourStep: return -4...4
            default: return nil
            }
        }
    }

    var effect: Effect {
        switch id {
        case 8: return .valkyrie
        case 9: return .wisdomRing
        case 10: return .selfDestruct
        case 11: return .wing
        case 12: return .fourStep
        case 13: return .duckFeet
        case 14: return .gaugePlus50
        case 15: return .gaugePlus25
        case 16: return .armageddon
        case 17: return .dove
        case 26: return .change
        case 28: return .oddCurse
        case 29: return .evenCurse
        case 30: return .curseTile
        case 31: return .kingBomb
        case 33: return .keeperA
        case 34: return .keeperB
        case 35: return .keeperC
        case 38: return .gaugeMinus25
        case 39: return .gaugeMinus50
        case 40: return .goddessShoes
        default: return .unknown
        }
    }

    var effectDescription: String {
        switch effect {
        case .valkyrie: return "전투에서 상대 주사위 수 절반(최소 1개)만큼 내 주사위 추가, 총 6개 상한"
        case .wisdomRing: return "전투에서 참가 체스맨 지력 +1 영구 (상한 9)"
        case .selfDestruct: return "전투 상대와 함께 시작 지점으로 돌아감"
        case .wing: return "전방 1~12칸 자유 이동"
        case .fourStep: return "전방/후방 1~4칸 자유 이동"
        case .duckFeet: return "제출해 두면 지고 있을 때 전투 무효화, 아니면 소모"
        case .gaugePlus50: return "활성 말 어빌리티 게이지 +50% (합류 팀 전원)"
        case .gaugePlus25: return "활성 말 어빌리티 게이지 +25% (합류 팀 전원)"
        case .armageddon: return "전원 주사위 수 올림 절반 (사용자 턴 종료 3회까지, 지력 제외)"
        case .dove: return "이 말은 5턴간 플레이어와 전투하지 않음 (싸움 타일·Raider/Keeper 강제 전투 제외)"
        case .change: return "전투 양측 최종값을 뒤바꿈"
        case .oddCurse: return "상대 최종값이 홀수면 상대 마지막 주사위 파괴"
        case .evenCurse: return "상대 최종값이 짝수면 상대 마지막 주사위 파괴"
        case .curseTile: return "지금 서 있는 타일을 신의저주 타일로 변경"
        case .kingBomb: return "지금 칸에 폭탄 설치. 설치자를 포함해 밟은 말은 시작 지점으로"
        case .keeperA: return "지금 칸에 키퍼 A 소환 (마장기 방어6/해골 선장 방어4)"
        case .keeperB: return "지금 칸에 키퍼 B 소환 (고렘/리치/아지다하카, 방어3)"
        case .keeperC: return "지금 칸에 키퍼 C 소환 (슬라임/박쥐 방어1, 좀비/해골병사 방어2)"
        case .gaugeMinus25: return "상대 전 체스맨 어빌리티 게이지 -25%"
        case .gaugeMinus50: return "상대 전 체스맨 어빌리티 게이지 -50%"
        case .goddessShoes: return "3턴간 이동 주사위 1개 추가"
        case .unknown: return "효과 미확정"
        }
    }
}

// ABL 34종. 체스맨 능력치[4]가 이 ID다. 42(ggg)는 배정된 체스맨이 없다.
enum AbilityKind: Int, Codable, CaseIterable {
    case intellectC = 19, intellectB = 20, intellectA = 21
    case moveC = 22, moveB = 23, moveA = 24
    case attackC = 25, attackB = 26, attackA = 27
    case moveD = 28, teleport = 30, teamIntellect = 31, keeper = 32
    case freeWarp = 33, destroy = 34
    case defenseC = 37, defenseB = 38, defenseA = 39
    case ggg = 42, block = 43
    case selfDestruct = 45, raider = 46, change = 47, gaugeMinus50 = 48
    case duckFeet = 49, evenCurse = 50, armageddon = 51, valkyrie = 52
    case peace = 53, oddCurse = 54, curseTile = 55, gs = 56
    case keeperC = 57, exWarp = 58
    // 원작에 없는 베라모드(각성) 전용. 철가면 Destroy와
    // 데미안 Block을 한 번에 발동한다.
    case destroyBlock = 900
    // 원작에 없는 나야트레이 전용. 무장한 전투에서 상대보다
    // 숫자가 낮게 나오면 자기 주사위를 한 번 더 굴린다.
    case reroll = 901
    // 원작에 없는 시라노 전용. 무장한 전투에서 상대
    // 주사위 합에서 6을 뺀다.
    case opponentMinus = 902

    var displayName: String {
        switch self {
        case .intellectC: return "지력 C급"
        case .intellectB: return "지력 B급"
        case .intellectA: return "지력 A급"
        case .moveC: return "이동 C급"
        case .moveB: return "이동 B급"
        case .moveA: return "이동 A급"
        case .attackC: return "공격 C급"
        case .attackB: return "공격 B급"
        case .attackA: return "공격 A급"
        case .moveD: return "이동 D급"
        case .teleport: return "순간이동"
        case .teamIntellect: return "팀 지력+"
        case .keeper: return "Keeper"
        case .freeWarp: return "FreeWarp"
        case .destroy: return "Destroy"
        case .defenseC: return "방어 C급"
        case .defenseB: return "방어 B급"
        case .defenseA: return "방어 A급"
        case .ggg: return "ggg"
        case .block: return "Block"
        case .selfDestruct: return "자폭"
        case .raider: return "Raider"
        case .change: return "체인지"
        case .gaugeMinus50: return "어빌-50%"
        case .duckFeet: return "오리발"
        case .evenCurse: return "짝수저주"
        case .armageddon: return "아마게돈"
        case .valkyrie: return "발키리의창"
        case .peace: return "Peace"
        case .oddCurse: return "홀수저주"
        case .curseTile: return "신의저주"
        case .gs: return "GS"
        case .keeperC: return "키퍼 C"
        case .exWarp: return "ExWarp"
        case .destroyBlock: return "Destroy+Block"
        case .reroll: return "재굴림"
        case .opponentMinus: return "상대 주사위-6"
        }
    }

    var effectDescription: String {
        switch self {
        case .intellectA: return "1턴간 지력 +4"
        case .intellectB: return "2턴간 지력 +3"
        case .intellectC: return "3턴간 지력 +2"
        case .moveA: return "1턴간 팀 이동 주사위 +2"
        case .moveB: return "2턴간 팀 이동 주사위 +1"
        case .moveC: return "3턴간 팀 이동 최종값 +4"
        case .moveD: return "1턴간 팀 이동 최종값 +4"
        case .attackA: return "1턴간 공격 주사위 +2"
        case .attackB: return "2턴간 공격 주사위 +1"
        case .attackC: return "3턴간 공격 최종값 +4"
        case .defenseA: return "2턴간 방어 주사위 +2"
        case .defenseB: return "3턴간 방어 주사위 +1"
        case .defenseC: return "4턴간 방어 최종값 +4"
        case .teleport: return "전방 1~15칸 무작위 워프(6~10 확률 두 배), 이후 공/방 주사위 각 -1 지속(하한 1)"
        case .teamIntellect: return "2턴간 팀 전원 지력 +3"
        case .keeper: return "3턴간 이 칸에 접근한 상대와 무조건 전투 (비둘기 무시)"
        case .freeWarp: return "후방 4칸~전방 4칸 자유 이동 (0칸 제외)"
        case .destroy: return "2턴간 공격 주사위 4개 전부 6 (아마게돈 중 2개)"
        case .block: return "3턴간 방어 주사위 4개 전부 6 (아마게돈 중 2개)"
        case .selfDestruct: return "다음 전투에서 자폭 사용"
        case .raider: return "2턴간 이동 중 만난 상대와 무조건 전투 (비둘기 무시)"
        case .change: return "2턴간 전투에서 체인지 사용"
        case .gaugeMinus50: return "상대 전원 어빌리티 게이지 -50%"
        case .duckFeet: return "2턴간 전투에서 오리발 사용"
        case .evenCurse: return "3턴간 전투에서 짝수저주 사용"
        case .armageddon: return "아마게돈 사용"
        case .valkyrie: return "2턴간 전투에서 발키리의창 사용"
        case .peace: return "비둘기 사용 (3턴 전투 회피, 싸움 타일·Raider/Keeper 강제 전투 제외)"
        case .oddCurse: return "3턴간 전투에서 홀수저주 사용"
        case .curseTile: return "지금 타일을 신의저주 타일로 변경"
        case .gs: return "2턴간 공격/방어 주사위 전부 6"
        case .keeperC: return "지금 칸에 키퍼 C 소환"
        case .exWarp: return "후방 6칸~전방 6칸 자유 이동 (0칸 제외)"
        case .destroyBlock: return "2턴간 공격 주사위 4개 전부 6, 3턴간 방어 주사위 4개 전부 6 (아마게돈 중 각 2개)"
        case .reroll: return "2턴간 전투에서 상대보다 숫자가 낮게 나오면 자기 주사위 한 번 더 굴림"
        case .opponentMinus: return "2턴간 전투에서 상대 주사위 합 -6"
        case .ggg: return "배정된 체스맨 없음"
        }
    }

    // 게이지 최대치. ABL 파일 오프셋 252의 u32 전수값이다
    // (Dice.dll 로더 0x1110). 충전은 이동 1칸당 원시값 +1이라
    // 최대치가 클수록 느리게 찬다.
    var gaugeCap: Int {
        switch self {
        case .intellectC, .intellectB: return 34
        case .intellectA, .attackC, .defenseB, .raider, .keeperC:
            return 40
        case .moveC, .gaugeMinus50: return 42
        case .moveB, .teamIntellect, .attackA, .duckFeet, .reroll, .opponentMinus:
            return 50
        case .moveA, .teleport, .freeWarp: return 55
        case .attackB, .keeper: return 45
        case .moveD: return 30
        case .destroy: return 60
        case .defenseC: return 36
        case .defenseA, .selfDestruct: return 44
        case .ggg: return 123
        case .block: return 54
        case .change, .peace: return 48
        case .evenCurse: return 38
        case .armageddon: return 39
        case .valkyrie: return 52
        case .oddCurse: return 37
        case .curseTile: return 43
        case .gs, .destroyBlock: return 74
        case .exWarp: return 66
        }
    }

    // FreeWarp/ExWarp는 후방도 고를 수 있다. 음수는 후방,
    // 양수는 전방이며 0은 목적지가 없어 발동 단계에서 거부한다.
    // 기존 UI의 양수 parameter(1~4/1~6)는 그대로 호환된다.
    var parameterRange: ClosedRange<Int>? {
        switch self {
        case .freeWarp: return -4...4
        case .exWarp: return -6...6
        default: return nil
        }
    }
}

extension Chessman {
    var ability: AbilityKind? { AbilityKind(rawValue: abilityID) }
}

// 지속 효과. remainingTurns는 소유 플레이어 턴 시작마다 줄어든다.
// 발동한 턴을 포함해 세므로 1턴 효과는 다음 자기 턴 시작에 사라진다.
struct TimedEffect: Codable, Equatable {
    enum Kind: String, Codable {
        case attackDice, defenseDice, moveDice
        case attackFinal, defenseFinal, moveFinal, intellect, teamIntellect
        case fixedAttack, fixedDefense
        case valkyrie, duckFeet, change, oddCurse, evenCurse, selfDestruct
        case reroll, opponentMinus
        case keeperAura, raiderAura, goddessShoes, peace, wisdomRing

        // 말 전체에 걸리는 효과. 멤버가 달라도 중첩하지 않고
        // 가장 강한 하나만 적용하며, 재발동/합류 시 교체한다.
        // 공격/방어/지력/고정 주사위는 참가 멤버(source)별이다.
        var isUnitWide: Bool {
            switch self {
            case .moveDice, .moveFinal, .teamIntellect,
                 .valkyrie, .duckFeet, .change, .oddCurse,
                 .evenCurse, .selfDestruct, .keeperAura,
                 .raiderAura, .goddessShoes, .peace, .reroll,
                 .opponentMinus:
                return true
            case .attackDice, .defenseDice, .attackFinal,
                 .defenseFinal, .intellect, .fixedAttack,
                 .fixedDefense, .wisdomRing:
                return false
            }
        }
    }

    let kind: Kind
    var remainingTurns: Int
    let magnitude: Int
    let sourceMemberID: Int
    var position: NodeRef? = nil // Keeper 어빌리티의 발동 타일
}

struct RouteNode: Hashable, Codable, Equatable {
    let x: Int
    let y: Int
    let tile: TileKind
    let linkType: Int
    let linkRoute: Int
    let linkNode: Int
}

struct NodeRef: Hashable, Codable, Equatable {
    let route: Int
    let index: Int
}

struct RouteGraph: Equatable {
    let routes: [[RouteNode]]

    var start: NodeRef { NodeRef(route: 0, index: 0) }

    func node(_ ref: NodeRef) -> RouteNode {
        routes[ref.route][ref.index]
    }

    // 워프(10)/합류(14) 도착 노드. 분기 경로는 공유
    // 시작 노드를 빼고 저장되지만 연결노드는 공유 시작
    // 포함 전체 번호라, 분기 도착만 저장 인덱스로 -1
    // 한다(원본 맵 25개 전수: 합류 좌표 66/66, 워프
    // 도착 타일 일치). 그래프 자체는 원본 값을 유지해
    // 구버전 저장과 그래프 동등 검사가 깨지지 않는다.
    func linkTarget(_ node: RouteNode) -> NodeRef {
        let index = (node.linkType == 10 || node.linkType == 14)
            && node.linkRoute > 0 && node.linkNode > 0
            ? node.linkNode - 1 : node.linkNode
        return NodeRef(route: node.linkRoute, index: index)
    }

    func contains(_ ref: NodeRef) -> Bool {
        routes.indices.contains(ref.route)
            && routes[ref.route].indices.contains(ref.index)
    }

    // 같은 말판인지 좌표로 판정한다. 분기 합류 지점처럼
    // 경로/인덱스가 달라도 좌표가 같은 노드가 전 맵에 66곳
    // 있어, NodeRef 동등성만으로는 같은 칸의 상대 말을
    // 놓치고 뚫고 지나간다.
    func sameCell(_ a: NodeRef, _ b: NodeRef) -> Bool {
        guard contains(a), contains(b) else { return a == b }
        let na = node(a)
        let nb = node(b)
        return na.x == nb.x && na.y == nb.y
    }

    // 한 칸 이동으로 갈 수 있는 다음 노드들. 분기 노드면 2개다.
    func successors(of ref: NodeRef) -> [NodeRef] {
        let nodes = routes[ref.route]
        let node = nodes[ref.index]
        if node.linkType == 11 {
            var out: [NodeRef] = []
            if ref.index + 1 < nodes.count {
                out.append(NodeRef(route: ref.route, index: ref.index + 1))
            }
            let branch = NodeRef(route: node.linkRoute, index: 0)
            if contains(branch) { out.append(branch) }
            return out
        }
        if ref.index + 1 < nodes.count {
            return [NodeRef(route: ref.route, index: ref.index + 1)]
        }
        if node.linkType == 14 {
            let merged = linkTarget(node)
            return contains(merged) ? [merged] : []
        }
        return []
    }

    // 연결 종류 12인 더미 노드는 말판 사이를 잇는 통과 노드라
    // 칸수를 세지 않는다. 진입 비용이 0이고, 빠져나와 다음
    // 실제 칸에 들어갈 때 1칸을 센다. 그래서 더미 칸에
    // 착지/목적지 선택으로 멈추지 않는다.
    func isDummyConnector(_ ref: NodeRef) -> Bool {
        guard contains(ref) else { return false }
        let node = node(ref)
        return node.linkType == 12 && node.tile == .dummy
    }

    func stepCost(to ref: NodeRef) -> Int {
        isDummyConnector(ref) ? 0 : 1
    }

    // 합류 노드(연결14)와 같은 좌표 본경로 노드 사이는
    // 같은 칸이라 이동 칸수를 세지 않는다(50회차).
    // 세면 착지 타일·조우가 같은 좌표에서 재발동하고
    // 후퇴 첫 걸음이 제자리에서 소모된다.
    func stepCost(from: NodeRef, to ref: NodeRef) -> Int {
        if from != ref, sameCell(from, ref) { return 0 }
        return stepCost(to: ref)
    }

    // 목표까지 최단 거리(칸수). 더미 연결 노드 진입은 0칸이다.
    // 워프는 착지한 칸에서 도착 칸으로 비용 없이 이어지므로
    // 간선에 넣는다. 넣지 않으면 AI가 워프 지름길을 평가하지
    // 못해 목표 거리가 실제보다 크게 잡힌다.
    func goalDistances(includeWarp: Bool = true) -> [NodeRef: Int] {
        // 역방향 간선: (이전 노드, 그 간선 비용)
        var reverse: [NodeRef: [(NodeRef, Int)]] = [:]
        for (routeIndex, route) in routes.enumerated() {
            for index in route.indices {
                let ref = NodeRef(route: routeIndex, index: index)
                for next in successors(of: ref) {
                    reverse[next, default: []].append(
                        (ref, stepCost(from: ref, to: next)))
                }
                let node = route[index]
                if includeWarp, node.tile.isWarp, node.linkType == 10 {
                    let target = linkTarget(node)
                    if contains(target) {
                        reverse[target, default: []].append((ref, 0))
                    }
                }
            }
        }
        var dist: [NodeRef: Int] = [:]
        var frontier: [NodeRef] = []
        for (routeIndex, route) in routes.enumerated() {
            for (index, node) in route.enumerated() where node.tile == .goal {
                let ref = NodeRef(route: routeIndex, index: index)
                dist[ref] = 0
                frontier.append(ref)
            }
        }
        // 간선 비용이 0(더미 진입/워프)/1이라 다익스트라로 푼다.
        // 노드 수가 맵당 수백 개 이하라 단순 선택으로 충분하다.
        var settled: Set<NodeRef> = []
        while !frontier.isEmpty {
            let current = frontier.min {
                (dist[$0] ?? Int.max) < (dist[$1] ?? Int.max)
            }!
            frontier.removeAll { $0 == current }
            guard settled.insert(current).inserted else { continue }
            for (prev, cost) in reverse[current] ?? [] {
                let candidate = (dist[current] ?? 0) + cost
                if candidate < (dist[prev] ?? Int.max) {
                    dist[prev] = candidate
                    frontier.append(prev)
                }
            }
        }
        // dist는 "그 칸에 착지했을 때"의 거리라 워프 칸은
        // 도착 칸 거리와 같다. 그러나 이미 워프 칸에 서 있는
        // 말은 워프가 다시 발동하지 않으므로, 반환값은 서 있는
        // 위치 기준 거리로 바꾼다: 다음 칸으로 한 걸음 + 그
        // 칸에 착지했을 때의 거리(dist). 착지 칸이 워프면
        // dist가 도착 칸 거리라 워프 지름길은 그대로 반영된다.
        var standing: [NodeRef: Int] = [:]
        for (routeIndex, route) in routes.enumerated() {
            for (index, node) in route.enumerated() {
                let ref = NodeRef(route: routeIndex, index: index)
                if node.tile == .goal {
                    standing[ref] = 0
                    continue
                }
                let options = successors(of: ref).compactMap { next in
                    dist[next].map { stepCost(from: ref, to: next) + $0 }
                }
                if let best = options.min() {
                    standing[ref] = best
                } else if let landed = dist[ref] {
                    standing[ref] = landed
                }
            }
        }
        return standing
    }
}

// 그래프 디코딩 상한. 검증 전에 거대한 그래프로
// goalDistances가 오래 돌지 않게 막는다.
extension RouteGraph: Codable {
    private enum CodingKeys: String, CodingKey { case routes }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 198-3: 경로·노드 상한을 넘으면 전체를 만들지
        // 않고 디코딩을 중단한다.
        var outer = try container.nestedUnkeyedContainer(
            forKey: .routes)
        var decoded: [[RouteNode]] = []
        var total = 0
        while !outer.isAtEnd {
            guard decoded.count < 64 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .routes, in: container,
                    debugDescription: "맵 그래프가 너무 커")
            }
            var inner = try outer.nestedUnkeyedContainer()
            var route: [RouteNode] = []
            while !inner.isAtEnd {
                guard route.count < 1000, total < 10_000 else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .routes, in: container,
                        debugDescription: "맵 그래프가 너무 커")
                }
                route.append(try inner.decode(RouteNode.self))
                total += 1
            }
            guard !route.isEmpty else {
                throw DecodingError.dataCorruptedError(
                    forKey: .routes, in: container,
                    debugDescription: "맵 그래프가 너무 커")
            }
            decoded.append(route)
        }
        guard !decoded.isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: .routes, in: container,
                debugDescription: "맵 그래프가 너무 커")
        }
        routes = decoded
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(routes, forKey: .routes)
    }
}

private struct BoundedDictKey: CodingKey {
    var stringValue: String
    var intValue: Int? { Int(stringValue) }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { stringValue = String(intValue) }
}

// 181-5: 중첩 배열·딕셔너리도 검증 전에 전부 만들지
// 않게 개수 상한을 넘으면 디코딩을 중단한다.
extension KeyedDecodingContainer {
    func boundedArray<T: Decodable>(
        _ type: T.Type, forKey key: Key, limit: Int
    ) throws -> [T] {
        var nested = try nestedUnkeyedContainer(forKey: key)
        var result: [T] = []
        while !nested.isAtEnd {
            if result.count >= limit {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: self,
                    debugDescription: "배열 개수 상한 초과")
            }
            result.append(try nested.decode(T.self))
        }
        return result
    }

    func boundedArrayIfPresent<T: Decodable>(
        _ type: T.Type, forKey key: Key, limit: Int
    ) throws -> [T]? {
        guard contains(key),
              !(try decodeNil(forKey: key)) else { return nil }
        return try boundedArray(type, forKey: key, limit: limit)
    }

    func boundedDictionary<K: Decodable & Hashable,
                           V: Decodable>(
        _ type: [K: V].Type, forKey key: Key, limit: Int
    ) throws -> [K: V] {
        // 191-8: 전체를 먼저 만들지 않고 상한을 넘으면
        // 디코딩을 중단한다. Int 키는 JSON 객체, 그 외
        // 키는 키·값 교대 배열로 인코딩되므로 양쪽을 본다.
        if let keyed = try? nestedContainer(
            keyedBy: BoundedDictKey.self, forKey: key) {
            guard keyed.allKeys.count <= limit else {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: self,
                    debugDescription: "딕셔너리 개수 상한 초과")
            }
            var result: [K: V] = [:]
            for entryKey in keyed.allKeys {
                guard let parsed = Int(entryKey.stringValue),
                      let dictKey = (parsed as Any) as? K else {
                    throw DecodingError.dataCorruptedError(
                        forKey: key, in: self,
                        debugDescription: "딕셔너리 키 형식 오류")
                }
                result[dictKey] = try keyed.decode(
                    V.self, forKey: entryKey)
            }
            return result
        }
        var nested = try nestedUnkeyedContainer(forKey: key)
        var result: [K: V] = [:]
        while !nested.isAtEnd {
            if result.count >= limit {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: self,
                    debugDescription: "딕셔너리 개수 상한 초과")
            }
            let entryKey = try nested.decode(K.self)
            let entryValue = try nested.decode(V.self)
            result[entryKey] = entryValue
        }
        return result
    }

    func boundedDictionaryIfPresent<K: Decodable & Hashable,
                                    V: Decodable>(
        _ type: [K: V].Type, forKey key: Key, limit: Int
    ) throws -> [K: V]? {
        guard contains(key),
              !(try decodeNil(forKey: key)) else { return nil }
        return try boundedDictionary(
            type, forKey: key, limit: limit)
    }
}

// 시드 RNG. 같은 시드와 행동 로그면 같은 결과가 재현된다.
struct SeededRNG: Codable {
    private var state: UInt64

    // 방 대전 동기화 체크섬용. 상태 자체를 바꾸지는 않는다.
    var stateValue: UInt64 { state }

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    private enum CodingKeys: String, CodingKey { case state }

    // 183-7: 상태 0인 조작 저장도 초기화 가드를 거친다.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        let decoded = try container.decode(
            UInt64.self, forKey: .state)
        state = decoded == 0
            ? 0x9E37_79B9_7F4A_7C15 : decoded
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(
            keyedBy: CodingKeys.self)
        try container.encode(state, forKey: .state)
    }

    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        // 129회차 3번: 거부 표본으로 모듈로 편향 제거.
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        if span == 0 { return range.lowerBound }
        let limit = UInt64.max - (UInt64.max % span) - 1
        var value = nextUInt64()
        while value > limit { value = nextUInt64() }
        return range.lowerBound + Int(value % span)
    }

    mutating func die(sides: Int) -> Int {
        int(in: 1...sides)
    }
}

enum GameAction: Codable, Equatable {
    case roll(unit: Int) // 움직일 말(합류한 파티 포함) 인덱스
    case chooseBranch(Int) // successors 중 선택한 인덱스
    case chooseJoin(Bool) // 아군과 만났을 때 합류 여부
    // 자기 턴 카드 사용. parameter는 날개/4칸 전후진의 이동 칸수다.
    case useCard(cardID: Int, unit: Int, parameter: Int)
    // 게이지 100% 어빌리티 발동. parameter는 FreeWarp/ExWarp 칸수다.
    case useAbility(memberID: Int, unit: Int, parameter: Int)
    case battleCard(cardID: Int) // 전투 중 카드 사용
    case passBattle // 전투 중 카드 사용을 넘김
}

// UI가 효과음으로 바꿔 재생하는 의미 단위 큐. 파일 매핑은 앱 쪽에 둔다.
enum SoundCue: String, Codable, Equatable {
    case dice, move, branch, joinPrompt, join, declineJoin
    case battle, card, tile, warp, jail, blessing, curse
    case ability, win, lose, goal
}

// 말 하나. 체스맨 1~3명이 합류한 파티가 한 말로 움직인다.
// members[0]=공격 위치, [1]=방어 위치, [2]=지력 위치.
struct UnitState: Identifiable {
    let id: Int
    var members: [Chessman]
    var position: NodeRef
    var history: [NodeRef] // 지나온 칸, 후진에 쓴다
    var jailedTurns: Int
    var nextRollBias: Int // 1=높은 눈, -1=낮은 눈, 0=없음
    // 시작 칸을 떠난 적이 있는지. 구버전 저장 호환용으로
    // 남긴다. 시작 칸 조우는 이 값과 무관하게 판정하지
    // 않는다(빌드 #35 피드백).
    var hasLeftStart: Bool = false
    var effects: [TimedEffect] = []
    // 순간이동 뒤 공/방 주사위 영구 감소. 체스맨 ID별 감소량이다.
    var permanentDicePenalty: [Int: Int] = [:]

    var leader: Chessman { members[0] }

    // 팀 이동 주사위 개수 = 멤버 이동 개수의 최솟값, 면수 =
    // 최댓값이다(Dice.dll 0x4280/0x42e0). 한 명이라도 6면체면
    // 팀은 6면체이고, 전원 2개일 때만 4면체 2개가 된다.
    var moveDiceCount: Int {
        max(1, members.map(\.moveDice).min() ?? 1)
    }
    var moveDiceSides: Int {
        members.map(\.moveDiceSides).max() ?? 6
    }

    // 순간이동 패널티는 발동 멤버가 지원 위치로 밀려도
    // 사라지지 않게 말 전체에 적용한다.
    var totalDicePenalty: Int {
        permanentDicePenalty.values.reduce(0, +)
    }
    var attackDiceCount: Int {
        // 순간이동 영구 감소에도 하한 1이 있다(0xebc3).
        // 패널티는 발동 멤버 본인 몫만 참가 위치에서
        // 차감한다. 멤버 합산으로 공·방 양쪽에서 같은
        // 합계를 빼는 원본 근거가 없어 보수적으로
        // 참가자 기준으로 적용한다(85회차, 부분).
        let base = members[0].attackDice
        return base <= 0 ? 0
            : max(1, base
                - (permanentDicePenalty[members[0].id] ?? 0))
    }
    var defenseDiceCount: Int {
        let member = members.count > 1 ? members[1] : members[0]
        return member.defenseDice <= 0 ? 0
            : max(1, member.defenseDice
                - (permanentDicePenalty[member.id] ?? 0))
    }
    var hasPeace: Bool { hasEffect(.peace) }

    func effectMagnitude(_ kind: TimedEffect.Kind,
                         sourceMemberID: Int? = nil) -> Int {
        let matching = effects.filter {
            $0.kind == kind
                && (sourceMemberID == nil || $0.sourceMemberID == sourceMemberID)
        }
        // 지속효과는 중첩하지 않는다. 강한 단기 효과가
        // 끝나면 약한 장기 효과가 남도록 addEffect가 둘을
        // 유지하므로, 여기서는 가장 강한 하나만 센다.
        // 지혜의반지만 누적이다.
        if kind == .wisdomRing {
            return matching.reduce(0) { $0 + $1.magnitude }
        }
        return matching.map(\.magnitude).max() ?? 0
    }

    func hasEffect(_ kind: TimedEffect.Kind) -> Bool {
        effects.contains { $0.kind == kind }
    }

    // Keeper 어빌리티는 발동한 타일에 머물 때만 강제 전투가 된다.
    // 같은 좌표에 NodeRef가 다른 노드가 66곳 있어 좌표로 비교한다.
    func keeperAuraActive(graph: RouteGraph) -> Bool {
        effects.contains {
            $0.kind == .keeperAura
                && ($0.position.map { graph.sameCell($0, position) }
                    ?? false)
        }
    }

    // 직접 전투에 참가하지 않은 체스맨의 지력 지원 합.
    // 공격 참가자는 members[0], 방어 참가자는 2인 이상일 때
    // members[1]이다. 지원자마다 컵 역할 속성 보정(맵 속성과
    // 맞으면 +2, 반대면 -2)이 붙고 기여도는 0~9로 제한된다
    // (Dice.dll 0x10f40, 0x11220).
    func intellectSupport(attacking: Bool,
                          mapAttribute: ChessmanAttribute = .none) -> Int {
        let participant = attacking || members.count == 1 ? 0 : 1
        var total = 0
        for (index, member) in members.enumerated() {
            let bonus = effectMagnitude(.intellect, sourceMemberID: member.id)
                + effectMagnitude(.teamIntellect)
            if index != participant {
                let attributeBonus = GameEngine.attributeBonus(
                    member: member, role: .cup,
                    mapAttribute: mapAttribute)
                // 지원 위치의 지혜의반지도 지력 지원에 들어간다.
                let rings = effectMagnitude(
                    .wisdomRing, sourceMemberID: member.id)
                total += max(0, min(9,
                    member.intellect + bonus + rings + attributeBonus))
            } else if members.count == 1 {
                // 솔로 지력 어빌리티는 최종값 보정으로 적용한다.
                // 참가자 유효 지력은 상한 9다(49회차).
                total += min(bonus,
                             max(0, 9 - member.intellect))
            } else {
                // 팀 지력+는 참가 멤버에게도 적용된다
                // (설명: 팀 전원 +3). 방어 참가자(members[1])의
                // 본인 지력 등급도 방어 전투에 적용한다.
                // 공격 참가자(리더) 등급은 발동이 막혀 있어
                // 여기서 세지 않는다. 방어 참가자 합산분도
                // 유효 지력 상한 9 안에서만 센다(49회차).
                var participantBonus =
                    effectMagnitude(.teamIntellect)
                if index == 1 {
                    participantBonus += effectMagnitude(
                        .intellect, sourceMemberID: member.id)
                }
                total += min(participantBonus,
                             max(0, 9 - member.intellect))
            }
        }
        return total
    }

    // 지혜의반지 누적. 참가 체스맨 지력 상한 9까지만 더해진다.
    // 팀 지력+가 참가자에게 주는 +3도 같은 상한 안에서 세므로,
    // 반지는 상한에서 팀 지력 몫을 뺀 만큼만 더해진다.
    // 참가자 지력 보정 중 상한 9 안에서 세는 몫.
    // 솔로와 방어 참가자는 본인 지력 등급+팀 지력+,
    // 공격 참가자(리더)는 팀 지력+만이다.
    func participantIntellectBonus(attacking: Bool) -> Int {
        let participant = attacking || members.count == 1
            ? members[0] : members[1]
        var bonus = effectMagnitude(.teamIntellect)
        if members.count == 1 || !attacking {
            bonus += effectMagnitude(
                .intellect, sourceMemberID: participant.id)
        }
        // 반지 몫 계산도 같은 상한 9를 쓴다(49회차).
        return min(bonus, max(0, 9 - participant.intellect))
    }

    func wisdomRingBonus(attacking: Bool) -> Int {
        let participant = attacking || members.count == 1
            ? members[0] : members[1]
        let rings = effectMagnitude(.wisdomRing,
                                    sourceMemberID: participant.id)
        return max(0, min(rings,
                          9 - participant.intellect
                            - participantIntellectBonus(
                                attacking: attacking)))
    }
}

// 171~178회차: 무장 전투 효과 집합. 재굴림·상대 주사위-6는
// 참가 멤버 본인 출처일 때만, 나머지는 말 전체 효과다.
struct ArmedBattleEffects {
    var change = false
    var duckFeet = false
    var oddCurse = false
    var evenCurse = false
    var selfDestruct = false
    var opponentMinus = false
    var valkyrie = false
    var reroll = false

    func union(_ other: ArmedBattleEffects) -> ArmedBattleEffects {
        var result = self
        result.change = change || other.change
        result.duckFeet = duckFeet || other.duckFeet
        result.oddCurse = oddCurse || other.oddCurse
        result.evenCurse = evenCurse || other.evenCurse
        result.selfDestruct = selfDestruct || other.selfDestruct
        result.opponentMinus = opponentMinus || other.opponentMinus
        result.valkyrie = valkyrie || other.valkyrie
        result.reroll = reroll || other.reroll
        return result
    }
}

extension UnitState {
    func armedBattleEffects(attacking: Bool) -> ArmedBattleEffects {
        let participant = attacking || members.count == 1
            ? members[0] : members[1]
        var result = ArmedBattleEffects()
        result.change = hasEffect(.change)
        result.duckFeet = hasEffect(.duckFeet)
        result.oddCurse = hasEffect(.oddCurse)
        result.evenCurse = hasEffect(.evenCurse)
        result.selfDestruct = hasEffect(.selfDestruct)
        result.valkyrie = hasEffect(.valkyrie)
        result.opponentMinus = effects.contains {
            $0.kind == .opponentMinus
                && $0.sourceMemberID == participant.id
        }
        result.reroll = effects.contains {
            $0.kind == .reroll
                && $0.sourceMemberID == participant.id
        }
        return result
    }
}

struct PlayerState: Identifiable, Codable {
    let id: Int
    let kind: PlayerKind
    var displayName: String = "" // 나 / 컴퓨터 1 / 컴퓨터 2 ...
    var units: [UnitState] // 데려온 체스맨이 따로 출발한 말들
    var activeUnitIndex: Int
    var cards: [CardKind]
    // 체스맨별 게이지 원시값. 최대치는 어빌리티별 cap(30~74)이고
    // 이동 1칸당 +1 충전된다(Dice.dll 0xe090, ABL +252).
    // 구버전 저장에는 없어 옵셔널로 둔다.
    var memberGauges: [Int: Int]? = nil
    var wisdomRings: Int = 0 // 구버전 저장 호환용, 이제 쓰지 않는다
    var peaceTurns: Int = 0 // 구버전 저장 호환용, 이제 쓰지 않는다
    var armageddonTurns: Int = 0 // 구버전 저장 호환용, 이제 쓰지 않는다
    var cardUsedThisTurn: Bool = false
    // 어빌리티는 턴당 한 번만 발동한다(원본 제한 미확정이라
    // 채택한 규칙). 구버전 저장에는 없어 옵셔널이다.
    var abilityUsedThisTurn: Bool? = nil
    // 팀플레이 팀 번호(0부터). nil이면 노멀(팀 없음)이다.
    // 구버전 저장에는 없어 옵셔널로 둔다.
    var team: Int? = nil

    // UI 표시용: 로스터 중 가장 찬 게이지의 퍼센트.
    var abilityGauge: Int {
        roster.map { gaugePercent(member: $0) }.max() ?? 0
    }

    func gaugeRaw(member: Chessman) -> Int {
        memberGauges?[member.id] ?? 0
    }

    func gaugePercent(member: Chessman) -> Int {
        let cap = member.ability?.gaugeCap ?? 50
        return cap > 0 ? min(100, gaugeRaw(member: member) * 100 / cap) : 0
    }

    func gaugeFull(member: Chessman) -> Bool {
        gaugeRaw(member: member) >= (member.ability?.gaugeCap ?? 50)
    }

    var activeUnit: UnitState { units[activeUnitIndex] }
    var leader: Chessman { activeUnit.leader }
    var party: [Chessman] { activeUnit.members }
    var roster: [Chessman] { units.flatMap(\.members) }

    // 아래는 현재 움직이는 말에 대한 편의 접근이다.
    var position: NodeRef {
        get { units[activeUnitIndex].position }
        set { units[activeUnitIndex].position = newValue }
    }
    var history: [NodeRef] {
        get { units[activeUnitIndex].history }
        set { units[activeUnitIndex].history = newValue }
    }
    var jailedTurns: Int {
        get { units[activeUnitIndex].jailedTurns }
        set { units[activeUnitIndex].jailedTurns = newValue }
    }
    var nextRollBias: Int {
        get { units[activeUnitIndex].nextRollBias }
        set { units[activeUnitIndex].nextRollBias = newValue }
    }
    var moveDiceCount: Int { activeUnit.moveDiceCount }
    var attackDiceCount: Int { activeUnit.attackDiceCount }
    var defenseDiceCount: Int { activeUnit.defenseDiceCount }
    func intellectSupport(attacking: Bool,
                          mapAttribute: ChessmanAttribute = .none) -> Int {
        activeUnit.intellectSupport(attacking: attacking,
                                    mapAttribute: mapAttribute)
    }
}

// 체스맨 선택 규칙. 예산은 방장이 정하는 값이라 선택지로 둔다.
enum PartyRules {
    static let maxRoster = 4
    static let maxPartySize = 3
    static let budgets = [400, 500, 600]
    static let defaultBudget = 500

    static func totalSummonPoint(_ roster: [Chessman]) -> Int {
        roster.reduce(0) { $0 + $1.summonPoint }
    }

    // 선택 가능한 체스맨인지. 프라이오스_슈퍼슬라임_(CHR 156)은
    // 소환수치 1(다음으로 낮은 값이 64), 공6/방6/이동2/지력5로
    // 상한급 능력치에 OBS 1222가 없는 유일한 소환 가능 체스맨이라
    // 테스트 데이터로 보고 선택 풀에서 제외한다. 고르곤(CHR 113)은
    // 소환수치 0/이동 0/OBS 1168 없음이라 이미 제외된다.
    // 하한 50은 컴퓨터 파티 풀과 같은 기준이다(추정).
    static func isSelectable(_ chessman: Chessman) -> Bool {
        // 171-3: 알 수 없는 어빌리티 ID는 세이브 검증에서
        // 거부되므로 선택 풀에서도 제외한다(900은 destroyBlock).
        chessman.summonPoint >= 50 && chessman.moveDice > 0
            && (chessman.ability != nil
                || chessman.abilityID == 900)
    }

    // ID 목록 검증. 카탈로그에 없는 ID가 있으면 개수가
    // 줄어드는 compactMap 함정을 피하려고 먼저 거른다.
    static func isValid(rosterIDs: [Int],
                        catalog: [Int: Chessman],
                        budget: Int) -> Bool {
        guard !catalog.isEmpty,
              rosterIDs.allSatisfy({ catalog[$0] != nil })
        else { return false }
        return isValid(roster: rosterIDs.compactMap { catalog[$0] },
                       budget: budget)
    }

    static func isValid(roster: [Chessman], budget: Int) -> Bool {
        !roster.isEmpty
            && roster.count <= maxRoster
            && Set(roster.map(\.id)).count == roster.count
            && roster.allSatisfy(isSelectable)
            && totalSummonPoint(roster) <= budget
    }

    // 컴퓨터 파티 구성: 같은 예산 안에서 공격/방어/지력 역할을
    // 골고루 채우는 균형 정책. 시드가 같으면 같은 구성이 나온다.
    // excluding에 든 체스맨(사람 파티와 먼저 짜인 컴퓨터 파티)은
    // 고르지 않는다. 다인전에서 같은 체스맨이 중복되지 않게 하기 위함이다.
    static func computerRoster(from chessmen: [Chessman],
                               budget: Int, seed: UInt64,
                               excluding: Set<Int> = []) -> [Chessman] {
        let available = chessmen.filter { !excluding.contains($0.id) }
        let pool = available.filter {
            isSelectable($0) && $0.summonPoint <= budget
        }
        // 예산 이하 후보가 없으면 예산을 넘는 폴백을
        // 반환하지 않는다(82회차).
        guard !pool.isEmpty else { return [] }
        var roster: [Chessman] = []
        var remaining = budget
        // 역할 순서대로 한 명씩 고르고, 남은 자리 몫을 남겨 둔다.
        let roles: [(Chessman) -> Int] = [
            { $0.attackDice * 10 + $0.intellect },
            { $0.defenseDice * 10 + $0.intellect },
            { $0.intellect * 10 + $0.attackDice + $0.defenseDice },
            { ($0.attackDice + $0.defenseDice + $0.intellect) * 10 },
        ]
        // 남은 자리 예약은 서로 다른 체스맨 최소값 기준이다.
        // 최소 체스맨을 이미 뽑았으면 남은 최소가 더 커서
        // 전체 최소×자리수로 예약하면 마지막 자리를 못 채운다.
        func reserveAfterPicking(_ candidate: Chessman?,
                                 slotsLeft: Int) -> Int {
            guard slotsLeft > 0 else { return 0 }
            let taken = Set(roster.map(\.id))
                .union(candidate.map { [$0.id] } ?? [])
            let minima = pool
                .filter { !taken.contains($0.id) }
                .map(\.summonPoint).sorted()
            guard minima.count >= slotsLeft else {
                return Int.max / 4
            }
            return minima.prefix(slotsLeft).reduce(0, +)
        }
        for (slot, score) in roles.enumerated() {
            let slotsLeft = roles.count - slot - 1
            var candidates = pool.filter {
                !roster.contains($0)
                    && $0.summonPoint
                        + reserveAfterPicking($0,
                                              slotsLeft: slotsLeft)
                        <= remaining
            }
            if candidates.isEmpty {
                // 자리 예약이 실패해도 비싼 후보를 골라 뒤
                // 자리를 못 채우지 않는다. 남은 자리 몫을
                // 남기는 후보가 없으면 가장 싼 후보부터
                // 골라 인원 수를 우선한다(87회차).
                let affordable = pool.filter {
                    !roster.contains($0) && $0.summonPoint <= remaining
                }
                let cheapest = affordable
                    .map(\.summonPoint).min() ?? Int.max
                candidates = affordable.filter {
                    $0.summonPoint <= cheapest + 60
                }
            }
            let scored = candidates.map { candidate in
                // 속성/이동/어빌리티 다양성도 본다. 같은
                // 어빌리티 중복과 전원 이동 1개 구성을 피한다.
                // 무작위 0~1500은 역할 점수(주사위 1개=1000)를
                // 뒤집었다. 0~300으로 줄이고 소환 효율과
                // 어빌리티 강도(게이지 상한)를 함께 본다(69회차).
                // 게이지 상한이 클수록 칸당 +1 충전이 느리므로
                // 상한 자체를 가산하지 않고 충전 속도를 본다.
                // 성공 눈이 많은 후보는 어빌리티 타일 판정자
                // (마지막 멤버) 가치가 크다(85·91회차).
                var value = score(candidate) * 100
                    - candidate.summonPoint * 2
                    - ((candidate.ability?.gaugeCap ?? 50) - 30) * 3
                    // 183-8: 후보 순서·제외 여부에 밀리지 않게
                    // 시드·후보 ID·슬롯 해시로 무작위 가산을
                    // 정한다(같은 시드·같은 후보면 같은 값).
                    + Int((seed &+ UInt64(bitPattern: Int64(
                        candidate.id &* 2_654_435_761
                            &+ slot &* 97)) &* 2_862_933_555_777_941_757)
                        >> 33) % 301
                // 어빌리티 종류 자체의 가치를 본다(97회차 7번).
                // 상한 감점만으로는 GS·Destroy·Block·순간이동
                // 보유자가 이동 D급에 밀린다.
                switch candidate.ability {
                case .destroy, .block, .gs, .destroyBlock:
                    // 197-3: 합류 뒤 역할 슬롯과 맞지 않으면
                    // 솔로 기간 가치만 인정해 절반으로 본다.
                    let slotFits: Bool
                    switch candidate.ability {
                    case .destroy:
                        slotFits = slot == 0 || slot == 3
                    case .block:
                        slotFits = slot == 1 || slot == 3
                    default:
                        slotFits = slot != 2
                    }
                    value += slotFits ? 700 : 350
                case .teleport, .armageddon, .valkyrie:
                    value += 450
                case .gaugeMinus50, .change, .duckFeet,
                     .oddCurse, .evenCurse, .selfDestruct,
                     .raider, .keeper, .keeperC, .curseTile,
                     .peace, .reroll, .opponentMinus:
                    value += 300
                case .moveD:
                    break
                default:
                    value += 150
                }
                // 성공 눈은 마지막 멤버(판정자) 자리에서만
                // 가산한다(102회차 8번). 전원에게 주면
                // 공격·방어 슬롯 후보가 과대평가된다.
                // 129회차 2번: 판정자가 될 수 있는 슬롯에
                // 성공 눈을 가산한다. 3번째가 파티 판정자,
                // 4번째는 솔로 판정자다.
                let eyeWeight = slot == 2 ? 120
                    : slot == roles.count - 1 ? 60 : 30
                value += ((candidate.successMask ?? 0) & 0x3F)
                    .nonzeroBitCount * eyeWeight
                // 123회차 7번: 순간이동은 따로 출발해 각자
                // 쓸 수 있어 중복 감점을 적용하지 않는다.
                if candidate.ability != .teleport,
                   roster.contains(where: {
                    $0.abilityID == candidate.abilityID
                }) {
                    // 140회차 5번: 따로 출발해 각자 쓸 수
                    // 있는 무장형 중복은 감점을 줄인다.
                    // 184-8: 저주 타일·키퍼 C도 각자 다른
                    // 칸에 따로 설치할 수 있어 감점을 줄인다.
                    // 194-7: FreeWarp·ExWarp·발키리도 따로
                    // 출발한 말마다 쓸 수 있다.
                    let separatelyUsable: [AbilityKind] = [
                        .peace, .duckFeet, .change,
                        .oddCurse, .evenCurse,
                        .selfDestruct, .raider, .keeper,
                        .curseTile, .keeperC,
                        .freeWarp, .exWarp, .valkyrie]
                    value -= candidate.ability.map(
                        separatelyUsable.contains) ?? false
                        ? 300 : 1200
                }
                // 같은 역할군 어빌리티는 합류 뒤 참가 위치
                // 한 명만 쓸 수 있어 중복을 감점한다(89회차).
                func roleGroup(_ ability: AbilityKind?) -> Int {
                    switch ability {
                    // Destroy+Block·GS는 양쪽 고정을 걸어
                    // Destroy/Block과 겹친다(108회차 8번).
                    case .attackA, .attackB, .attackC, .destroy:
                        return 1
                    case .defenseA, .defenseB, .defenseC, .block:
                        return 2
                    case .intellectA, .intellectB, .intellectC,
                         .teamIntellect:
                        return 3
                    case .moveA, .moveB, .moveC, .moveD:
                        return 4
                    default:
                        return 0
                    }
                }
                let group = roleGroup(candidate.ability)
                if group != 0, roster.contains(where: {
                    roleGroup($0.ability) == group
                }) { value -= 500 }
                // 양쪽 고정(Destroy+Block·GS)과 한쪽 고정
                // (Destroy·Block)의 겹침도 감점한다(108회차 8번).
                let fixedKinds: [AbilityKind] = [
                    .destroy, .block, .destroyBlock, .gs]
                if let ability = candidate.ability,
                   fixedKinds.contains(ability),
                   roster.contains(where: {
                       $0.ability.map(fixedKinds.contains) ?? false
                   }) { value -= 500 }
                // 176-4: 이동 주사위 개수·면수별 가중 기대 이동으로
                // 가치를 매긴다(시라노 2d6=7.45, 나야트레이
                // 3d4=7.26, 일반 2d4=4.84, 1d6=3.73).
                let movePerDie: Double =
                    candidate.moveDiceSides == 6
                    ? 41.0 / 11.0 : 46.0 / 19.0
                let moveExpected = movePerDie
                    * Double(max(1, candidate.moveDice))
                value += Int(((moveExpected - 41.0 / 11.0)
                    * 300).rounded())
                // 합류 뒤 팀 이동(최솟값 개수·최댓값 면수)이
                // 좋아지는 후보도 가산한다.
                // 180-6: 합쳐서 3명을 넘는 말은 합류할 수
                // 없으므로 4번째 후보(로스터 3명)에게는 전원
                // 합류 기준 가산을 붙이지 않는다.
                if !roster.isEmpty, roster.count < 3 {
                    let teamCountBefore = max(1, roster
                        .map(\.moveDice).min() ?? 1)
                    let teamSidesBefore = roster
                        .map(\.moveDiceSides).max() ?? 6
                    let teamCountAfter = min(
                        teamCountBefore, max(1, candidate.moveDice))
                    let teamSidesAfter = max(
                        teamSidesBefore, candidate.moveDiceSides)
                    let perBefore: Double =
                        teamSidesBefore == 6
                        ? 41.0 / 11.0 : 46.0 / 19.0
                    let perAfter: Double =
                        teamSidesAfter == 6
                        ? 41.0 / 11.0 : 46.0 / 19.0
                    let teamGain = perAfter
                        * Double(teamCountAfter)
                        - perBefore * Double(teamCountBefore)
                    if teamGain > 0 {
                        value += Int((teamGain * 300).rounded())
                    }
                }
                // 합류 뒤 이동은 멤버 최솟값·면수 규칙이라
                // 이동 2개 셋에 1개 하나가 섞이면 팀 전체가
                // 1개 6면체로 떨어진다. 혼합 구성을 감점한다
                // (94회차).
                if !roster.isEmpty,
                   roster.contains(where: { $0.moveDice >= 2 })
                    != (candidate.moveDice >= 2) {
                    value -= 400
                }
                // 속성 다양성은 역할 위치와 맞을 때만 보정이
                // 붙으므로 슬롯 역할과 같은 속성만 가산한다
                // (96회차). 슬롯 0=검, 1=완드, 2=컵, 3=디스크.
                let slotRole: ChessmanAttribute =
                    slot == 0 ? .sword
                    : slot == 1 ? .wand
                    : slot == 2 ? .cup : .disk
                // 같은 속성이 다른 역할 슬롯에 있어도 이
                // 슬롯 역할 보정은 따로 붙는다(103회차 1번).
                // 중복 차단은 같은 슬롯 역할일 때만이다.
                if candidate.attribute == slotRole { value += 300 }
                return (chessman: candidate, value: value)
            }
            guard let pick = scored.max(by: { $0.value < $1.value })?.chessman
            else { break }
            roster.append(pick)
            remaining -= pick.summonPoint
        }
        if roster.isEmpty, let cheapest = pool.min(by: { $0.summonPoint < $1.summonPoint }) {
            roster = [cheapest]
        }
        return roster
    }
}

struct JoinPrompt: Equatable, Codable {
    let player: Int
    let activeUnitID: Int
    let candidateUnitID: Int
    let activeNames: [String]
    let candidateNames: [String]
    // 합류했을 때 실제 members 순서(members[0]=공격 위치부터).
    // 합류창 이름 나열은 이 순서를 쓴다. 구버전 저장에는 없어
    // 옵셔널이며, 없으면 candidateNames + activeNames로 대신한다.
    var resultingNames: [String]? = nil

    var orderedNames: [String] {
        // 181-8: 실제 joinedMembers 순서와 같은 폴백.
        resultingNames ?? (activeNames.count == 1
            ? candidateNames + activeNames
            : activeNames + candidateNames)
    }
}

// 키퍼. 상대가 이 칸에 들어오면 방어 주사위만큼 굴려 전투한다.
// owner가 -1이면 맵에 배치된 몬스터다(DMO 배치 + CHR 분류 3).
// 카드/어빌리티로 소환된 키퍼는 소유 플레이어 번호를 가진다.
struct KeeperState: Identifiable, Codable, Equatable {
    let id: Int
    let owner: Int
    let name: String
    let defenseDice: Int
    var position: NodeRef
    // 배치 몬스터의 DMO 오브젝트 ID(보드/전투 스프라이트).
    // 소환 키퍼도 소환 시점에 원본 OBS 번호를 넣어 둔다.
    // 구버전 저장은 nil이라 이름표로 복원한다.
    var objectID: Int? = nil
    // 배치 몬스터 속성(CHR 능력치[3] 원시값). 맵 배치
    // 생성 쪽에서 채우면 키퍼 전투에도 속성 보정이 붙는다.
    // 구버전 저장/미지정은 nil이다.
    var attributeRaw: Int? = nil

    var attribute: ChessmanAttribute {
        attributeRaw.flatMap(ChessmanAttribute.init(rawValue:))
            ?? .none
    }

    // 소환 키퍼 원본 OBS 번호. 원본 CHR 이름/OBS 대조:
    // 슬라임 CHR0105/1084, 박쥐 0106/1240, 좀비 0107/1086,
    // 해골병사 0108/1087, 고렘 0109/1088, 리치 0110/1089,
    // 마장기 0111/1092(CHR 이름은 "마장기 test"),
    // 아지다하카 0114/1090, 해골 선장 0122/1191.
    static let summonObjectIDs: [String: Int] = [
        "슬라임": 1084, "박쥐": 1240, "좀비": 1086,
        "해골병사": 1087, "고렘": 1088, "리치": 1089,
        "마장기": 1092, "아지다하카": 1090,
        "해골 선장": 1191,
    ]

    // 소환 키퍼 원본 CHR 속성(능력치[3]). 마장기 CHR0111만
    // 디스크(0), 나머지는 무속성(4)이다.
    static let summonAttributeRaws: [String: Int] = [
        "슬라임": 4, "박쥐": 4, "좀비": 4,
        "해골병사": 4, "고렘": 4, "리치": 4,
        "마장기": 0, "아지다하카": 4,
        "해골 선장": 4,
    ]

    var resolvedObjectID: Int? {
        objectID ?? Self.summonObjectIDs[name]
    }
}

// 왕폭탄. 소유자가 아닌 말이 밟으면 시작 지점으로 돌아간다.
struct BombState: Identifiable, Codable, Equatable {
    let id: Int
    let owner: Int
    var position: NodeRef
    // 설치 직후 그 칸을 떠나기 전까지는 설치자에게 발동하지
    // 않는다. 원본은 소유자 검사 없이 밟으면 발동한다(0x9290).
    var justInstalledBy: Int? = nil
    // 설치한 말 ID. 예외는 설치한 말에게만 적용된다.
    // 다른 자기 말이 밟으면 발동한다.
    var justInstalledUnitID: Int? = nil
}

// 전투 진행 상태. 주사위를 굴리기 전(발키리/자폭)과 굴린 뒤
// (체인지/오리발/홀짝 저주/자폭)에 양쪽이 한 번씩 카드를 낼 수 있다.
struct BattleContext: Equatable, Codable {
    enum Stage: String, Equatable, Codable {
        // preRoll: 양쪽 카드 제출. defenderRoll: 왼쪽(덮친 쪽)
        // 굴림 연출이 끝난 뒤 오른쪽(방어 측) ROLL 대기.
        // response: 양쪽 굴림 뒤 대응/판정.
        case preRoll, defenderRoll, response
    }

    let attacker: Int
    let attackerUnitID: Int
    let defenderPlayer: Int? // nil이면 소환 키퍼가 방어한다
    let defenderUnitID: Int?
    let keeperID: Int?
    let keeperName: String?
    let keeperDefenseDice: Int
    var keeperObjectID: Int? = nil
    // 키퍼 소유자(-1=맵 배치 몬스터). 아마게돈 반감/팀 제외
    // 판정에 쓴다. 구버전 저장에는 없어 옵셔널이다.
    var keeperOwner: Int? = nil
    var stage: Stage = .preRoll
    var decisionPlayer: Int
    var attackRolls: [Int] = []
    var defenseRolls: [Int] = []
    var attackTotal: Int = 0
    var defenseTotal: Int = 0
    var attackerValkyrie: Bool = false
    var defenderValkyrie: Bool = false
    var selfDestructBy: Int? = nil
    var usedCardPlayers: Set<Int> = []
    // 굴리기 전에 제출한 카드 효과(분류 8/9/11). 주사위를 굴린
    // 뒤 분류 순서대로 자동 발동한다(Dice.dll 0x10cf0).
    // 구버전 저장에는 없어 옵셔널로 둔다.
    var submittedEffects: [Int: String]? = nil
    // 제출 카드 ID. 양쪽 체인지처럼 발동이 억제되면 손패로 돌린다.
    var submittedCardIDs: [Int: Int]? = nil
    // 전투 게이지는 동점 재대결을 포함해 전투당 한 번만 충전한다.
    var gaugeCharged: Bool? = nil
    // 어빌리티로 무장한 전투 효과가 이번 전투에서 이미 발동했는지.
    var triggeredEffects: Set<String> = []
    // 고정 주사위 여부와 개수. Destroy(철가면)/Block(데미안)은
    // 4개 전부 6, 아마게돈 반감 대상이면 2개 전부 6이고,
    // GS(흑태자)는 현재 공/방 주사위 수만큼 전부 6이다.
    // 전투 시작 시점에 여부, 굴린 뒤 정확한 개수를 채워
    // BattleContext/연출이 읽을 수 있게 한다. 구버전 저장에는
    // 없어 옵셔널이다.
    var attackerFixedDice: Bool? = nil
    var defenderFixedDice: Bool? = nil
    var attackerFixedDiceCount: Int? = nil
    var defenderFixedDiceCount: Int? = nil
    // 아마게돈 반감까지 적용한 키퍼 방어 주사위 수.
    var effectiveKeeperDefenseDice: Int? = nil
    // 전투 게이지 충전 예정량(플레이어별 원시값). 자폭이
    // 확정되면 충전하지 않으려고 판정 뒤로 미뤄 둔다.
    var pendingGaugeCharges: [Int: Int]? = nil
    // 굴리기 전에 즉시 적용된 카드(발키리/자폭) ID. 자폭 시
    // 상대 카드만 손패로 돌리는 데 쓴다.
    var appliedBattleCardIDs: [Int: Int]? = nil
    // 고정 주사위 동점 재대결에서 고정 효과를 취소했는지.
    var fixedDiceCancelled: Bool? = nil
    // 전투 게이지 예정량을 첫 롤 기준으로 확정했는지.
    var gaugePendingLocked: Bool? = nil
    // 지력 지원+반지 몫(저주 파괴 시 깎지 않을 하한).
    var attackSupportTotal: Int? = nil
    var defenseSupportTotal: Int? = nil
    // 키퍼 속성 원시값(전투 시작 시점 복사).
    var keeperAttributeRaw: Int? = nil
    // 오리발 무효화를 발동한 플레이어. 카드 반환 방향을
    // 정한다. 구버전 저장에는 없어 옵셔널이다.
    var nullifiedBy: Int? = nil
    // 이동을 시작하는 칸에서 걸린 전투인지. 이기면 남은
    // 이동을 이어간다. 구버전 저장에는 없어 옵셔널이다.
    var movementStartBattle: Bool? = nil
    // 후퇴 중 키퍼와 걸린 전투인지. 이긴 뒤 같은 칸 상대와
    // 새 전투를 걸지 않는다. 구버전 저장에는 없어 옵셔널이다.
    var retreatingBattle: Bool? = nil
    // 방어 측 발키리 추가 주사위를 이미 굴렸는지. 방어 측
    // 카드 결정은 후공 ROLL 단계라, 카드 발키리는 오른쪽
    // 공개 시점에 추가 주사위를 굴린다. 구버전 저장에는
    // 없어 옵셔널이다.
    var defenderValkyrieDiceApplied: Bool? = nil

    var defenderLabel: String { keeperName ?? "상대" }
    var attackerHasFixedDice: Bool { attackerFixedDice ?? false }
    var defenderHasFixedDice: Bool { defenderFixedDice ?? false }
}

enum GamePhase: Equatable, Codable {
    case awaitingRoll(player: Int)
    case awaitingBranch(player: Int, unit: Int, options: [NodeRef], remainingSteps: Int)
    case awaitingJoin(player: Int, prompt: JoinPrompt)
    case awaitingBattle(player: Int, context: BattleContext)
    case finished(winner: Int)

    // 195-8: 합성 Codable 형식({"awaitingBranch":{...}})은
    // 그대로 유지하되 options는 상한을 넘기기 전에 중단한다.
    // 실제 후계 칸은 최대 2개라 8개면 충분하다.
    private enum CodingKeys: String, CodingKey {
        case awaitingRoll, awaitingBranch, awaitingJoin
        case awaitingBattle, finished
    }
    private enum RollKeys: String, CodingKey { case player }
    private enum BranchKeys: String, CodingKey {
        case player, unit, options, remainingSteps
    }
    private enum JoinKeys: String, CodingKey {
        case player, prompt
    }
    private enum BattleKeys: String, CodingKey {
        case player, context
    }
    private enum FinishedKeys: String, CodingKey { case winner }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        guard container.allKeys.count == 1,
              let key = container.allKeys.first else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "phase"))
        }
        switch key {
        case .awaitingRoll:
            let nested = try container.nestedContainer(
                keyedBy: RollKeys.self, forKey: key)
            self = .awaitingRoll(
                player: try nested.decode(
                    Int.self, forKey: .player))
        case .awaitingBranch:
            let nested = try container.nestedContainer(
                keyedBy: BranchKeys.self, forKey: key)
            let player = try nested.decode(
                Int.self, forKey: .player)
            let unit = try nested.decode(
                Int.self, forKey: .unit)
            var optionsContainer = try nested
                .nestedUnkeyedContainer(forKey: .options)
            var options: [NodeRef] = []
            while !optionsContainer.isAtEnd {
                guard options.count < 8 else {
                    throw DecodingError.dataCorrupted(
                        DecodingError.Context(
                            codingPath: decoder.codingPath,
                            debugDescription: "options"))
                }
                options.append(try optionsContainer.decode(
                    NodeRef.self))
            }
            let remaining = try nested.decode(
                Int.self, forKey: .remainingSteps)
            self = .awaitingBranch(
                player: player, unit: unit,
                options: options, remainingSteps: remaining)
        case .awaitingJoin:
            let nested = try container.nestedContainer(
                keyedBy: JoinKeys.self, forKey: key)
            self = .awaitingJoin(
                player: try nested.decode(
                    Int.self, forKey: .player),
                prompt: try nested.decode(
                    JoinPrompt.self, forKey: .prompt))
        case .awaitingBattle:
            let nested = try container.nestedContainer(
                keyedBy: BattleKeys.self, forKey: key)
            self = .awaitingBattle(
                player: try nested.decode(
                    Int.self, forKey: .player),
                context: try nested.decode(
                    BattleContext.self, forKey: .context))
        case .finished:
            let nested = try container.nestedContainer(
                keyedBy: FinishedKeys.self, forKey: key)
            self = .finished(
                winner: try nested.decode(
                    Int.self, forKey: .winner))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(
            keyedBy: CodingKeys.self)
        switch self {
        case .awaitingRoll(let player):
            var nested = container.nestedContainer(
                keyedBy: RollKeys.self,
                forKey: .awaitingRoll)
            try nested.encode(player, forKey: .player)
        case .awaitingBranch(let player, let unit,
                              let options, let remaining):
            var nested = container.nestedContainer(
                keyedBy: BranchKeys.self,
                forKey: .awaitingBranch)
            try nested.encode(player, forKey: .player)
            try nested.encode(unit, forKey: .unit)
            try nested.encode(options, forKey: .options)
            try nested.encode(remaining,
                              forKey: .remainingSteps)
        case .awaitingJoin(let player, let prompt):
            var nested = container.nestedContainer(
                keyedBy: JoinKeys.self,
                forKey: .awaitingJoin)
            try nested.encode(player, forKey: .player)
            try nested.encode(prompt, forKey: .prompt)
        case .awaitingBattle(let player, let context):
            var nested = container.nestedContainer(
                keyedBy: BattleKeys.self,
                forKey: .awaitingBattle)
            try nested.encode(player, forKey: .player)
            try nested.encode(context, forKey: .context)
        case .finished(let winner):
            var nested = container.nestedContainer(
                keyedBy: FinishedKeys.self,
                forKey: .finished)
            try nested.encode(winner, forKey: .winner)
        }
    }
}

// UI 연출용 이벤트. 규칙 판정에는 쓰이지 않고, 행동이 끝난 뒤
// UI가 순서대로 재생한다. 중단 지점(합류/분기/전투 결정)에서는
// 엔진이 그 단계에서 멈추므로 연출도 자연히 거기서 끊긴다.
enum PresentationKind: String, Equatable, Codable {
    case dice, move, warp, retreat, returnToStart
    case branch, joinPrompt, join, decline
    case battle, card, ability, tile, win
}

struct PresentationEvent: Equatable, Codable {
    let kind: PresentationKind
    let player: Int
    let unitID: Int?
    let from: NodeRef?
    let to: NodeRef?
    var rolls: [Int] = []
    var secondaryRolls: [Int] = [] // 전투 주사위의 방어 측
    // 전투 최종 합계(주사위 눈 + 지력 지원 등 보정). UI 표시 전용.
    var primaryTotal: Int? = nil
    var secondaryTotal: Int? = nil
    var sides: Int = 6
    var label: String? = nil
    // 전투 주사위 연출용 고정 주사위 여부/개수(공격/방어).
    // 구버전 저장에는 없어 옵셔널이다.
    var primaryFixedDice: Bool? = nil
    var secondaryFixedDice: Bool? = nil
    var primaryFixedDiceCount: Int? = nil
    var secondaryFixedDiceCount: Int? = nil
    // 한 행동 안에서 전투가 연달아 이어질 때(같은 칸 다음
    // 몬스터 조우 등) 각 BATTLE 화면이 어느
    // 상대인지 구분한다. 최종 엔진 단계만 보면 앞 전투
    // 화면에 다음 몬스터가 겹쳐 같은 몬스터와 반복
    // 전투하는 것처럼 보인다. 구버전 저장에는 없어
    // 옵셔널이다.
    var battleDefenderPlayer: Int? = nil
    var battleDefenderUnitID: Int? = nil
    var battleKeeperID: Int? = nil
    var battleKeeperName: String? = nil
    var battleKeeperDefenseDice: Int? = nil
    var battleKeeperObjectID: Int? = nil
    // 전투 주사위 공개 순서. 0이면 왼쪽(덮친 쪽)만, 1이면
    // 오른쪽(방어 측)만 재생한다. nil이면 구버전처럼 양쪽을
    // 한 번에 재생한다.
    var battleRollSide: Int? = nil
}

struct GameEvent: Identifiable, Equatable, Codable {
    let id: Int
    let text: String
    let sound: SoundCue?
    var presentation: PresentationEvent? = nil
}

struct GameEngine {
    let graph: RouteGraph
    let cardPool: [CardKind]
    private(set) var players: [PlayerState]
    private(set) var phase: GamePhase
    private(set) var turn: Int
    // 125회차 8번: 차례 대기 플레이어 중복 기록.
    // 구버전 저장에는 없어 옵셔널이다.
    private(set) var expectedRollPlayer: Int? = nil
    private(set) var actionLog: [GameAction]
    private(set) var events: [GameEvent]
    // 로그는 최근 것만 들고, 전체 개수는 따로 센다. 긴
    // 게임에서 스냅샷/저장/체크섬이 무한히 커지지 않게 한다.
    private(set) var totalActionCount = 0
    private(set) var nextEventID = 0
    static let maxRetainedActions = 2048
    static let maxRetainedEvents = 2048
    private(set) var mapAttribute: ChessmanAttribute
    private(set) var keepers: [KeeperState] = []
    private(set) var bombs: [BombState] = []
    private(set) var nextKeeperID = 0
    private(set) var nextBombID = 0
    // 전투가 끝난 뒤 이어갈 처리. 전투 단계 동안 보관한다.
    private(set) var battleContinuation: [Continuation] = []
    // 공격 측이 진 뒤(후퇴 뒤) 이어갈 처리. 기본은 공격 측
    // 턴 종료지만, 방어 측 후퇴 중 조우 전투처럼 공격 측이
    // 턴 주인이 아니면 원래 턴 종료로 이어져야 한다.
    // 구버전 저장에는 없어 옵셔널로 둔다.
    private(set) var battleLoserContinuation: [Continuation]? = nil
    private(set) var battleResumeMovement: Int? = nil
    // 전투 뒤 남은 이동이 게이지를 채우는 일반 전진인지.
    // 카드/어빌리티 이동은 채우지 않는다(원본 분석).
    private(set) var battleResumeChargesGauge: Bool? = nil
    private(set) var branchChargesGauge: Bool? = nil
    // 분기 선택 뒤 텔레포트성 이동으로 이어지는지.
    private(set) var branchTeleport: Bool? = nil
    // 이번 한 칸 이동이 게이지를 채웠는지. 합류한 후보
    // 멤버도 그 스텝 +1을 받게 resolveJoin에서 쓴다.
    private(set) var pendingStepGaugeCharge: Bool? = nil
    // 착지 타일 효과보다 먼저 낸 비둘기/Peace 전투 회피
    // 로그를 착지 뒤 battleAndEnd에서 다시 내지 않기 위한
    // 표시다. 합류 선택으로 끊긴 저장에서도 유지된다.
    private(set) var peaceAvoidanceLogged: Bool? = nil
    // 타일 연쇄(워프->랜덤->전진->워프 등) 무한 순환 방지.
    private(set) var landChainCount: Int? = nil
    // 오리발 무효화 직후 같은 칸에서 다시 걸지 않을 상대.
    // 키는 "keeper:<id>:<공격자>" / "unit:<player>:<unitID>:<공격자>"
    // 로 공격자까지 구분한다. 하나만 들고 있으면 상대 A/B를
    // 번갈아 무효화할 때 키가 덮여 반복 전투가 끝나지 않고,
    // 공격자 구분이 없으면 다음 플레이어까지 건너뛴다.
    private(set) var skipEncounterKeys: Set<String> = []

    func skipKey(keeperID: Int, attacker: Int) -> String {
        "keeper:\(keeperID):\(attacker)"
    }
    func skipKey(unitPlayer: Int, unitID: Int, attacker: Int) -> String {
        "unit:\(unitPlayer):\(unitID):\(attacker)"
    }
    private mutating func clearSkipKeys(attacker: Int) {
        skipEncounterKeys = skipEncounterKeys.filter {
            !$0.hasSuffix(":\(attacker)")
        }
    }
    // 구버전 저장 호환용으로만 남긴다. 오리발 무효화
    // 건너뛰기는 skipEncounterKeys가 담당한다.
    private var skipStartEncounterOnce = false
    private var rng: SeededRNG
    private(set) var tileOverrides: [NodeRef: TileKind]
    private let goalDistances: [NodeRef: Int]
    // 텔레포트성 이동은 중간 워프가 발동하지 않으므로
    // 워프 간선을 뺀 거리로 칸수를 정한다.
    private let teleportDistances: [NodeRef: Int]
    // 합류 선택을 기다리는 동안 멈춰 있는 후속 처리. 스택이라
    // 이동 -> 착지 -> 전투 -> 후진처럼 겹친 흐름도 그대로 재개된다.
    private(set) var pendingContinuation: [Continuation] = []
    // 이번 굴리기(이동 전체)에서 거절한 합류 쌍. 같은 이동에서
    // 같은 상대를 다시 만나도 다시 묻지 않는다.
    private(set) var declinedJoins: Set<String> = []
    // 아마게돈은 전역 단일 상태다. 사용자 턴 종료마다 줄어
    // 발동 턴 포함 3번째 사용자 턴 종료까지 유지된다
    // (Dice.dll 0xff00). 구버전 저장에는 없어 옵셔널로 둔다.
    var armageddonTurnsLeft: Int? = nil
    var armageddonUser: Int? = nil

    var armageddonActive: Bool { (armageddonTurnsLeft ?? 0) > 0 }
    // 연속 워프 횟수. 워프 도착 칸 타일 효과를 다시 적용해
    // 연속 워프를 허용하되, 순환 워프에서 무한히 돌지 않게
    // 상한을 둔다. 구버전 저장에는 없어 옵셔널이다.
    private(set) var consecutiveWarpCount: Int? = nil

    // MARK: 팀플레이

    // 팀 배정(-1=팀 없음). 방 설정/Multiplayer가 넘긴 값을
    // 엔진 상태로 들고 있어 저장/체크섬에 함께 들어간다.
    var teamAssignments: [Int] {
        players.map { $0.team ?? -1 }
    }

    var isTeamPlay: Bool {
        let teams = players.compactMap(\.team)
        return teams.count == players.count
            && Set(teams).count >= 2
    }

    func sameTeam(_ a: Int, _ b: Int) -> Bool {
        guard a != b,
              players.indices.contains(a),
              players.indices.contains(b),
              let teamA = players[a].team,
              let teamB = players[b].team else { return false }
        return teamA == teamB
    }

    // 아마게돈 반감 대상인지. 노멀에서는 전원(사용자 포함)이
    // 대상이지만, 팀플레이에서는 사용자 팀 전원을 제외한다.
    func armageddonAffects(player: Int) -> Bool {
        guard armageddonActive else { return false }
        guard let user = armageddonUser,
              players.indices.contains(user),
              players[user].team != nil else { return true }
        return player != user && !sameTeam(player, user)
    }

    // 키퍼 방어 주사위에 아마게돈 반감이 걸리는지. 맵 배치
    // 몬스터(owner -1)와 상대 소유 키퍼는 반감하고, 사용자
    // 팀 소유 키퍼는 제외한다.
    func armageddonAffectsKeeper(owner: Int?) -> Bool {
        guard armageddonActive else { return false }
        guard let owner, owner >= 0 else { return true }
        return armageddonAffects(player: owner)
    }

    // 순간이동 실제 발동 기준 거리. 패널티 손실 쪽 수에
    // 따라 6/10/14를 넘을 때만 컴퓨터가 쓴다. 위협·충전
    // 가치 평가도 같은 기준을 공유한다(83·88회차).
    // 179-8·187-4·187-6·188-5: 역할 차단 멤버(참가 위치가
    // 아니라 영원히 발동 불가)의 게이지는 충전 가치로 세지
    // 않는다. 말 선택 게이지 낭비의 기존 판정과 같은 표다.
    static func abilityRoleUsable(member: Chessman,
                                  memberIndex: Int,
                                  memberCount: Int) -> Bool {
        switch member.ability {
        case .attackA, .attackB, .attackC, .destroy:
            return memberIndex == 0
        case .defenseA, .defenseB, .defenseC, .block:
            return memberCount == 1 || memberIndex == 1
        case .destroyBlock, .reroll, .opponentMinus:
            return memberIndex == 0
                || (memberCount > 1 && memberIndex == 1)
        case .intellectA, .intellectB, .intellectC:
            return memberCount == 1 || memberIndex != 0
        default:
            return true
        }
    }

    func teleportThreshold(unit: UnitState) -> Int {
        // 179-6: 패널티는 발동 멤버 본인에게 쌓이므로 현재
        // 참가자 주사위가 아니라 발동 멤버 본인의 공·방
        // 주사위 수로 비용을 잰다. 서포트 위치면 당장
        // 차감되지 않아 한 단계 낮춘다.
        if let index = unit.members.firstIndex(where: {
            $0.ability == .teleport
        }) {
            let member = unit.members[index]
            // 192-2: 이미 쌓인 영구 패널티만큼 유효
            // 주사위가 줄어든 상태로 비용을 잰다.
            let penalty = unit.permanentDicePenalty[member.id] ?? 0
            let effAttack = max(1, member.attackDice - penalty)
            let effDefense = max(1, member.defenseDice - penalty)
            var sides = (effAttack > 1 ? 1 : 0)
                + (effDefense > 1 ? 1 : 0)
            let participant = index == 0
                || (unit.members.count > 1 && index == 1)
            if !participant { sides = max(0, sides - 1) }
            return sides == 0 ? 6 : sides == 1 ? 10 : 14
        }
        let sides = (unit.attackDiceCount > 1 ? 1 : 0)
            + (unit.defenseDiceCount > 1 ? 1 : 0)
        return sides == 0 ? 6 : sides == 1 ? 10 : 14
    }

    func effectiveKeeperDefenseDice(_ keeper: KeeperState) -> Int {
        armageddonAffectsKeeper(owner: keeper.owner)
            ? (keeper.defenseDice + 1) / 2
            : keeper.defenseDice
    }

    // 역할 속성 보정: 체스맨 속성이 역할 속성과 같고 맵 속성도
    // 같으면 +2, 맵 속성이 반대(역할 XOR 2)면 -2 (0x10f40).
    static func attributeBonus(member: Chessman,
                               role: ChessmanAttribute,
                               mapAttribute: ChessmanAttribute) -> Int {
        guard member.attribute == role else { return 0 }
        if mapAttribute == role { return 2 }
        let opposite = ChessmanAttribute(
            rawValue: role.rawValue ^ 2) ?? .none
        return mapAttribute == opposite ? -2 : 0
    }

    // 맵 속성이 from에서 to로 바뀔 때 말의 역할별 보정
    // 변화 합(123회차 1번). 공격=검/첫 멤버, 방어=완드/
    // 참가 멤버, 이동=디스크/첫 멤버만 센다.
    static func attributeChangeValue(
        unit: UnitState, from: ChessmanAttribute,
        to: ChessmanAttribute
    ) -> Int {
        let defenseMember = unit.members.count > 1
            ? unit.members[1] : unit.members[0]
        func sum(_ attr: ChessmanAttribute) -> Int {
            // 141회차 7번: 컵 지원 보정(양방향 지력
            // 지원 변화)도 포함한다. 상수항은 차분에서
            // 사라진다.
            attributeBonus(member: unit.members[0],
                           role: .sword, mapAttribute: attr)
                + attributeBonus(member: defenseMember,
                                 role: .wand, mapAttribute: attr)
                + attributeBonus(member: unit.members[0],
                                 role: .disk, mapAttribute: attr)
                // 191-5: 한 전투에서는 한 방향 지원만
                // 들어가므로 양방향 평균으로 센다.
                + (unit.intellectSupport(
                    attacking: true, mapAttribute: attr)
                + unit.intellectSupport(
                    attacking: false, mapAttribute: attr)
                + 1) / 2
        }
        return sum(to) - sum(from)
    }

    // 127회차 3번: 클로버/불운 벌점은 이동 주사위
    // 개수·면수에 비례한다.
    static func biasTilePenalty(unit: UnitState,
                                clover: Bool,
                                armageddon: Bool = false) -> Int {
        var dice = max(1, min(4, unit.moveDiceCount
            + unit.effectMagnitude(.moveDice)
            + unit.effectMagnitude(.goddessShoes)))
        // 144회차 1번: 아마게돈 반감 주사위 수 기준.
        if armageddon {
            dice = max(1, (dice + 1) / 2)
        }
        let scale = Double(dice)
            * (unit.moveDiceSides == 6 ? 1.0 : 0.75) / 2.0
        if clover {
            if unit.nextRollBias > 0 { return 0 }
            let base = unit.nextRollBias < 0 ? -5.0 : -3.0
            return Int((base * scale).rounded())
        }
        if unit.nextRollBias < 0 { return 0 }
        let base = unit.nextRollBias > 0 ? 6.0 : 4.0
        return Int((base * scale).rounded())
    }

    // 게이지 원시값 증감. 최대치는 어빌리티별 cap이다.
    mutating func addGauge(player: Int, member: Chessman, raw: Int) {
        let cap = member.ability?.gaugeCap ?? 50
        var gauges = players[player].memberGauges ?? [:]
        gauges[member.id] = max(0, min(cap,
            (gauges[member.id] ?? 0) + raw))
        players[player].memberGauges = gauges
    }

    mutating func addGaugePercent(player: Int, member: Chessman,
                                  percent: Int) {
        let cap = member.ability?.gaugeCap ?? 50
        // 내림하면 +25%가 실제로는 23~24%만 차고, 음수는
        // 0 방향 절단으로 덜 깎인다. 반올림으로 맞춘다.
        let raw = percent >= 0
            ? (cap * percent + 50) / 100
            : (cap * percent - 50) / 100
        addGauge(player: player, member: member, raw: raw)
    }

    // 팀 전원 게이지 충전(이동/전투/타일).
    mutating func chargeTeam(player: Int, unit: UnitState, raw: Int) {
        for member in unit.members {
            addGauge(player: player, member: member, raw: raw)
        }
    }

    mutating func chargeTeamPercent(player: Int, unit: UnitState,
                                    percent: Int) {
        for member in unit.members {
            addGaugePercent(player: player, member: member,
                            percent: percent)
        }
    }

    indirect enum Continuation {
        case movement(player: Int, remainingSteps: Int,
                      chargesGauge: Bool)
        // 날개/순간이동/FreeWarp/ExWarp: 중간 칸 조우/합류/분기
        // 개입 없이 착지 칸만 처리한다(분기 선택은 유지).
        case teleportMovement(player: Int, remainingSteps: Int)
        // 한 칸 이동 뒤 폭탄/키퍼/강제 전투 판정. rest는 남은 처리다.
        case encounter(player: Int, rest: [Continuation],
                       retreating: Bool, movementStart: Bool)
        case afterWarp(player: Int)
        case afterLandMerge(player: Int)
        case battleAndEnd(player: Int)
        // voluntary는 4칸 전후진 후방 이동이다. 전투 패배
        // 후퇴와 달리 아레나·강제 전투를 통과하지 않는다
        // (71회차).
        case retreat(player: Int, remainingSteps: Int,
                     voluntary: Bool)
        case endTurn(player: Int)
    }

    static let maxCards = 5
    static let startCards = 3

    init(graph: RouteGraph,
         playerKinds: [PlayerKind],
         parties: [[Chessman]],
         cardPool: [CardKind],
         seed: UInt64,
         playerNames: [String] = [],
         mapKeepers: [KeeperState] = [],
         teamAssignments: [Int] = []) {
        self.graph = graph
        self.cardPool = cardPool
        self.rng = SeededRNG(seed: seed)
        self.goalDistances = graph.goalDistances()
        self.teleportDistances = graph.goalDistances(
            includeWarp: false)
        self.turn = 1
        self.actionLog = []
        self.events = []
        self.mapAttribute = .none
        self.tileOverrides = [:]
        // 172-8: 같은 칸 배치 몬스터 중복은 첫 항목만
        // 남겨 정상 자동저장이 검증을 통과하게 한다.
        var seenKeeperCells: Set<String> = []
        let dedupedKeepers = mapKeepers.filter { keeper in
            let node = graph.node(keeper.position)
            return seenKeeperCells.insert(
                "\(node.x)-\(node.y)").inserted
        }
        // self.keepers = mapKeepers의 중복 제거본이다.
        self.keepers = dedupedKeepers
        self.nextKeeperID = (dedupedKeepers.map(\.id).max()
            ?? -1) + 1
        self.phase = .awaitingRoll(player: 0)
        self.expectedRollPlayer = 0
        var rngCopy = self.rng
        // 130회차 1번: 빈 파티로 시작해 말 없는 플레이어가
        // 되지 않게 다른 파티 첫 체스맨으로 대체한다.
        let fallbackChessman = parties.flatMap { $0 }.first
        let safeParties: [[Chessman]] = parties.map {
            $0.isEmpty
                ? (fallbackChessman.map { [$0] } ?? [])
                : $0
        }
        self.players = playerKinds.enumerated().map { index, kind in
            var cards: [CardKind] = []
            if !cardPool.isEmpty {
                for _ in 0..<Self.startCards {
                    cards.append(Self.weightedCard(
                        pool: cardPool, rng: &rngCopy))
                }
            }
            let units = safeParties[index].enumerated().map { unitIndex, chessman in
                UnitState(
                    id: unitIndex, members: [chessman],
                    position: graph.start, history: [graph.start],
                    jailedTurns: 0, nextRollBias: 0)
            }
            let fallbackName = kind == .human ? "나" : "컴퓨터 \(index)"
            return PlayerState(
                id: index, kind: kind,
                displayName: playerNames.indices.contains(index)
                    ? playerNames[index] : fallbackName,
                units: units, activeUnitIndex: 0,
                cards: cards,
                team: teamAssignments.indices.contains(index)
                    && teamAssignments[index] >= 0
                    ? teamAssignments[index] : nil)
        }
        self.rng = rngCopy
        log("게임 시작")
    }

    // 가중 뽑기. 누적 가중치 마지막값에 1을 더한 범위에서 뽑아
    // 누적값 이상인 첫 카드를 택한다(Dice.dll 0x15e40). 그래서
    // 첫 카드는 가중치보다 1/65만큼 더 잘 나온다.
    static func weightedCard(pool: [CardKind],
                             rng: inout SeededRNG) -> CardKind {
        // 빈 풀(불완전한 pak/조작 저장)에서 크래시하지 않는다.
        guard !pool.isEmpty else {
            return CardKind(id: 0, name: "No Item")
        }
        let total = pool.reduce(0) { $0 + $1.drawWeight }
        let roll = rng.int(in: 0...total)
        var cumulative = 0
        for card in pool {
            cumulative += card.drawWeight
            if roll <= cumulative { return card }
        }
        return pool[pool.count - 1]
    }

    var currentPlayer: Int? {
        switch phase {
        case .awaitingRoll(let player), .awaitingBranch(let player, _, _, _),
             .awaitingJoin(let player, _), .awaitingBattle(let player, _):
            return player
        case .finished:
            return nil
        }
    }

    // 원격 플레이어의 합류(콤비/파티) 결정 대기 여부.
    // 원본은 내 말이 걸린 합류만 확인창이 뜨고 상대 말이면
    // "콤비로 진행 결정중"이 뜬다(Dice.dll 합류 문자열).
    // UI가 확인창과 결정중 표시를 가르는 데 쓴다.
    var remoteJoining: Bool {
        guard case .awaitingJoin(let player, _) = phase,
              players.indices.contains(player) else { return false }
        return players[player].kind == .remote
    }

    var winner: Int? {
        if case .finished(let winner) = phase { return winner }
        return nil
    }

    // 팀플레이 승자 팀. 원본 승패 판정(먼저 골에 닿은
    // 플레이어의 팀 승리로 봄)은 추정이다.
    var winningTeam: Int? {
        guard let winner, players.indices.contains(winner) else {
            return nil
        }
        return players[winner].team
    }

    var teamWinners: [Int] {
        guard let winner else { return [] }
        guard let team = winningTeam else { return [winner] }
        return players.indices.filter { players[$0].team == team }
    }

    // 방 대전에서 양쪽 상태가 같은지 비교하는 체크섬.
    // 딕셔너리/집합은 정렬해서 넣으므로 기기마다 같은 값이 나온다.
    var syncChecksum: String {
        var parts: [String] = [
            "turn=\(turn)", "rng=\(rng.stateValue)",
            "actions=\(totalActionCount)", "events=\(nextEventID)",
            "attr=\(mapAttribute.rawValue)",
        ]
        switch phase {
        case .awaitingRoll(let player):
            parts.append("phase=roll:\(player)")
        case .awaitingBranch(let player, let unit, let options, let remaining):
            let optionText = options.map { "\($0.route)-\($0.index)" }
                .joined(separator: ",")
            parts.append(
                "phase=branch:\(player):\(unit):\(remaining):\(optionText)")
        case .awaitingJoin(let player, let prompt):
            parts.append(
                "phase=join:\(player):\(prompt.activeUnitID):\(prompt.candidateUnitID)")
        case .awaitingBattle(let player, let context):
            let used = context.usedCardPlayers.sorted()
                .map(String.init).joined(separator: ",")
            let triggered = context.triggeredEffects.sorted()
                .joined(separator: ",")
            let submitted = (context.submittedEffects ?? [:])
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            let submittedIDs = (context.submittedCardIDs ?? [:])
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            parts.append(
                "phase=battle:\(player):\(context.attacker)"
                + ":\(context.attackerUnitID)"
                + ":\(context.defenderPlayer ?? -1)"
                + ":\(context.defenderUnitID ?? -1)"
                + ":keeper=\(context.keeperID ?? -1)"
                + ":\(context.stage.rawValue):\(context.decisionPlayer)"
                + ":rolls=\(context.attackRolls)/\(context.defenseRolls)"
                + ":\(context.attackTotal):\(context.defenseTotal)"
                + ":valk=\(context.attackerValkyrie)/\(context.defenderValkyrie)"
                + "/\(context.defenderValkyrieDiceApplied ?? false)"
                + ":boom=\(context.selfDestructBy ?? -1)"
                + ":used=\(used):fx=\(triggered)"
                + ":sub=\(submitted):subID=\(submittedIDs)"
                + ":gauge=\(context.gaugeCharged ?? false)"
                + ":fixed=\(context.attackerFixedDice ?? false)"
                + "/\(context.attackerFixedDiceCount ?? -1)"
                + "/\(context.defenderFixedDice ?? false)"
                + "/\(context.defenderFixedDiceCount ?? -1)"
                + ":keeperOwner=\(context.keeperOwner ?? -2)"
                + "/\(context.effectiveKeeperDefenseDice ?? -1)"
                + ":pendingGauge=\((context.pendingGaugeCharges ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))"
                + ":applied=\((context.appliedBattleCardIDs ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))"
                + ":fixedCancel=\(context.fixedDiceCancelled ?? false)"
                + ":gaugeLock=\(context.gaugePendingLocked ?? false)"
                + ":moveStart=\(context.movementStartBattle ?? false)"
                + ":retreatBattle=\(context.retreatingBattle ?? false)"
                + ":nullifiedBy=\(context.nullifiedBy ?? -1)"
                + ":support=\(context.attackSupportTotal ?? -1)"
                + "/\(context.defenseSupportTotal ?? -1)")
        case .finished(let winner):
            parts.append("phase=finished:\(winner)")
        }
        for player in players {
            let units = player.units.map { unit in
                let members = unit.members.map { String($0.id) }
                    .joined(separator: "+")
                let effects = unit.effects.map {
                    "\($0.kind.rawValue):\($0.remainingTurns):\($0.magnitude):\($0.sourceMemberID)"
                        + "@\($0.position.map { "\($0.route)-\($0.index)" } ?? "-")"
                }.joined(separator: ",")
                let penalties = unit.permanentDicePenalty
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: ",")
                let history = unit.history
                    .map { "\($0.route)-\($0.index)" }
                    .joined(separator: ">")
                return "\(unit.id)[\(members)]@\(unit.position.route)-\(unit.position.index)"
                    + " jail=\(unit.jailedTurns) bias=\(unit.nextRollBias)"
                    + " left=\(unit.hasLeftStart) fx=\(effects) pen=\(penalties)"
                    + " hist=\(history)"
            }.joined(separator: ";")
            let cards = player.cards.map { String($0.id) }
                .joined(separator: ",")
            parts.append(
                "p\(player.id) team=\(player.team ?? -1)"
                + " active=\(player.activeUnitIndex)"
                + " gauge=\(player.abilityGauge) cards=\(cards)"
                + " gauges=\((player.memberGauges ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))"
                + " cardUsed=\(player.cardUsedThisTurn)"
                + " abilityUsed=\(player.abilityUsedThisTurn ?? false)"
                + " units=\(units)")
        }
        parts.append("arma=\(armageddonTurnsLeft ?? 0):\(armageddonUser ?? -1)")
        parts.append("keepers=" + keepers.map {
            "\($0.id):\($0.owner):\($0.name):\($0.defenseDice)"
                + ":\($0.objectID ?? -1):\($0.attributeRaw ?? -1)"
                + "@\($0.position.route)-\($0.position.index)"
        }.joined(separator: ","))
        parts.append("bombs=" + bombs.map {
            "\($0.id):\($0.owner):\($0.justInstalledBy ?? -1):\($0.justInstalledUnitID ?? -1)"
                + "@\($0.position.route)-\($0.position.index)"
        }.joined(separator: ","))
        parts.append("nextIDs=\(nextKeeperID):\(nextBombID)")
        // 타일 오버라이드는 좌표 기준이라 체크섬도 좌표로 적는다.
        parts.append("tiles=" + tileOverrides
            .map { (graph.node($0.key), $0.value) }
            .sorted {
                ($0.0.x, $0.0.y, $0.1.rawValue)
                    < ($1.0.x, $1.0.y, $1.1.rawValue)
            }
            .map { "\($0.0.x),\($0.0.y)=\($0.1.rawValue)" }
            .joined(separator: ","))
        parts.append("skipEncounter=" + skipEncounterKeys.sorted().joined(separator: ","))
        parts.append("declined=" + declinedJoins.sorted()
            .joined(separator: ","))
        func continuationText(_ stack: [Continuation]) -> String {
            stack.map { item in
                switch item {
                case .movement(let player, let steps, let charges):
                    return "move:\(player):\(steps):\(charges)"
                case .teleportMovement(let player, let steps):
                    return "teleport:\(player):\(steps)"
                case .encounter(let player, let rest, let retreating,
                                let movementStart):
                    return "enc:\(player):\(retreating):\(movementStart):[\(continuationText(rest))]"
                case .afterWarp(let player):
                    return "warp:\(player)"
                case .afterLandMerge(let player):
                    return "merge:\(player)"
                case .battleAndEnd(let player):
                    return "battleEnd:\(player)"
                case .retreat(let player, let steps, let voluntary):
                    return "retreat:\(player):\(steps):\(voluntary)"
                case .endTurn(let player):
                    return "end:\(player)"
                }
            }.joined(separator: ";")
        }
        parts.append("pending=[\(continuationText(pendingContinuation))]")
        parts.append("battleCont=[\(continuationText(battleContinuation))]")
        parts.append(
            "battleLoserCont=[\(continuationText(battleLoserContinuation ?? []))]")
        parts.append("warpChain=\(consecutiveWarpCount ?? 0)")
        parts.append("stepGauge=\(pendingStepGaugeCharge ?? false)"
            + ":landChain=\(landChainCount ?? 0)"
            + ":peaceLogged=\(peaceAvoidanceLogged ?? false)")
        parts.append("resume=\(battleResumeMovement ?? -1)"
            + ":\(battleResumeChargesGauge ?? false)"
            + ":branch=\(branchChargesGauge ?? false)"
            + "/\(branchTeleport ?? false)"
            + ":skipOnce=\(skipStartEncounterOnce)")
        // FNV-1a 64비트
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in parts.joined(separator: "|").utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return String(format: "%016llx", hash)
    }

    // 합류 연출이 시작되는 순간 표시용 스냅샷의 말 구성만
    // 최종 엔진에 맞춘다. 행동 전 스냅샷을 그대로 두면
    // 합류 뒤 남은 이동에서 후보 말만 움직이고 흡수된 말이
    // 합류 칸에 남아, 다음 행동에야 파티가 함께 움직이는
    // 것처럼 보인다(2026-12-23 실기기 로그). 카드·게이지·
    // 단계 같은 나머지 표시 상태는 행동 전 값으로 둬서
    // 뒤 타일/전투 결과를 미리 보여주지 않는다.
    func presentationSnapshotAfterJoin(
        final: GameEngine
    ) -> GameEngine {
        var copy = self
        for playerIndex in copy.players.indices
        where final.players.indices.contains(playerIndex) {
            let finalUnits = final.players[playerIndex].units
            let membersByUnitID = Dictionary(
                uniqueKeysWithValues: finalUnits.map {
                    ($0.id, $0.members)
                })
            copy.players[playerIndex].units =
                copy.players[playerIndex].units.compactMap { unit in
                    guard let members = membersByUnitID[unit.id]
                    else { return nil }
                    var unit = unit
                    unit.members = members
                    return unit
                }
            let finalActiveID = final.players[playerIndex]
                .activeUnit.id
            if let activeIndex = copy.players[playerIndex].units
                .firstIndex(where: { $0.id == finalActiveID }) {
                copy.players[playerIndex].activeUnitIndex =
                    activeIndex
            } else if !copy.players[playerIndex].units.isEmpty {
                copy.players[playerIndex].activeUnitIndex = min(
                    copy.players[playerIndex].activeUnitIndex,
                    copy.players[playerIndex].units.count - 1)
            }
        }
        return copy
    }

    // 플레이어 말 중 목표까지 가장 가까운 거리(칸). UI 진행도 표시용.
    func bestGoalDistance(player: Int) -> Int? {
        guard players.indices.contains(player) else { return nil }
        return players[player].units
            .compactMap { goalDistances[$0.position] }.min()
    }

    func tile(at ref: NodeRef) -> TileKind {
        // 같은 좌표에 NodeRef가 다른 노드가 66곳 있어, 오버라이드는
        // 좌표로 찾는다. NodeRef 키만 보면 다른 경로로 같은 칸에
        // 들어왔을 때 저주/랜덤 변환이 사라진다.
        if let direct = tileOverrides[ref] { return direct }
        for (key, value) in tileOverrides where graph.sameCell(key, ref) {
            return value
        }
        return graph.node(ref).tile
    }

    private mutating func setTileOverride(at ref: NodeRef,
                                          tile: TileKind) {
        tileOverrides = tileOverrides.filter {
            !graph.sameCell($0.key, ref)
        }
        tileOverrides[ref] = tile
    }

    // MARK: 행동 적용 (행동 로그 재현의 진입점)

    // 이동 이력은 후퇴(최대 6칸)와 후방 이동에만 쓰인다.
    // 무한히 쌓이면 긴 게임 저장이 검증 상한에 걸리므로
    // 최근 구간만 남긴다. 마지막 원소는 현재 위치다.
    private mutating func trimHistory(player: Int) {
        let index = players[player].activeUnitIndex
        if players[player].units[index].history.count > 128 {
            players[player].units[index].history = Array(
                players[player].units[index].history.suffix(128))
        }
    }

    private mutating func recordAction(_ action: GameAction) {
        actionLog.append(action)
        totalActionCount += 1
        if actionLog.count > Self.maxRetainedActions {
            actionLog.removeFirst(actionLog.count - 1536)
        }
    }

    mutating func apply(_ action: GameAction) {
        switch action {
        case .roll(let unit):
            guard case .awaitingRoll(let player) = phase,
                  players[player].units.indices.contains(unit) else { return }
            recordAction(action)
            declinedJoins = []
            players[player].activeUnitIndex = unit
            roll(player: player)
        case .chooseBranch(let choice):
            guard case .awaitingBranch(let player, let unit, let options, let remaining) = phase,
                  options.indices.contains(choice) else { return }
            players[player].activeUnitIndex = unit
            recordAction(action)
            // 연결 종류 12 더미 노드 진입은 칸수를 세지 않는다.
            let remainingAfter = remaining
                - graph.stepCost(
                    from: players[player].position,
                    to: options[choice])
            // 구버전 저장의 텔레포트 분기는 branchTeleport가
            // 없어 일반 이동으로 바뀌었다. 게이지 미충전
            // 분기에서 잔여가 4칸을 넘으면 날개/순간이동
            // 계열뿐이라 텔레포트로 취급한다(59회차).
            if branchTeleport == true
                || (branchTeleport == nil
                    && branchChargesGauge == false
                    && remaining > 4) {
                branchTeleport = nil
                teleportStep(player: player, to: options[choice],
                             remainingSteps: remainingAfter,
                             segmentFrom: players[player].position)
            } else {
                moveStep(player: player, to: options[choice],
                         chargesGauge: branchChargesGauge ?? true,
                         continuation: [.movement(
                            player: player,
                            remainingSteps: remainingAfter,
                            chargesGauge: branchChargesGauge ?? true)])
            }
        case .chooseJoin(let join):
            guard case .awaitingJoin(let player, let prompt) = phase else { return }
            recordAction(action)
            resolveJoin(player: player, prompt: prompt, join: join)
        case .useCard(let cardID, let unit, let parameter):
            guard case .awaitingRoll(let player) = phase,
                  players[player].units.indices.contains(unit) else { return }
            let previousUnit = players[player].activeUnitIndex
            players[player].activeUnitIndex = unit
            if useCard(player: player, cardID: cardID, parameter: parameter) {
                recordAction(action)
            } else {
                // 실패한 행동이 활성 말을 바꾸면 안 된다.
                players[player].activeUnitIndex = previousUnit
            }
        case .useAbility(let memberID, let unit, let parameter):
            guard case .awaitingRoll(let player) = phase,
                  players[player].units.indices.contains(unit) else { return }
            let previousUnit = players[player].activeUnitIndex
            players[player].activeUnitIndex = unit
            if useAbility(player: player, memberID: memberID,
                          parameter: parameter) {
                recordAction(action)
            } else {
                players[player].activeUnitIndex = previousUnit
            }
        case .battleCard(let cardID):
            guard case .awaitingBattle(let player, _) = phase else { return }
            if useBattleCard(player: player, cardID: cardID) {
                recordAction(action)
            }
        case .passBattle:
            guard case .awaitingBattle(let player, _) = phase else { return }
            recordAction(action)
            passBattle(player: player)
        }
    }

    // 새 지속효과가 기존 효과에 묻히지 않고 실제로
    // 적용되는지. 약한 재발동으로 카드/게이지만
    // 소모되는 일을 막는다.
    func effectWouldApply(unit: UnitState, kind: TimedEffect.Kind,
                          turns: Int, magnitude: Int,
                          sourceMemberID: Int) -> Bool {
        if kind == .keeperAura { return true }
        // 128회차 6번: 고정 주사위는 참가 위치 출처만
        // 겹침으로 본다. GS(크기 0)는 말 전체다.
        let participantID: Int = {
            if kind == .fixedDefense, unit.members.count > 1 {
                return unit.members[1].id
            }
            return unit.members[0].id
        }()
        let existing = unit.effects.filter {
            $0.kind == kind
                // 174-1: 공격/방어 최종값은 출처와 무관하게
                // 최대값 하나만 총합에 들어가므로 다른 출처의
                // 같은 효과도 겹침으로 본다.
                && (kind == .attackFinal || kind == .defenseFinal
                    || kind.isUnitWide
                    || ((kind == .fixedAttack
                            || kind == .fixedDefense)
                        && ($0.magnitude == 0
                            || $0.sourceMemberID
                                == participantID))
                    || $0.sourceMemberID == sourceMemberID)
                && !((kind == .fixedAttack || kind == .fixedDefense)
                    && ($0.magnitude == 0) != (magnitude == 0))
        }
        return !existing.contains {
            $0.magnitude > magnitude
                || ($0.magnitude == magnitude
                    && $0.remainingTurns >= turns)
        }
    }

    // 후방으로 실제로 갈 수 있는 칸수(history 기준).
    func backwardStepsAvailable(unit: UnitState) -> Int {
        // 후방 전환 비용은 전진 쌍 비용과 같다. 같은 좌표
        // 합류 전환과 더미 진입은 0칸이다(50회차).
        var total = 0
        for (from, to) in zip(unit.history,
                              unit.history.dropFirst()) {
            total += graph.stepCost(from: from, to: to)
        }
        return total
    }

    // 설치/저주 대상 칸이 유효한지. 더미 연결 노드는
    // 착지 칸이 아니고, 상대 말 발밑 설치는 막는다.
    // 왕폭탄/키퍼는 아군 말이 동석한 칸에도 설치하지 않는다.
    // 설치한 말이 떠나면 남은 아군이 폭탄 귀환/키퍼 강제
    // 전투에 걸리기 때문이다(저주 타일은 착지 때만 걸려 제외).
    private func installCellValid(player: Int, position: NodeRef,
                                  allowOpponent: Bool = false,
                                  unit: Int? = nil) -> Bool {
        if graph.isDummyConnector(position) { return false }
        if !allowOpponent {
            let opponentHere = players.indices.contains { other in
                other != player && !sameTeam(other, player)
                    && players[other].units.contains {
                        graph.sameCell($0.position, position)
                    }
            }
            if opponentHere { return false }
            let installer = unit ?? players[player].activeUnitIndex
            let allyHere = players.indices.contains { other in
                if other == player {
                    return players[other].units.indices.contains {
                        $0 != installer
                            && graph.sameCell(
                                players[other].units[$0].position,
                                position)
                    }
                }
                return sameTeam(other, player)
                    && players[other].units.contains {
                        graph.sameCell($0.position, position)
                    }
            }
            if allyHere { return false }
        }
        return true
    }

    // 주사위 +N 효과가 상한/아마게돈 반감 뒤에도 실제로
    // 개수를 늘리는지(52·59회차). 홀수 개수에 +1은 반감
    // 올림에서 이득이 없어 카드/게이지만 소모된다.
    func diceCountGain(player: Int, base: Int, cap: Int,
                       added: Int) -> Bool {
        func effective(_ raw: Int) -> Int {
            let capped: Int = max(0, min(cap, raw))
            return armageddonAffects(player: player)
                ? (capped + 1) / 2 : capped
        }
        return effective(base + added) > effective(base)
    }

    // UI가 카드 버튼 활성화 여부를 판단하는 기준. 엔진 검증과 같은 규칙이다.
    func canUseCard(player: Int, card: CardKind, unit: Int? = nil) -> Bool {
        guard case .awaitingRoll(let current) = phase, current == player,
              !players[player].cardUsedThisTurn,
              !card.effect.isBattleOnly else { return false }
        let unitIndex = unit ?? players[player].activeUnitIndex
        guard players[player].units.indices.contains(unitIndex) else {
            return false
        }
        let unitState = players[player].units[unitIndex]
        let position = unitState.position
        switch card.effect {
        case .curseTile:
            // 저주 카드는 시작 칸만 예외다(Dice.dll 0xf3a0).
            // 이미 저주 타일이면 다시 써도 소모만 되므로 막고,
            // 종료/워프/더미 칸을 저주로 바꿔 길 자체를
            // 지우는 것도 막는다.
            let tile = tile(at: position)
            // 174-7: 키퍼·왕폭탄 점유 칸에는 저주를 깔 수 없다.
            let occupied = keepers.contains {
                graph.sameCell($0.position, position)
            } || bombs.contains {
                graph.sameCell($0.position, position)
            }
            return tile != .start && tile != .goal && tile != .curse
                && !tile.isWarp && !occupied
                && installCellValid(player: player, position: position,
                                    allowOpponent: true)
        case .kingBomb, .keeperA, .keeperB, .keeperC:
            let tile = tile(at: position)
            // 키퍼/왕폭탄은 같은 칸에 겹쳐 설치하지 않는다.
            let occupied = keepers.contains {
                graph.sameCell($0.position, position)
            } || bombs.contains {
                graph.sameCell($0.position, position)
            }
            // 워프 칸 설치는 세이브 검증이 거부하므로
            // 설치 자체를 막아 정상 상태가 거부되지 않게
            // 한다(92회차).
            return tile != .start && tile != .goal && !tile.isWarp
                && !occupied
                && installCellValid(player: player, position: position,
                                    unit: unitIndex)
        case .dove:
            return effectWouldApply(
                unit: unitState, kind: .peace, turns: 5, magnitude: 1,
                sourceMemberID: unitState.leader.id)
        case .goddessShoes:
            let moveBase: Int = unitState.moveDiceCount
                + unitState.effectMagnitude(.moveDice)
                + unitState.effectMagnitude(.goddessShoes)
            return diceCountGain(player: player, base: moveBase,
                                 cap: 4, added: 1)
                && effectWouldApply(
                    unit: unitState, kind: .goddessShoes, turns: 3,
                    magnitude: 1,
                    sourceMemberID: unitState.leader.id)
        case .armageddon:
            // 이미 걸려 있으면 재발동으로 남은 횟수/사용자를
            // 덮어쓰지 않는다.
            return !armageddonActive
        case .fourStep:
            // 후방 칸이 없으면(시작 칸 등) 카드만 소모되므로
            // 전방 사용만 허용한다. parameter 부호는
            // useCard에서 다시 검사한다.
            return true
        case .gaugePlus25, .gaugePlus50:
            // 179-8: 역할 차단 멤버만 안 찬 경우 쓸 수 있는
            // 게이지가 늘지 않으므로 사용 가능으로 보지 않는다.
            let members = players[player].units[unitIndex].members
            return members.enumerated().contains { index, member in
                Self.abilityRoleUsable(
                    member: member, memberIndex: index,
                    memberCount: members.count)
                    && !players[player].gaugeFull(member: member)
            }
        case .gaugeMinus25, .gaugeMinus50:
            return players.indices.contains {
                $0 != player && !sameTeam($0, player)
                    && players[$0].abilityGauge > 0
            }
        case .unknown:
            return false
        default:
            return true
        }
    }

    // 어빌리티가 거는 지속효과의 (종류, 지속, 크기).
    // useAbility의 실제 값과 같은 표다.
    static func abilityEffectSpec(
        _ ability: AbilityKind
    ) -> (kind: TimedEffect.Kind, turns: Int, magnitude: Int)? {
        switch ability {
        case .intellectA: return (.intellect, 1, 4)
        case .intellectB: return (.intellect, 2, 3)
        case .intellectC: return (.intellect, 3, 2)
        case .teamIntellect: return (.teamIntellect, 2, 3)
        case .moveA: return (.moveDice, 1, 2)
        case .moveB: return (.moveDice, 2, 1)
        case .moveC: return (.moveFinal, 3, 4)
        case .moveD: return (.moveFinal, 1, 4)
        case .attackA: return (.attackDice, 1, 2)
        case .attackB: return (.attackDice, 2, 1)
        case .attackC: return (.attackFinal, 3, 4)
        case .defenseA: return (.defenseDice, 2, 2)
        case .defenseB: return (.defenseDice, 3, 1)
        case .defenseC: return (.defenseFinal, 4, 4)
        case .destroy: return (.fixedAttack, 2, 4)
        case .block: return (.fixedDefense, 3, 4)
        case .gs: return (.fixedAttack, 2, 0)
        case .valkyrie: return (.valkyrie, 2, 1)
        // 재굴림도 사양표에 넣어 재무장 차단·만충 가치·
        // 위협 평가에서 예외가 되지 않게 한다(85회차).
        case .reroll: return (.reroll, 2, 1)
        case .opponentMinus: return (.opponentMinus, 2, 6)
        case .duckFeet: return (.duckFeet, 2, 1)
        case .change: return (.change, 2, 1)
        case .oddCurse: return (.oddCurse, 3, 1)
        case .evenCurse: return (.evenCurse, 3, 1)
        case .selfDestruct: return (.selfDestruct, 1, 1)
        case .keeper: return (.keeperAura, 3, 1)
        case .raider: return (.raiderAura, 2, 1)
        case .peace: return (.peace, 3, 1)
        default: return nil
        }
    }

    // 지속효과가 정상 생성 경로(어빌리티 사양표/카드/반지)의
    // 출처·크기·지속과 맞는가(48회차). 오프라인 세이브와
    // 방 스냅샷 검증이 함께 쓴다. 지속은 남은 턴이라
    // 사양 이하만 허용한다.
    static func timedEffectIsValid(
        _ effect: TimedEffect, unit: UnitState,
        graph: RouteGraph
    ) -> Bool {
        guard let source = unit.members.first(
            where: { $0.id == effect.sourceMemberID })
        else { return false }
        // 위치는 Keeper 오라만 가진다. 귀환·합류로 이력이
        // 교체돼도 오라 효과는 남으므로 이력 포함을 요구하면
        // 정상 자동저장이 거부된다(67회차). 오라는 그 칸에
        // 서 있을 때만 발동하므로 맵 안·시작/종료/더미가
        // 아닌 칸이면 허용한다.
        if effect.kind == .keeperAura {
            guard let position = effect.position,
                  graph.contains(position),
                  !graph.sameCell(position, graph.start),
                  graph.node(position).tile != .goal,
                  // 더미 타일 일반 칸 오라도 정상이다
                  // (108회차 1번).
                  !graph.isDummyConnector(position)
            else { return false }
        } else if effect.position != nil {
            return false
        }
        let turns = effect.remainingTurns
        let mag = effect.magnitude
        func spec(_ abilities: [(AbilityKind, Int, Int)])
            -> Bool {
            abilities.contains {
                source.ability == $0.0 && mag == $0.1
                    && turns >= 1 && turns <= $0.2
            }
        }
        switch effect.kind {
        case .attackDice:
            return spec([(.attackA, 2, 1), (.attackB, 1, 2)])
        case .defenseDice:
            return spec([(.defenseA, 2, 2), (.defenseB, 1, 3)])
        case .moveDice:
            return spec([(.moveA, 2, 1), (.moveB, 1, 2)])
        case .attackFinal:
            return spec([(.attackC, 4, 3)])
        case .defenseFinal:
            return spec([(.defenseC, 4, 4)])
        case .moveFinal:
            return spec([(.moveC, 4, 3), (.moveD, 4, 1)])
        case .intellect:
            return spec([(.intellectA, 4, 1),
                         (.intellectB, 3, 2),
                         (.intellectC, 2, 3)])
        case .teamIntellect:
            return spec([(.teamIntellect, 3, 2)])
        case .fixedAttack:
            return spec([(.destroy, 4, 2),
                         (.destroyBlock, 4, 2), (.gs, 0, 2)])
        case .fixedDefense:
            return spec([(.block, 4, 3),
                         (.destroyBlock, 4, 3), (.gs, 0, 2)])
        case .valkyrie:
            return spec([(.valkyrie, 1, 2)])
        case .duckFeet:
            return spec([(.duckFeet, 1, 2)])
        case .change:
            return spec([(.change, 1, 2)])
        case .oddCurse:
            return spec([(.oddCurse, 1, 3)])
        case .evenCurse:
            return spec([(.evenCurse, 1, 3)])
        case .selfDestruct:
            return spec([(.selfDestruct, 1, 1)])
        case .reroll:
            return spec([(.reroll, 1, 2)])
        case .opponentMinus:
            return spec([(.opponentMinus, 6, 2)])
        case .keeperAura:
            return spec([(.keeper, 1, 3)])
        case .raiderAura:
            return spec([(.raider, 1, 2)])
        case .goddessShoes:
            // 여신의신발 카드. 출처는 사용 당시 리더라
            // 어빌리티를 가리지 않는다.
            return mag == 1 && (1...3).contains(turns)
        case .peace:
            // 비둘기 카드 5턴 / Peace 어빌리티 3턴.
            // 줄어든 카드 효과와 어빌리티를 구분할 수
            // 없어 상한만 본다.
            return mag == 1 && (1...5).contains(turns)
        case .wisdomRing:
            return mag == 1 && turns == 999
        }
    }

    // 말 단위 무장형 효과는 종류당 하나만 남는다
    // (addEffect가 같은 크기끼리 지배 관계를 정리한다).
    static func timedEffectCountsAreValid(
        _ unit: UnitState
    ) -> Bool {
        let singleKinds: [TimedEffect.Kind] = [
            .valkyrie, .duckFeet, .change, .oddCurse,
            .evenCurse, .selfDestruct, .keeperAura,
            .raiderAura, .goddessShoes, .peace, .reroll,
            .opponentMinus, .teamIntellect,
        ]
        guard singleKinds.allSatisfy({ kind in
            unit.effects.filter { $0.kind == kind }.count <= 1
        }) else { return false }
        // 지혜의반지는 멤버당 지력 상한 9까지만 쌓인다
        // (82회차). 말당 512개 상한 안에서 과다 적재를 막는다.
        guard unit.members.allSatisfy({ member in
            // 197-8: 지력 상한 9에서 기본 지력을 뺀 만큼만
            // 반지가 쌓인다.
            unit.effects.filter {
                $0.kind == .wisdomRing
                    && $0.sourceMemberID == member.id
            }.count <= max(0, 9 - member.intellect)
        }) else { return false }
        // 비단일 효과도 같은 종류·같은 출처는 강한 단기+
        // 약한 장기 2개까지만 정상 생성 경로에 있다.
        // 고정 주사위는 GS(크기 0)와 Destroy/Block이
        // 겹칠 수 있어 크기 구분까지 포함해 2개로 제한한다
        // (91회차).
        var counts: [String: Int] = [:]
        for effect in unit.effects
        where effect.kind != .wisdomRing {
            let fixedClass = (effect.kind == .fixedAttack
                || effect.kind == .fixedDefense)
                ? (effect.magnitude == 0 ? 0 : 1) : 0
            let key = "\(effect.kind.rawValue):"
                + "\(effect.sourceMemberID):\(fixedClass)"
            counts[key, default: 0] += 1
            if counts[key, default: 0] > 2 { return false }
        }
        return true
    }

    // 맵 속성으로 도달 가능한 값인가(48회차). 속성 타일
    // 착지로만 바뀌므로 그 타일이 맵에 있어야 한다.
    static func mapAttributeIsValid(
        _ attribute: ChessmanAttribute, graph: RouteGraph
    ) -> Bool {
        if attribute == .none { return true }
        let tile: TileKind
        switch attribute {
        case .cup: tile = .cup
        case .sword: tile = .sword
        case .wand: tile = .wand
        case .disk: tile = .disk
        case .none: return true
        }
        return graph.routes.contains {
            $0.contains { $0.tile == tile }
        }
    }

    // 배치 몬스터(owner -1)가 원본 DMO 배치의 부분집합인가
    // (48회차). 격파하면 사라지므로 부분집합이고, 이름·
    // 방어·속성·오브젝트·위치가 배치와 같아야 한다.
    static func placedKeepersAreValid(
        _ keepers: [KeeperState],
        expected: [KeeperState]
    ) -> Bool {
        var remaining = expected
        for keeper in keepers where keeper.owner == -1 {
            guard let index = remaining.firstIndex(where: {
                // 181-7: 구버전 nil은 이름·위치 등으로
                // 복원되므로 허용, 값이 있으면 일치해야 한다.
                // 196-8: 배치 키퍼 원본 ID까지 일치해야 한다.
                $0.id == keeper.id
                    && $0.name == keeper.name
                    && $0.defenseDice == keeper.defenseDice
                    && (keeper.objectID == nil
                        || $0.objectID == keeper.objectID)
                    && (keeper.attributeRaw == nil
                        || $0.attributeRaw == keeper.attributeRaw)
                    && $0.position == keeper.position
            }) else { return false }
            remaining.remove(at: index)
        }
        return true
    }

    func canUseAbility(player: Int, unit: Int, member: Chessman) -> Bool {
        guard case .awaitingRoll(let current) = phase, current == player,
              players[player].abilityUsedThisTurn != true,
              players[player].gaugeFull(member: member),
              players[player].units.indices.contains(unit),
              players[player].units[unit].members.contains(member),
              let ability = member.ability, ability != .ggg else { return false }
        let unitState = players[player].units[unit]
        // 135회차 5번: 같은 크기라도 잔여가 새 지속보다
        // 짧으면 갱신 이득이 있다.
        func renewalGain(kind: TimedEffect.Kind,
                         magnitude: Int, turns: Int) -> Bool {
            unitState.effects.contains {
                $0.kind == kind
                    && $0.magnitude == magnitude
                    && $0.remainingTurns < turns
            }
        }
        // 142회차 1번: Destroy/Block 고정(4개)이 등급
        // 지속 내내 덮으면 주사위 등급은 이득이 없다.
        // GS(크기 0)는 늘어난 개수까지 고정돼 제외한다.
        func fixedCovers(kind: TimedEffect.Kind,
                         turns: Int) -> Bool {
            let participant = kind == .fixedDefense
                && unitState.members.count > 1
                ? unitState.members[1] : unitState.members[0]
            return unitState.effects.contains {
                $0.kind == kind && $0.magnitude > 0
                    && $0.sourceMemberID == participant.id
                    && $0.remainingTurns >= turns
            }
        }
        // 역할 위치가 맞지 않으면 효과가 참가 멤버에게 닿지 않아
        // 게이지만 소모되므로 발동 자체를 막는다. 공격은
        // members[0], 방어는 2인 이상일 때 members[1]이다.
        // 지력/이동/무장형/GS는 말 전체 또는 지원 위치에서
        // 작용하므로 위치를 가리지 않는다.
        switch ability {
        case .attackA, .attackB, .attackC, .destroy:
            guard unitState.members[0].id == member.id else {
                return false
            }
        case .defenseA, .defenseB, .defenseC, .block:
            let defender = unitState.members.count > 1
                ? unitState.members[1] : unitState.members[0]
            guard defender.id == member.id else { return false }
        case .destroyBlock, .reroll, .opponentMinus:
            // 단독이면 공격/방어 모두, 파티에서는 참가 위치에
            // 맞는 쪽이 적용된다. 세 번째 서포트에서는 둘 다
            // 닿지 않으므로 발동을 막는다. 재굴림도 참가한
            // 나야트레이 주사위만 다시 굴린다.
            let defender = unitState.members.count > 1
                ? unitState.members[1] : unitState.members[0]
            guard unitState.members[0].id == member.id
                    || defender.id == member.id else {
                return false
            }
        default:
            break
        }
        // 지력 등급은 지원 위치에서만 작용한다. 파티 리더
        // (공격 참가자)가 쓰면 게이지만 소모되므로 막는다.
        // 솔로는 최종값 보정으로 적용되므로 허용한다.
        if ability == .intellectA || ability == .intellectB
            || ability == .intellectC {
            if unitState.members.count > 1,
               unitState.members[0].id == member.id {
                return false
            }
        }
        // 주사위 등급/발키리는 상한·반감·고정 주사위 때문에
        // 이득이 없으면 게이지만 소모되므로 발동을 막는다
        // (52·59·63회차).
        switch ability {
        case .moveA, .moveB:
            // 등급 효과는 크기 최대값으로 교체된다. 기존
            // 크기를 base에 넣고 새 크기를 그대로 더하면
            // 아마게돈 반감에서 없는 이득이 생긴다(100회차 6번).
            let grade: Int = ability == .moveA ? 2 : 1
            let existing = unitState.effectMagnitude(.moveDice)
            // 122회차 1번: 기존 효과를 기준에 넣고 증가분만 본다.
            let added: Int = max(0, grade - existing)
            let base: Int = unitState.moveDiceCount
                + unitState.effectMagnitude(.goddessShoes)
                + existing
            if !diceCountGain(player: player, base: base,
                              cap: 4, added: added),
               !renewalGain(kind: .moveDice, magnitude: grade,
                            turns: ability == .moveA ? 1 : 2) {
                return false
            }
        case .attackA, .attackB:
            let grade: Int = ability == .attackA ? 2 : 1
            let existing = unitState.effectMagnitude(.attackDice)
            let added: Int = max(0, grade - existing)
            let base: Int = unitState.attackDiceCount + existing
            let turns: Int = ability == .attackA ? 1 : 2
            if fixedCovers(kind: .fixedAttack, turns: turns) {
                return false
            }
            if !diceCountGain(player: player, base: base,
                              cap: 6, added: added),
               !renewalGain(kind: .attackDice,
                            magnitude: grade, turns: turns) {
                return false
            }
        case .defenseA, .defenseB:
            let grade: Int = ability == .defenseA ? 2 : 1
            let existing = unitState.effectMagnitude(.defenseDice)
            let added: Int = max(0, grade - existing)
            let base: Int = unitState.defenseDiceCount + existing
            let turns: Int = ability == .defenseA ? 2 : 3
            if fixedCovers(kind: .fixedDefense, turns: turns) {
                return false
            }
            if !diceCountGain(player: player, base: base,
                              cap: 6, added: added),
               !renewalGain(kind: .defenseDice,
                            magnitude: grade, turns: turns) {
                return false
            }
        case .valkyrie:
            func sideGain(attacking: Bool) -> Bool {
                let dice: Int = attacking
                    ? effectiveAttackDice(player: player,
                                          unit: unitState)
                    : effectiveDefenseDice(player: player,
                                           unit: unitState)
                if dice >= 6 { return false }
                let kind: TimedEffect.Kind = attacking
                    ? .fixedAttack : .fixedDefense
                // Destroy/Block(4개 고정)은 발키리 증가분이
                // 고정 개수로 교체돼 이득이 없다. GS는 늘어난
                // 개수까지 6이 돼 이득이다.
                // 서포트로 밀린 고정 출처는 실제 고정이
                // 아니므로 발키리를 막지 않는다(98회차 6번).
                let participant = attacking
                    || unitState.members.count == 1
                    ? unitState.members[0] : unitState.members[1]
                let hasFixedFour: Bool = unitState.effects
                    .contains {
                        $0.kind == kind && $0.magnitude > 0
                            && $0.sourceMemberID == participant.id
                    }
                return !hasFixedFour
            }
            if !sideGain(attacking: true),
               !sideGain(attacking: false),
               !renewalGain(kind: .valkyrie, magnitude: 1,
                            turns: 2) {
                return false
            }
        default:
            break
        }
        // 지력 등급·팀 지력+는 반지·컵 보정 포함 유효 지력이
        // 이미 상한 9면 이득이 없어 발동을 막는다(74회차).
        // 임시 팀 지력+ 몫은 빼고 봐서, 임시 보정이 끝난 뒤
        // 살아날 발동까지 막지 않는다.
        if ability == .intellectA || ability == .intellectB
            || ability == .intellectC {
            let memberIndex = unitState.members.firstIndex {
                $0.id == member.id
            } ?? 0
            // 컵 보정은 지원 위치에서만 붙는다. 공격 방향
            // 지원자는 리더를 뺀 전원, 방어 방향 지원자는
            // 방어 참가자(index1)를 뺀 전원이라 방향별로
            // 상한을 따로 본다(78회차). 한 방향이라도
            // 상한 아래면 발동을 막지 않는다.
            let defenderIndex = unitState.members.count > 1
                ? 1 : 0
            func capped(attacking: Bool) -> Bool {
                let participantIndex = attacking
                    ? 0 : defenderIndex
                let cupBonus = unitState.members.count > 1
                    && memberIndex != participantIndex
                    ? Self.attributeBonus(
                        member: member, role: .cup,
                        mapAttribute: mapAttribute)
                    : 0
                // 기존 지력 등급·팀 지력+도 상한에 넣는다
                // (108회차 3번). 임시 몫까지 이미 9면 재발동은
                // 크기만 키워 실제 기여도가 안 는다.
                return member.intellect
                    + unitState.effectMagnitude(
                        .intellect, sourceMemberID: member.id)
                    + unitState.effectMagnitude(.teamIntellect)
                    + unitState.effectMagnitude(
                        .wisdomRing, sourceMemberID: member.id)
                    + cupBonus >= 9
            }
            let magnitude: Int = ability == .intellectA
                ? 4 : ability == .intellectB ? 3 : 2
            let turns: Int = ability == .intellectA
                ? 1 : ability == .intellectB ? 2 : 3
            if capped(attacking: true),
               capped(attacking: false),
               !renewalGain(kind: .intellect,
                            magnitude: magnitude,
                            turns: turns) {
                return false
            }
        }
        if ability == .teamIntellect {
            // 팀 지력+도 방향별 컵 보정으로 본다(78회차).
            // 어느 방향에서든 한 명이라도 상한 아래면 이득이다.
            let defenderIndex = unitState.members.count > 1
                ? 1 : 0
            func capped(attacking: Bool) -> Bool {
                let participantIndex = attacking
                    ? 0 : defenderIndex
                return unitState.members.enumerated()
                    .allSatisfy { index, member in
                        let cupBonus = index != participantIndex
                            && unitState.members.count > 1
                            ? Self.attributeBonus(
                                member: member, role: .cup,
                                mapAttribute: mapAttribute)
                            : 0
                        return member.intellect
                            + unitState.effectMagnitude(
                                .intellect,
                                sourceMemberID: member.id)
                            + unitState.effectMagnitude(
                                .wisdomRing,
                                sourceMemberID: member.id)
                            + cupBonus >= 9
                    }
            }
            let allCapped = capped(attacking: true)
                && capped(attacking: false)
            // 188-1: 지력 등급이 먼저 만료되거나 팀 지력+
            // 갱신 이득이 있으면 상한이어도 허용한다.
            let gradeExpiring = unitState.effects.contains {
                $0.kind == .intellect
                    && $0.remainingTurns <= 1
            }
            if allCapped, !gradeExpiring,
               !renewalGain(kind: .teamIntellect,
                            magnitude: 3, turns: 2) {
                return false
            }
        }
        // 재굴림 지속(2턴) 내내 양쪽 고정 주사위면 한 번도
        // 발동하지 않으므로 게이지 소모를 막는다(75회차).
        if ability == .reroll {
            // 출처가 참가 위치에 닿는 고정만 센다(98회차 6번).
            // GS(magnitude 0)는 말 전체 적용이다.
            func fixedLong(_ kind: TimedEffect.Kind,
                           attacking: Bool) -> Bool {
                let participant = attacking
                    || unitState.members.count == 1
                    ? unitState.members[0] : unitState.members[1]
                return unitState.effects.contains {
                    $0.kind == kind && $0.remainingTurns >= 2
                        && ($0.magnitude == 0
                            || $0.sourceMemberID == participant.id)
                }
            }
            let attackFixedLong = fixedLong(.fixedAttack,
                                            attacking: true)
            let defenseFixedLong = fixedLong(.fixedDefense,
                                             attacking: false)
            // 186-1: 참가 위치 한쪽만 고정돼도 그쪽에서는
            // 재굴림이 닿지 않는다.
            let isLeader = unitState.members[0].id == member.id
            let defenderID = unitState.members.count > 1
                ? unitState.members[1].id
                : unitState.members[0].id
            let isDefender = defenderID == member.id
            if unitState.members.count == 1 {
                if attackFixedLong, defenseFixedLong {
                    return false
                }
            } else if isLeader, attackFixedLong {
                return false
            } else if isDefender, !isLeader,
                      defenseFixedLong {
                return false
            }
        }
        if ability == .gaugeMinus50 {
            // 깎을 상대 게이지가 없으면 발동하지 않는다.
            let hasTarget = players.indices.contains {
                $0 != player && !sameTeam($0, player)
                    && players[$0].abilityGauge > 0
            }
            if !hasTarget { return false }
        }
        if ability == .armageddon, armageddonActive {
            return false
        }
        // Keeper 오라는 시작 칸에서 조우 후보가 비어
        // 게이지만 소모되므로 발동을 막는다.
        if ability == .keeper,
           graph.sameCell(unitState.position, graph.start) {
            return false
        }
        // Destroy+Block은 양쪽 고정 효과가 모두 이미 걸려
        // 있으면 게이지만 소모된다. 한쪽이라도 새로 걸리면 허용.
        if ability == .destroyBlock {
            // 172-5: 참가 위치 쪽만 고정되고, GS가 잔여 기간
            // 내내 현재 주사위(4개 이상) 전부를 고정하면
            // Destroy+Block 추가 이득이 없다.
            func sideBenefit(attacking: Bool, turns: Int) -> Bool {
                let participant = attacking
                    || unitState.members.count == 1
                    ? unitState.members[0] : unitState.members[1]
                guard participant.id == member.id else {
                    return false
                }
                let kind: TimedEffect.Kind = attacking
                    ? .fixedAttack : .fixedDefense
                let dice = attacking
                    ? effectiveAttackDice(
                        player: player, unit: unitState)
                    : effectiveDefenseDice(
                        player: player, unit: unitState)
                let gsCovers = unitState.effects.contains {
                    $0.kind == kind && $0.magnitude == 0
                        && $0.remainingTurns >= turns
                }
                if gsCovers, dice >= 4,
                   !unitState.hasEffect(.valkyrie) {
                    return false
                }
                return effectWouldApply(
                    unit: unitState, kind: kind, turns: turns,
                    magnitude: 4, sourceMemberID: member.id)
            }
            if !sideBenefit(attacking: true, turns: 2),
               !sideBenefit(attacking: false, turns: 3) {
                return false
            }
        }
        // GS는 Destroy/Block(4개 고정)보다 주사위가 많을 때만
        // 이득이다. 양쪽 다 이득이 없으면 게이지 소모를 막는다.
        if ability == .gs {
            func sideBenefits(kind: TimedEffect.Kind,
                              currentDice: Int) -> Bool {
                let existing = unitState.effects.filter {
                    $0.kind == kind
                }
                if existing.contains(where: {
                    $0.magnitude == 0 && $0.remainingTurns >= 2
                }) { return false }
                // 기존 Destroy/Block이 1턴만 남았으면 GS로
                // 고정 기간을 1턴 더 늘릴 수 있어 이득이다.
                if existing.contains(where: {
                    $0.magnitude > 0 && $0.remainingTurns < 2
                }) { return true }
                guard let fixed = existing
                    .filter({ $0.magnitude > 0 })
                    .map(\.magnitude).max() else { return true }
                let fixedCount = armageddonAffects(player: player)
                    ? (fixed + 1) / 2 : fixed
                return currentDice > fixedCount
            }
            let attackBenefits = sideBenefits(
                kind: .fixedAttack,
                currentDice: effectiveAttackDice(
                    player: player, unit: unitState))
            let defenseBenefits = sideBenefits(
                kind: .fixedDefense,
                currentDice: effectiveDefenseDice(
                    player: player, unit: unitState))
            if !attackBenefits, !defenseBenefits { return false }
        }
        // 129회차 5번: 같은 칸 잔여 3턴 Keeper 오라는
        // 다시 켜도 늘지 않는다.
        if ability == .keeper,
           unitState.effects.contains(where: {
               $0.kind == .keeperAura
                   && $0.remainingTurns >= 3
                   && $0.position.map {
                       graph.sameCell($0, unitState.position)
                   } == true
           }) {
            return false
        }
        // 이미 더 강하거나 같은 지속효과가 있으면 재발동으로
        // 게이지만 소모되므로 막는다.
        if let spec = Self.abilityEffectSpec(ability) {
            if !effectWouldApply(unit: unitState, kind: spec.kind,
                                 turns: spec.turns,
                                 magnitude: spec.magnitude,
                                 sourceMemberID: member.id) {
                return false
            }
        }
        if ability == .curseTile || ability == .keeperC {
            let position = unitState.position
            let tile = tile(at: position)
            if ability == .curseTile {
                let occupied = keepers.contains {
                    graph.sameCell($0.position, position)
                } || bombs.contains {
                    graph.sameCell($0.position, position)
                }
                return tile != .start && tile != .goal && tile != .curse
                    && !tile.isWarp && !occupied
                    && installCellValid(player: player,
                                        position: position,
                                        allowOpponent: true)
            }
            let occupied = keepers.contains {
                graph.sameCell($0.position, position)
            } || bombs.contains {
                graph.sameCell($0.position, position)
            }
            return tile != .start && tile != .goal && !tile.isWarp
                && !occupied
                && installCellValid(player: player, position: position,
                                    unit: unit)
        }
        return true
    }

    // 전투 중 지금 결정할 플레이어가 낼 수 있는 카드들.
    func battleCards(player: Int) -> [CardKind] {
        guard case .awaitingBattle(let current, let context) = phase,
              current == player,
              !context.usedCardPlayers.contains(player) else { return [] }
        return players[player].cards.filter {
            battleCardUsable(player: player, card: $0, context: context)
        }
    }

    private func battleCardUsable(player: Int, card: CardKind,
                                  context: BattleContext) -> Bool {
        // 전투 카드는 각자 자기 ROLL 단계에서 제출한다.
        // 공격 측은 선공 ROLL(preRoll), 방어 측은 왼쪽
        // 공개 뒤 후공 ROLL(defenderRoll)이다. 방어 측 카드
        // 확인이 왼쪽 선공을 막으면 안 된다(2026-12-22
        // 실기기: CPU가 덮쳤는데 "카드 없이 확인"에서 멈춰
        // 선공 CPU가 공격하지 않았다). 제출 효과는 굴린 뒤
        // 분류 순서대로 자동 발동한다(0x10cf0).
        switch context.stage {
        case .preRoll, .defenderRoll:
            // preRoll은 공격 측, defenderRoll은 방어 측만
            // 카드를 낼 수 있다.
            guard (context.stage == .preRoll)
                == (player == context.attacker)
            else { return false }
            guard card.effect.isBattleOnly else { return false }
            // 효과가 없는 제출은 막는다: 이미 발키리가
            // 걸렸거나 주사위가 상한이면 발키리, 참가자
            // 지력이 상한이면 지혜의반지.
            let isAttacker = player == context.attacker
            let unitID = isAttacker ? context.attackerUnitID
                : context.defenderUnitID
            guard let unit = players[player].units.first(
                where: { $0.id == unitID }) else { return true }
            // 동점 특수 대사로 취소된 무장 효과는 마커가
            // 남아 있어 같은 종류 카드를 다시 낼 수 있다.
            func armedActive(_ kind: TimedEffect.Kind) -> Bool {
                unit.hasEffect(kind)
                    && !context.triggeredEffects.contains(
                        "\(kind)-\(player)")
            }
            // 상대 저주(제출/무장/손패)가 무장 오리발·체인지
            // 판정 뒤에 총합을 깎으면 카드 오리발·체인지가
            // 뒤늦게 이득이 된다(50회차). 무장은 지고 있을
            // 때만 먼저 발동하므로 그 경우까지 막지 않는다.
            let opponentCurseThreat: Bool = {
                guard let opponent = isAttacker
                    ? context.defenderPlayer : context.attacker
                else { return false }
                if let raw = context.submittedEffects?[opponent],
                   let effect = CardKind.Effect(rawValue: raw),
                   effect == .oddCurse || effect == .evenCurse {
                    return true
                }
                // 상대 손패 저주는 보지 않는다. 사용 가능
                // 목록이 UI에 그대로 쓰여 손패 정보가 새어
                // 나간다(106회차 2번).
                // 183-3: 무장 저주는 무장 오리발·체인지보다
                // 먼저 발동해 카드가 소모만 되므로 제출
                // 저주일 때만 위협으로 센다.
                return false
            }()
            switch card.effect {
            case .valkyrie:
                if armedActive(.valkyrie) { return false }
                if isAttacker, context.attackerValkyrie { return false }
                if !isAttacker, context.defenderValkyrie { return false }
                // Destroy/Block(4개 고정)에서는 늘어난 개수가
                // 고정 개수로 교체돼 이득이 없다. GS(현재 개수
                // 전부 6)는 발키리로 늘린 개수까지 6이 돼
                // 이득이므로 허용한다(50회차). 고정 동점
                // 취소 뒤에도 상한 6개면 소모만 된다.
                let dice = isAttacker
                    ? effectiveAttackDice(player: player, unit: unit)
                    : effectiveDefenseDice(player: player, unit: unit)
                if context.fixedDiceCancelled != true,
                   fixedDiceCount(
                    unit: unit, attacking: isAttacker,
                    current: dice, player: player) != nil {
                    let fixedKind: TimedEffect.Kind =
                        isAttacker ? .fixedAttack : .fixedDefense
                    let hasGS = unit.effects.contains {
                        $0.kind == fixedKind && $0.magnitude == 0
                    }
                    if !hasGS { return false }
                }
                return dice < 6
            case .wisdomRing:
                let participant = isAttacker || unit.members.count == 1
                    ? unit.members[0] : unit.members[1]
                let rings = unit.effectMagnitude(
                    .wisdomRing, sourceMemberID: participant.id)
                // 임시 지력 보정(팀 지력+/등급)이 상한을 채워도
                // 반지는 영구라 보정 종료 뒤 살아난다. 임시 몫을
                // 빼고 판정한다(67회차).
                return participant.intellect + rings < 9
            case .selfDestruct:
                // 공격 측 자폭이 이미 적용됐거나 자기 무장
                // 자폭이 걸려 있으면 중복 소모를 막는다
                // (72·74회차).
                return context.selfDestructBy == nil
                    && !armedActive(.selfDestruct)
            case .oddCurse, .evenCurse:
                // 123회차 4번: 상대 주사위가 0개면 파괴할
                // 마지막 주사위가 없어 소모만 된다.
                // 타입 검사 시간 초과를 피하려고 긴
                // 중첩 삼항을 단계별로 푼다.
                var opponentDice: Int
                if isAttacker {
                    if let defender = context.defenderPlayer {
                        if context.defenseRolls.isEmpty {
                            let defenderUnit: UnitState =
                                players[defender].units.first {
                                    $0.id
                                        == context.defenderUnitID
                                } ?? unit
                            // 135회차 6번: Block 고정·무장
                            // 발키리·제출 발키리로 생길
                            // 방어 주사위도 파괴 대상이다.
                            opponentDice = effectiveDefenseDice(
                                player: defender,
                                unit: defenderUnit)
                            if fixedDiceCount(
                                unit: defenderUnit,
                                attacking: false,
                                current: opponentDice,
                                player: defender) != nil {
                                opponentDice = max(
                                    opponentDice, 1)
                            }
                            if defenderUnit.hasEffect(.valkyrie)
                                || context.defenderValkyrie {
                                opponentDice = max(
                                    opponentDice, 1)
                            }
                        } else {
                            opponentDice =
                                context.defenseRolls.count
                        }
                    } else {
                        opponentDice =
                            context.effectiveKeeperDefenseDice
                            ?? context.keeperDefenseDice
                    }
                } else if context.attackRolls.isEmpty {
                    let attackerUnit: UnitState =
                        players[context.attacker].units.first {
                            $0.id == context.attackerUnitID
                        } ?? unit
                    opponentDice = effectiveAttackDice(
                        player: context.attacker,
                        unit: attackerUnit)
                } else {
                    opponentDice = context.attackRolls.count
                }
                if opponentDice <= 0 { return false }
                return !armedActive(
                    card.effect == .oddCurse
                        ? .oddCurse : .evenCurse)
            case .duckFeet:
                // 무장 오리발/체인지가 먼저 발동하면 카드
                // 제출은 소모만 된다. 단 상대 저주 뒤에
                // 지게 되는 경우(50회차)는 무장이 발동하지
                // 않은 채 카드가 이득이라 허용한다.
                return opponentCurseThreat
                    || (!armedActive(.duckFeet)
                        && !armedActive(.change))
            case .change:
                // 124회차 1번: 무장 체인지가 발동하지 않은
                // 채 상대 저주로 지게 되면 카드 체인지로
                // 뒤집을 수 있어 오리발과 같이 허용한다.
                return opponentCurseThreat
                    || !armedActive(.change)
            default:
                return true
            }
        case .response:
            return false
        }
    }

    // 컴퓨터 정책: 어빌리티/카드 사용, 분기, 합류, 전투 결정을 포함한다.
    func computerAction() -> GameAction? {
        switch phase {
        case .awaitingRoll(let player):
            // 목표에 가장 가까운 말을 움직인다. 실제 굴림과
            // 같은 구성(이동 지속효과/여신의 신발/아마게돈
            // 반감/이동 최종값/디스크 속성)으로 기대값을 내고,
            // 편향은 주사위 구성별 실제 분포 차이로 센다.
            // 출발 칸 위험(키퍼/폭탄/강제 전투/아레나 상대)도 본다.
            func unitScore(_ index: Int) -> Double {
                let unit = players[player].units[index]
                // 워프 포함 거리는 정확 착지 때만 지름길이
                // 된다. 워프 없는 거리와의 차이를 전부
                // 확정 이득으로 세지 않고 40%만 인정한다
                // (52회차).
                let warpDistance: Double = Double(
                    goalDistances[unit.position] ?? 10_000)
                let plainDistance: Double = Double(
                    teleportDistances[unit.position] ?? 10_000)
                let distance: Double = plainDistance > warpDistance
                    ? warpDistance
                        + (plainDistance - warpDistance) * 0.6
                    : warpDistance
                var diceCount = unit.moveDiceCount
                    + unit.effectMagnitude(.moveDice)
                    + unit.effectMagnitude(.goddessShoes)
                diceCount = max(1, min(4, diceCount))
                if armageddonAffects(player: player) {
                    diceCount = max(1, (diceCount + 1) / 2)
                }
                let perDie = unit.moveDiceSides == 6
                    ? 41.0 / 11.0 : 46.0 / 19.0
                var expected = perDie * Double(diceCount)
                // 편향 분포: 6면체 높은 눈 5/낮은 눈 2,
                // 4면체 높은 눈 3.5/낮은 눈 1.5(주사위당).
                if unit.nextRollBias > 0 {
                    expected += (unit.moveDiceSides == 6
                        ? 5.0 - perDie : 3.5 - perDie)
                        * Double(diceCount)
                }
                if unit.nextRollBias < 0 {
                    expected += (unit.moveDiceSides == 6
                        ? 2.0 - perDie : 1.5 - perDie)
                        * Double(diceCount)
                }
                let finalBonus = unit.effectMagnitude(.moveFinal)
                    + Self.attributeBonus(
                        member: unit.members[0], role: .disk,
                        mapAttribute: mapAttribute)
                expected += Double(finalBonus)
                // 131회차 5번: 눈마다 최소 1칸 클램프를
                // 분포로 계산한다.
                // 189-7: 편향이 있어도 음수 최종값의 최소
                // 1칸 클램프를 편향 분포로 계산한다.
                if finalBonus < 0 {
                    var distribution: [Int: Double] = [0: 1.0]
                    for _ in 0..<diceCount {
                        var next: [Int: Double] = [:]
                        for (sum, prob) in distribution {
                            for face in 1...unit.moveDiceSides {
                                // 139회차 8번: 4면체 가중치
                                // [5,5,5,4]/19를 쓴다.
                                let weight: Double
                                if unit.nextRollBias > 0 {
                                    let lo = unit.moveDiceSides / 2
                                    weight = face > lo
                                        ? 1.0 / Double(
                                            unit.moveDiceSides - lo)
                                        : 0
                                } else if unit.nextRollBias < 0 {
                                    let hi = unit.moveDiceSides / 2
                                    weight = face <= hi
                                        ? 1.0 / Double(hi) : 0
                                } else if unit.moveDiceSides == 6 {
                                    weight = face == 1
                                        ? 1.0 / 11.0 : 2.0 / 11.0
                                } else {
                                    weight = face == 4
                                        ? 4.0 / 19.0 : 5.0 / 19.0
                                }
                                next[sum + face, default: 0]
                                    += prob * weight
                            }
                        }
                        distribution = next
                    }
                    expected = distribution.reduce(0.0) {
                        $0 + $1.value
                            * Double(max(1, $1.key
                                + finalBonus))
                    }
                }
                expected = max(1.0, expected)
                // 감옥 말은 탈출 확률만큼만 전진 기대값이
                // 있다. 시도 횟수별 확률 1/6·약26%·약39%
                // (52회차).
                // 출발·경로·착지 위험도 탈출 확률만큼만
                // 실현된다(97회차 3번).
                let jailRiskFactor: Double = unit.jailedTurns > 0
                    ? (unit.jailedTurns >= 3 ? 1.0 / 6.0
                        : unit.jailedTurns == 2 ? 0.261 : 0.389)
                    : 1.0
                // 171-1: 착지 가중치는 탈출 조건부 기대 이동으로
                // 계산하고, 탈출 확률은 위험 전체에만 한 번 곱한다.
                let conditionalExpected = expected
                if unit.jailedTurns > 0 {
                    expected *= jailRiskFactor
                }
                var score = distance - expected
                // 최소 눈으로도 골에 닿는 말은 확정 골인이라
                // 기대값 큰 먼 말보다 먼저 굴린다(55회차).
                // 4리프 최소 눈은 6면 4·4면 3이다. 주사위당
                // 최소 1로 세면 확정 골을 놓친다(83회차).
                let minPerDie: Double = unit.nextRollBias > 0
                    ? (unit.moveDiceSides == 6 ? 4.0 : 3.0)
                    : 1.0
                let minSteps: Double = max(
                    1.0, Double(diceCount) * minPerDie
                        + Double(unit.effectMagnitude(.moveFinal)
                            + Self.attributeBonus(
                                member: unit.members[0],
                                role: .disk,
                                mapAttribute: mapAttribute)))
                // 워프는 정확 착지 때만 발동하므로 확정 골인은
                // 워프 없는 거리로 판정한다(68회차).
                if unit.jailedTurns == 0,
                   plainDistance <= minSteps {
                    score -= 50
                }
                // 193-1: 상대가 다음 턴 확정 골이면 이번 턴
                // 골 도달 확률이 높은 말을 우선한다. 도달
                // 확률은 exactProb 구간 합으로 아래에서
                // 다시 계산하므로 여기서는 거리 기반 근사를
                // 쓰지 않고, 상대 확정 골 여부를 표시만 한다.
                // (실제 가산은 landingRisk 뒤 exactProb 사용)
                // 193-2: 아군 합류 기회는 경로 평가 뒤에
                // reachFactor로 가산한다(아래 참조).
                // Keeper 오라 칸에 선 말은 굴리면 오라를
                // 떠나 강제 전투가 사라진다(57회차).
                if unit.keeperAuraActive(graph: graph),
                   plainDistance > minSteps {
                    score += 4
                }
                // 1턴 남은 전투/이동 효과가 걸린 말은 이번에
                // 굴리지 않으면 효과가 만료된다.
                // 잔여 1턴 고정 주사위·여신의신발·팀 지력+·
                // 무장 발키리/오리발/체인지/홀짝 저주도 이번
                // 턴에 굴리지 않으면 만료된다(43회차).
                // 방어 전용 효과는 다른 말을 굴려도 상대
                // 턴 방어 전투까지 살아 있어 긴급하지 않다
                // (57회차). Raider/재굴림/Peace 잔여 1턴은
                // 이번에 굴리지 않으면 만료된다(54·56회차).
                // 133회차 6번: 상대 턴 방어에도 살아 있는
                // 무장·Peace·팀지력은 긴급도에서 뺀다.
                let expiringKinds: [TimedEffect.Kind] = [
                    .attackDice, .attackFinal, .intellect,
                    .moveDice, .moveFinal,
                    .fixedAttack, .goddessShoes,
                    .raiderAura,
                    // 176-5: 리더 위치 재굴림·상대 주사위-6의
                    // 마지막 공격 기회도 긴급도로 센다.
                    .reroll, .opponentMinus,
                ]
                // 만료 긴급도는 종류당 가장 강한 하나만,
                // 참가 위치에 닿는 효과만 센다. 지력 등급은
                // 리더에게 무효, 공격 등급은 리더 본인만,
                // 재굴림은 참가 본인만이다(85·87·96회차).
                var expiringKindSet: Set<TimedEffect.Kind> = []
                for effect in unit.effects
                where effect.remainingTurns <= 1
                    && expiringKinds.contains(effect.kind) {
                    let reachable: Bool
                    switch effect.kind {
                    case .attackDice, .attackFinal:
                        // 공격 등급 효과는 출처가 서포트로
                        // 밀려도 말에 남아 적용된다(99회차 6번).
                        reachable = true
                    case .fixedAttack:
                        reachable = effect.magnitude == 0
                            || effect.sourceMemberID
                                == unit.members[0].id
                    case .intellect:
                        reachable = unit.members.count == 1
                            || effect.sourceMemberID
                                != unit.members[0].id
                    case .reroll, .opponentMinus:
                        // 방어 참가자는 상대 턴에도 쓸 수 있어
                        // 리더 위치일 때만 마지막 기회다.
                        reachable = effect.sourceMemberID
                            == unit.members[0].id
                    default:
                        reachable = true
                    }
                    if reachable {
                        expiringKindSet.insert(effect.kind)
                    }
                }
                // 179-1: 만료 긴급도도 탈출 확률만큼만 실현된다.
                score -= Double(expiringKindSet.count) * 2.0
                    * jailRiskFactor
                // 게이지가 이미 찬 멤버가 많은 말은 이동
                // 충전이 상한에서 버려진다.
                // 만충 직전 멤버도 기대 이동만큼 게이지가
                // 버려진다. 부족량 대비 기대 이동 비율로
                // 연속 벌점을 준다(88회차).
                for (memberIndex, member)
                    in unit.members.enumerated() {
                    // 134회차 4번: 역할 차단으로 영원히 못
                    // 쓰는 멤버의 게이지 낭비는 세지 않는다.
                    let roleUsable: Bool = {
                        switch member.ability {
                        case .attackA, .attackB, .attackC,
                             .destroy:
                            return memberIndex == 0
                        case .defenseA, .defenseB, .defenseC,
                             .block:
                            return unit.members.count == 1
                                || memberIndex == 1
                        case .destroyBlock, .reroll,
                             .opponentMinus:
                            return memberIndex == 0
                                || (unit.members.count > 1
                                    && memberIndex == 1)
                        case .intellectA, .intellectB,
                             .intellectC:
                            return unit.members.count == 1
                                || memberIndex != 0
                        default:
                            return true
                        }
                    }()
                    if !roleUsable { continue }
                    let cap = member.ability?.gaugeCap ?? 50
                    let missing = Double(max(
                        0, cap - players[player]
                            .gaugeRaw(member: member)))
                    // 179-2: 게이지 낭비는 탈출 조건부 기대
                    // 이동으로 판정하고 확률만큼만 벌점을 준다.
                    if missing < conditionalExpected {
                        score += 0.3 * (1.0 - missing
                            / max(1.0, conditionalExpected))
                            * jailRiskFactor
                    }
                }
                if unit.jailedTurns > 0 {
                    // 자유 말이 있으면 감옥 말을 크게 미루지만,
                    // 전부 감옥이면 탈출 확률을 기대 이동에
                    // 이미 곱했으므로 잔여 턴 차이만 반영해
                    // 골 거리를 압도하지 않게 한다(94회차).
                    let hasFree = players[player].units
                        .contains { $0.jailedTurns == 0 }
                    score += hasFree
                        ? 80 + Double(unit.jailedTurns) * 15
                        : Double(unit.jailedTurns) * 2.0
                }
                if !graph.sameCell(unit.position, graph.start) {
                    if let keeper = keepers.first(where: {
                        graph.sameCell($0.position, unit.position)
                            && keeperIsHostile($0, to: player)
                    }) {
                        score += (3.0
                            + Double(effectiveKeeperDefenseDice(keeper)) * 1.5)
                            * jailRiskFactor
                    }
                    // 자기 폭탄이라도 다른 말이 설치했으면
                    // 실제로 발동한다. 시작 귀환이라 벌점을
                    // 크게 잡아 다른 말을 고르게 한다.
                    if bombs.contains(where: {
                        graph.sameCell($0.position, unit.position)
                            && ($0.justInstalledBy != player
                                || ($0.justInstalledUnitID != nil
                                    && $0.justInstalledUnitID
                                        != unit.id))
                    }) { score += 100 * jailRiskFactor }
                    // 강제 전투(Raider/Keeper 오라)/아레나
                    // 상대가 출발 칸에 있으면 이동 전에 전투다.
                    let onArena = tile(at: unit.position) == .arena
                    // 워프 타일 위 일반 상대도 통과 전투다.
                    // 양쪽 Peace면 피한다(104회차 1번).
                    let onWarp = tile(at: unit.position).isWarp
                    let forcedHere = players.indices.contains {
                        other in
                        other != player && !sameTeam(other, player)
                            && players[other].units.contains {
                                graph.sameCell($0.position,
                                               unit.position)
                                    && (unit.hasEffect(.raiderAura)
                                        || $0.keeperAuraActive(
                                            graph: graph)
                                        || onArena
                                        || (onWarp && !unit.hasPeace
                                            && !$0.hasPeace))
                            }
                    }
                    if forcedHere { score += 6 * jailRiskFactor }
                }
                // 앞쪽 경로 키퍼·왕폭탄 벌점(50회차). 기대
                // 이동 범위 안에서 도달 가능한 칸을 훑는다.
                // 통과 중에도 발동하므로 출발 칸만 보면
                // 위험한 말을 고른다. 분기로 피할 수 있는
                // 칸은 벌점을 절반으로 줄인다.
                // 기대값 반올림 밖(최대 눈) 키퍼·왕폭탄도
                // 도달 가능하므로 최대 이동까지 훑는다
                // (63회차).
                // 불운 편향이면 최대 눈이 절반이라 도달 불가
                // 칸까지 벌점을 주지 않는다(72회차).
                let horizonSides: Int = unit.nextRollBias < 0
                    ? unit.moveDiceSides / 2 : unit.moveDiceSides
                let horizon = max(
                    1, diceCount * horizonSides
                        + unit.effectMagnitude(.moveFinal)
                        + Self.attributeBonus(
                            member: unit.members[0], role: .disk,
                            mapAttribute: mapAttribute))
                func cellDangerous(_ ref: NodeRef) -> Bool {
                    if keepers.contains(where: {
                        graph.sameCell($0.position, ref)
                            && keeperIsHostile($0, to: player)
                    }) { return true }
                    if bombs.contains(where: {
                        graph.sameCell($0.position, ref)
                            && ($0.justInstalledBy != player
                                || ($0.justInstalledUnitID != nil
                                    && $0.justInstalledUnitID
                                        != unit.id))
                    }) { return true }
                    let arena: Bool = tile(at: ref) == .arena
                    let warp: Bool = tile(at: ref).isWarp
                    return players.indices.contains { other in
                        other != player && !sameTeam(other, player)
                            && players[other].units.contains {
                                graph.sameCell($0.position, ref)
                                    && (unit.hasEffect(.raiderAura)
                                        || $0.keeperAuraActive(
                                            graph: graph)
                                        || arena
                                        || (warp && !unit.hasPeace
                                            && !$0.hasPeace))
                            }
                    }
                }
                // 0칸 간선(더미·좌표 전환·워프) 때문에 FIFO
                // 순서가 칸수 순이 아니다. 노드별 최소 도달
                // 칸수를 기록해 짧은 경로 재방문을 허용한다
                // (83·91회차).
                // 135회차 8번: 경로 위험은 도달 확률로
                // 할인한다. 총 이동 분포에서 P(이동>=칸수).
                let reachProb: [Int: Double] = {
                    var dist: [Int: Double] = [0: 1.0]
                    for _ in 0..<diceCount {
                        var next: [Int: Double] = [:]
                        for (sum, prob) in dist {
                            for face in 1...unit.moveDiceSides {
                                let w: Double
                                if unit.nextRollBias > 0 {
                                    let lo = unit.moveDiceSides / 2
                                    w = face > lo
                                        ? 1.0 / Double(
                                            unit.moveDiceSides - lo)
                                        : 0
                                } else if unit.nextRollBias < 0 {
                                    let hi = unit.moveDiceSides / 2
                                    w = face <= hi
                                        ? 1.0 / Double(hi) : 0
                                } else if unit.moveDiceSides == 6 {
                                    w = face == 1
                                        ? 1.0 / 11.0 : 2.0 / 11.0
                                } else {
                                    w = face == 4
                                        ? 4.0 / 19.0 : 5.0 / 19.0
                                }
                                if w > 0 {
                                    next[sum + face, default: 0]
                                        += prob * w
                                }
                            }
                        }
                        dist = next
                    }
                    var result: [Int: Double] = [:]
                    for steps in 0...max(1, horizon) {
                        result[steps] = dist.reduce(0.0) {
                            $0 + ($1.key + finalBonus >= steps
                                ? $1.value : 0)
                        }
                    }
                    return result
                }()
                // 185-1: 워프 도착 위험은 정확 착지 확률만큼만
                // 실현된다.
                let exactProb: [Int: Double] = {
                    var dist: [Int: Double] = [0: 1.0]
                    for _ in 0..<diceCount {
                        var next: [Int: Double] = [:]
                        for (sum, prob) in dist {
                            for face in 1...unit.moveDiceSides {
                                let w: Double
                                if unit.nextRollBias > 0 {
                                    let lo = unit.moveDiceSides / 2
                                    w = face > lo
                                        ? 1.0 / Double(
                                            unit.moveDiceSides - lo)
                                        : 0
                                } else if unit.nextRollBias < 0 {
                                    let hi = unit.moveDiceSides / 2
                                    w = face <= hi
                                        ? 1.0 / Double(hi) : 0
                                } else if unit.moveDiceSides == 6 {
                                    w = face == 1
                                        ? 1.0 / 11.0 : 2.0 / 11.0
                                } else {
                                    w = face == 4
                                        ? 4.0 / 19.0 : 5.0 / 19.0
                                }
                                if w > 0 {
                                    next[sum + face, default: 0]
                                        += prob * w
                                }
                            }
                        }
                        dist = next
                    }
                    var result: [Int: Double] = [:]
                    for (sum, prob) in dist {
                        result[max(1, sum + finalBonus),
                               default: 0] += prob
                    }
                    return result
                }()
                // 193-1: 상대 다음 턴 확정 골이면 이번 턴
                // 도달 확률(정확 착지 분포의 거리 이상 합)에
                // 비례해 점수를 낮춘다.
                if unit.jailedTurns == 0 {
                    let foeCertainGoal = players.indices.contains {
                        other in
                        other != player
                            && !sameTeam(other, player)
                            && players[other].units.contains { foe in
                                guard foe.jailedTurns == 0 else {
                                    return false
                                }
                                var foeDice = foe.moveDiceCount
                                    + foe.effectMagnitude(.moveDice)
                                    + foe.effectMagnitude(
                                        .goddessShoes)
                                foeDice = max(1, min(4, foeDice))
                                if armageddonAffects(
                                    player: other) {
                                    foeDice = max(
                                        1, (foeDice + 1) / 2)
                                }
                                let foeMinPerDie: Double =
                                    foe.nextRollBias > 0
                                    ? (foe.moveDiceSides == 6
                                        ? 4.0 : 3.0) : 1.0
                                let foeMin = max(
                                    1.0, Double(foeDice)
                                        * foeMinPerDie
                                        + Double(foe
                                            .effectMagnitude(
                                                .moveFinal)
                                            + Self.attributeBonus(
                                                member: foe
                                                    .members[0],
                                                role: .disk,
                                                mapAttribute:
                                                    mapAttribute)))
                                let foeDist = Double(
                                    teleportDistances[foe.position]
                                        ?? Int.max)
                                return foeDist <= foeMin
                            }
                    }
                    if foeCertainGoal {
                        let need = Int(plainDistance.rounded())
                        let reachGoal = exactProb.reduce(0.0) {
                            $0 + ($1.key >= need ? $1.value : 0)
                        }
                        score -= reachGoal * 20.0
                    }
                }
                func reachFactor(_ steps: Int) -> Double {
                    // 최소 이동 이하 칸은 확실히 지난다.
                    if Double(steps) <= minSteps { return 1.0 }
                    return reachProb[steps] ?? 0
                }
                var frontier: [(ref: NodeRef, steps: Int)] =
                    [(unit.position, 0)]
                var visited: [NodeRef: Int] = [unit.position: 0]
                var pathPenalty = 0.0
                var countedDanger: Set<String> = []
                // 같은 좌표 다른 NodeRef는 같은 칸 위험을
                // 한 번만 센다(103회차 3번).
                func dangerKey(_ kind: String,
                               _ ref: NodeRef) -> String {
                    let node = graph.node(ref)
                    return "\(kind)\(node.x)-\(node.y)"
                }
                while !frontier.isEmpty {
                    frontier.sort { $0.steps < $1.steps }
                    let (ref, steps) = frontier.removeFirst()
                    guard steps < horizon,
                          steps <= (visited[ref] ?? Int.max)
                    else { continue }
                    let options = graph.successors(of: ref)
                    for next in options {
                        let cost = graph.stepCost(
                            from: ref, to: next)
                        let nextSteps = steps + cost
                        guard nextSteps <= horizon,
                              nextSteps < (visited[next] ?? Int.max)
                        else { continue }
                        visited[next] = nextSteps
                        frontier.append((next, nextSteps))
                        if graph.sameCell(next, unit.position) {
                            continue
                        }
                        // 193-2: 통과·착지 합류 기회 보너스.
                        // 합쳐서 3명을 넘지 않는 아군이 경로에
                        // 있으면 도달 확률만큼 점수를 낮춘다.
                        if unit.members.count < 3,
                           players[player].units.contains(
                            where: { ally in
                                ally.id != unit.id
                                    && ally.jailedTurns == 0
                                    && unit.members.count
                                        + ally.members.count <= 3
                                    && graph.sameCell(
                                        ally.position, next)
                            }) {
                            let joinKey = dangerKey("j", next)
                            if countedDanger.insert(
                                joinKey).inserted {
                                pathPenalty -= 4.0
                                    * reachFactor(nextSteps)
                            }
                        }
                        // 분기 양쪽 모두 위험하면 피할 수 있는
                        // 위험으로 절반만 세지 않는다(72회차).
                        let avoidable = options.count > 1
                            && options.contains {
                                !cellDangerous($0)
                            }
                        if let keeper = keepers.first(where: {
                            graph.sameCell($0.position, next)
                                && keeperIsHostile($0, to: player)
                        }) {
                            let penalty = 3.0
                                + Double(effectiveKeeperDefenseDice(keeper))
                            // 연속 위험은 최대값 하나가 아니라
                            // 칸별 한 번씩 할인 합산한다(96회차).
                            let cellKey = dangerKey("k", next)
                            if countedDanger.insert(cellKey).inserted {
                                pathPenalty += (avoidable
                                    ? penalty / 2 : penalty)
                                    * reachFactor(nextSteps)
                            }
                        }
                        if bombs.contains(where: {
                            graph.sameCell($0.position, next)
                                && ($0.justInstalledBy != player
                                    || ($0.justInstalledUnitID
                                            != nil
                                        && $0.justInstalledUnitID
                                            != unit.id))
                        }) {
                            let cellKey = dangerKey("b", next)
                            if countedDanger.insert(cellKey).inserted {
                                pathPenalty += (avoidable
                                    ? 25.0 : 50.0)
                                    * reachFactor(nextSteps)
                            }
                        }
                        // 강제 전투 상대(Raider/Keeper 오라/
                        // 싸움 타일)는 통과 중에도 걸린다
                        // (60회차).
                        let nextArena: Bool =
                            tile(at: next) == .arena
                        let nextWarp: Bool =
                            tile(at: next).isWarp
                        for other in players.indices
                        where other != player
                            && !sameTeam(other, player) {
                            for foe in players[other].units
                            where graph.sameCell(foe.position, next)
                                && (unit.hasEffect(.raiderAura)
                                    || foe.keeperAuraActive(
                                        graph: graph)
                                    || nextArena
                                    || (nextWarp && !unit.hasPeace
                                        && !foe.hasPeace)) {
                                // 199-6: 원시 방어 수가 아니라
                                // 실제 참가자 유효 방어(고정 포함)
                                let foeDefDice = effectiveDefenseDice(
                                    player: other, unit: foe)
                                let foeFixed = fixedDiceCount(
                                    unit: foe, attacking: false,
                                    current: foeDefDice,
                                    player: other)
                                let penalty: Double = 3.0
                                    + Double(foeFixed ?? foeDefDice)
                                let cellKey = dangerKey("f", next)
                                if countedDanger.insert(cellKey).inserted {
                                    pathPenalty += (avoidable
                                        ? penalty / 2 : penalty)
                                        * reachFactor(nextSteps)
                                }
                            }
                        }
                        // 워프 칸 착지 도착 칸의 키퍼·왕폭탄·
                        // 강제 상대도 벌점이다(55회차).
                        // 145회차 5번: 워프 칸을 통과만 하면
                        // 도착 칸 위험은 없다. 정확 착지
                        // 가능한 칸수에서만 본다.
                        if tile(at: next).isWarp,
                           Double(nextSteps) >= minSteps,
                           graph.node(next).linkType == 10 {
                            let target: NodeRef =
                                graph.linkTarget(graph.node(next))
                            if graph.contains(target) {
                                // 124회차 4번: 워프 도착 칸을
                                // visited에 넣으면 일반 경로
                                // 확장이 막힌다. 위험 중복은
                                // countedDanger가 막는다.
                                if let keeper = keepers.first(
                                    where: {
                                        graph.sameCell(
                                            $0.position, target)
                                            && keeperIsHostile(
                                                $0, to: player)
                                    }) {
                                    let cellKey = dangerKey("k", target)
                                    if countedDanger.insert(cellKey).inserted {
                                        pathPenalty += (3.0 + Double(
                                            effectiveKeeperDefenseDice(keeper)))
                                            * (exactProb[nextSteps] ?? 0)
                                    }
                                }
                                if bombs.contains(where: {
                                    graph.sameCell(
                                        $0.position, target)
                                        && ($0.justInstalledBy
                                                != player
                                            || ($0
                                                .justInstalledUnitID
                                                != nil
                                                && $0
                                                .justInstalledUnitID
                                                != unit.id))
                                }) {
                                    let cellKey = dangerKey("b", target)
                                    if countedDanger.insert(cellKey).inserted {
                                        pathPenalty += 50
                                            * (exactProb[nextSteps] ?? 0)
                                    }
                                }
                                // 워프 도착 칸 강제 전투 상대도
                                // 벌점이다(69회차).
                                let targetArena: Bool =
                                    tile(at: target) == .arena
                                for other in players.indices
                                where other != player
                                    && !sameTeam(other, player) {
                                    for foe in players[other].units
                                    where graph.sameCell(
                                        foe.position, target)
                                        && (unit.hasEffect(
                                                .raiderAura)
                                            || foe
                                                .keeperAuraActive(
                                                    graph: graph)
                                            || targetArena) {
                                        let cellKey = dangerKey("f", target)
                                        if countedDanger.insert(cellKey).inserted {
                                            // 199-6: 워프 도착도 참가자 기준
                                            let wd = effectiveDefenseDice(
                                                player: other, unit: foe)
                                            let wf = fixedDiceCount(
                                                unit: foe,
                                                attacking: false,
                                                current: wd,
                                                player: other)
                                            pathPenalty += (3.0 + Double(
                                                wf ?? wd))
                                                * (exactProb[nextSteps] ?? 0)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                score += pathPenalty * jailRiskFactor
                // 착지 타일·일반 상대 착지 전투도 기대 이동
                // 범위 안에서 본다. 딱 맞게 착지할 확률만큼
                // 할인해 반영한다(92회차).
                var landingRisk = 0.0
                // 144회차 2번: 같은 좌표 다른 NodeRef 중복 제거.
                var seenLandingCells: Set<String> = []
                // 180-1: 같은 좌표 대표 칸수는 딕셔너리 순회
                // 순서가 아니라 기대 이동에 가장 가까운 칸수를
                // 결정적으로 고른다.
                for (ref, steps) in visited.sorted(by: {
                    let da = abs(Double($0.value)
                        - conditionalExpected)
                    let db = abs(Double($1.value)
                        - conditionalExpected)
                    if da != db { return da < db }
                    if $0.value != $1.value {
                        return $0.value < $1.value
                    }
                    if $0.key.route != $1.key.route {
                        return $0.key.route < $1.key.route
                    }
                    return $0.key.index < $1.key.index
                })
                where steps > 0 && steps <= horizon
                    && Double(steps) >= minSteps
                    && !graph.sameCell(ref, unit.position) {
                    // 최소 이동보다 가까운 칸은 착지 불가라
                    // 빼고(101회차 2번), 기대 이동에 가까울수록
                    // 착지 확률이 높아 가중하며, 위험 칸은
                    // 최대값 하나가 아니라 누적한다(107회차 4번).
                    let landingNode = graph.node(ref)
                    if !seenLandingCells.insert(
                        "\(landingNode.x)-\(landingNode.y)")
                        .inserted {
                        continue
                    }
                    // 193-3: 착지 위험 가중치는 기대 거리
                    // 근사가 아니라 정확 착지 확률이다.
                    let weight = exactProb[steps] ?? 0
                    var cellRisk = 0.0
                    switch tile(at: ref) {
                    case .jail: cellRisk += 3.0
                    case .doa: cellRisk += 2.0
                    case .curse:
                        if !players[player].cards.isEmpty {
                            cellRisk += 1.5
                        }
                    // 125회차 3번: 전진 최종 착지와 랜덤
                    // 변환 위험도 본다.
                    case .forward3, .forward4:
                        cellRisk += 0.5
                        let fwd = tile(at: ref) == .forward3
                            ? 3 : 4
                        var frontier: [(NodeRef, Int)] =
                            [(ref, 0)]
                        var seenFwd: Set<String> = ["\(ref.route)-\(ref.index)-0"]
                        var seenRiskCells: Set<String> = []
                        while !frontier.isEmpty {
                            let (cur, steps) =
                                frontier.removeFirst()
                            // 176-6: 전진 중간 칸 키퍼·왕폭탄·
                            // 강제 상대와 최종 칸 일반 상대·
                            // 저주 타일도 착지 위험에 넣는다.
                            if steps > 0 {
                                let node = graph.node(cur)
                                let cellKey = "\(node.x)-\(node.y)-\(steps == fwd)"
                                if seenRiskCells.insert(cellKey)
                                    .inserted {
                                    if steps < fwd {
                                        if keepers.contains(where: {
                                            graph.sameCell(
                                                $0.position, cur)
                                                && keeperIsHostile(
                                                    $0, to: player)
                                        }) { cellRisk += 1.5 }
                                        // 184-1·187-1: 설치 직후
                                        // 자기 폭탄은 발동하지 않는다.
                                        if bombs.contains(where: {
                                            graph.sameCell(
                                                $0.position, cur)
                                                && ($0.justInstalledBy
                                                        != player
                                                    || ($0.justInstalledUnitID
                                                            != nil
                                                        && $0.justInstalledUnitID
                                                            != unit.id))
                                        }) { cellRisk += 3.0 }
                                        let forcedHere =
                                            players.indices.contains {
                                                other in
                                                other != player
                                                    && !sameTeam(
                                                        other, player)
                                                    && players[other]
                                                        .units.contains {
                                                            graph.sameCell(
                                                                $0.position,
                                                                cur)
                                                                && (unit
                                                                    .hasEffect(
                                                                        .raiderAura)
                                                                    || $0
                                                                    .keeperAuraActive(
                                                                        graph:
                                                                            graph)
                                                                    || tile(
                                                                        at: cur)
                                                                        == .arena)
                                                        }
                                            }
                                        if forcedHere {
                                            cellRisk += 1.5
                                        }
                                    } else {
                                        if tile(at: cur) == .curse,
                                           !players[player]
                                               .cards.isEmpty {
                                            cellRisk += 1.5
                                        }
                                        let foeHere =
                                            players.indices.contains {
                                                other in
                                                other != player
                                                    && !sameTeam(
                                                        other, player)
                                                    && players[other]
                                                        .units.contains {
                                                            graph.sameCell(
                                                                $0.position,
                                                                cur)
                                                                && !unit
                                                                    .hasPeace
                                                                && !$0
                                                                    .hasPeace
                                                        }
                                            }
                                        if foeHere {
                                            cellRisk += 1.0
                                        }
                                    }
                                }
                            }
                            if steps == fwd {
                                if tile(at: cur) == .jail
                                    || tile(at: cur) == .doa {
                                    cellRisk += 2.0
                                }
                                if keepers.contains(where: {
                                    graph.sameCell(
                                        $0.position, cur)
                                        && keeperIsHostile(
                                            $0, to: player)
                                }) || bombs.contains(where: {
                                    graph.sameCell(
                                        $0.position, cur)
                                        && ($0.justInstalledBy
                                                != player
                                            || ($0.justInstalledUnitID
                                                    != nil
                                                && $0.justInstalledUnitID
                                                    != unit.id))
                                }) {
                                    cellRisk += 2.0
                                }
                                continue
                            }
                            for next in graph.successors(
                                of: cur) {
                                let nextSteps = steps
                                    + graph.stepCost(
                                        from: cur, to: next)
                                let key = "\(next.route)-\(next.index)-\(nextSteps)"
                                if seenFwd.insert(key).inserted {
                                    frontier.append(
                                        (next, nextSteps))
                                }
                            }
                        }
                    case .randomOnce:
                        cellRisk += 1.5
                    case .randomEvery:
                        cellRisk += 0.8
                    // 134회차 3번: 이로운 착지 타일 이득.
                    case .box:
                        if players[player].cards.count
                            < Self.maxCards {
                            cellRisk -= 1.5
                        }
                    case .blessing:
                        cellRisk -= Double(max(
                            0, Self.maxCards
                                - players[player].cards.count))
                            * 0.8
                    case .ability:
                        // 191-3: 상태(성공 눈·부족량·역할
                        // 차단) 기반 보너스. 셀 위험 척도로
                        // 절반만 반영한다.
                        cellRisk += Self.abilityTilePenalty(
                            playerState: players[player],
                            unit: unit) / 2.0
                    case .soulPool:
                        cellRisk += Self.soulPoolPenalty(
                            playerState: players[player],
                            unit: unit) / 2.0
                    case .clover:
                        if unit.nextRollBias <= 0 {
                            cellRisk -= 1.5
                        }
                    // 141회차 6번: 불운 착지는 클로버
                    // 편향을 잃는 손실까지 센다.
                    case .misfortune:
                        cellRisk += unit.nextRollBias > 0
                            ? 2.5 : 1.0
                    default: break
                    }
                    if !unit.hasPeace,
                       players.indices.contains(where: { other in
                           other != player
                               && !sameTeam(other, player)
                               && players[other].units.contains {
                                   graph.sameCell($0.position, ref)
                                       && !$0.hasPeace
                                       // 123회차 2번: 강제 전투
                                       // 상대는 경로 벌점에서 이미 셌다.
                                       && !unit.hasEffect(
                                           .raiderAura)
                                       && !$0.keeperAuraActive(
                                           graph: graph)
                                       && tile(at: ref) != .arena
                                       && !tile(at: ref).isWarp
                               }
                       }) {
                        cellRisk += 1.0
                    }
                    landingRisk += cellRisk * weight
                }
                score += landingRisk * jailRiskFactor
                return score
            }
            func bestUnitIndex() -> Int {
                // 130회차 2번: 점수를 한 번씩만 계산한다.
                let scores = players[player].units.indices
                    .map { unitScore($0) }
                return players[player].units.indices.min {
                    if scores[$0] != scores[$1] {
                        return scores[$0] < scores[$1]
                    }
                    return players[player].units[$0].members.count
                        > players[player].units[$1].members.count
                } ?? 0
            }
            // 날개/4칸 전후진으로 골에 닿으면 이동 어빌리티가
            // 확정 골 도달을 선점하지 않게 카드를 먼저 쓴다.
            // 날개/4칸 전후진은 텔레포트 칸수라 워프 포함
            // 거리로 골 도달을 판정하면 비이동 카드가
            // 강한 어빌리티를 선점한다(61회차).
            let nearestDistance = players[player].units
                .map { teleportDistances[$0.position] ?? Int.max }
                .min() ?? Int.max
            let wingGoal = players[player].cards.contains {
                $0.effect == .wing
            } && nearestDistance <= 12
            let fourStepGoal = players[player].cards.contains {
                $0.effect == .fourStep
            } && nearestDistance <= 4
            if wingGoal || fourStepGoal,
               let action = computerCardAction(player: player) {
                return action
            }
            // 약한 만충 어빌리티를 먼저 쓰면 충전 카드로
            // 채운 강한 어빌리티가 턴당 1회 제한에 걸려
            // 다음 턴으로 밀린다(48회차). 충전 카드가
            // Destroy/Block/GS급을 만충시키고 지금 쓸
            // 어빌리티가 그 급이 아니면 카드를 먼저 쓴다.
            // 126회차 1번: 이동 어빌리티로 턴이 끝나기 전에
            // 긴급 견제 카드를 먼저 쓴다.
            if let abilityAction = computerAbilityAction(
                player: player),
               case .useAbility(let mid, let uidx, _) =
                   abilityAction,
               players[player].units.indices.contains(uidx),
               let ab = players[player].units[uidx].members
                   .first(where: { $0.id == mid })?.ability,
               [.teleport, .freeWarp, .exWarp].contains(ab),
               !players[player].cardUsedThisTurn,
               let cardAction = computerCardAction(
                   player: player),
               case .useCard(let cid, _, _) = cardAction,
               players[player].cards.contains(where: {
                   $0.id == cid
                       && ($0.effect == .gaugeMinus50
                           || $0.effect == .gaugeMinus25)
               }) {
                return cardAction
            }
            if let abilityAction = computerAbilityAction(
                player: player) {
                let strong: [AbilityKind] = [
                    .destroy, .block, .gs, .destroyBlock]
                let currentStrong: Bool = {
                    guard case .useAbility(
                        let memberID, let unit, _) = abilityAction,
                          players[player].units.indices
                            .contains(unit),
                          let member = players[player]
                            .units[unit].members.first(
                                where: { $0.id == memberID }),
                          let ability = member.ability
                    else { return false }
                    return strong.contains(ability)
                }()
                let fillableStrong = players[player].cards
                    .contains { card in
                        let percent: Int
                        switch card.effect {
                        case .gaugePlus50: percent = 50
                        case .gaugePlus25: percent = 25
                        default: return false
                        }
                        return players[player].units.contains {
                            unit in
                            // 130회차 5번: 자유 말이 있으면
                            // 감옥 말 강한 어빌리티는 못 쓴다.
                            if unit.jailedTurns > 0,
                               players[player].units.contains(
                                   where: {
                                       $0.jailedTurns == 0
                                   }) {
                                return false
                            }
                            return unit.members.enumerated()
                                .contains {
                                index, member in
                                guard let ability = member.ability,
                                      strong.contains(ability)
                                else { return false }
                                // 역할 차단·이미 걸린 고정 효과를
                                // 본다(90회차). 실제 충전 점수와
                                // 같은 기준이다.
                                let roleOK: Bool
                                switch ability {
                                case .destroy:
                                    roleOK = index == 0
                                case .block:
                                    roleOK = unit.members.count == 1
                                        || index == 1
                                case .destroyBlock:
                                    roleOK = index == 0
                                        || (unit.members.count > 1
                                            && index == 1)
                                default:
                                    roleOK = true
                                }
                                guard roleOK else { return false }
                                if let spec = Self
                                    .abilityEffectSpec(ability),
                                   !effectWouldApply(
                                        unit: unit, kind: spec.kind,
                                        turns: spec.turns,
                                        magnitude: spec.magnitude,
                                        sourceMemberID: member.id) {
                                    return false
                                }
                                // 122회차 5번: Destroy+Block은
                                // 사양표에 없어 양쪽 고정을 직접 본다.
                                if ability == .destroyBlock,
                                   !effectWouldApply(
                                        unit: unit,
                                        kind: .fixedAttack,
                                        turns: 2, magnitude: 4,
                                        sourceMemberID: member.id),
                                   !effectWouldApply(
                                        unit: unit,
                                        kind: .fixedDefense,
                                        turns: 3, magnitude: 4,
                                        sourceMemberID: member.id) {
                                    return false
                                }
                                let cap = ability.gaugeCap
                                let raw = players[player]
                                    .gaugeRaw(member: member)
                                return raw < cap
                                    && raw + (cap * percent + 50)
                                        / 100 >= cap
                                }
                        }
                    }
                if !currentStrong, fillableStrong,
                   let cardAction = computerCardAction(
                       player: player),
                   case .useCard(let cardID, _, _) = cardAction,
                   players[player].cards.contains(where: {
                       $0.id == cardID
                           && ($0.effect == .gaugePlus25
                               || $0.effect == .gaugePlus50)
                   }) {
                    return cardAction
                }
                return abilityAction
            }
            if let action = computerCardAction(player: player) {
                return action
            }
            // 카드/어빌리티를 쓴 턴에도 굴릴 말은 다시 고른다.
            // 전역 효과나 다른 말 대상 효과 때문에 먼 말이
            // 고정되지 않게 한다. 단 1턴짜리 말 단위 효과가
            // 걸린 말은 그 턴에 굴려야 효과가 산다.
            // 125회차 1번·128회차 3번: 새로 건 이동/공격
            // 버프 말은 잔여가 2턴 이상이어도 그 턴에 굴린다.
            do {
                let active = players[player].activeUnit
                // 카드·어빌리티를 안 쓴 턴에도 만료 임박
                // 이동/공격 버프 말은 그 말을 굴린다.
                // 145회차 4번: 확정 골 말이 있으면 만료
                // 버프 말보다 먼저 굴린다.
                // 180-8: 확정 골은 점수 임계값이 아니라 최소
                // 이동으로 골에 닿는지로 직접 판정한다. 피할
                // 수 있는 경로 벌점이 점수를 올려도 버리지
                // 않는다.
                if let bestGoal = players[player].units.indices
                    .first(where: { index in
                        let unit = players[player].units[index]
                        guard unit.jailedTurns == 0 else {
                            return false
                        }
                        var dice = unit.moveDiceCount
                            + unit.effectMagnitude(.moveDice)
                            + unit.effectMagnitude(.goddessShoes)
                        dice = max(1, min(4, dice))
                        if armageddonAffects(player: player) {
                            dice = max(1, (dice + 1) / 2)
                        }
                        let minPerDie: Double =
                            unit.nextRollBias > 0
                            ? (unit.moveDiceSides == 6
                                ? 4.0 : 3.0) : 1.0
                        let minSteps = max(
                            1.0, Double(dice) * minPerDie
                                + Double(unit.effectMagnitude(
                                    .moveFinal)
                                    + Self.attributeBonus(
                                        member: unit.members[0],
                                        role: .disk,
                                        mapAttribute: mapAttribute)))
                        return Double(teleportDistances[
                            unit.position] ?? Int.max) <= minSteps
                    }) {
                    return .roll(unit: bestGoal)
                }
                if let buffed = players[player].units.indices
                    .first(where: { index in
                        let candidate =
                            players[player].units[index]
                        // 189-8: 리더 재굴림·상대 주사위-6
                        // 만료도 강제 굴림 대상이다.
                        // 197-2: 여신의신발은 이동 주사위가
                        // 이미 상한 4개면 이득이 없어 제외한다.
                        let moveAtCap = candidate.moveDiceCount
                            + candidate.effectMagnitude(.moveDice)
                            >= 4
                        return candidate.jailedTurns == 0
                            && candidate.effects.contains { effect in
                                guard effect.remainingTurns <= 1
                                else { return false }
                                if effect.kind == .goddessShoes,
                                   moveAtCap {
                                    return false
                                }
                                if effect.kind == .reroll
                                    || effect.kind
                                        == .opponentMinus {
                                    return effect.sourceMemberID
                                        == candidate.members[0].id
                                }
                                return [.moveDice, .moveFinal,
                                        .goddessShoes,
                                        .attackDice,
                                        .attackFinal,
                                        .fixedAttack, .raiderAura]
                                        .contains(effect.kind)
                            }
                    }) {
                    return .roll(unit: buffed)
                }
                if (players[player].cardUsedThisTurn
                        || players[player]
                            .abilityUsedThisTurn == true),
                   active.jailedTurns == 0,
                   active.effects.contains(where: {
                       [.moveDice, .moveFinal, .goddessShoes,
                        .attackDice, .attackFinal,
                        .fixedAttack, .raiderAura]
                        .contains($0.kind)
                   }) {
                    return .roll(
                        unit: players[player].activeUnitIndex)
                }
                // 방어 계열 만료도 강제 선택 대상이다
                // (105회차 1번). Block 검사 분기가 죽지 않게
                // fixedDefense를 목록에 넣는다.
                // 133회차 6번: 상대 턴 방어에도 살아 있는
                // 무장·Peace·방어 효과는 이번 굴림 필수가 아니다.
                let expiring: [TimedEffect.Kind] = [
                    .moveDice, .moveFinal, .attackDice,
                    .attackFinal, .intellect, .selfDestruct,
                    .fixedAttack, .goddessShoes,
                    .teamIntellect, .raiderAura,
                ]
                if active.effects.contains(where: { effect in
                    guard effect.remainingTurns <= 1,
                          expiring.contains(effect.kind)
                    else { return false }
                    // Destroy/Block 고정은 참가 멤버 본인
                    // 것만 만료 긴급도다(77회차). 합류로
                    // 서포트로 밀린 고정 효과 때문에 먼 말을
                    // 굴리지 않는다. GS(크기 0)는 말 전체다.
                    if effect.kind == .fixedAttack {
                        return effect.magnitude == 0
                            || effect.sourceMemberID
                                == active.members[0].id
                    }
                    if effect.kind == .fixedDefense {
                        let defender = active.members.count > 1
                            ? active.members[1]
                            : active.members[0]
                        return effect.magnitude == 0
                            || effect.sourceMemberID
                                == defender.id
                    }
                    if effect.kind == .reroll {
                        let defender = active.members.count > 1
                            ? active.members[1]
                            : active.members[0]
                        return effect.sourceMemberID
                            == active.members[0].id
                            || effect.sourceMemberID
                                == defender.id
                    }
                    // 지력 등급은 리더 출처면 참가 위치에
                    // 닿지 않아 긴급도가 아니다(105회차 1번).
                    // 그 외 만료 효과 하나로 거리·감옥·골을
                    // 무시하지 않도록, 감옥 말이거나 골 확정
                    // 자유 말이 따로 있으면 강제하지 않는다
                    // (103회차 7번).
                    if effect.kind == .intellect,
                       active.members.count > 1,
                       effect.sourceMemberID
                            == active.members[0].id {
                        return false
                    }
                    if active.jailedTurns > 0 { return false }
                    return true
                }) {
                    return .roll(
                        unit: players[player].activeUnitIndex)
                }
            }
            return .roll(unit: bestUnitIndex())
        case .awaitingBranch(let player, _, let options, let remaining):
            // 목표 거리 우선. 더미 연결 노드 진입 비용(0)까지
            // 포함해 실제 남은 칸수로 평가하고, 이 칸이
            // 착지 칸이면 타일 효과도 본다. 통과 중 일반
            // 상대는 전투가 없으므로 벌점을 주지 않고,
            // 텔레포트성 이동은 중간 칸 조우가 없다.
            func branchScore(_ ref: NodeRef) -> Int {
                let step = graph.stepCost(
                    from: players[player].position, to: ref)
                let landing = remaining - step <= 0
                let teleport = branchTeleport == true
                // 텔레포트 잔여 칸수로 종료 칸에 정확히
                // 착지하는 분기는 무조건 우선한다. 중간
                // 종료 칸을 지나치는 것만으로는 승리하지 않는다.
                if teleport,
                   remaining - step
                    == (teleportDistances[ref] ?? -1) {
                    return -10_000
                }
                // 워프 칸에 착지하면 도착 칸 기준으로
                // 거리·위험·타일을 평가한다.
                var effectiveRef = ref
                if landing, tile(at: ref).isWarp,
                   graph.node(ref).linkType == 10 {
                    let target = graph.linkTarget(graph.node(ref))
                    if graph.contains(target) {
                        effectiveRef = target
                    }
                }
                // 종료 칸 정확 착지는 축복·합류 보너스보다
                // 무조건 우선한다(71회차).
                if landing,
                   tile(at: effectiveRef) == .goal {
                    return -10_000
                }
                // 종료 칸을 지나치는 즉시 승리다. 남은 칸
                // 안에 종료 칸에 닿는 분기는 확정 승리로
                // 평가한다(106회차 1번). 텔레포트는 제외한다.
                if !teleport,
                   let goalGap = teleportDistances[ref],
                   goalGap <= remaining - step {
                    return -10_000
                }
                // 135회차 4번: 지나치는 워프 지름길을
                // 기본 거리에 전액 넣지 않는다. 워프
                // 착지 시 effectiveRef가 도착 칸이라
                // 그 칸의 워프 없는 거리로 충분하다.
                let base = teleportDistances[effectiveRef]
                    ?? goalDistances[effectiveRef] ?? 10_000
                var score = base + step
                // 착지 상대 전투 벌점은 상대 방어 기대값과
                // 내 공격 기대값 차이로 센다(47회차). 약한
                // 솔로는 작게, 강한 파티는 크게 잡는다.
                // 강제 전투는 피할 수 없어 +4를 더한다.
                // 전투 기대값: 등급 효과·최종값·속성·
                // 아마게돈·고정 주사위(Destroy/Block 24,
                // GS 전부 6)까지 실제 전투와 같게 센다
                // (55·58회차).
                func expectedSide(unit: UnitState,
                                  attacking: Bool,
                                  owner: Int,
                                  opponentDice: Int = 0) -> Double {
                    var dice: Int = attacking
                        ? effectiveAttackDice(player: owner,
                                              unit: unit)
                        : effectiveDefenseDice(player: owner,
                                               unit: unit)
                    // 무장 발키리 추가 주사위도 기대값에 넣는다
                    // (75회차).
                    if unit.hasEffect(.valkyrie) {
                        dice = min(6, dice
                            + Self.valkyrieExtraDice(
                                opponentDice: opponentDice))
                    }
                    let participant: Chessman =
                        attacking || unit.members.count == 1
                        ? unit.members[0] : unit.members[1]
                    var total: Double
                    // 188-4: fixedDiceCount가 Destroy/Block은
                    // 4개로 캡하고 GS만 현재 개수를 따라가
                    // 발키리 추가분이 고정 개수로 과산되지
                    // 않는다(이미 반영 확인).
                    let modifier = Self.attributeBonus(
                        member: participant,
                        role: attacking ? .sword : .wand,
                        mapAttribute: mapAttribute)
                        + unit.effectMagnitude(
                            attacking ? .attackFinal
                                : .defenseFinal)
                    if let fixed = fixedDiceCount(
                        unit: unit, attacking: attacking,
                        current: dice, player: owner) {
                        total = Double(max(0, fixed * 6 + modifier))
                    } else {
                        // 189-5: 주 총합 0 하한 분포.
                        total = Self.flooredMainExpectation(
                            dice: dice, modifier: modifier)
                        if unit.effects.contains(where: {
                            $0.kind == .reroll
                                && $0.sourceMemberID
                                    == participant.id
                        }) {
                            total += Self.rerollExpectedGain(dice: dice)
                        }
                    }
                    total += Double(unit.intellectSupport(
                        attacking: attacking,
                        mapAttribute: mapAttribute))
                    total += Double(unit.wisdomRingBonus(
                        attacking: attacking))
                    return total
                }
                func opponentBattlePenalty(
                    at ref: NodeRef, forced: Bool
                ) -> Int {
                    let active = players[player].activeUnit
                    // 같은 칸 상대 여럿이면 연속 전투라
                    // 가장 강한 하나가 아니라 합산한다
                    // (61회차).
                    var total: Int = 0
                    var found: Bool = false
                    for other in players.indices
                    where other != player
                        && !sameTeam(other, player) {
                        for unit in players[other].units
                        where graph.sameCell(unit.position, ref)
                            && (forced || !unit.hasPeace) {
                            let foeBase: Int =
                                effectiveDefenseDice(
                                    player: other, unit: unit)
                            let ownBase: Int =
                                effectiveAttackDice(
                                    player: player, unit: active)
                            let own: Double = expectedSide(
                                unit: active, attacking: true,
                                owner: player,
                                opponentDice: foeBase)
                            let foe: Double = expectedSide(
                                unit: unit, attacking: false,
                                owner: other,
                                opponentDice: ownBase)
                            // 144회차 8번, 176-1: 양쪽 무장 상대 주사위-6·
                            // 체인지·오리발·저주·자폭 반영.
                            // 187-5: 차감 하한에 반지 몫도 넣는다.
                            let adjusted = adjustedBattleExpectation(
                                own: own, foe: foe,
                                ownFloor: Double(active
                                    .intellectSupport(
                                        attacking: true,
                                        mapAttribute: mapAttribute)
                                    + active.wisdomRingBonus(
                                        attacking: true)),
                                foeFloor: Double(unit
                                    .intellectSupport(
                                        attacking: false,
                                        mapAttribute: mapAttribute)
                                    + unit.wisdomRingBonus(
                                        attacking: false)),
                                ownArmed: active
                                    .armedBattleEffects(
                                        attacking: true),
                                foeArmed: unit
                                    .armedBattleEffects(
                                        attacking: false))
                            let penalty: Int = max(
                                0, min(12,
                                       4 + Int(((adjusted.foe
                                           - adjusted.own) / 2)
                                           .rounded())))
                            total += penalty
                            found = true
                        }
                    }
                    guard found else { return 0 }
                    return forced ? min(20, total + 4)
                        : min(16, total)
                }
                // 어빌리티 타일 기대 이득(48회차). 판정자는
                // 파티 마지막 멤버, 성공 눈 마스크 비율만큼
                // 추가 100%가 차고 실패해도 눈/2 원시값이
                // 찬다. 소울풀 확정 +25%(-3점)와 같은
                // 척도로 환산한다.
                func abilityTileBonus() -> Int {
                    let active = players[player].activeUnit
                    let missing = active.members.map {
                        100 - players[player].gaugePercent(
                            member: $0)
                    }
                    guard missing.contains(where: { $0 > 0 })
                    else { return 0 }
                    let judge = active.members.last
                        ?? active.members[0]
                    let mask = (judge.successMask ?? 0) & 0x3F
                    let successRate = Double(mask.nonzeroBitCount)
                        / 6.0
                    // 성공하면 팀 전원 게이지가 100%가
                    // 되므로 부족량은 평균이 아니라 합으로
                    // 센다(82회차). 파티가 클수록 가치가 크다.
                    let totalMissing = Double(
                        missing.reduce(0, +))
                    // 실패 원시값 평균 1.5는 상한 30~74
                    // 기준 약 2~5%다.
                    // 원시 충전(눈/2)은 성공·실패 무관하게
                    // 먼저 차므로 성공 쪽에도 더한다(85회차).
                    // 만충 멤버는 원시 충전도 버려진다
                    // (99회차 7번).
                    // 144회차 7번: 원시 충전은 상한별
                    // 퍼센트로, 성공 시 100% 충전과
                    // 중복되지 않게 실패 쪽에만 더한다.
                    let rawPercent = active.members.reduce(0.0) {
                        sum, member in
                        let cap = Double(
                            member.ability?.gaugeCap ?? 50)
                        let miss = Double(max(0, 100
                            - players[player].gaugePercent(
                                member: member)))
                        return sum + min(miss, 1.5 / cap * 100)
                    }
                    let expected = successRate * totalMissing
                        + (1.0 - successRate) * rawPercent
                    return -min(10, Int((expected / 25.0 * 3.0)
                                        .rounded()))
                }
                var forcedCounted: Bool = false
                // 워프 출발 칸 조우는 워프 발동 전에 처리되므로
                // 도착 칸만 보면 출발 칸 키퍼/폭탄/강제 전투를
                // 놓친다(43회차). 출발 칸 위험도 더한다.
                if landing, effectiveRef != ref {
                    if let keeper = keepers.first(where: {
                        graph.sameCell($0.position, ref)
                            && keeperIsHostile($0, to: player)
                    }) {
                        score += 4 + effectiveKeeperDefenseDice(keeper) * 2
                    }
                    let activeID = players[player].activeUnit.id
                    if bombs.contains(where: {
                        graph.sameCell($0.position, ref)
                            && ($0.justInstalledBy != player
                                || ($0.justInstalledUnitID != nil
                                    && $0.justInstalledUnitID
                                        != activeID))
                    }) { score += 100 }
                    let active = players[player].activeUnit
                    let onArena = tile(at: ref) == .arena
                    if players.indices.contains(where: { other in
                        other != player && !sameTeam(other, player)
                            && players[other].units.contains {
                                graph.sameCell($0.position, ref)
                                    && (active.hasEffect(.raiderAura)
                                        // 200-3: 상대 Raider 오라도
                                        // 강제 전투다.
                                        || $0.hasEffect(.raiderAura)
                                        || $0.keeperAuraActive(
                                            graph: graph)
                                        || onArena)
                            }
                    }) {
                        score += opponentBattlePenalty(
                            at: ref, forced: true)
                        // 출발 칸 전투와 도착 칸 전투는
                        // 별개라 도착 벌점을 억제하지 않는다
                        // (105회차 2번).
                    } else if !active.hasPeace {
                        // 워프 출발 칸 일반 상대 전투는 워프보다
                        // 먼저다(74회차).
                        score += opponentBattlePenalty(
                            at: ref, forced: false)
                    }
                }
                if !teleport || landing {
                    if let keeper = keepers.first(where: {
                        graph.sameCell($0.position, effectiveRef)
                            && keeperIsHostile($0, to: player)
                    }) {
                        score += 4 + effectiveKeeperDefenseDice(keeper) * 2
                    }
                    let activeID = players[player].activeUnit.id
                    if bombs.contains(where: {
                        graph.sameCell($0.position, effectiveRef)
                            && ($0.justInstalledBy != player
                                || ($0.justInstalledUnitID != nil
                                    && $0.justInstalledUnitID
                                        != activeID))
                    }) { score += 100 }
                    let active = players[player].activeUnit
                    let onArena = tile(at: effectiveRef) == .arena
                    let forcedHere = players.indices.contains {
                        other in
                        other != player && !sameTeam(other, player)
                            && players[other].units.contains {
                                graph.sameCell($0.position, effectiveRef)
                                    && (active.hasEffect(.raiderAura)
                                        // 200-3: 상대 Raider 오라도
                                        // 강제 전투다.
                                        || $0.hasEffect(.raiderAura)
                                        || $0.keeperAuraActive(
                                            graph: graph)
                                        || onArena)
                            }
                    }
                    if forcedHere {
                        // 강제 전투 벌점은 한 번만 센다.
                        // 아레나 타일 +2와 착지 상대 벌점이
                        // 같은 전투에 중복 가산되지 않게
                        // 표시한다(52회차).
                        score += opponentBattlePenalty(
                            at: effectiveRef, forced: true)
                        forcedCounted = true
                    }
                }
                if landing {
                    let active = players[player].activeUnit
                    let handCount = players[player].cards.count
                    // 187-6: 역할 차단 멤버의 미충전은
                    // 소울풀 가치로 세지 않는다.
                    let gaugeFull = active.members.enumerated()
                        .allSatisfy { index, member in
                            !Self.abilityRoleUsable(
                                member: member,
                                memberIndex: index,
                                memberCount: active.members.count)
                                || players[player].gaugeFull(
                                    member: member)
                        }
                    // 139회차 6번: 키퍼 칸에서는 격파해도
                    // 타일 효과가 발동하지 않는다.
                    let keeperHere = keepers.contains {
                        graph.sameCell($0.position, effectiveRef)
                            && keeperIsHostile($0, to: player)
                    }
                    switch keeperHere ? TileKind.unknown
                        : tile(at: effectiveRef) {
                    case .jail:
                        // 감옥은 최대 3턴 이동 차단이라
                        // 사느냐죽느냐보다 무겁다(60회차).
                        score += 14
                    case .doa: score += 10
                    case .curse:
                        // 손패 0장이면 잃을 카드가 없어
                        // 무해하다(60회차).
                        score += handCount == 0 ? 0
                            : handCount >= 4 ? 10
                            : (handCount >= 2 ? 7 : 4)
                    case .misfortune:
                        // 기존 편향을 덮어쓰므로 현재 편향에
                        // 따라 손실이 다르다(53회차).
                        score += Self.biasTilePenalty(
                            unit: active, clover: false,
                            armageddon: armageddonAffects(player: player))
                    case .box:
                        if handCount < Self.maxCards { score -= 3 }
                    case .blessing:
                        // 축복은 손패를 5장까지 채워 상자
                        // 1장보다 장수만큼 가치가 크다
                        // (61회차).
                        if handCount < Self.maxCards {
                            score -= min(
                                6, max(3, (Self.maxCards
                                    - handCount) * 2))
                        }
                    case .soulPool:
                        if !gaugeFull { score -= 3 }
                    case .ability:
                        score += abilityTileBonus()
                    case .clover:
                        score += Self.biasTilePenalty(
                            unit: active, clover: true,
                            armageddon: armageddonAffects(player: player))
                    case .arena:
                        // 강제 전투 벌점을 이미 셌으면
                        // 아레나 +2를 중복하지 않는다.
                        if !forcedCounted { score += 2 }
                    case .randomOnce, .randomEvery:
                        // 변환 후보(착지 변환과 같은 제외 규칙)의
                        // 평균 벌점을 기대값으로 센다(42회차).
                        var excluded: Set<TileKind> = [
                            .start, .goal, .warp1, .warp3, .warp4,
                            .practice, .randomOnce, .randomEvery,
                            .unknown, .dummy]
                        if tile(at: effectiveRef) == .randomEvery {
                            excluded.formUnion(
                                [.jail, .clover, .misfortune,
                                 .arena])
                        }
                        var seen: Set<TileKind> = []
                        var pool: [TileKind] = []
                        for route in graph.routes {
                            for node in route
                            where !excluded.contains(node.tile)
                                && seen.insert(node.tile).inserted {
                                pool.append(node.tile)
                            }
                        }
                        func tilePenalty(_ kind: TileKind) -> Int {
                            switch kind {
                            case .jail: return 14
                            case .doa: return 10
                            case .curse:
                                return handCount == 0 ? 0
                                    : handCount >= 4 ? 10
                                    : (handCount >= 2 ? 7 : 4)
                            case .misfortune:
                                // 144회차 6번
                                return Self.biasTilePenalty(
                                    unit: active, clover: false,
                                    armageddon: armageddonAffects(
                                        player: player))
                            case .arena: return 2
                            case .box:
                                return handCount < Self.maxCards
                                    ? -3 : 0
                            case .blessing:
                                return handCount < Self.maxCards
                                    ? -min(6, max(3, (Self.maxCards - handCount) * 2)) : 0
                            case .soulPool:
                                return gaugeFull ? 0 : -3
                            case .ability:
                                return abilityTileBonus()
                            case .clover:
                                return Self.biasTilePenalty(
                                    unit: active, clover: true,
                                    armageddon: armageddonAffects(
                                        player: player))
                            case .forward3, .forward4: return -3 // 전진 최종 착지 이득(83회차)
                            default: return 0
                            }
                        }
                        if !pool.isEmpty {
                            // 정수 나눗셈 절단으로 작은
                            // 음수 평균이 0이 되지 않게
                            // 반올림한다(80회차).
                            let sum = pool.map(tilePenalty)
                                .reduce(0, +)
                            score += sum >= 0
                                ? (sum + pool.count / 2)
                                    / pool.count
                                : (sum - pool.count / 2)
                                    / pool.count
                        }
                    case .forward3, .forward4:
                        // 전진 도착 칸(목표 거리 최소 후계로
                        // 근사)과 도중 키퍼/폭탄/아레나 상대를
                        // 평가한다(42회차).
                        score -= 3
                        var cursor = effectiveRef
                        var stepsLeft = tile(at: effectiveRef)
                            == .forward3 ? 3 : 4
                        var guardCount = 0
                        while stepsLeft > 0, guardCount < 12 {
                            guardCount += 1
                            let options = graph.successors(
                                of: cursor)
                            // 전진도 통상 이동이라 실제 분기
                            // 선택처럼 위험 칸을 피하는 후계를
                            // 고른다. 목표 거리 탐욕 경로만
                            // 따라가지 않는다(88회차).
                            func forwardCellRisk(
                                _ ref: NodeRef,
                                isFinal: Bool
                            ) -> Int {
                                var risk = goalDistances[ref]
                                    ?? 10_000
                                if keepers.contains(where: {
                                    graph.sameCell(
                                        $0.position, ref)
                                        && keeperIsHostile(
                                            $0, to: player)
                                }) { risk += 8 }
                                // 자기 말이 설치한 폭탄은
                                // 예외다(105회차 3번).
                                let activeID4: Int =
                                    players[player].activeUnit.id
                                if bombs.contains(where: {
                                    graph.sameCell(
                                        $0.position, ref)
                                        && ($0.justInstalledBy
                                                != player
                                            || ($0
                                                .justInstalledUnitID
                                                != nil
                                                && $0
                                                .justInstalledUnitID
                                                != activeID4))
                                }) { risk += 100 }
                                // 감옥은 최종 착지일 때만
                                // 갇힌다. 통과는 무해하다.
                                if isFinal,
                                   tile(at: ref) == .jail {
                                    risk += 14
                                }
                                return risk
                            }
                            guard let next = options.min(by: {
                                forwardCellRisk(
                                    $0,
                                    isFinal: stepsLeft
                                        - graph.stepCost(
                                            from: cursor, to: $0)
                                        <= 0)
                                    < forwardCellRisk(
                                        $1,
                                        isFinal: stepsLeft
                                            - graph.stepCost(
                                                from: cursor,
                                                to: $1) <= 0)
                            }) else { break }
                            stepsLeft -= graph.stepCost(
                                from: cursor, to: next)
                            cursor = next
                            if stepsLeft > 0 {
                                if keepers.contains(where: {
                                    graph.sameCell(
                                        $0.position, cursor)
                                        && keeperIsHostile(
                                            $0, to: player)
                                }) { score += 6 }
                                // 전진 도중 왕폭탄·강제 전투
                                // 상대도 평가한다(72회차).
                                let activeID3: Int =
                                    players[player].activeUnit.id
                                if bombs.contains(where: {
                                    graph.sameCell(
                                        $0.position, cursor)
                                        && ($0.justInstalledBy
                                                != player
                                            || ($0
                                                .justInstalledUnitID
                                                != nil
                                                && $0
                                                .justInstalledUnitID
                                                != activeID3))
                                }) { score += 100 }
                                let cursorForced: Bool =
                                    tile(at: cursor) == .arena
                                    || active.hasEffect(
                                        .raiderAura)
                                    || players.indices.contains(
                                        where: { other in
                                            other != player
                                                && !sameTeam(
                                                    other, player)
                                                && players[other]
                                                    .units.contains {
                                                        graph
                                                            .sameCell(
                                                                $0
                                                                    .position,
                                                                cursor)
                                                            && $0
                                                                .keeperAuraActive(
                                                                    graph:
                                                                        graph)
                                                    }
                                        })
                                if cursorForced,
                                   players.indices.contains(
                                    where: { other in
                                        other != player
                                            && !sameTeam(
                                                other, player)
                                            && players[other]
                                                .units.contains {
                                                    graph.sameCell(
                                                        $0.position,
                                                        cursor)
                                                }
                                    }) {
                                    score += opponentBattlePenalty(
                                        at: cursor, forced: true)
                                }
                            }
                        }
                        if stepsLeft <= 0 {
                            switch tile(at: cursor) {
                            case .goal:
                                // 전진 최종 착지 골은 직접
                                // 착지와 같은 확정 골이다
                                // (83회차).
                                score -= 10_000
                            case .warp1, .warp3, .warp4:
                                // 워프 도착 칸 거리 이득을 본다.
                                if graph.node(cursor).linkType
                                    == 10 {
                                    let target = graph.linkTarget(
                                        graph.node(cursor))
                                    if graph.contains(target) {
                                        score += min(0,
                                            (goalDistances[target]
                                                ?? 0)
                                            - (goalDistances[cursor]
                                                ?? 0))
                                        if tile(at: target)
                                            == .goal {
                                            score -= 10_000
                                        }
                                        // 185-2: 워프 도착 칸
                                        // 키퍼·왕폭탄·상대도 본다.
                                        if let keeper = keepers
                                            .first(where: {
                                                graph.sameCell(
                                                    $0.position,
                                                    target)
                                                    && keeperIsHostile(
                                                        $0,
                                                        to: player)
                                            }) {
                                            score += 4
                                                + effectiveKeeperDefenseDice(keeper) * 2
                                        }
                                        let activeIDW: Int =
                                            players[player]
                                                .activeUnit.id
                                        if bombs.contains(where: {
                                            graph.sameCell(
                                                $0.position, target)
                                                && ($0.justInstalledBy
                                                        != player
                                                    || ($0.justInstalledUnitID
                                                            != nil
                                                        && $0.justInstalledUnitID
                                                            != activeIDW))
                                        }) { score += 100 }
                                        if !active.hasPeace {
                                            score += opponentBattlePenalty(
                                                at: target,
                                                forced: false)
                                        }
                                    }
                                }
                            case .randomOnce, .randomEvery:
                                score += 2
                            case .cup, .sword, .wand, .disk:
                                score -= 1
                            case .forward3, .forward4:
                                // 연쇄 전진은 추가 전진 이득이다.
                                score -= 3
                            case .jail: score += 14
                            case .doa: score += 10
                            case .curse:
                                // 직접 착지와 같은 손패 기준
                                // (80회차).
                                score += handCount == 0 ? 0
                                    : handCount >= 4 ? 10
                                    : (handCount >= 2 ? 7 : 4)
                            case .misfortune:
                                // 184-2: 전진 최종 칸도 주사위
                                // 수·아마게돈 비례 벌점.
                                score += Self.biasTilePenalty(
                                    unit: active, clover: false,
                                    armageddon: armageddonAffects(
                                        player: player))
                            case .arena: score += 2
                            case .box:
                                if handCount < Self.maxCards {
                                    score -= 3
                                }
                            case .blessing:
                                if handCount < Self.maxCards {
                                    score -= min(6, max(3, (Self.maxCards - handCount) * 2))
                                }
                            case .soulPool:
                                if !gaugeFull { score -= 3 }
                            case .ability:
                                score += abilityTileBonus()
                            case .clover:
                                score += Self.biasTilePenalty(
                                    unit: active, clover: true,
                                    armageddon: armageddonAffects(
                                        player: player))
                            default: break
                            }
                            if let keeper = keepers.first(
                                where: {
                                    graph.sameCell(
                                        $0.position, cursor)
                                        && keeperIsHostile(
                                            $0, to: player)
                                }) {
                                score += 4
                                    + effectiveKeeperDefenseDice(keeper) * 2
                            }
                            // 전진 도착 칸 왕폭탄·상대도
                            // 평가한다(54회차).
                            let activeID2: Int =
                                players[player].activeUnit.id
                            if bombs.contains(where: {
                                graph.sameCell($0.position, cursor)
                                    && ($0.justInstalledBy != player
                                        || ($0.justInstalledUnitID
                                                != nil
                                            && $0.justInstalledUnitID
                                                != activeID2))
                            }) { score += 100 }
                            // 평화 중에도 싸움 타일·약탈자 강제
                            // 전투는 벌점이다(71회차). 일반
                            // 상대는 평화 중 세지 않는다.
                            // 상대 Keeper 오라 강제 전투는
                            // Peace로 못 피한다(96회차).
                            let finalForced: Bool =
                                tile(at: cursor) == .arena
                                || active.hasEffect(.raiderAura)
                                || players.indices.contains {
                                    other in
                                    other != player
                                        && !sameTeam(other, player)
                                        && players[other].units
                                            .contains {
                                                graph.sameCell(
                                                    $0.position, cursor)
                                                    && $0
                                                        .keeperAuraActive(
                                                            graph: graph)
                                            }
                                }
                            if finalForced || !active.hasPeace {
                                score += opponentBattlePenalty(
                                    at: cursor,
                                    forced: finalForced)
                                // 아레나 +2와 강제 전투 벌점
                                // 중복을 뺀다(109회차 4번).
                                if finalForced,
                                   tile(at: cursor) == .arena {
                                    score -= 2
                                }
                            }
                        }
                    case .cup, .sword, .wand, .disk:
                        // 속성 타일은 맵 속성을 바꿔 역할
                        // 속성이 맞는 멤버에게 ±2를 준다.
                        // 보정은 멤버 속성=역할일 때만 붙고,
                        // 맵이 역할과 같으면 +2, 반대면 -2다
                        // (53회차). 현재 맵 속성 대비 변화량과
                        // 상대 리더 전역 이득까지 본다.
                        let tileAttribute: ChessmanAttribute =
                            tile(at: effectiveRef) == .cup ? .cup
                            : tile(at: effectiveRef) == .sword
                                ? .sword
                            : tile(at: effectiveRef) == .wand
                                ? .wand : .disk
                        if mapAttribute != tileAttribute {
                            func roleBonus(
                                unit: UnitState,
                                attribute: ChessmanAttribute
                            ) -> Int {
                                var sum: Int = 0
                                // 디스크/검: 리더, 완드: 방어
                                // 참가자, 컵: 지원 멤버.
                                let roles: [(Chessman,
                                             ChessmanAttribute)] = [
                                    (unit.members[0], .disk),
                                    (unit.members[0], .sword),
                                    (unit.members.count > 1
                                        ? unit.members[1]
                                        : unit.members[0], .wand),
                                ]
                                for (member, role) in roles {
                                    sum += Self.attributeBonus(
                                        member: member, role: role,
                                        mapAttribute: attribute)
                                }
                                // 컵은 방어 참가자를 뺀 지원자
                                // 지력 기여도(0~9 상한)에 붙는다.
                                // 방어 참가자를 세거나 리더
                                // 지원자를 빼지 않는다(69회차).
                                // 컵 지원자는 공격 방향(리더
                                // 제외)과 방어 방향(방어 참가자
                                // 제외)이 다르다. 양쪽을 평균해
                                // 본다(102회차 4번).
                                let defenderIndex: Int =
                                    unit.members.count > 1 ? 1 : 0
                                var cupSum = 0
                                for participantIndex in
                                    [0, defenderIndex] {
                                    for (memberIndex, member)
                                        in unit.members.enumerated()
                                    where unit.members.count > 1
                                        && memberIndex
                                            != participantIndex {
                                        let bonus: Int =
                                            Self.attributeBonus(
                                                member: member,
                                                role: .cup,
                                                mapAttribute:
                                                    attribute)
                                        cupSum += max(0, min(9,
                                            member.intellect
                                                + bonus))
                                            - max(0, min(9,
                                                member.intellect))
                                    }
                                }
                                sum += cupSum / 2
                                return sum
                            }
                            // 130회차 6번: 아군 전 말 변화 합산.
                            // 138회차 2번: 같은 팀 팀원 말도 포함.
                            var ownDelta: Int = 0
                            for teammate in players.indices
                            where teammate == player
                                || sameTeam(teammate, player) {
                            for ownUnit in players[teammate].units {
                                ownDelta += roleBonus(
                                        unit: ownUnit,
                                        attribute: tileAttribute)
                                    - roleBonus(
                                        unit: ownUnit,
                                        attribute: mapAttribute)
                            }
                            }
                            score -= min(8, max(-8, ownDelta))
                            // 상대가 약해지는 변화도 이득이라
                            // 음수 변화량을 버리지 않는다
                            // (109회차 5번).
                            var opponentDelta: Int = 0
                            for other in players.indices
                            where other != player
                                && !sameTeam(other, player) {
                                for unit in players[other].units {
                                    let delta = roleBonus(
                                            unit: unit,
                                            attribute: tileAttribute)
                                        - roleBonus(
                                            unit: unit,
                                            attribute: mapAttribute)
                                    opponentDelta += delta
                                }
                            }
                            score += min(8, max(-8, opponentDelta))
                        }
                    default: break
                    }
                    // 평화 상태 상대/내 평화면 착지 전투가 없다.
                    // 강제 전투 벌점을 이미 셌으면 중복하지
                    // 않는다(52회차).
                    if !forcedCounted, !active.hasPeace,
                       tile(at: effectiveRef) != .arena {
                        score += opponentBattlePenalty(
                            at: effectiveRef, forced: false)
                    }
                    // 착지 칸 아군 합류 기회는 이득이다
                    // (62회차). 감옥 후보·이동 주사위 감소로
                    // 거절이 확정된 합류, 시작 칸(프롬프트
                    // 없음), 거절한 쌍에는 보너스를 주지
                    // 않는다(65회차).
                    if !graph.sameCell(effectiveRef, graph.start),
                       players[player].units.contains(where: {
                        candidate in
                        candidate.id != active.id
                            && graph.sameCell(candidate.position,
                                              effectiveRef)
                            && active.members.count
                                + candidate.members.count
                                <= PartyRules.maxPartySize
                            && candidate.jailedTurns
                                <= active.jailedTurns
                            && max(1, (active.members
                                + candidate.members)
                                .map(\.moveDice).min() ?? 1)
                                >= max(active.moveDiceCount,
                                       candidate.moveDiceCount)
                            && !declinedJoins.contains(
                                joinKey(player: player,
                                        activeID: active.id,
                                        candidateID: candidate.id))
                    }) {
                        score -= 4
                    }
                }
                // 첫 칸 뒤 경로 위험과 최종 착지도 본다
                // (55회차). 남은 칸을 최선 분기로 걸어
                // 중간 키퍼·왕폭탄·강제 상대와 착지 타일
                // 벌점을 더한다.
                if !landing, remaining - step > 0 {
                    var memo: [String: Int] = [:]
                    func futurePenalty(ref: NodeRef,
                                       stepsLeft: Int) -> Int {
                        let key: String =
                            "\(ref.route)-\(ref.index)-\(stepsLeft)"
                        if let cached = memo[key] {
                            return cached
                        }
                        var result: Int
                        if stepsLeft <= 0 {
                            // 미래 착지도 착지 평가와 같은
                            // 척도로 본다(69·71회차). 종료 칸은
                            // 무조건 우선, 워프는 도착 칸,
                            // 전진·랜덤·어빌리티·속성 타일도
                            // 0점으로 두지 않는다.
                            if tile(at: ref) == .goal {
                                memo[key] = -10_000
                                return -10_000
                            }
                            var landingRef = ref
                            if tile(at: ref).isWarp,
                               graph.node(ref).linkType == 10 {
                                let target = graph.linkTarget(
                                    graph.node(ref))
                                if graph.contains(target) {
                                    landingRef = target
                                }
                            }
                            let activeUnit =
                                players[player].activeUnit
                            let handCount =
                                players[player].cards.count
                            let gaugeFull = activeUnit.members
                                .enumerated().allSatisfy {
                                    index, member in
                                    !Self.abilityRoleUsable(
                                        member: member,
                                        memberIndex: index,
                                        memberCount: activeUnit
                                            .members.count)
                                        || players[player]
                                            .gaugeFull(
                                                member: member)
                                }
                            var penalty: Int = 0
                            switch tile(at: landingRef) {
                            case .goal:
                                penalty -= 10_000
                            case .jail: penalty += 14
                            case .doa: penalty += 10
                            case .curse:
                                penalty += handCount == 0 ? 0
                                    : handCount >= 4 ? 10
                                    : (handCount >= 2 ? 7 : 4)
                            case .misfortune:
                                penalty += Self.biasTilePenalty(
                                    unit: activeUnit, clover: false,
                                    armageddon: armageddonAffects(player: player))
                            case .arena: penalty += 2
                            case .box:
                                if handCount < Self.maxCards {
                                    penalty -= 3
                                }
                            case .blessing:
                                if handCount < Self.maxCards {
                                    penalty -= min(6, max(3, (Self.maxCards - handCount) * 2))
                                }
                            case .soulPool:
                                if !gaugeFull { penalty -= 3 }
                            case .ability:
                                penalty += abilityTileBonus()
                            case .clover:
                                penalty += Self.biasTilePenalty(
                                    unit: activeUnit, clover: true,
                                    armageddon: armageddonAffects(player: player))
                            case .forward3, .forward4:
                                penalty -= 3
                                // 전진 도착 칸 위험도 따라간다
                                // (102회차 6번).
                                var frontier2: [(NodeRef, Int)] =
                                    [(landingRef, tile(at: landingRef)
                                        == .forward3 ? 3 : 4)]
                                var seen2: Set<NodeRef> = []
                                // 126회차 5번: 최종 칸은 분기
                                // 선택으로 피할 수 있어 최소값만.
                                var finalRisks: [Int] = []
                                while let (cur, left) =
                                    frontier2.popLast() {
                                    if left <= 0 {
                                        var risk = 0
                                        // 136회차 8번: 전진 뒤
                                        // 골은 확정 승리다.
                                        if tile(at: cur) == .goal {
                                            risk -= 10_000
                                        }
                                        // 145회차 8번: 최종 칸
                                        // 저주·DOA·상대 전투도 본다.
                                        if tile(at: cur) == .doa {
                                            risk += 10
                                        }
                                        if tile(at: cur) == .curse {
                                            risk += handCount == 0
                                                ? 0
                                                : handCount >= 4
                                                    ? 10
                                                    : handCount >= 2
                                                        ? 7 : 4
                                        }
                                        if !activeUnit.hasPeace {
                                            risk += opponentBattlePenalty(
                                                at: cur,
                                                forced: false)
                                        }
                                        if let keeper = keepers
                                            .first(where: {
                                                graph.sameCell(
                                                    $0.position, cur)
                                                    && keeperIsHostile(
                                                        $0, to: player)
                                            }) {
                                            risk += 4
                                                + effectiveKeeperDefenseDice(keeper) * 2
                                        }
                                        if bombs.contains(where: {
                                            graph.sameCell(
                                                $0.position, cur)
                                                && ($0.justInstalledBy
                                                        != player
                                                    || ($0.justInstalledUnitID != nil
                                                        && $0.justInstalledUnitID
                                                            != activeUnit.id))
                                        }) { risk += 100 }
                                        if tile(at: cur) == .jail {
                                            risk += 14
                                        }
                                        // 194-8: 전진 최종 칸
                                        // 불운도 평가한다.
                                        if tile(at: cur)
                                            == .misfortune {
                                            risk += Self
                                                .biasTilePenalty(
                                                    unit: activeUnit,
                                                    clover: false,
                                                    armageddon:
                                                        armageddonAffects(
                                                            player:
                                                                player))
                                        }
                                        finalRisks.append(risk)
                                        continue
                                    }
                                    for nxt in graph.successors(
                                        of: cur)
                                    where seen2.insert(nxt)
                                        .inserted {
                                        frontier2.append(
                                            (nxt, left - graph
                                                .stepCost(
                                                    from: cur,
                                                    to: nxt)))
                                    }
                                }
                                penalty += finalRisks.min() ?? 0
                            case .randomOnce, .randomEvery:
                                // 변환 풀 평균은 직접 착지와
                                // 같은 손패·게이지 기준으로
                                // 근사한다(90회차).
                                penalty += handCount == 0
                                    && gaugeFull ? 0 : 2
                            case .cup, .sword, .wand, .disk:
                                // 속성 타일은 역할 멤버가 있을
                                // 때만 이득으로 본다(90회차).
                                let tileAttr: ChessmanAttribute =
                                    tile(at: landingRef) == .cup
                                    ? .cup
                                    : tile(at: landingRef)
                                        == .sword ? .sword
                                    : tile(at: landingRef)
                                        == .wand ? .wand : .disk
                                penalty += activeUnit.members
                                    .contains {
                                        $0.attribute == tileAttr
                                    } ? -1 : 1
                            default: break
                            }
                            // 최종 착지 목표 거리도 반영해 첫
                            // 칸만 가까운 분기와 구분한다
                            // (88회차).
                            penalty += (goalDistances[landingRef]
                                ?? 0) / 4
                            if let keeper = keepers.first(where: {
                                graph.sameCell(
                                    $0.position, landingRef)
                                    && keeperIsHostile(
                                        $0, to: player)
                            }) {
                                penalty += 4
                                    + effectiveKeeperDefenseDice(keeper) * 2
                            }
                            if bombs.contains(where: {
                                graph.sameCell(
                                    $0.position, landingRef)
                                    && ($0.justInstalledBy != player
                                        || ($0.justInstalledUnitID
                                                != nil
                                            && $0.justInstalledUnitID
                                                != activeUnit.id))
                            }) { penalty += 100 }
                            // 평화 중에도 싸움 타일·Raider 강제
                            // 전투는 벌점이다(71회차). 일반
                            // 상대는 평화 중 세지 않는다.
                            // Keeper 오라 강제 전투도 미래
                            // 착지에서 본다(77회차). Peace
                            // 중이어도 벌점을 빠뜨리지 않는다.
                            let futureForced: Bool =
                                tile(at: landingRef) == .arena
                                || activeUnit.hasEffect(
                                    .raiderAura)
                                || players.indices.contains {
                                    other in
                                    other != player
                                        && !sameTeam(
                                            other, player)
                                        && players[other].units
                                            .contains {
                                                graph.sameCell(
                                                    $0.position,
                                                    landingRef)
                                                    && $0
                                                        .keeperAuraActive(
                                                            graph:
                                                                graph)
                                            }
                                }
                            // 워프 출발 칸 위험도 본다
                            // (82회차). 워프는 멈췄을 때
                            // 발동하므로 출발 칸 키퍼·
                            // 왕폭탄·강제 전투가 먼저다.
                            if landingRef != ref {
                                // 180-7·187-2: 워프 출발 칸
                                // 키퍼는 ref에서 찾는다(도착
                                // 칸 키퍼 중복 계산 방지).
                                if let keeper = keepers.first(
                                    where: {
                                        graph.sameCell(
                                            $0.position,
                                            ref)
                                            && keeperIsHostile(
                                                $0, to: player)
                                    }) {
                                    penalty += 4
                                        + effectiveKeeperDefenseDice(keeper) * 2
                                }
                                if bombs.contains(where: {
                                    graph.sameCell(
                                        $0.position, ref)
                                        && ($0.justInstalledBy
                                                != player
                                            || ($0
                                                .justInstalledUnitID
                                                != nil
                                                && $0
                                                .justInstalledUnitID
                                                != activeUnit.id))
                                }) { penalty += 100 }
                                let originForced: Bool =
                                    tile(at: ref) == .arena
                                    || activeUnit.hasEffect(
                                        .raiderAura)
                                    || players.indices.contains {
                                        other in
                                        other != player
                                            && !sameTeam(
                                                other, player)
                                            && players[other]
                                                .units.contains {
                                                    graph
                                                        .sameCell(
                                                            $0
                                                                .position,
                                                            ref)
                                                        && $0
                                                            .keeperAuraActive(
                                                                graph:
                                                                    graph)
                                                }
                                    }
                                if originForced
                                    || !activeUnit.hasPeace {
                                    penalty +=
                                        opponentBattlePenalty(
                                            at: ref,
                                            forced:
                                                originForced)
                                }
                            }
                            if futureForced
                                || !activeUnit.hasPeace {
                                penalty += opponentBattlePenalty(
                                    at: landingRef,
                                    forced: futureForced)
                                if futureForced,
                                   tile(at: landingRef)
                                    == .arena {
                                    penalty -= 2
                                }
                            }
                            if !graph.sameCell(
                                    landingRef, graph.start),
                               players[player].units.contains(
                                where: { candidate in
                                    candidate.id != activeUnit.id
                                        && graph.sameCell(
                                            candidate.position,
                                            landingRef)
                                        && activeUnit.members.count
                                            + candidate.members
                                                .count
                                            <= PartyRules
                                                .maxPartySize
                                        && candidate.jailedTurns
                                            <= activeUnit
                                                .jailedTurns
                                        && max(1, (activeUnit
                                            .members
                                            + candidate.members)
                                            .map(\.moveDice)
                                            .min() ?? 1)
                                            >= max(
                                                activeUnit
                                                    .moveDiceCount,
                                                candidate
                                                    .moveDiceCount)
                                        && !declinedJoins.contains(
                                            joinKey(
                                                player: player,
                                                activeID:
                                                    activeUnit.id,
                                                candidateID:
                                                    candidate.id))
                                }) {
                                penalty -= 4
                            }
                            result = penalty
                        } else {
                            var best: Int = Int.max
                            for next in graph.successors(of: ref) {
                                let cost: Int = graph.stepCost(
                                    from: ref, to: next)
                                var penalty: Int = 0
                                if !teleport {
                                    if let keeper = keepers.first(
                                        where: {
                                            graph.sameCell(
                                                $0.position, next)
                                                && keeperIsHostile(
                                                    $0, to: player)
                                        }) {
                                        // 중간 키퍼도 착지와 같은
                                        // 척도다(97회차 4번).
                                        penalty += 4
                                            + effectiveKeeperDefenseDice(keeper) * 2
                                    }
                                    // 설치 직후 왕폭탄 예외를
                                    // 중간 칸에도 적용한다
                                    // (69회차).
                                    let activeID: Int =
                                        players[player]
                                            .activeUnit.id
                                    if bombs.contains(where: {
                                        graph.sameCell(
                                            $0.position, next)
                                            && ($0.justInstalledBy
                                                    != player
                                                || ($0
                                                    .justInstalledUnitID
                                                    != nil
                                                    && $0
                                                    .justInstalledUnitID
                                                    != activeID))
                                    }) { penalty += 100 }
                                    // 중간 싸움 타일·강제 상대도
                                    // 통과 전투다.
                                    let activeUnit =
                                        players[player].activeUnit
                                    // 중간 칸 Keeper 오라 강제
                                    // 전투도 본다(77회차).
                                    let intermediateForced: Bool =
                                        tile(at: next) == .arena
                                        || (tile(at: next).isWarp
                                            && !activeUnit.hasPeace
                                            && players.indices
                                                .contains { other in
                                                    other != player
                                                        && !sameTeam(
                                                            other,
                                                            player)
                                                        && players[
                                                            other]
                                                            .units
                                                            .contains {
                                                                graph
                                                                    .sameCell(
                                                                        $0.position,
                                                                        next)
                                                                    && !$0.hasPeace
                                                            }
                                                })
                                        || activeUnit.hasEffect(
                                            .raiderAura)
                                        || players.indices
                                            .contains { other in
                                                other != player
                                                    && !sameTeam(
                                                        other,
                                                        player)
                                                    && players[
                                                        other]
                                                        .units
                                                        .contains {
                                                            graph
                                                                .sameCell(
                                                                    $0
                                                                        .position,
                                                                    next)
                                                                && $0
                                                                    .keeperAuraActive(
                                                                        graph:
                                                                            graph)
                                                        }
                                            }
                                    if intermediateForced {
                                        penalty +=
                                            opponentBattlePenalty(
                                                at: next,
                                                forced: true)
                                    }
                                }
                                let value: Int = penalty
                                    + futurePenalty(
                                        ref: next,
                                        stepsLeft: stepsLeft - cost)
                                best = min(best, value)
                            }
                            result = best == Int.max ? 0 : best
                        }
                        memo[key] = result
                        return result
                    }
                    score += futurePenalty(
                        ref: effectiveRef,
                        stepsLeft: remaining - step)
                }
                return score
            }
            let best = options.indices.min {
                branchScore(options[$0]) < branchScore(options[$1])
            }
            return .chooseBranch(best ?? 0)
        case .awaitingJoin(let player, let prompt):
            return .chooseJoin(computerShouldJoin(player: player, prompt: prompt))
        case .awaitingBattle(let player, let context):
            return computerBattleAction(player: player, context: context)
        case .finished:
            return nil
        }
    }

    // from에서 후계 칸·워프 착지를 따라 target 칸을 실제로
    // 지날 수 있는지(68·73회차). 목표 거리 차이만 보면 다른
    // 분기 상대까지 길목 상대로 셈한다. 더미 진입은 0칸이다.
    // 128회차 1·7번: 착지 상대 벌점은 강도·인원 합산.
    // 128회차 1번·7번: 상대 착지 벌점 합산.
    // 178-7: 재굴림 기대 이득 상한 E[(평균합-첫 합)+]의
    // 주사위 수별 정확한 값. 선형 0.75*n은 상한을 넘는다.
    static func rerollExpectedGain(dice: Int) -> Double {
        let table: [Double] = [
            0, 0.75, 0.9722, 1.2083, 1.3719, 1.5445, 1.6763,
            1.8202, 1.9334, 2.0594, 2.1601, 2.2736, 2.3652,
        ]
        if dice <= 0 { return 0 }
        if dice < table.count { return table[dice] }
        return table[table.count - 1]
            + Double(dice - table.count + 1) * 0.09
    }

    // 발키리 추가 주사위 = max(1, 상대 주사위/2 내림).
    static func valkyrieExtraDice(opponentDice: Int) -> Int {
        max(1, opponentDice / 2)
    }

    // 189-5·190-1·190-3·191-2·194-5: 전투 주 총합은
    // 주사위 합+보정을 0 하한으로 자른 뒤 지원을 더하므로
    // 선형 기대값이 아니라 균일 주사위 분포로 계산한다.
    static func flooredMainExpectation(dice: Int,
                                       modifier: Int) -> Double {
        let count = max(0, min(12, dice))
        if count == 0 { return Double(max(0, modifier)) }
        var distribution: [Int: Double] = [0: 1.0]
        for _ in 0..<count {
            var next: [Int: Double] = [:]
            for (sum, prob) in distribution {
                for face in 1...6 {
                    next[sum + face, default: 0] += prob / 6.0
                }
            }
            distribution = next
        }
        return distribution.reduce(0.0) {
            $0 + $1.value * Double(max(0, $1.key + modifier))
        }
    }

    // 126회차 8번·127회차 6번·190-4·190-8·192-4·192-5·195-3·198-5:
    // 어빌리티 타일은 성공 눈·부족 게이지로 평가한다.
    // 보너스는 성공 확률과 실제 부족량(역할 사용 가능
    // 멤버만)의 곱으로, 소울풀은 사용 가능 멤버 부족
    // 여부로 계산한다. 반환은 벌점 가산값(음수=이득).
    static func abilityTilePenalty(playerState: PlayerState,
                                   unit: UnitState) -> Double {
        let usable = unit.members.enumerated().filter {
            abilityRoleUsable(member: $0.element,
                              memberIndex: $0.offset,
                              memberCount: unit.members.count)
        }
        let missing = usable.map {
            Double(max(0, 100 - playerState.gaugePercent(
                member: $0.element)))
        }
        guard missing.contains(where: { $0 > 0 }) else { return 0 }
        let judge = unit.members.last ?? unit.members[0]
        let eyes = ((judge.successMask ?? 0) & 0x3F)
            .nonzeroBitCount
        let rate = Double(eyes) / 6.0
        let totalMissing = missing.reduce(0, +)
        // 실패해도 눈/2 원시값(약 3%)은 찬다.
        let expected = rate * totalMissing
            + (1.0 - rate) * min(totalMissing, 3.0)
        return -min(6.0, expected / 25.0 * 3.0)
    }

    static func soulPoolPenalty(playerState: PlayerState,
                                unit: UnitState) -> Double {
        let usableMissing = unit.members.enumerated().contains {
            abilityRoleUsable(member: $0.element,
                              memberIndex: $0.offset,
                              memberCount: unit.members.count)
                && !playerState.gaugeFull(member: $0.element)
        }
        return usableMissing ? -3.0 : 0
    }

    // 한쪽 전투 기대값(고정·발키리·재굴림·속성·최종값·
    // 지력 지원·반지). floor는 지원 하한이다.
    func battleSideExpectation(
        player: Int, unit: UnitState, attacking: Bool,
        opponentDice: Int,
        foeArmed: ArmedBattleEffects? = nil
    ) -> (total: Double, floor: Double, dice: Int) {
        let participant = attacking || unit.members.count == 1
            ? unit.members[0] : unit.members[1]
        var dice = attacking
            ? effectiveAttackDice(player: player, unit: unit)
            : effectiveDefenseDice(player: player, unit: unit)
        let fixedKind: TimedEffect.Kind = attacking
            ? .fixedAttack : .fixedDefense
        let hasFixedFour = unit.effects.contains {
            $0.kind == fixedKind && $0.magnitude > 0
                && $0.sourceMemberID == participant.id
        }
        // 188-2·188-7: GS(크기 0)가 함께 있으면 고정 개수가
        // 발키리로 늘어난 주사위 수까지 따라간다.
        let hasGS = unit.effects.contains {
            $0.kind == fixedKind && $0.magnitude == 0
        }
        if unit.hasEffect(.valkyrie), !hasFixedFour || hasGS {
            dice = min(6, dice + Self.valkyrieExtraDice(
                opponentDice: opponentDice))
        }
        let modifier = Self.attributeBonus(
            member: participant,
            role: attacking ? .sword : .wand,
            mapAttribute: mapAttribute)
            + unit.effectMagnitude(
                attacking ? .attackFinal : .defenseFinal)
        var total: Double
        if let fixed = fixedDiceCount(
            unit: unit, attacking: attacking,
            current: dice, player: player) {
            total = Double(max(0, fixed * 6 + modifier))
        } else {
            // 183-4·189-5·190-3·194-5: 주 총합 0 하한 분포.
            total = Self.flooredMainExpectation(
                dice: dice, modifier: modifier)
            // 194-1: 상대 무장 체인지·오리발·자폭이
            // 걸리면 재굴림은 소모되지 않는다. 상대 정보가
            // 주어진 호출에서는 그 이득을 빼고, 자기 무장
            // 체인지 등도 같은 차단을 적용한다.
            let ownArmed = unit.armedBattleEffects(
                attacking: attacking)
            let rerollBlocked = ownArmed.change
                || ownArmed.duckFeet || ownArmed.selfDestruct
                || (foeArmed.map {
                    $0.change || $0.duckFeet || $0.selfDestruct
                } ?? false)
            if ownArmed.reroll, !rerollBlocked {
                total += Self.rerollExpectedGain(dice: dice)
            }
        }
        var support = unit.intellectSupport(
            attacking: attacking, mapAttribute: mapAttribute)
            + unit.wisdomRingBonus(attacking: attacking)
        if unit.members.count == 1 {
            support = min(
                support, max(0, 9 - unit.members[0].intellect))
        }
        total += Double(support)
        return (total, Double(support), dice)
    }

    // 양쪽 무장 효과(상대 주사위-6·홀짝 저주·체인지·
    // 오리발·자폭)를 기대값 쌍에 반영한다(171~177회차).
    func adjustedBattleExpectation(
        own: Double, foe: Double,
        ownFloor: Double = 0, foeFloor: Double = 0,
        ownArmed: ArmedBattleEffects,
        foeArmed: ArmedBattleEffects
    ) -> (own: Double, foe: Double) {
        var ownTotal = own
        var foeTotal = foe
        if foeArmed.opponentMinus {
            ownTotal = max(ownFloor, ownTotal - 6)
        }
        if ownArmed.opponentMinus {
            foeTotal = max(foeFloor, foeTotal - 6)
        }
        func curseLoss(_ armed: ArmedBattleEffects) -> Double {
            if armed.oddCurse && armed.evenCurse { return 3.5 }
            if armed.oddCurse || armed.evenCurse { return 1.75 }
            return 0
        }
        foeTotal = max(foeFloor, foeTotal - curseLoss(ownArmed))
        ownTotal = max(ownFloor, ownTotal - curseLoss(foeArmed))
        if ownTotal < foeTotal {
            if ownArmed.duckFeet || ownArmed.selfDestruct {
                ownTotal = foeTotal
            } else if ownArmed.change {
                swap(&ownTotal, &foeTotal)
                // 183-5·186-2: 교환 뒤 지게 된 상대의
                // 오리발·자폭 반격도 반영한다.
                if foeTotal < ownTotal,
                   foeArmed.duckFeet
                    || foeArmed.selfDestruct {
                    foeTotal = ownTotal
                }
            }
        } else if foeTotal < ownTotal {
            if foeArmed.duckFeet || foeArmed.selfDestruct {
                foeTotal = ownTotal
            } else if foeArmed.change {
                swap(&ownTotal, &foeTotal)
                if ownTotal < foeTotal,
                   ownArmed.duckFeet
                    || ownArmed.selfDestruct {
                    ownTotal = foeTotal
                }
            }
        }
        return (ownTotal, foeTotal)
    }

    // 키퍼 게이트용: 무장 효과가 키퍼전을 뒤집는 강도를
    // 공격 기대값 가산으로 환산한다(173-4, 176-7, 177-3/4).
    func armedKeeperBonus(_ armed: ArmedBattleEffects) -> Double {
        // 186-3: 상대 주사위-6·저주로 이미 끝나면 체인지·
        // 오리발·자폭은 발동할 상황이 없어 전부 합산하지
        // 않는다. 구제형은 부분 가산만 한다.
        var base = 0.0
        if armed.opponentMinus { base += 6 }
        if armed.oddCurse && armed.evenCurse {
            base += 3.5
        } else if armed.oddCurse || armed.evenCurse {
            base += 1.75
        }
        let rescue = (armed.change || armed.duckFeet
            || armed.selfDestruct) ? 7.0 : 0.0
        if base == 0 { return rescue }
        if rescue == 0 { return base }
        return max(base, rescue) + 2.0
    }

    private func opponentLandingPenalty(
        player: Int, unit: UnitState, at ref: NodeRef
    ) -> Int {
        let ownDice = effectiveAttackDice(
            player: player, unit: unit)
        let ownModifier = Self.attributeBonus(
            member: unit.members[0], role: .sword,
            mapAttribute: mapAttribute)
            + unit.effectMagnitude(.attackFinal)
        var own: Double
        if let fixed = fixedDiceCount(
            unit: unit, attacking: true, current: ownDice,
            player: player) {
            own = Double(max(0, fixed * 6 + ownModifier))
        } else {
            // 190-3: 양쪽 주 총합 0 하한 분포.
            own = Self.flooredMainExpectation(
                dice: ownDice, modifier: ownModifier)
            if unit.effects.contains(where: {
                $0.kind == .reroll
                    && $0.sourceMemberID == unit.members[0].id
            }) {
                own += Self.rerollExpectedGain(dice: ownDice)
            }
        }
        own += Double(unit.intellectSupport(
            attacking: true, mapAttribute: mapAttribute))
        own += Double(unit.wisdomRingBonus(attacking: true))
        var total = 0
        for other in players.indices
        where other != player && !sameTeam(other, player) {
            for foe in players[other].units
            where graph.sameCell(foe.position, ref)
                && (tile(at: ref) == .arena
                    || unit.hasEffect(.raiderAura)
                    // 200-3: Peace 중에도 상대 Raider 오라
                    // 강제 전투는 성립한다.
                    || foe.hasEffect(.raiderAura)
                    || foe.keeperAuraActive(graph: graph)
                    || (!unit.hasPeace && !foe.hasPeace)) {
                let foeDice = effectiveDefenseDice(
                    player: other, unit: foe)
                let participant = foe.members.count > 1
                    ? foe.members[1] : foe.members[0]
                let foeModifier = Self.attributeBonus(
                    member: participant, role: .wand,
                    mapAttribute: mapAttribute)
                    + foe.effectMagnitude(.defenseFinal)
                var foeTotal: Double
                if let fixed = fixedDiceCount(
                    unit: foe, attacking: false,
                    current: foeDice, player: other) {
                    foeTotal = Double(
                        max(0, fixed * 6 + foeModifier))
                } else {
                    foeTotal = Self.flooredMainExpectation(
                        dice: foeDice, modifier: foeModifier)
                    if foe.effects.contains(where: {
                        $0.kind == .reroll
                            && $0.sourceMemberID == participant.id
                    }) {
                        foeTotal += Self.rerollExpectedGain(
                            dice: foeDice)
                    }
                }
                foeTotal += Double(foe.intellectSupport(
                    attacking: false,
                    mapAttribute: mapAttribute))
                foeTotal += Double(foe.wisdomRingBonus(
                    attacking: false))
                // 145회차 1번: 양쪽 무장 발키리 추가분.
                var ownAdj = own
                if unit.hasEffect(.valkyrie),
                   !unit.effects.contains(where: {
                       $0.kind == .fixedAttack
                           && $0.magnitude > 0
                           && $0.sourceMemberID
                               == unit.members[0].id
                   }) {
                    let added = min(6, ownDice
                        + Self.valkyrieExtraDice(opponentDice: foeDice)) - ownDice
                    ownAdj += Double(max(0, added)) * 3.5
                }
                if foe.hasEffect(.valkyrie),
                   !foe.effects.contains(where: {
                       $0.kind == .fixedDefense
                           && $0.magnitude > 0
                           && $0.sourceMemberID
                               == participant.id
                   }) {
                    let added = min(6, foeDice
                        + Self.valkyrieExtraDice(opponentDice: ownDice)) - foeDice
                    foeTotal += Double(max(0, added)) * 3.5
                }
                // 176-2·177-1: 양쪽 무장 효과 반영.
                // 188-3: 차감 하한에 지혜의반지 몫도 넣는다.
                let adjusted = adjustedBattleExpectation(
                    own: ownAdj, foe: foeTotal,
                    ownFloor: Double(unit.intellectSupport(
                        attacking: true,
                        mapAttribute: mapAttribute)
                        + unit.wisdomRingBonus(attacking: true)),
                    foeFloor: Double(foe.intellectSupport(
                        attacking: false,
                        mapAttribute: mapAttribute)
                        + foe.wisdomRingBonus(attacking: false)),
                    ownArmed: unit.armedBattleEffects(
                        attacking: true),
                    foeArmed: foe.armedBattleEffects(
                        attacking: false))
                // 186-7: 압도적으로 이기는 전투에는 최소
                // 벌점을 부과하지 않는다.
                let diff = adjusted.foe - adjusted.own
                total += diff <= -8 ? 0 : max(1, min(12,
                    4 + Int((diff / 2).rounded())))
            }
        }
        return total
    }

    private func canReachCell(from: NodeRef, target: NodeRef,
                              maxSteps: Int = 200) -> Bool {
        if graph.sameCell(from, target) { return true }
        // 0칸 간선 때문에 노드별 최소 도달 칸수를 기록한다
        // (84회차). 긴 경로로 먼저 방문한 노드를 짧은
        // 경로로 다시 밟을 수 있어야 한다.
        var visited: [NodeRef: Int] = [from: 0]
        var frontier: [(ref: NodeRef, steps: Int)] = [(from, 0)]
        while !frontier.isEmpty {
            frontier.sort { $0.steps < $1.steps }
            let (ref, steps) = frontier.removeFirst()
            guard steps <= maxSteps,
                  steps <= (visited[ref] ?? Int.max) else { continue }
            for next in graph.successors(of: ref) {
                let nextSteps = steps
                    + graph.stepCost(from: ref, to: next)
                guard nextSteps <= maxSteps else { continue }
                if graph.sameCell(next, target) { return true }
                if nextSteps < (visited[next] ?? Int.max) {
                    visited[next] = nextSteps
                    frontier.append((next, nextSteps))
                }
                // 워프 칸 착지 도착 칸도 경로에 넣는다.
                if tile(at: next).isWarp,
                   graph.node(next).linkType == 10 {
                    let landing = graph.linkTarget(
                        graph.node(next))
                    if graph.contains(landing) {
                        if graph.sameCell(landing, target) {
                            return true
                        }
                        if nextSteps
                            < (visited[landing] ?? Int.max) {
                            visited[landing] = nextSteps
                            frontier.append((landing, nextSteps))
                        }
                    }
                }
                // 186-5: 전진 타일 착지 점프 최종 칸도
                // 도달 경로에 넣는다.
                if tile(at: next) == .forward3
                    || tile(at: next) == .forward4 {
                    let jump = tile(at: next) == .forward3
                        ? 3 : 4
                    var jumpFrontier: [(NodeRef, Int)] =
                        [(next, 0)]
                    var jumpSeen: Set<String> = [
                        "\(next.route)-\(next.index)-0"]
                    while !jumpFrontier.isEmpty {
                        let (cur, spent) =
                            jumpFrontier.removeFirst()
                        if spent == jump {
                            if graph.sameCell(cur, target) {
                                return true
                            }
                            if nextSteps
                                < (visited[cur] ?? Int.max) {
                                visited[cur] = nextSteps
                                frontier.append((cur, nextSteps))
                            }
                            // 199-5: 점프 최종 칸이 워프면
                            // 도착 칸, 전진 타일이면 연쇄
                            // 전진 최종 칸도 경로에 잇는다.
                            if tile(at: cur).isWarp,
                               graph.node(cur).linkType == 10 {
                                let landing = graph.linkTarget(
                                    graph.node(cur))
                                if graph.contains(landing) {
                                    if graph.sameCell(
                                        landing, target) {
                                        return true
                                    }
                                    if nextSteps < (visited[landing]
                                        ?? Int.max) {
                                        visited[landing] = nextSteps
                                        frontier.append(
                                            (landing, nextSteps))
                                    }
                                }
                            }
                            if tile(at: cur) == .forward3
                                || tile(at: cur) == .forward4 {
                                let jump2 = tile(at: cur)
                                    == .forward3 ? 3 : 4
                                var chain: [(NodeRef, Int)] =
                                    [(cur, 0)]
                                var chainSeen: Set<String> = [
                                    "\(cur.route)-\(cur.index)-0"]
                                while !chain.isEmpty {
                                    let (ccur, cspent) =
                                        chain.removeFirst()
                                    if cspent == jump2 {
                                        if graph.sameCell(
                                            ccur, target) {
                                            return true
                                        }
                                        if nextSteps
                                            < (visited[ccur]
                                                ?? Int.max) {
                                            visited[ccur] = nextSteps
                                            frontier.append(
                                                (ccur, nextSteps))
                                        }
                                        continue
                                    }
                                    for nxt in graph.successors(
                                        of: ccur) {
                                        let nspent = cspent
                                            + graph.stepCost(
                                                from: ccur, to: nxt)
                                        guard nspent <= jump2
                                        else { continue }
                                        let key = "\(nxt.route)-\(nxt.index)-\(nspent)"
                                        if chainSeen.insert(key)
                                            .inserted {
                                            chain.append(
                                                (nxt, nspent))
                                        }
                                    }
                                }
                            }
                            continue
                        }
                        for nxt in graph.successors(of: cur) {
                            let nspent = spent + graph.stepCost(
                                from: cur, to: nxt)
                            guard nspent <= jump else { continue }
                            let key = "\(nxt.route)-\(nxt.index)-\(nspent)"
                            if jumpSeen.insert(key).inserted {
                                jumpFrontier.append((nxt, nspent))
                            }
                        }
                    }
                }
            }
        }
        return false
    }

    // from에서 target까지 실제 경로 칸수(82회차). 워프
    // 착지 도착 칸도 경로에 넣고, 더미 진입은 0칸이다.
    // 목표 거리 차이만으로는 워프 지름길·다른 분기를
    // 구분할 수 없어 설치 도착 순서에 쓴다.
    private func pathDistance(from: NodeRef, target: NodeRef,
                              maxSteps: Int = 200,
                              warpLandingPenalty: Int = 0,
                              forwardJump: Bool = false) -> Int? {
        if graph.sameCell(from, target) { return 0 }
        var visited: [NodeRef: Int] = [from: 0]
        var frontier: [(ref: NodeRef, steps: Int)] = [(from, 0)]
        var bestTarget: Int? = nil
        while !frontier.isEmpty {
            // 0칸 간선 뒤 짧은 경로를 놓치지 않게 칸수 순으로
            // 꺼내고, 목표는 최소값이 확정될 때 반환한다
            // (93회차).
            frontier.sort { $0.steps < $1.steps }
            let (ref, steps) = frontier.removeFirst()
            if let bestTarget, steps >= bestTarget {
                return bestTarget
            }
            guard steps <= maxSteps,
                  steps <= (visited[ref] ?? Int.max) else { continue }
            for next in graph.successors(of: ref) {
                let nextSteps = steps
                    + graph.stepCost(from: ref, to: next)
                guard nextSteps <= maxSteps else { continue }
                if graph.sameCell(next, target) {
                    bestTarget = min(bestTarget ?? Int.max,
                                     nextSteps)
                    continue
                }
                if visited[next] == nil
                    || nextSteps < visited[next]! {
                    visited[next] = nextSteps
                    frontier.append((next, nextSteps))
                }
                if tile(at: next).isWarp,
                   graph.node(next).linkType == 10 {
                    let landing = graph.linkTarget(
                        graph.node(next))
                    if graph.contains(landing) {
                        // 123회차 6번: 워프는 정확히 멈출 때만
                        // 발동하므로 도착 순서 계산에서는
                        // 착지 불확실성만큼 비용을 더한다.
                        let warpSteps = nextSteps
                            + warpLandingPenalty
                        if graph.sameCell(landing, target) {
                            bestTarget = min(
                                bestTarget ?? Int.max, warpSteps)
                            continue
                        }
                        if visited[landing] == nil
                            || warpSteps < visited[landing]! {
                            visited[landing] = warpSteps
                            frontier.append((landing, warpSteps))
                        }
                    }
                }
                // 128회차 5번: 전진 타일 착지 점프도 경로에
                // 넣는다. 정확 착지 불확실성 +1.
                if forwardJump,
                   tile(at: next) == .forward3
                    || tile(at: next) == .forward4 {
                    let jump = tile(at: next) == .forward3
                        ? 3 : 4
                    var jumpFrontier: [(NodeRef, Int)] =
                        [(next, 0)]
                    // 183-6: 소비 칸수가 다른 경로는 따로 본다.
                    var jumpSeen: Set<String> = [
                        "\(next.route)-\(next.index)-0"]
                    while !jumpFrontier.isEmpty {
                        let (cur, spent) =
                            jumpFrontier.removeFirst()
                        if spent == jump {
                            let jumpSteps = nextSteps + 1
                            if graph.sameCell(cur, target) {
                                bestTarget = min(
                                    bestTarget ?? Int.max,
                                    jumpSteps)
                            } else if visited[cur] == nil
                                || jumpSteps < visited[cur]! {
                                visited[cur] = jumpSteps
                                frontier.append(
                                    (cur, jumpSteps))
                            }
                            // 186-6: 점프 최종 칸이 워프면
                            // 도착 칸, 전진 타일이면 연쇄
                            // 전진 최종 칸도 경로에 잇는다.
                            if tile(at: cur).isWarp,
                               graph.node(cur).linkType == 10 {
                                let landing = graph.linkTarget(
                                    graph.node(cur))
                                if graph.contains(landing) {
                                    if graph.sameCell(
                                        landing, target) {
                                        bestTarget = min(
                                            bestTarget ?? Int.max,
                                            jumpSteps
                                                + warpLandingPenalty)
                                    } else if visited[landing]
                                        == nil
                                        || jumpSteps
                                            + warpLandingPenalty
                                            < visited[landing]! {
                                        visited[landing] =
                                            jumpSteps
                                            + warpLandingPenalty
                                        frontier.append((
                                            landing, jumpSteps
                                                + warpLandingPenalty))
                                    }
                                }
                            }
                            if tile(at: cur) == .forward3
                                || tile(at: cur) == .forward4 {
                                let jump2 = tile(at: cur)
                                    == .forward3 ? 3 : 4
                                var chain: [(NodeRef, Int)] =
                                    [(cur, 0)]
                                var chainSeen: Set<String> = [
                                    "\(cur.route)-\(cur.index)-0"]
                                while !chain.isEmpty {
                                    let (ccur, cspent) =
                                        chain.removeFirst()
                                    if cspent == jump2 {
                                        if graph.sameCell(
                                            ccur, target) {
                                            bestTarget = min(
                                                bestTarget
                                                    ?? Int.max,
                                                jumpSteps + 1)
                                        } else if visited[ccur]
                                            == nil
                                            || jumpSteps + 1
                                                < visited[ccur]! {
                                            visited[ccur] =
                                                jumpSteps + 1
                                            frontier.append((
                                                ccur,
                                                jumpSteps + 1))
                                        }
                                        continue
                                    }
                                    for nxt in graph.successors(
                                        of: ccur) {
                                        let nspent = cspent
                                            + graph.stepCost(
                                                from: ccur, to: nxt)
                                        guard nspent <= jump2
                                        else { continue }
                                        let key = "\(nxt.route)-\(nxt.index)-\(nspent)"
                                        if chainSeen.insert(key)
                                            .inserted {
                                            chain.append((
                                                nxt, nspent))
                                        }
                                    }
                                }
                            }
                            continue
                        }
                        for nxt in graph.successors(of: cur) {
                            let nspent = spent + graph.stepCost(
                                from: cur, to: nxt)
                            guard nspent <= jump else { continue }
                            let key = "\(nxt.route)-\(nxt.index)-\(nspent)"
                            if jumpSeen.insert(key).inserted {
                                jumpFrontier.append((nxt, nspent))
                            }
                        }
                    }
                }
            }
        }
        return bestTarget
    }

    // 설치 칸에 뒤 말이 닿는 순서 점수(68·70회차). 실제
    // 경로가 이 칸을 지나는 말만, 이동 속도·감옥·편향·
    // 아마게돈까지 반영한 도착 턴으로 환산한다. 닿지 않으면
    // nil이다. 점수가 작을수록 먼저 닿는다.
    private func installArrivalScore(
        owner: Int, candidate: UnitState,
        spotDistance: Int, spot: NodeRef) -> Int? {
        // 간격은 목표 거리 차이가 아니라 설치 칸까지의
        // 실제 경로 거리다(82회차). 워프 지름길로 닿는
        // 말과 설치 칸 뒤 말을 오평가하지 않는다.
        guard let gapSteps = pathDistance(
            from: candidate.position, target: spot,
            warpLandingPenalty: 2, forwardJump: true),
              gapSteps > 0
        else { return nil }
        // 193-7: 최소 이동이 간격보다 크면 설치 칸을
        // 지나쳐 착지하므로 도착 예정으로 세지 않는다.
        if candidate.jailedTurns == 0 {
            var minDice = candidate.moveDiceCount
                + candidate.effectMagnitude(.moveDice)
                + candidate.effectMagnitude(.goddessShoes)
            minDice = max(1, min(4, minDice))
            if armageddonAffects(player: owner) {
                minDice = max(1, (minDice + 1) / 2)
            }
            let minPerDie = candidate.nextRollBias > 0
                ? (candidate.moveDiceSides == 6 ? 4 : 3) : 1
            let minMove = max(1, minDice * minPerDie
                + candidate.effectMagnitude(.moveFinal)
                + Self.attributeBonus(
                    member: candidate.members[0], role: .disk,
                    mapAttribute: mapAttribute))
            if gapSteps < minMove { return nil }
        }
        // 편향·이동 등급·신발·최종값은 잔여 턴이 있는
        // 단기 효과라 영구 속도로 세지 않는다(80회차).
        // 턴마다 그 턴에 살아 있는 효과만 넣어 도착
        // 턴을 시뮬레이션한다.
        // 감옥 후보의 지속효과는 탈출 판정 턴에 감소하므로
        // 효과 잔여를 감옥 턴만큼 먼저 소모한 것으로 본다
        // (89회차).
        let jailOffset = candidate.jailedTurns
        func speed(turn: Int) -> Double {
            var dice: Int = candidate.moveDiceCount
            // 같은 종류 효과는 가장 강한 하나만 적용된다.
            // 이동 등급과 신발은 종류가 달라 각각 최대값만
            // 더한다(84회차).
            dice += candidate.effects.filter {
                $0.kind == .moveDice
                    && $0.remainingTurns > turn + jailOffset
            }.map(\.magnitude).max() ?? 0
            dice += candidate.effects.filter {
                $0.kind == .goddessShoes
                    && $0.remainingTurns > turn + jailOffset
            }.map(\.magnitude).max() ?? 0
            dice = max(1, min(4, dice))
            // 아마게돈 잔여가 끝나면 반감도 끝난다
            // (101회차 4번).
            if armageddonAffects(player: owner),
               turn < (armageddonTurnsLeft ?? 0) {
                dice = max(1, (dice + 1) / 2)
            }
            var perDie: Double = candidate.moveDiceSides == 6
                ? 41.0 / 11.0 : 46.0 / 19.0
            // 4리프/불운은 다음 이동 한 번만이다. 감옥
            // 말은 탈출 후 첫 굴림에 적용한다(101회차 5번).
            // 감옥 말 속도는 탈출 확률을 곱한다(94회차)던
            // 방식은 턴별 시뮬레이션으로 대체했다.
            // 143회차 8번: 편향은 탈출 후 첫 이동 턴.
            if turn == 0 {
                if candidate.nextRollBias > 0 {
                    perDie = candidate.moveDiceSides == 6
                        ? 5.0 : 3.5
                } else if candidate.nextRollBias < 0 {
                    perDie = candidate.moveDiceSides == 6
                        ? 2.0 : 1.5
                }
            }
            var final: Int = Self.attributeBonus(
                member: candidate.members[0], role: .disk,
                mapAttribute: mapAttribute)
            final += candidate.effects.filter {
                $0.kind == .moveFinal
                    && $0.remainingTurns > turn + jailOffset
            }.map(\.magnitude).max() ?? 0
            return max(1.0, perDie * Double(dice)
                + Double(final))
        }
        var remaining = Double(gapSteps)
        var turns = 0.0
        var turnIndex = 0
        while remaining > 0, turnIndex < 60 {
            let perTurn = speed(turn: turnIndex)
            if remaining <= perTurn {
                turns += remaining / perTurn
                remaining = 0
            } else {
                remaining -= perTurn
                turns += 1
                turnIndex += 1
            }
        }
        // 이번 라운드 턴 순서 오프셋: 설치자보다 먼저
        // 움직이는 플레이어는 같은 도착 턴이어도 먼저
        // 밟는다(93회차). 점수 1 단위 이내에서만 반영한다.
        let turnOffset: Int = {
            guard players.indices.contains(owner) else { return 0 }
            let current = currentPlayer ?? owner
            let count = max(1, players.count)
            // 다인전에서는 실제 턴 순서 간격을 쓴다
            // (98회차 7번). 자기 다른 말은 다음 자기
            // 턴에야 움직이므로 한 바퀴 뒤다(107회차 2번).
            let gap = (owner - current + count) % count
            return gap == 0 ? count : gap
        }()
        return spotDistance
            + Int((turns * 6.0).rounded())
            + candidate.jailedTurns * 6
            + turnOffset
    }

    // 아마게돈 발동 판단(65·73회차). 선두 말끼리 감옥 지연을
    // 포함해 비교하고, 마진은 전 말이 아닌 선두 말 이동
    // 주사위와 전투 주사위 우열로 정한다.
    private func armageddonShouldUse(player: Int) -> Bool {
        // 선두 말 이동 속도는 주사위 개수만이 아니라
        // 면수·최종값·디스크·편향까지 본다(81회차).
        func leader(owner: Int) -> (distance: Int, speed: Double,
                                    battle: Int, arrival: Double,
                                    rawDistance: Int,
                                    halving: Bool)? {
            players[owner].units.map { unit in
                // 173-8: 워프 포함 거리를 확정 지름길로 보지
                // 않고 워프 없는 거리와의 차이를 40%만 인정한다.
                let warpDistance = goalDistances[unit.position]
                    ?? Int.max
                let plainDistance = teleportDistances[unit.position]
                    ?? warpDistance
                let rawDistance = plainDistance
                let distance = plainDistance > warpDistance
                    ? warpDistance + Int((Double(
                        plainDistance - warpDistance) * 0.6)
                        .rounded())
                    : warpDistance
                // 단기 이동 효과·편향은 잔여 턴만큼만
                // 속도에 넣고 도착 턴을 시뮬레이션한다
                // (99회차 1번).
                func speedAt(turn: Int) -> Double {
                    var move = unit.moveDiceCount
                    move += unit.effects.filter {
                        $0.kind == .moveDice
                            && $0.remainingTurns > turn
                    }.map(\.magnitude).max() ?? 0
                    move += unit.effects.filter {
                        $0.kind == .goddessShoes
                            && $0.remainingTurns > turn
                    }.map(\.magnitude).max() ?? 0
                    move = max(1, min(4, move))
                    // 127회차 1번: 발동 뒤 3턴 반감을 속도에
                    // 넣는다. 팀전은 상대만, 솔로는 전원이다.
                    // 173-6: 사용자는 발동 턴 포함 3턴,
                    // 상대는 사용자 턴 사이 2턴만 반감된다.
                    let halvingTurns = owner == player ? 3 : 2
                    if turn < halvingTurns,
                       !isTeamPlay
                        || (owner != player
                            && !sameTeam(owner, player)) {
                        move = max(1, (move + 1) / 2)
                    }
                    var perDie: Double =
                        unit.moveDiceSides == 6
                        ? 41.0 / 11.0 : 46.0 / 19.0
                    if turn == 0, unit.nextRollBias > 0 {
                        perDie = unit.moveDiceSides == 6
                            ? 5.0 : 3.5
                    } else if turn == 0,
                              unit.nextRollBias < 0 {
                        perDie = unit.moveDiceSides == 6
                            ? 2.0 : 1.5
                    }
                    let final = (unit.effects.filter {
                        $0.kind == .moveFinal
                            && $0.remainingTurns > turn
                    }.map(\.magnitude).max() ?? 0)
                        + Self.attributeBonus(
                            member: unit.members[0],
                            role: .disk,
                            mapAttribute: mapAttribute)
                    var value = max(
                        1.0, perDie * Double(move)
                            + Double(final))
                    if unit.jailedTurns > 0,
                       turn < unit.jailedTurns {
                        // 184-5: 탈출하면 이후 턴은 정상
                        // 속도라 누적 탈출 확률을 곱한다.
                        let escapeRate: Double =
                            unit.jailedTurns >= 3 ? 1.0 / 6.0
                            : unit.jailedTurns == 2
                                ? 0.261 : 0.389
                        var notEscaped = 1.0
                        for _ in 0...turn {
                            notEscaped *= 1.0 - escapeRate
                        }
                        value *= 1.0 - notEscaped
                    }
                    return value
                }
                let speed = speedAt(turn: 0)
                // 130회차 8번: 공/방 반감 손실 합.
                let atkDice = effectiveAttackDice(
                    player: owner, unit: unit)
                let defDice = effectiveDefenseDice(
                    player: owner, unit: unit)
                let battle = (atkDice - (atkDice + 1) / 2)
                    + (defDice - (defDice + 1) / 2)
                var remaining = Double(distance)
                var arrival = 0.0
                var turn = 0
                while remaining > 0, turn < 120 {
                    let step = speedAt(turn: turn)
                    if remaining <= step {
                        arrival += remaining / step
                        remaining = 0
                    } else {
                        remaining -= step
                        arrival += 1
                        turn += 1
                    }
                }
                // 123회차 3번: 다음 자기 턴까지의 턴 순서
                // 오프셋을 도착 턴에 더한다.
                let turnOffset = Double(
                    (owner - player + players.count)
                        % max(1, players.count))
                    / Double(max(1, players.count))
                // 199-8: 선두 말 자체에 반감 이득이 있는지.
                let halving = unit.moveDiceCount
                    + unit.effectMagnitude(.moveDice)
                    + unit.effectMagnitude(.goddessShoes) > 1
                    || atkDice > 1 || defDice > 1
                    || unit.effects.contains {
                        ($0.kind == .fixedAttack
                            || $0.kind == .fixedDefense)
                            && $0.magnitude > 1
                    }
                return (distance: distance, speed: speed,
                        battle: battle,
                        arrival: arrival + turnOffset,
                        rawDistance: rawDistance,
                        halving: halving)
            }.min { $0.arrival < $1.arrival }
        }
        // 팀플레이에서는 팀원 선두도 우리 선두다(80회차).
        // 아마게돈은 자기 팀을 제외하고 반감하므로 팀원
        // 선두가 앞서면 발동 판정이 달라진다.
        let ownLeaders = players.indices
            .filter { $0 == player || sameTeam($0, player) }
            .compactMap { leader(owner: $0) }
        guard let own = ownLeaders.min(
            by: { $0.arrival < $1.arrival })
        else { return false }
        let opponents = players.indices
            .filter { $0 != player && !sameTeam($0, player) }
            .compactMap { leader(owner: $0) }
        guard let opponent = opponents.min(
            by: { $0.arrival < $1.arrival }) else { return false }
        // 172-7: 상대 전원 이동·공격·방어가 모두 1개면
        // 반감이 무효라 골 임박 단축도 메인 판정도 쓰지 않는다.
        // 189-1: 고정 주사위(4개→2개)와 상대 소유 키퍼
        // 방어(6개→3개) 반감도 이득이다.
        let keeperHalvingBenefit = keepers.contains { keeper in
            keeper.owner != player
                && !sameTeam(keeper.owner, player)
                && keeper.defenseDice > 1
        }
        let opponentHalvingBenefit = keeperHalvingBenefit
            || players.indices.contains {
            owner in
            owner != player && !sameTeam(owner, player)
                && players[owner].units.contains { unit in
                    unit.moveDiceCount
                        + unit.effectMagnitude(.moveDice)
                        + unit.effectMagnitude(.goddessShoes) > 1
                        || effectiveAttackDice(
                            player: owner, unit: unit) > 1
                        || effectiveDefenseDice(
                            player: owner, unit: unit) > 1
                        || unit.effects.contains {
                            ($0.kind == .fixedAttack
                                || $0.kind == .fixedDefense)
                                && $0.magnitude > 1
                        }
                }
        }
        if !opponentHalvingBenefit { return false }
        // 상대 골 임박: 반감으로 골 도달을 막을 수 있으면
        // 마진과 무관하게 쓴다(86회차).
        // 145회차 2번: 감옥·도착 턴을 우회하지 않는다.
        // 199-8: 골 임박 단축은 선두 말 반감 이득이
        // 있을 때만 쓴다.
        if opponent.halving,
           opponent.rawDistance <= 6,
           opponent.rawDistance < own.rawDistance,
           opponent.arrival < own.arrival {
            return true
        }
        // 속도 차이가 클수록 마진을 넓힌다. 내가 빠르면
        // 반감으로 손해라 더 뒤처졌을 때만 쓰고, 상대가
        // 빠르면 일찍 쓴다.
        var margin = 3 + Int(((own.speed - opponent.speed)
            * 1.5).rounded())
        margin = max(1, min(8, margin))
        // 전투 주사위 반감 이득/손해도 마진에 반영한다.
        // 143회차 4번: 팀플레이 자기 팀은 반감 제외라
        // 자기 전투 손실은 마진에 넣지 않는다.
        margin += max(-4, min(4,
            (isTeamPlay ? 0 : own.battle)
                - opponent.battle))
        // 178-8: 거리 마진만으로 도착 턴 우세를 뒤집지 않는다.
        return opponent.arrival < own.arrival
            && (opponent.arrival < own.arrival
                    - Double(max(1, margin)) / 6.0
                || opponent.distance
                    < own.distance - max(1, margin))
    }

    // GS가 지금 이득인지(68회차). 양쪽 이미 GS거나 양쪽
    // Destroy/Block 4개 고정이 현재 주사위 이상이면 이득이 없다.
    private func gsBenefits(player: Int, unit: UnitState) -> Bool {
        func side(kind: TimedEffect.Kind, dice: Int) -> Bool {
            // 서포트로 밀린 고정 출처는 실제 고정이
            // 아니므로 GS 이득을 막지 않는다(98회차 6번).
            let participant = kind == .fixedAttack
                || unit.members.count == 1
                ? unit.members[0] : unit.members[1]
            let existing = unit.effects.filter {
                $0.kind == kind
                    && ($0.magnitude == 0
                        || $0.sourceMemberID == participant.id)
            }
            if existing.contains(where: {
                $0.magnitude == 0 && $0.remainingTurns >= 2
            }) { return false }
            if existing.contains(where: {
                $0.magnitude > 0 && $0.remainingTurns < 2
            }) { return true }
            guard let fixed = existing
                .filter({ $0.magnitude > 0 })
                .map(\.magnitude).max() else { return true }
            let fixedCount = armageddonAffects(player: player)
                ? (fixed + 1) / 2 : fixed
            return dice > fixedCount
        }
        return side(kind: .fixedAttack,
                    dice: effectiveAttackDice(
                        player: player, unit: unit))
            || side(kind: .fixedDefense,
                    dice: effectiveDefenseDice(
                        player: player, unit: unit))
    }

    // 발키리가 실제로 주사위를 늘리는지(66회차). 양쪽
    // Destroy/Block 고정 교체면 이득이 없다. GS는 예외다.
    private func valkyrieBenefits(player: Int,
                                  unit: UnitState) -> Bool {
        let defender = unit.members.count > 1
            ? unit.members[1] : unit.members[0]
        let attackGain = effectiveAttackDice(
                player: player, unit: unit) < 6
            && !unit.effects.contains {
                $0.kind == .fixedAttack && $0.magnitude > 0
                    && $0.sourceMemberID == unit.members[0].id
            }
        let defenseGain = effectiveDefenseDice(
                player: player, unit: unit) < 6
            && !unit.effects.contains {
                $0.kind == .fixedDefense && $0.magnitude > 0
                    && $0.sourceMemberID == defender.id
            }
        return attackGain || defenseGain
    }

    // 역할 위치 때문에 지금 발동할 수 없는 멤버를 빼고 본
    // 상대 게이지 최대 퍼센트(44회차). 서포트 위치 공격
    // 등급만 만충인 상대를 위협으로 보고 게이지 견제를
    // 소모하지 않는다. 위치 규칙은 canUseAbility와 같다.
    // 지금 실제로 발동 가능한 상대 어빌리티 게이지.
    // 역할 위치뿐 아니라 아마게돈 중복·순간이동 조건·
    // 설치 불가 칸·주사위/지력 상한·이미 걸린 무장 효과도
    // 본다(53·58·63·64회차). 상대별 최대값 목록을 돌려
    // 다인전 합산 견제에도 쓴다(61회차).
    // 200-2·200-4: Keeper 말 머무름 점수 비교. 다른 자유
    // 말 점수가 Keeper 말보다 4점 이내로 좋지 않으면
    // Keeper 말을 굴릴 수밖에 없어 오라를 켜지 않는다.
    func keeperMustRoll(player: Int, unit: UnitState) -> Bool {
        if unit.jailedTurns > 0 { return false }
        func stayScore(_ candidate: UnitState) -> Double {
            let distance = Double(goalDistances[
                candidate.position] ?? 10_000)
            var dice = candidate.moveDiceCount
                + candidate.effectMagnitude(.moveDice)
                + candidate.effectMagnitude(.goddessShoes)
            dice = max(1, min(4, dice))
            if armageddonAffects(player: player) {
                dice = max(1, (dice + 1) / 2)
            }
            let perDie = candidate.moveDiceSides == 6
                ? 41.0 / 11.0 : 46.0 / 19.0
            var expected = perDie * Double(dice)
            if candidate.nextRollBias > 0 {
                expected += (candidate.moveDiceSides == 6
                    ? 5.0 - perDie : 3.5 - perDie)
                    * Double(dice)
            } else if candidate.nextRollBias < 0 {
                expected += (candidate.moveDiceSides == 6
                    ? 2.0 - perDie : 1.5 - perDie)
                    * Double(dice)
            }
            expected += Double(candidate.effectMagnitude(
                .moveFinal)
                + Self.attributeBonus(
                    member: candidate.members[0], role: .disk,
                    mapAttribute: mapAttribute))
            var score = distance - max(1.0, expected)
            // 195-1·199-7: 확정 골 -50, 만료 긴급도는
            // 말 선택과 같은 종류만 센다.
            let minPerDie: Double = candidate.nextRollBias > 0
                ? (candidate.moveDiceSides == 6 ? 4.0 : 3.0)
                : 1.0
            let minSteps = max(1.0, Double(dice) * minPerDie
                + Double(candidate.effectMagnitude(.moveFinal)
                    + Self.attributeBonus(
                        member: candidate.members[0],
                        role: .disk,
                        mapAttribute: mapAttribute)))
            let plain = Double(teleportDistances[
                candidate.position] ?? Int.max)
            if candidate.jailedTurns == 0, plain <= minSteps {
                score -= 50
            }
            let expiringKinds: [TimedEffect.Kind] = [
                .attackDice, .attackFinal, .intellect,
                .moveDice, .moveFinal, .fixedAttack,
                .goddessShoes, .raiderAura, .reroll,
                .opponentMinus]
            let expiring = Set(candidate.effects.filter {
                $0.remainingTurns <= 1
                    && expiringKinds.contains($0.kind)
            }.map(\.kind)).count
            score -= Double(expiring) * 2.0
            if candidate.jailedTurns > 0 { score += 80 }
            return score
        }
        let ownScore = stayScore(unit)
        let others = players[player].units.filter {
            $0.id != unit.id && $0.jailedTurns == 0
        }
        guard let bestOther = others.map(stayScore).min()
        else { return true }
        return bestOther > ownScore + 4
    }

    // 109회차 6번·199-1·199-2·197-7: 지속 턴 안 조우 가능성 근사.
    // 조우 조건 없는 무장형은 근처 상대가 있어야 한다.
    func encounterWithin(player: Int, unit: UnitState,
                         steps: Int) -> Bool {
        if keepers.contains(where: {
            keeperIsHostile($0, to: player)
                && canReachCell(from: unit.position,
                                target: $0.position,
                                maxSteps: steps)
        }) { return true }
        return players.indices.contains { other in
            other != player && !sameTeam(other, player)
                && players[other].units.contains { foe in
                    let forced = unit.hasEffect(.raiderAura)
                        || foe.hasEffect(.raiderAura)
                        || foe.keeperAuraActive(graph: graph)
                        || tile(at: foe.position) == .arena
                        || tile(at: unit.position) == .arena
                    if !forced,
                       unit.hasPeace || foe.hasPeace {
                        return false
                    }
                    if foe.jailedTurns > 0,
                       !graph.sameCell(foe.position,
                                       unit.position) {
                        // 감옥 상대는 덮칠 수 없고, 내가
                        // 닿는 경우만 조우다.
                        return canReachCell(
                            from: unit.position,
                            target: foe.position,
                            maxSteps: steps)
                    }
                    return canReachCell(
                        from: unit.position,
                        target: foe.position,
                        maxSteps: steps)
                        || canReachCell(
                            from: foe.position,
                            target: unit.position,
                            maxSteps: steps)
                }
        }
    }

    // 198-8: 자유이동 착지 개선 여부(BFS 범위 안).
    func freeWarpImproves(player: Int, unit: UnitState,
                          range: Int) -> Bool {
        let current = teleportDistances[unit.position]
            ?? Int.max
        if current <= range { return true }
        var visited: [NodeRef: Int] = [unit.position: 0]
        var frontier: [(NodeRef, Int)] = [(unit.position, 0)]
        while !frontier.isEmpty {
            let (ref, spent) = frontier.removeFirst()
            if spent > 0 {
                let dist = teleportDistances[ref] ?? Int.max
                let hazardous = tile(at: ref) == .jail
                    || keepers.contains {
                        graph.sameCell($0.position, ref)
                            && keeperIsHostile($0, to: player)
                    }
                    || bombs.contains {
                        graph.sameCell($0.position, ref)
                            && ($0.justInstalledBy != player
                                || ($0.justInstalledUnitID != nil
                                    && $0.justInstalledUnitID
                                        != unit.id))
                    }
                if !hazardous, dist < current - 1 {
                    return true
                }
            }
            guard spent < range else { continue }
            for next in graph.successors(of: ref) {
                let nextSpent = spent
                    + graph.stepCost(from: ref, to: next)
                guard nextSpent <= range,
                      nextSpent < (visited[next] ?? Int.max)
                else { continue }
                visited[next] = nextSpent
                frontier.append((next, nextSpent))
            }
        }
        return false
    }

    private func opponentUsableGauges(player: Int) -> [Int] {
        opponentUsableGaugeDetails(player: player).map { $0.percent }
    }

    // 상대별 (최대 퍼센트, 위협 가중용 게이지 상한).
    // 이미 걸린 효과는 잔여가 사양보다 짧으면 재발동이
    // 가능하므로 effectWouldApply로 본다(69·74회차).
    // GS·저주/키퍼C·Keeper 오라·어빌-50% 표적·컵 보정·
    // 고정 주사위까지 실제 발동 조건과 맞춘다(68·73회차).
    private func opponentUsableGaugeDetails(player: Int)
        -> [(percent: Int, strength: Int, threat: Int)] {
        var result: [(percent: Int, strength: Int,
                      threat: Int)] = []
        for other in players.indices
        where other != player && !sameTeam(other, player) {
            var best: Int = 0
            var bestStrength: Int = 0
            var bestThreat: Int = 0
            // 자유 말이 있는 컴퓨터 상대는 감옥 말
            // 어빌리티를 발동 후보에서 뺀다(107회차 3번).
            let otherHasFree = players[other].units.contains {
                $0.jailedTurns == 0
            }
            for (unitIndex, unit) in players[other].units
                .enumerated() {
                // 180-5: 전역 어빌리티 만충 감옥 말도 위협이다.
                if players[other].kind == .computer,
                   otherHasFree, unit.jailedTurns > 0,
                   !unit.members.contains(where: {
                       $0.ability == .teleport
                           || $0.ability == .freeWarp
                           || $0.ability == .exWarp
                           || (($0.ability == .gaugeMinus50
                                   || $0.ability == .armageddon)
                               && players[other].gaugeFull(
                                   member: $0))
                   }) { continue }
                for (index, member) in unit.members.enumerated() {
                    // 133회차 3번: 감옥 말은 만충 이동/전역
                    // 멤버만 위협으로 센다.
                    if players[other].kind == .computer,
                       otherHasFree, unit.jailedTurns > 0,
                       !([.teleport, .freeWarp, .exWarp,
                          .gaugeMinus50, .armageddon]
                           .contains(member.ability ?? .moveD)
                           && players[other]
                               .gaugeFull(member: member)) {
                        continue
                    }
                    var usable: Bool
                    switch member.ability {
                    case .attackA, .attackB, .attackC, .destroy:
                        usable = index == 0
                    case .defenseA, .defenseB, .defenseC, .block:
                        usable = unit.members.count == 1
                            || index == 1
                    case .intellectA, .intellectB, .intellectC:
                        usable = unit.members.count == 1
                            || index != 0
                    case .destroyBlock, .reroll, .opponentMinus:
                        usable = index == 0
                            || (unit.members.count > 1
                                && index == 1)
                    default:
                        usable = true
                    }
                    if usable, let ability = member.ability,
                       let spec = Self.abilityEffectSpec(ability),
                       ability != .keeper {
                        usable = effectWouldApply(
                            unit: unit, kind: spec.kind,
                            turns: spec.turns,
                            magnitude: spec.magnitude,
                            sourceMemberID: member.id)
                    }
                    if usable {
                        switch member.ability {
                        case .armageddon:
                            // 132회차 5번: 실제 발동 마진 판정.
                            usable = !armageddonActive
                                && armageddonShouldUse(
                                    player: other)
                        case .teleport:
                            // 134회차 5번: 착지 위험 가산
                            // 임계값까지 반영한다(컴퓨터 상대).
                            let hazard: Int = {
                                guard players[other].kind
                                        == .computer
                                else { return 0 }
                                let steps = teleportDistances[
                                    unit.position] ?? Int.max
                                var value = 0
                                for offset in 1...15 {
                                    for keeper in keepers
                                    where keeperIsHostile(
                                        keeper, to: other)
                                        && (teleportDistances[
                                                keeper.position]
                                            ?? Int.max)
                                            == steps - offset {
                                        value += 1
                                    }
                                    // 184-3: 설치 직후 자기
                                    // 폭탄은 위험이 아니다.
                                    if bombs.contains(where: {
                                        (teleportDistances[
                                                $0.position]
                                            ?? Int.max)
                                            == steps - offset
                                            && ($0.justInstalledBy
                                                    != other
                                                || ($0.justInstalledUnitID
                                                        != nil
                                                    && $0.justInstalledUnitID
                                                        != unit.id))
                                    }) { value += 3 }
                                }
                                return min(6, value)
                            }()
                            usable = (unit.jailedTurns > 0
                                && unit.jailedTurns >= 2)
                                || (teleportDistances[
                                        unit.position] ?? Int.max)
                                    > teleportThreshold(unit: unit)
                                        + hazard
                        case .keeper:
                            // 200-2: 머무름 점수 비교까지 본다.
                            // 200-8: 전부 감옥이고 잔여 3턴
                            // 이상이면 오라 안에 탈출 못 한다.
                            let jailBlocked = !otherHasFree
                                && unit.jailedTurns >= 3
                            usable = !jailBlocked
                                && !keeperMustRoll(
                                    player: other, unit: unit)
                                && !graph.sameCell(
                                    unit.position, graph.start)
                                && !unit.keeperAuraActive(
                                    graph: graph)
                                && players.indices.contains {
                                    foeOwner in
                                    foeOwner != other
                                        && !sameTeam(
                                            foeOwner, other)
                                        && players[foeOwner]
                                            .units.contains { foe in
                                                // 190-6: 고정 주사위
                                                // 포함 기대값 비교.
                                                let foeSide =
                                                    battleSideExpectation(
                                                        player: foeOwner,
                                                        unit: foe,
                                                        attacking: true,
                                                        opponentDice:
                                                            effectiveDefenseDice(
                                                                player: other,
                                                                unit: unit),
                                                        foeArmed: unit
                                                            .armedBattleEffects(
                                                                attacking: false))
                                                let ownSide =
                                                    battleSideExpectation(
                                                        player: other,
                                                        unit: unit,
                                                        attacking: false,
                                                        opponentDice:
                                                            effectiveAttackDice(
                                                                player: foeOwner,
                                                                unit: foe),
                                                        foeArmed: foe
                                                            .armedBattleEffects(
                                                                attacking: true))
                                                // 192-1: 고정 12칸이
                                                // 아니라 3턴 도달 범위.
                                                var foeReach = 0
                                                for turn in 0..<3
                                                where turn + 1
                                                    >= foe.jailedTurns {
                                                    var dice = foe
                                                        .moveDiceCount
                                                        + foe.effectMagnitude(.moveDice)
                                                        + foe.effectMagnitude(.goddessShoes)
                                                    dice = max(1, min(4, dice))
                                                    if armageddonAffects(player: foeOwner) {
                                                        dice = max(1, (dice + 1) / 2)
                                                    }
                                                    let sides = turn == 0
                                                        && foe.nextRollBias < 0
                                                        ? foe.moveDiceSides / 2
                                                        : foe.moveDiceSides
                                                    let final = foe.effectMagnitude(.moveFinal)
                                                        + Self.attributeBonus(
                                                            member: foe.members[0],
                                                            role: .disk,
                                                            mapAttribute: mapAttribute)
                                                    foeReach += max(1, dice * sides + final)
                                                }
                                                if foe.jailedTurns > 0 {
                                                    foeReach /= 2
                                                }
                                                return foeSide.total
                                                    <= ownSide.total + 7
                                                    && canReachCell(
                                                        from: foe.position,
                                                        target: unit.position,
                                                        maxSteps: max(1, foeReach))
                                            }
                                }
                        case .curseTile:
                            let tileKind: TileKind =
                                tile(at: unit.position)
                            let occupied = keepers.contains {
                                graph.sameCell(
                                    $0.position, unit.position)
                            } || bombs.contains {
                                graph.sameCell(
                                    $0.position, unit.position)
                            }
                            usable = tileKind != .start
                                && tileKind != .goal
                                && tileKind != .curse
                                && !tileKind.isWarp && !occupied
                                && installCellValid(
                                    player: other,
                                    position: unit.position,
                                    allowOpponent: true)
                                // 198-7: 뒤에서 도착할 상대가
                                // 있어야 설치 가치가 있다.
                                && players.indices.contains {
                                    foeOwner in
                                    foeOwner != other
                                        && !sameTeam(foeOwner, other)
                                        && players[foeOwner].units
                                            .contains { foe in
                                                !foe.hasPeace
                                                    && !players[foeOwner]
                                                        .cards.isEmpty
                                                    && installArrivalScore(
                                                        owner: foeOwner,
                                                        candidate: foe,
                                                        spotDistance: goalDistances[unit.position] ?? 0,
                                                        spot: unit.position) != nil
                                            }
                                }
                        case .keeperC:
                            let tileKind: TileKind =
                                tile(at: unit.position)
                            let occupied = keepers.contains {
                                graph.sameCell(
                                    $0.position, unit.position)
                            } || bombs.contains {
                                graph.sameCell(
                                    $0.position, unit.position)
                            }
                            // 워프 칸 키퍼 C는 발동 불가다
                            // (97회차 2번, 108회차 2번).
                            usable = tileKind != .start
                                && tileKind != .goal
                                && !tileKind.isWarp
                                && !occupied
                                && installCellValid(
                                    player: other,
                                    position: unit.position,
                                    unit: unitIndex)
                                // 198-7: 먼저 도착할 상대가
                                // 있어야 한다.
                                && players.indices.contains {
                                    foeOwner in
                                    foeOwner != other
                                        && !sameTeam(foeOwner, other)
                                        && players[foeOwner].units
                                            .contains { foe in
                                                installArrivalScore(
                                                    owner: foeOwner,
                                                    candidate: foe,
                                                    spotDistance: goalDistances[unit.position] ?? 0,
                                                    spot: unit.position) != nil
                                            }
                                }
                        case .moveA, .moveB:
                            let base: Int = unit.moveDiceCount
                                + unit.effectMagnitude(.moveDice)
                                + unit.effectMagnitude(
                                    .goddessShoes)
                            // 133회차 1번: 기존 등급 이중 반영 제거.
                            usable = diceCountGain(
                                player: other, base: base,
                                cap: 4,
                                added: max(
                                    0, (member.ability == .moveA
                                        ? 2 : 1)
                                        - unit.effectMagnitude(
                                            .moveDice)))
                        case .attackA, .attackB:
                            let base: Int = unit.attackDiceCount
                                + unit.effectMagnitude(.attackDice)
                            usable = diceCountGain(
                                player: other, base: base, cap: 6,
                                added: max(
                                    0, (member.ability == .attackA
                                        ? 2 : 1)
                                        - unit.effectMagnitude(
                                            .attackDice)))
                        case .defenseA, .defenseB:
                            let base: Int = unit.defenseDiceCount
                                + unit.effectMagnitude(
                                    .defenseDice)
                            usable = diceCountGain(
                                player: other, base: base, cap: 6,
                                added: max(
                                    0, (member.ability == .defenseA
                                        ? 2 : 1)
                                        - unit.effectMagnitude(
                                            .defenseDice)))
                        case .intellectA, .intellectB,
                             .intellectC:
                            // 컵 보정은 방향별 지원 위치에만
                            // 붙는다(78회차). 한 방향이라도
                            // 상한 아래면 발동 가능하다.
                            let rings: Int = unit
                                .effectMagnitude(
                                    .wisdomRing,
                                    sourceMemberID: member.id)
                            let defenderIndex: Int =
                                unit.members.count > 1 ? 1 : 0
                            usable = [0, defenderIndex]
                                .contains { participantIndex in
                                    let cupBonus: Int =
                                        unit.members.count > 1
                                        && index
                                            != participantIndex
                                        ? Self.attributeBonus(
                                            member: member,
                                            role: .cup,
                                            mapAttribute:
                                                mapAttribute)
                                        : 0
                                    // 133회차 2번: 기존 등급·팀지력 포함.
                                    return member.intellect
                                        + rings + cupBonus
                                        + unit.effectMagnitude(
                                            .intellect,
                                            sourceMemberID:
                                                member.id)
                                        + unit.effectMagnitude(
                                            .teamIntellect) < 9
                                }
                        case .teamIntellect:
                            let defenderIndex: Int =
                                unit.members.count > 1 ? 1 : 0
                            usable = [0, defenderIndex]
                                .contains { participantIndex in
                                    unit.members.enumerated()
                                        .contains {
                                            memberIndex, target in
                                            let cupBonus: Int =
                                                unit.members.count
                                                    > 1
                                                && memberIndex
                                                    != participantIndex
                                                ? Self
                                                    .attributeBonus(
                                                        member:
                                                            target,
                                                        role: .cup,
                                                        mapAttribute:
                                                            mapAttribute)
                                                : 0
                                            return target.intellect
                                                + unit
                                                    .effectMagnitude(
                                                        .wisdomRing,
                                                        sourceMemberID:
                                                            target.id)
                                                + cupBonus < 9
                                        }
                                }
                        case .valkyrie:
                            usable = valkyrieBenefits(
                                player: other, unit: unit)
                        case .destroy, .block:
                            // 199-1: 지속 턴 안 조우 가능성.
                            usable = encounterWithin(
                                player: other, unit: unit,
                                steps: 12)
                        case .gs:
                            usable = gsBenefits(
                                player: other, unit: unit)
                                && encounterWithin(
                                    player: other, unit: unit,
                                    steps: 12)
                        case .destroyBlock:
                            // 191-1: 참가 위치 쪽 고정만 이득.
                            let attackApplies = index == 0
                                && effectWouldApply(
                                    unit: unit, kind: .fixedAttack,
                                    turns: 2, magnitude: 4,
                                    sourceMemberID: member.id)
                            let defenseApplies = (unit.members
                                    .count == 1 || index == 1)
                                && effectWouldApply(
                                    unit: unit,
                                    kind: .fixedDefense,
                                    turns: 3, magnitude: 4,
                                    sourceMemberID: member.id)
                            usable = (attackApplies
                                || defenseApplies)
                                && encounterWithin(
                                    player: other, unit: unit,
                                    steps: 12)
                        case .reroll:
                            // 189-2: 리더는 공격 고정만,
                            // 방어 참가자는 방어 고정만으로
                            // 막힌다.
                            let defenderID = unit.members
                                .count > 1
                                ? unit.members[1].id
                                : unit.members[0].id
                            let attackFixedLong = unit.effects
                                .contains {
                                    $0.kind == .fixedAttack
                                        && $0.remainingTurns >= 2
                                        && ($0.magnitude == 0
                                            || $0.sourceMemberID
                                                == unit.members[0].id)
                                }
                            let defenseFixedLong = unit.effects
                                .contains {
                                    $0.kind == .fixedDefense
                                        && $0.remainingTurns >= 2
                                        && ($0.magnitude == 0
                                            || $0.sourceMemberID
                                                == defenderID)
                                }
                            usable = index == 0
                                ? !attackFixedLong
                                : !defenseFixedLong
                        case .gaugeMinus50:
                            // 실제 발동은 강도 80 이상 또는
                            // 위협 합계 120 이상이다
                            // (108회차 5번). 역할 차단 멤버
                            // 게이지는 세지 않는다(98회차 8번).
                            var threatSum = 0
                            var strongEnough = false
                            for foeOwner in players.indices
                            where foeOwner != other
                                && !sameTeam(foeOwner, other) {
                                var foeThreat = 0
                                for foeUnit in players[foeOwner]
                                    .units {
                                    for (foeIndex, foeMember)
                                        in foeUnit.members
                                            .enumerated() {
                                        let roleOK: Bool
                                        switch foeMember.ability {
                                        case .attackA, .attackB,
                                             .attackC, .destroy:
                                            roleOK = foeIndex == 0
                                        case .defenseA, .defenseB,
                                             .defenseC, .block:
                                            roleOK = foeUnit
                                                .members.count == 1
                                                || foeIndex == 1
                                        case .intellectA,
                                             .intellectB,
                                             .intellectC:
                                            roleOK = foeUnit
                                                .members.count == 1
                                                || foeIndex != 0
                                        case .destroyBlock,
                                             .reroll,
                                             .opponentMinus:
                                            roleOK = foeIndex == 0
                                                || (foeUnit.members
                                                    .count > 1
                                                    && foeIndex == 1)
                                        default:
                                            roleOK = true
                                        }
                                        guard roleOK else {
                                            continue
                                        }
                                        // 197-4: 실제 발동 게이트를
                                        // 통과 못 하는 게이지는
                                        // 위협 합계에서 뺀다.
                                        if foeMember.ability
                                                == .keeperC,
                                           tile(at: foeUnit.position)
                                               .isWarp {
                                            continue
                                        }
                                        if foeMember.ability
                                                == .teleport,
                                           (teleportDistances[
                                                foeUnit.position]
                                               ?? Int.max)
                                               <= teleportThreshold(
                                                   unit: foeUnit) {
                                            continue
                                        }
                                        if foeMember.ability
                                                == .freeWarp,
                                           !freeWarpImproves(
                                               player: foeOwner,
                                               unit: foeUnit,
                                               range: 4) {
                                            continue
                                        }
                                        if foeMember.ability
                                                == .exWarp,
                                           !freeWarpImproves(
                                               player: foeOwner,
                                               unit: foeUnit,
                                               range: 6) {
                                            continue
                                        }
                                        if foeMember.ability
                                                == .keeper,
                                           keeperMustRoll(
                                               player: foeOwner,
                                               unit: foeUnit) {
                                            continue
                                        }
                                        // 143회차 5번: 이미 걸린
                                        // 효과 등으로 실제 발동
                                        // 불가면 위협에서 뺀다.
                                        if let foeAbility =
                                                foeMember.ability,
                                           let spec = Self
                                                .abilityEffectSpec(
                                                    foeAbility),
                                           !effectWouldApply(
                                                unit: foeUnit,
                                                kind: spec.kind,
                                                turns: spec.turns,
                                                magnitude:
                                                    spec.magnitude,
                                                sourceMemberID:
                                                    foeMember.id) {
                                            continue
                                        }
                                        let percent = players[
                                            foeOwner]
                                            .gaugePercent(
                                                member: foeMember)
                                        let cap = foeMember
                                            .ability?.gaugeCap ?? 50
                                        if percent * cap / 50
                                            >= 80 {
                                            strongEnough = true
                                        }
                                        foeThreat = max(
                                            foeThreat,
                                            max(0, percent - 50)
                                                * cap / 50)
                                    }
                                }
                                threatSum += foeThreat
                            }
                            usable = strongEnough
                                || threatSum >= 120
                        case .selfDestruct:
                            // 132회차 4번: 실제 무장 게이트.
                            let ownDistance = goalDistances[
                                unit.position] ?? Int.max
                            usable = players.indices.contains {
                                foeOwner in
                                foeOwner != other
                                    && !sameTeam(foeOwner, other)
                                    && players[foeOwner].units
                                        .contains { foe in
                                            graph.sameCell(
                                                foe.position,
                                                unit.position)
                                                || (ownDistance > 12
                                                    && canReachCell(
                                                        from: unit
                                                            .position,
                                                        target: foe
                                                            .position,
                                                        maxSteps: 12))
                                        }
                            }
                            // 145회차 7번: 앞쪽 키퍼만 있어도
                            // 자폭 무장 대상이다.
                            if !usable, ownDistance > 12 {
                                usable = keepers.contains {
                                    keeperIsHostile($0, to: other)
                                        && canReachCell(
                                            from: unit.position,
                                            target: $0.position,
                                            maxSteps: 12)
                                }
                            }
                        case .peace, .raider,
                             .change, .duckFeet, .oddCurse,
                             .evenCurse, .opponentMinus:
                            // 184-4: 근처 상대 존재만이 아니라
                            // 실제 발동 게이트도 본다. Peace는
                            // 잔여가 길거나 상대 전원이 강제
                            // 전투 칸이면, Raider는 골 8칸
                            // 이내면 발동하지 않는다.
                            let peaceBlocked =
                                member.ability == .peace
                                && (unit.effects.contains {
                                    $0.kind == .peace
                                        && $0.remainingTurns > 1
                                }
                                // 200-5: 전부 감옥·잔여 3턴이면
                                // Peace 지속 안에 못 켠다.
                                || (!otherHasFree
                                    && unit.jailedTurns >= 3))
                            let raiderBlocked =
                                member.ability == .raider
                                && ((goalDistances[unit.position]
                                    ?? Int.max) <= 8
                                // 200-6: 전부 감옥·잔여 2턴이면
                                // Raider 지속 안에 못 켠다.
                                || (!otherHasFree
                                    && unit.jailedTurns >= 2))
                            usable = !peaceBlocked
                                && !raiderBlocked
                                && players.indices.contains {
                                foeOwner in
                                foeOwner != other
                                    && !sameTeam(foeOwner, other)
                                    && players[foeOwner].units
                                        .contains { foe in
                                            if member.ability
                                                == .peace,
                                               tile(at: foe.position)
                                                == .arena
                                                || foe.hasEffect(
                                                    .raiderAura)
                                                || foe.keeperAuraActive(
                                                    graph: graph)
                                                || foe.hasPeace {
                                                return false
                                            }
                                            // 198-6: Raider는 같은 칸·
                                            // 앞쪽 상대만, 강도 조건까지.
                                            if member.ability
                                                == .raider {
                                                let ahead = graph
                                                    .sameCell(
                                                        foe.position,
                                                        unit.position)
                                                    || canReachCell(
                                                        from: unit.position,
                                                        target: foe.position,
                                                        maxSteps: 12)
                                                guard ahead else {
                                                    return false
                                                }
                                                let ownSide =
                                                    battleSideExpectation(
                                                        player: other,
                                                        unit: unit,
                                                        attacking: true,
                                                        opponentDice:
                                                            effectiveDefenseDice(
                                                                player: foeOwner,
                                                                unit: foe),
                                                        foeArmed: foe
                                                            .armedBattleEffects(
                                                                attacking: false))
                                                let foeSide =
                                                    battleSideExpectation(
                                                        player: foeOwner,
                                                        unit: foe,
                                                        attacking: false,
                                                        opponentDice:
                                                            effectiveAttackDice(
                                                                player: other,
                                                                unit: unit),
                                                        foeArmed: unit
                                                            .armedBattleEffects(
                                                                attacking: true))
                                                return ownSide.total + 7
                                                    >= foeSide.total
                                            }
                                            return canReachCell(
                                                from: unit.position,
                                                target: foe.position,
                                                maxSteps: 12)
                                                || canReachCell(
                                                    from: foe.position,
                                                    target: unit
                                                        .position,
                                                    maxSteps: 12)
                                        }
                            }
                        case .freeWarp:
                            // 198-8: 착지 개선이 있을 때만 위협.
                            usable = freeWarpImproves(
                                player: other, unit: unit,
                                range: 4)
                        case .exWarp:
                            usable = freeWarpImproves(
                                player: other, unit: unit,
                                range: 6)
                        default:
                            break
                        }
                    }
                    if usable {
                        let percent: Int = players[other]
                            .gaugePercent(member: member)
                        let cap: Int =
                            member.ability?.gaugeCap ?? 50
                        best = max(best, percent)
                        // 강도·위협은 같은 멤버의 퍼센트와
                        // 상한을 곱한다(79회차). 최고
                        // 퍼센트와 다른 멤버 상한을 섞으면
                        // 이동 D급 100%+GS 90%가 (100,74)로
                        // 과대평가된다.
                        bestStrength = max(
                            bestStrength, percent * cap / 50)
                        bestThreat = max(
                            bestThreat,
                            max(0, percent - 50) * cap / 50)
                    }
                }
            }
            result.append((best, bestStrength, bestThreat))
        }
        return result
    }

    private func opponentUsableGauge(player: Int) -> Int {
        opponentUsableGauges(player: player).max() ?? 0
    }

    // 다인전 게이지 견제 합산 점수. 상대 여럿이 75% 근처면
    // 최대값 하나만 봐서는 견제를 놓친다(61회차). 어빌리티
    // 강도(게이지 상한)로 가중해 이동 D급 만충과 GS·Destroy
    // 만충을 같은 위협으로 세지 않는다(69회차).
    // 가장 강한 상대 게이지를 강도 가중 퍼센트로 본다.
    // GS(상한74) 만충은 148, 이동 D급(상한30) 만충은
    // 60이다(69회차).
    private func opponentGaugeStrength(player: Int) -> Int {
        opponentUsableGaugeDetails(player: player)
            .map { $0.strength }.max() ?? 0
    }

    private func opponentGaugeThreat(player: Int) -> Int {
        opponentUsableGaugeDetails(player: player)
            .reduce(0) { $0 + $1.threat }
    }

    private func computerAbilityAction(player: Int) -> GameAction? {
        guard players[player].abilityGauge >= 100 else { return nil }
        // 게이지는 체스맨별이라 canUseAbility가 멤버별로 거른다.
        // 목표에 가장 가까운 말부터, 이동/전투에 바로 도움이 되는
        // 어빌리티를 우선 발동한다.
        // 자유 말이 있으면 감옥 말 어빌리티로 턴을 가로채지
        // 않는다. 그 턴 굴림이 감옥 탈출 판정이 돼 자유 말이
        // 못 움직이기 때문이다. 전부 감옥이면 탈출용으로 허용.
        let hasFreeUnit = players[player].units.contains {
            $0.jailedTurns == 0
        }
        let unitOrder = players[player].units.indices
            .filter { index in
                if !hasFreeUnit
                    || players[player].units[index].jailedTurns == 0 {
                    return true
                }
                // 자유 말이 있어도 감옥 말이 이동 어빌리티로
                // 탈출해 골에 닿을 수 있으면 후보에 넣는다.
                let unit = players[player].units[index]
                let steps = teleportDistances[unit.position]
                    ?? Int.max
                return unit.members.contains { member in
                    players[player].gaugeFull(member: member)
                        && ((member.ability == .freeWarp
                                && steps <= 4)
                            || (member.ability == .exWarp
                                && steps <= 6)
                            || (member.ability == .teleport
                                && steps <= 15) // 142회차 2번
                            // 전역 어빌리티는 이동이 필요
                            // 없어 감옥 말도 후보에 넣는다
                            // (106회차 3번).
                            || member.ability == .gaugeMinus50
                            || member.ability == .armageddon)
                }
            }
            .sorted {
                // 126회차 4번: 시간 민감한 이동·Raider
                // 만충 말이 가까운 약한 버프 말보다 먼저다.
                func tier(_ index: Int) -> Int {
                    players[player].units[index].members
                        .contains {
                            players[player]
                                .gaugeFull(member: $0)
                                && [.teleport, .freeWarp,
                                    .exWarp, .raider]
                                    .contains($0.ability
                                        ?? .moveD)
                        } ? 0 : 1
                }
                if tier($0) != tier($1) {
                    return tier($0) < tier($1)
                }
                return (goalDistances[
                            players[player].units[$0].position]
                        ?? Int.max)
                    < (goalDistances[
                        players[player].units[$1].position]
                        ?? Int.max)
            }
        // 이 턴에 이동 카드(날개/4칸 전후진)를 쓸 상황이면
        // 이동 등급 어빌리티는 굴림 기회가 사라져 낭비된다.
        // 실제 카드 사용 판단은 워프를 뺀 텔레포트 칸수를
        // 쓰므로 보류 판단도 같은 거리를 본다(45회차).
        // 워프 포함 거리만 가까우면 카드를 안 쓰는데도
        // 이동 등급이 매번 보류됐다.
        let nearestTeleport = players[player].units
            .map { teleportDistances[$0.position] ?? Int.max }
            .min() ?? Int.max
        // 이동 카드 보류는 말 단위로 본다. 감옥 말이
        // 하나 있다고 자유 말 이동 등급까지 막지 않는다
        // (85회차).
        func movementCardLikely(for unitIndex: Int) -> Bool {
            // 143회차 6번: 카드 이미 썼으면 보류하지 않는다.
            if players[player].cardUsedThisTurn {
                return false
            }
            let unit = players[player].units[unitIndex]
            let steps = teleportDistances[unit.position]
                ?? Int.max
            // 185-3: 위험 회피·워프·전진 연쇄 목적의 이동
            // 카드 사용도 보류 판정에 넣는다.
            func hazardOrBenefitAhead(_ reach: Int) -> Bool {
                if keepers.contains(where: {
                    keeperIsHostile($0, to: player)
                        && canReachCell(
                            from: unit.position,
                            target: $0.position,
                            maxSteps: reach)
                }) { return true }
                if bombs.contains(where: {
                    ($0.justInstalledBy != player
                        || ($0.justInstalledUnitID != nil
                            && $0.justInstalledUnitID != unit.id))
                        && canReachCell(
                            from: unit.position,
                            target: $0.position,
                            maxSteps: reach)
                }) { return true }
                // 197-1: 워프·전진 타일 존재만으로 이동
                // 카드 사용을 가정하지 않는다. 워프 착지로
                // 목표 거리가 충분히 줄거나 전진 연쇄로
                // 골에 닿을 때만 보류한다.
                for (routeIndex, route)
                    in graph.routes.enumerated() {
                    for (index, node) in route.enumerated()
                    where node.tile.isWarp
                        || node.tile == .forward3
                        || node.tile == .forward4 {
                        let ref = NodeRef(
                            route: routeIndex, index: index)
                        guard canReachCell(
                            from: unit.position, target: ref,
                            maxSteps: reach) else { continue }
                        if node.tile.isWarp,
                           graph.node(ref).linkType == 10 {
                            let target = graph.linkTarget(
                                graph.node(ref))
                            if graph.contains(target) {
                                let landingDist =
                                    teleportDistances[target]
                                        ?? Int.max
                                if landingDist + reach
                                    < steps - 2 {
                                    return true
                                }
                            }
                        } else {
                            let jump = node.tile == .forward3
                                ? 3 : 4
                            if steps <= reach + jump {
                                return true
                            }
                        }
                    }
                }
                return false
            }
            return players[player].cards.contains {
                ($0.effect == .wing
                    && (steps <= 12 || unit.jailedTurns > 0
                        || hazardOrBenefitAhead(12)))
                    || ($0.effect == .fourStep
                        && (steps <= 4 || unit.jailedTurns > 0
                            || hazardOrBenefitAhead(4)))
            }
        }
        let movementCardLikelyAny = players[player].units.indices
            .contains { movementCardLikely(for: $0) }
        _ = movementCardLikelyAny
        _ = nearestTeleport
        // 확정 골 도달 이동 어빌리티는 다른 말 버프보다 먼저 쓴다.
        for unit in players[player].units.indices {
            let steps = teleportDistances[
                players[player].units[unit].position] ?? Int.max
            for member in players[player].units[unit].members {
                guard canUseAbility(player: player, unit: unit,
                                    member: member),
                      let ability = member.ability else { continue }
                if (ability == .freeWarp && steps <= 4)
                    || (ability == .exWarp && steps <= 6) {
                    return .useAbility(
                        memberID: member.id, unit: unit,
                        parameter: max(1, steps))
                }
            }
        }
        // 전투 버프 지속 안에 조우 가능성이 있는지.
        // 방향을 구분한다(45회차): 앞쪽 키퍼/상대는 내가
        // 공격하는 전투, 뒤쪽 상대는 상대가 덮치는 방어
        // 전투다. 같은 칸 상대는 양쪽 다 가능하다.
        // 평화(비둘기) 중에는 강제 전투(키퍼/Raider/
        // Keeper 오라/싸움 타일)를 빼고 조우가 없으므로
        // 버프를 아낀다(44회차).
        enum EncounterKind { case attack, defense, either }
        func encounterLikely(unit: Int, distance: Int,
                             turns: Int,
                             kind: EncounterKind) -> Bool {
            let unitState = players[player].units[unit]
            // 지속 1턴 버프는 이번 이동 최대치(1개 6칸/
            // 2개 8칸, 효과·보정 포함) 안에서만 조우한다
            // (49회차). 닿을 수 없는 상대 때문에 버프를
            // 써서 만료시키지 않는다.
            // 이동 효과 만료·불운 편향 소멸을 턴별로 본다.
            // 불운이면 다음 이동 최대 눈이 절반이다.
            // 잔여 1턴 이동 버프를 지속 전체에 고정하지
            // 않는다(88회차).
            func ownReach(turn: Int) -> Int {
                // 125회차 4번: 자기 감옥 말은 탈출 턴 전에는
                // 닿지 못하고 탈출 턴도 확률만큼만 본다.
                if turn + 1 < unitState.jailedTurns {
                    return 0
                }
                var dice = unitState.moveDiceCount
                dice += unitState.effects.filter {
                    $0.kind == .moveDice
                        && $0.remainingTurns > turn
                }.map(\.magnitude).max() ?? 0
                dice += unitState.effects.filter {
                    $0.kind == .goddessShoes
                        && $0.remainingTurns > turn
                }.map(\.magnitude).max() ?? 0
                dice = max(1, min(4, dice))
                if armageddonAffects(player: player),
                   turn < (armageddonTurnsLeft ?? 0) {
                    dice = max(1, (dice + 1) / 2)
                }
                let sides = turn == 0
                    && unitState.nextRollBias < 0
                    ? unitState.moveDiceSides / 2
                    : unitState.moveDiceSides
                let finalBonus = (unitState.effects.filter {
                    $0.kind == .moveFinal
                        && $0.remainingTurns > turn
                }.map(\.magnitude).max() ?? 0)
                    + Self.attributeBonus(
                        member: unitState.members[0],
                        role: .disk, mapAttribute: mapAttribute)
                let reachValue = max(
                    1, dice * sides + finalBonus)
                if unitState.jailedTurns > 0,
                   turn + 1 == unitState.jailedTurns {
                    return reachValue / 2
                }
                return reachValue
            }
            let perTurn = ownReach(turn: 0)
            let reach = (0..<max(1, turns))
                .reduce(0) { $0 + ownReach(turn: $1) }
            // 상대 이동 최대치. 방어 조우는 상대가 덮치는
            // 거리, 공격 조우는 상대가 도망가는 만큼을
            // 빼고 봐야 한다(53회차).
            // turn별 상대 이동 최대치. 단기 효과 만료와
            // 아마게돈 잔여를 반영한다(101회차 3·4번).
            func foePerTurn(_ foe: UnitState,
                            owner: Int,
                            turn: Int = 0,
                            fleeing: Bool = true) -> Int {
                // 감옥 상대는 도망가지 않는다. 탈출 뒤에는
                // 덮칠 수 있다(98회차 1번). 상대 불운도 첫 이동 최대 눈이 절반이다).
                // 122회차 2번: 탈출 턴부터는 도주량을 센다.
                if fleeing, turn + 1 < foe.jailedTurns {
                    return 0
                }
                var count: Int = foe.moveDiceCount
                count += foe.effects.filter {
                    $0.kind == .moveDice
                        && $0.remainingTurns > turn
                }.map(\.magnitude).max() ?? 0
                count += foe.effects.filter {
                    $0.kind == .goddessShoes
                        && $0.remainingTurns > turn
                }.map(\.magnitude).max() ?? 0
                count = max(1, min(4, count))
                // 종전 if armageddonAffects(player: owner) { }
                // 조건에 잔여 턴을 더했다(101회차 4번).
                if armageddonAffects(player: owner),
                   turn < (armageddonTurnsLeft ?? 0) {
                    count = max(1, (count + 1) / 2)
                }
                let foeSides: Int = turn == 0
                    && foe.nextRollBias < 0
                    ? foe.moveDiceSides / 2
                    : foe.moveDiceSides
                let final = (foe.effects.filter {
                    $0.kind == .moveFinal
                        && $0.remainingTurns > turn
                }.map(\.magnitude).max() ?? 0)
                    + Self.attributeBonus(
                        member: foe.members[0], role: .disk,
                        mapAttribute: mapAttribute)
                return max(1, count * foeSides + final)
            }
            // 뒤쪽 감옥 상대는 탈출 지연만큼 도달 범위가
            // 준다. 잔여 1턴이면 탈출해 덮칠 수 있다
            // (98회차 1번).
            func foeReach(_ foe: UnitState, owner: Int) -> Int {
                var total = 0
                for turn in 0..<max(1, turns)
                where turn + 1 >= foe.jailedTurns {
                    total += foePerTurn(
                        foe, owner: owner, turn: turn,
                        fleeing: false)
                }
                // 탈출 확률을 반영해 절반만 인정한다.
                if foe.jailedTurns > 0 { total /= 2 }
                return total
            }
            let position = unitState.position
            // 목표 거리만이 아니라 실제 경로로 닿는
            // 키퍼·상대만 조우로 본다(84회차).
            if kind != .defense, keepers.contains(where: {
                keeperIsHostile($0, to: player)
                    && (graph.sameCell($0.position, position)
                        || canReachCell(from: position,
                                        target: $0.position,
                                        maxSteps: reach))
            }) { return true }
            let myRaider = unitState.hasEffect(.raiderAura)
            return players.indices.contains { other in
                other != player && !sameTeam(other, player)
                    && players[other].units.contains { foe in
                        // 상대 Raider·워프 타일 위 상대도
                        // 강제 전투다(103회차 8번, 104회차 1번).
                        // 122회차 8번: 상대 Raider는 상대가
                        // 이동해 덮치는 방어 방향에서만 강제다.
                        let forced = myRaider
                            || (kind != .attack
                                && foe.hasEffect(.raiderAura))
                            || foe.keeperAuraActive(graph: graph)
                            || tile(at: foe.position) == .arena
                            || tile(at: position) == .arena
                            || ((tile(at: foe.position).isWarp
                                    || tile(at: position).isWarp)
                                && !unitState.hasPeace
                                && !foe.hasPeace)
                        if !forced,
                           unitState.hasPeace || foe.hasPeace {
                            return false
                        }
                        if graph.sameCell(foe.position, position) {
                            // 같은 칸 일반 상대는 출발 때 전투가
                            // 없어 공격 전용 1턴 버프 조우가
                            // 아니다. 강제 전투·방어 방향만
                            // 조우로 본다(67회차).
                            return forced || kind != .attack
                        }
                        // 방향은 목표 거리 대소가 아니라
                        // 실제 경로로 가른다(104회차 3번).
                        // 후반 턴 도달은 턴별 ownReach 합인
                        // reach를 쓴다(101회차 3번).
                        let flee = (0..<max(1, turns))
                            .reduce(0) {
                                $0 + foePerTurn(
                                    foe, owner: other,
                                    turn: $1) / 2
                            }
                        let closure: Int = max(
                            perTurn, reach - flee)
                        switch kind {
                        case .attack:
                            // 135회차 7번: 최소 이동으로
                            // 지나치는 일반 상대는 조우가
                            // 아니다(1턴 버프 기준).
                            if !forced, turns <= 1,
                               let gap = pathDistance(
                                   from: position,
                                   target: foe.position,
                                   maxSteps: closure) {
                                let diceCount = max(1, min(4,
                                    unitState.moveDiceCount
                                    + unitState.effectMagnitude(
                                        .moveDice)
                                    + unitState.effectMagnitude(
                                        .goddessShoes)))
                                let minPerDie = unitState
                                    .nextRollBias > 0
                                    ? unitState.moveDiceSides / 2
                                    : 1
                                let minMove = max(1,
                                    diceCount * minPerDie
                                    + unitState.effectMagnitude(
                                        .moveFinal)
                                    + Self.attributeBonus(
                                        member: unitState
                                            .members[0],
                                        role: .disk,
                                        mapAttribute:
                                            mapAttribute))
                                if gap < minMove {
                                    return false
                                }
                            }
                            return canReachCell(
                                from: position,
                                target: foe.position,
                                maxSteps: closure)
                        case .defense:
                            return canReachCell(
                                from: foe.position,
                                target: position,
                                maxSteps: foeReach(
                                    foe, owner: other))
                        case .either:
                            // either 앞쪽도 상대 도주를 뺀다.
                            // max(reach, closure)로 도주 차감을
                            // 무효화하지 않는다(107회차 1번).
                            if canReachCell(
                                from: foe.position,
                                target: position,
                                maxSteps: foeReach(
                                    foe, owner: other)) {
                                return true
                            }
                            // 182-8: 최소 이동으로 지나치는
                            // 일반 상대는 양방향 1턴 버프
                            // 조우도 아니다.
                            if !forced, turns <= 1,
                               let gap = pathDistance(
                                   from: position,
                                   target: foe.position,
                                   maxSteps: closure) {
                                let diceCount = max(1, min(4,
                                    unitState.moveDiceCount
                                    + unitState.effectMagnitude(
                                        .moveDice)
                                    + unitState.effectMagnitude(
                                        .goddessShoes)))
                                let minPerDie = unitState
                                    .nextRollBias > 0
                                    ? unitState.moveDiceSides / 2
                                    : 1
                                let minMove = max(1,
                                    diceCount * minPerDie
                                    + unitState.effectMagnitude(
                                        .moveFinal)
                                    + Self.attributeBonus(
                                        member: unitState
                                            .members[0],
                                        role: .disk,
                                        mapAttribute:
                                            mapAttribute))
                                if gap < minMove {
                                    return false
                                }
                            }
                            return canReachCell(
                                    from: position,
                                    target: foe.position,
                                    maxSteps: closure)
                        }
                    }
            }
        }
        // 전역 어빌리티(어빌-50%/아마게돈)는 가까운 말
        // 국소 버프에 밀려 한 턴 늦지 않게 먼저 본다
        // (49회차). 턴당 1회 제한 때문이다.
        // 131회차 4번: 상대 선두 골 임박이면 아마게돈 먼저.
        let opponentLeaderDistance = players.indices
            .filter { $0 != player && !sameTeam($0, player) }
            .flatMap { players[$0].units }
            .map { goalDistances[$0.position] ?? Int.max }
            .min() ?? Int.max
        if opponentLeaderDistance <= 12,
           armageddonShouldUse(player: player) {
            for unit in unitOrder {
                for member in players[player].units[unit]
                    .members
                where member.ability == .armageddon
                    && canUseAbility(player: player, unit: unit,
                                     member: member) {
                    return .useAbility(
                        memberID: member.id, unit: unit,
                        parameter: 0)
                }
            }
        }
        for unit in unitOrder {
            for member in players[player].units[unit].members {
                guard canUseAbility(player: player, unit: unit,
                                    member: member),
                      let ability = member.ability else { continue }
                if ability == .gaugeMinus50,
                   opponentGaugeStrength(player: player) >= 80
                    || opponentGaugeThreat(player: player)
                        >= 120 {
                    return .useAbility(
                        memberID: member.id, unit: unit,
                        parameter: 0)
                }
                if ability == .armageddon,
                   armageddonShouldUse(player: player) {
                    return .useAbility(
                        memberID: member.id, unit: unit,
                        parameter: 0)
                }
            }
        }
        // 강한 어빌리티(Destroy/Block/GS)는 말 거리와
        // 무관하게 먼저 본다. 가까운 말의 약한 효과나
        // 감옥 말 순간이동이 먼 말 Block을 한 라운드
        // 늦추지 않게 한다(55·64회차).
        for pass in 0...1 {
        for unit in unitOrder {
            let distance = goalDistances[players[player].units[unit].position]
                ?? Int.max
            let teleportSteps = teleportDistances[
                players[player].units[unit].position] ?? Int.max
            let jailedWithFree = hasFreeUnit
                && players[player].units[unit].jailedTurns > 0
            // 멤버 순서가 아니라 강한 어빌리티부터 본다.
            // 전부 감옥이면 확정 탈출(FreeWarp 등)이 이동
            // 등급보다 먼저다(56회차). Raider 대상이 앞에
            // 있으면 공격 A급보다 Raider를 먼저 쓴다
            // (60회차).
            // Raider 우선순위는 고정 11칸이 아니라 이 말의
            // 2턴 도달 범위로 본다(94회차).
            let raiderUnitForPriority =
                players[player].units[unit]
            // 127회차 2번: 효과 만료·편향·디스크 보정을
            // 턴별로 반영한다.
            func raiderPriorityTurnReach(turn: Int) -> Int {
                var dice = raiderUnitForPriority.moveDiceCount
                dice += raiderUnitForPriority.effects.filter {
                    $0.kind == .moveDice
                        && $0.remainingTurns > turn
                }.map(\.magnitude).max() ?? 0
                dice += raiderUnitForPriority.effects.filter {
                    $0.kind == .goddessShoes
                        && $0.remainingTurns > turn
                }.map(\.magnitude).max() ?? 0
                dice = max(1, min(4, dice))
                // 144회차 5번: 아마게돈 만료 반영.
                if armageddonAffects(player: player),
                   turn < (armageddonTurnsLeft ?? 0) {
                    dice = max(1, (dice + 1) / 2)
                }
                let sides = turn == 0
                    && raiderUnitForPriority.nextRollBias < 0
                    ? raiderUnitForPriority.moveDiceSides / 2
                    : raiderUnitForPriority.moveDiceSides
                let finalBonus = (raiderUnitForPriority.effects
                    .filter {
                        $0.kind == .moveFinal
                            && $0.remainingTurns > turn
                    }.map(\.magnitude).max() ?? 0)
                    + Self.attributeBonus(
                        member: raiderUnitForPriority.members[0],
                        role: .disk,
                        mapAttribute: mapAttribute)
                return dice * sides + finalBonus
            }
            let raiderPriorityReach = max(
                1, raiderPriorityTurnReach(turn: 0)
                    + raiderPriorityTurnReach(turn: 1) - 1)
            let raiderTargetAhead: Bool = players.indices
                .contains { other in
                    other != player && !sameTeam(other, player)
                        && players[other].units.contains {
                            canReachCell(
                                from: raiderUnitForPriority.position,
                                target: $0.position,
                                maxSteps: raiderPriorityReach)
                        }
                }
            func abilityPriority(_ member: Chessman) -> Int {
                switch member.ability {
                case .destroy, .block:
                    // 131회차 1번: 임박한 방향을 먼저 쓴다.
                    let unitState = players[player].units[unit]
                    // 178-1: 도달 불가 간격은 25로 캡해
                    // 곱셈 오버플로를 막는다.
                    var aheadGap = 25
                    var behindGap = 25
                    // 137회차 6번: 감옥·Peace 상대는 실제
                    // 전투가 성립하지 않아 제외하고, 앞쪽
                    // 키퍼는 Destroy 대상으로 센다.
                    for other in players.indices
                    where other != player
                        && !sameTeam(other, player) {
                        for foe in players[other].units {
                            // 179-4: 싸움 타일·Raider/Keeper
                            // 강제 전투는 Peace를 무시하고,
                            // 감옥 상대도 착지 전투 대상이다.
                            let forced = tile(
                                at: foe.position) == .arena
                                || foe.hasEffect(.raiderAura)
                                || foe.keeperAuraActive(
                                    graph: graph)
                                || unitState.hasEffect(
                                    .raiderAura)
                            if (foe.hasPeace
                                    || unitState.hasPeace),
                               !forced {
                                continue
                            }
                            if let gap = pathDistance(
                                from: unitState.position,
                                target: foe.position,
                                maxSteps: 24) {
                                aheadGap = min(aheadGap, gap)
                            }
                            if foe.jailedTurns == 0,
                               let gap = pathDistance(
                                from: foe.position,
                                target: unitState.position,
                                maxSteps: 24) {
                                behindGap = min(behindGap, gap)
                            }
                        }
                    }
                    for keeper in keepers
                    where keeperIsHostile(keeper, to: player) {
                        if let gap = pathDistance(
                            from: unitState.position,
                            target: keeper.position,
                            maxSteps: 24) {
                            aheadGap = min(aheadGap, gap)
                        }
                    }
                    // 지속 턴수(Destroy 2·Block 3)로 나눈
                    // 도달 임박도를 비교한다.
                    if member.ability == .block {
                        return behindGap * 2 <= aheadGap * 3
                            ? -1 : 0
                    }
                    return aheadGap * 3 < behindGap * 2
                        ? -1 : 0
                case .gs, .destroyBlock: return 0
                case .freeWarp, .exWarp, .teleport:
                    return hasFreeUnit ? 2 : 0
                case .raider:
                    return raiderTargetAhead ? 1 : 4
                case .attackA, .defenseA, .moveA, .intellectA:
                    return raiderTargetAhead
                        && member.ability == .attackA ? 2 : 1
                case .valkyrie, .duckFeet, .change, .reroll,
                     .opponentMinus: return 3
                default: return 4
                }
            }
            let memberOrder = players[player].units[unit].members
                .sorted { abilityPriority($0) < abilityPriority($1) }
            for member in memberOrder {
                guard canUseAbility(player: player, unit: unit, member: member),
                      let ability = member.ability else { continue }
                let strongAbilities: [AbilityKind] = [
                    .destroy, .block, .gs, .destroyBlock]
                if (pass == 0) != strongAbilities.contains(ability) {
                    continue
                }
                switch ability {
                case .freeWarp, .exWarp:
                    let maxStep = ability == .freeWarp ? 4 : 6
                    // 뒤쪽 아군 말과 합류할 수 있으면 후방 이동.
                    let backward = backwardStepsAvailable(
                        unit: players[player].units[unit])
                    // 합류는 같은 좌표 착지 때만 발생하므로
                    // 거리 차이만이 아니라 후방 착지 칸이
                    // 아군 칸과 같은지 직접 확인한다(42회차).
                    if teleportSteps > maxStep, backward > 0 {
                        let history = players[player]
                            .units[unit].history
                        var spent = 0
                        var joinSteps: Int? = nil
                        var joinPenalty = Int.max
                        var previousRef =
                            players[player].units[unit].position
                        let reversedHistory = Array(
                            history.dropLast().reversed())
                        for (historyIndex, ref)
                            in reversedHistory.enumerated() {
                            spent += graph.stepCost(
                                from: ref, to: previousRef)
                            previousRef = ref
                            if spent > min(maxStep, backward) {
                                break
                            }
                            // 174-5: 더미에서 칸수를 다 쓰면
                            // 실제 착지는 한 칸 더 거슬러 간
                            // 다음 이력 칸이다.
                            let isDummy = graph.node(ref)
                                .linkType == 12
                                && tile(at: ref) == .dummy
                            let landingRef = isDummy
                                && historyIndex + 1
                                    < reversedHistory.count
                                ? reversedHistory[historyIndex + 1]
                                : ref
                            if spent > 0, !isDummy
                                || landingRef != ref,
                               !graph.sameCell(
                                   landingRef, graph.start),
                               players[player].units.indices
                                .contains(where: { other in
                                    other != unit
                                        && players[player]
                                            .units[other]
                                            .members.count
                                            + players[player]
                                                .units[unit]
                                                .members.count
                                            <= PartyRules
                                                .maxPartySize
                                        && graph.sameCell(
                                            players[player]
                                                .units[other]
                                                .position,
                                                landingRef)
                                        // 합류 거절할 후보에게
                                        // 후퇴하지 않는다
                                        // (62회차).
                                        && computerShouldJoin(
                                            player: player,
                                            prompt: JoinPrompt(
                                                player: player,
                                                activeUnitID:
                                                    players[player]
                                                        .units[unit].id,
                                                candidateUnitID:
                                                    players[player]
                                                        .units[other].id,
                                                activeNames:
                                                    players[player]
                                                        .units[unit]
                                                        .members
                                                        .map(\.name),
                                                candidateNames:
                                                    players[player]
                                                        .units[other]
                                                        .members
                                                        .map(\.name)))
                                }) {
                                // 후방 합류 착지 칸 왕폭탄·
                                // 키퍼·상대 위험을 보고 안전한
                                // 칸을 고른다(95회차).
                                var penalty = 0
                                if bombs.contains(where: {
                                    graph.sameCell($0.position, landingRef)
                                        && ($0.justInstalledBy
                                                != player
                                            || ($0.justInstalledUnitID
                                                    != nil
                                                && $0
                                                    .justInstalledUnitID
                                                    != players[player]
                                                        .units[unit].id))
                                }) { penalty += 100 }
                                if let keeper = keepers.first(
                                    where: {
                                        graph.sameCell(
                                            $0.position,
                                            landingRef)
                                            && keeperIsHostile(
                                                $0, to: player)
                                    }) {
                                    penalty += 6
                                        + effectiveKeeperDefenseDice(
                                            keeper) * 2
                                }
                                // 128회차 7번: 상대 강도·인원 합산.
                                penalty += opponentLandingPenalty(
                                    player: player,
                                    unit: players[player]
                                        .units[unit],
                                    at: landingRef)
                                if penalty <= 20,
                                   penalty + spent < joinPenalty {
                                    joinPenalty = penalty + spent
                                    joinSteps = spent
                                }
                            }
                        }
                        if let joinSteps {
                            return .useAbility(
                                memberID: member.id, unit: unit,
                                parameter: -max(1, joinSteps))
                        }
                    }
                    // 워프 착지 지름길이 있으면 최대 칸수가
                    // 아니라 착지 후 목표 거리가 가장 짧은
                    // 칸수를 고른다(52회차).
                    if teleportSteps > maxStep {
                        func landings(from ref: NodeRef,
                                      steps: Int) -> [NodeRef] {
                            if steps <= 0 { return [ref] }
                            var result: [NodeRef] = []
                            for next in graph.successors(of: ref) {
                                let cost: Int = graph.stepCost(
                                    from: ref, to: next)
                                if cost <= steps {
                                    result += landings(
                                        from: next,
                                        steps: steps - cost)
                                } else if steps > 0 {
                                    result.append(next)
                                }
                            }
                            return result
                        }
                        var bestStep: Int = maxStep
                        var bestScore: Int = Int.max
                        for steps in 1...maxStep {
                            let cells: [NodeRef] = landings(
                                from: players[player]
                                    .units[unit].position,
                                steps: steps)
                            for cell in cells {
                                var landing: NodeRef = cell
                                if tile(at: cell).isWarp,
                                   graph.node(cell).linkType
                                       == 10 {
                                    let target: NodeRef =
                                        graph.linkTarget(
                                            graph.node(cell))
                                    if graph.contains(target) {
                                        landing = target
                                    }
                                }
                                let remaining: Int =
                                    goalDistances[landing]
                                        ?? Int.max
                                // 착지 왕폭탄·감옥·키퍼·상대·
                                // 합류까지 평가한다(72회차).
                                var penalty: Int = 0
                                // 손패·게이지·편향 상태를
                                // 반영한다(76회차). 만충·
                                // 손패 5장·기존 편향이면
                                // 고정 보너스를 주지 않는다.
                                let warpUnitState =
                                    players[player].units[unit]
                                let handCount =
                                    players[player].cards.count
                                // 190-8: 역할 차단 멤버 미충전은
                                // 소울풀·어빌리티 가치로 안 센다.
                                let gaugeFull = warpUnitState
                                    .members.enumerated()
                                    .allSatisfy { index, member in
                                        !Self.abilityRoleUsable(
                                            member: member,
                                            memberIndex: index,
                                            memberCount: warpUnitState
                                                .members.count)
                                            || players[player]
                                                .gaugeFull(
                                                    member: member)
                                    }
                                switch tile(at: landing) {
                                case .goal: penalty -= 10_000
                                case .jail: penalty += 14
                                case .doa:
                                    // 195-5: 시작 귀환 손실을
                                    // 남은 거리로 계산한다.
                                    penalty += Int((
                                        Double(min(remaining, 200))
                                            * 0.1 + 2.3).rounded())
                                case .curse:
                                    penalty += handCount == 0
                                        ? 0
                                        : handCount >= 4 ? 10
                                        : (handCount >= 2
                                            ? 7 : 4)
                                case .misfortune:
                                    // 180-4: 클로버와 같은 비례
                                    // 벌점을 쓴다.
                                    penalty += Self.biasTilePenalty(
                                        unit: warpUnitState,
                                        clover: false,
                                        armageddon: armageddonAffects(player: player))
                                case .box:
                                    if handCount
                                        < Self.maxCards {
                                        penalty -= 3
                                    }
                                case .blessing:
                                    if handCount
                                        < Self.maxCards {
                                        penalty -= min(6, max(3, (Self.maxCards - handCount) * 2))
                                    }
                                case .soulPool:
                                    penalty += Int(Self
                                        .soulPoolPenalty(
                                            playerState:
                                                players[player],
                                            unit: warpUnitState)
                                        .rounded())
                                case .clover:
                                    penalty += Self.biasTilePenalty(
                                        unit: warpUnitState,
                                        clover: true,
                                        armageddon: armageddonAffects(player: player))
                                case .ability:
                                    // 195-3·190-8: 성공 확률×
                                    // 부족량, 역할 차단 제외.
                                    penalty += Int(Self
                                        .abilityTilePenalty(
                                            playerState:
                                                players[player],
                                            unit: warpUnitState)
                                        .rounded())
                                case .arena:
                                    penalty += 2
                                case .randomOnce, .randomEvery:
                                    // 변환 풀 구성으로 평균을 낸다.
                                    var excluded: Set<TileKind> = [
                                        .start, .goal, .warp1,
                                        .warp3, .warp4, .practice,
                                        .randomOnce, .randomEvery,
                                        .unknown, .dummy]
                                    if tile(at: landing)
                                        == .randomEvery {
                                        excluded.formUnion(
                                            [.jail, .clover,
                                             .misfortune, .arena])
                                    }
                                    var seenKinds: Set<TileKind> = []
                                    var pool: [TileKind] = []
                                    for route in graph.routes {
                                        for node in route
                                        where !excluded.contains(
                                            node.tile)
                                            && seenKinds.insert(
                                                node.tile).inserted {
                                            pool.append(node.tile)
                                        }
                                    }
                                    func kindPenalty(
                                        _ kind: TileKind) -> Int {
                                        switch kind {
                                        case .jail: return 14
                                        case .doa: return 10
                                        case .curse:
                                            // 194-2: 손패 장수별.
                                            return handCount == 0
                                                ? 0
                                                : handCount >= 4
                                                    ? 10
                                                    : handCount >= 2
                                                        ? 7 : 4
                                        // 182-3: 손패 가득·게이지
                                        // 만충이면 이득이 없다.
                                        case .box:
                                            return handCount
                                                < Self.maxCards
                                                ? -3 : 0
                                        case .soulPool:
                                            return Int(Self
                                                .soulPoolPenalty(
                                                    playerState:
                                                        players[player],
                                                    unit: warpUnitState)
                                                .rounded())
                                        case .blessing:
                                            // 194-2: 부족 장수별.
                                            return handCount
                                                < Self.maxCards
                                                ? -min(6, max(3, (Self.maxCards - handCount) * 2))
                                                : 0
                                        case .ability:
                                            return Int(Self
                                                .abilityTilePenalty(
                                                    playerState:
                                                        players[player],
                                                    unit: warpUnitState)
                                                .rounded())
                                        case .clover:
                                            return Self
                                                .biasTilePenalty(
                                                    unit: warpUnitState,
                                                    clover: true,
                                                    armageddon: armageddonAffects(player: player))
                                        case .forward3, .forward4:
                                            return -3
                                        case .misfortune:
                                            return Self
                                                .biasTilePenalty(
                                                    unit: warpUnitState,
                                                    clover: false,
                                                    armageddon: armageddonAffects(player: player))
                                        case .arena: return 2
                                        // 143회차 2번: 속성 타일도
                                        // 평균에 넣는다.
                                        case .cup, .sword,
                                             .wand, .disk:
                                            let attr: ChessmanAttribute =
                                                kind == .cup ? .cup
                                                : kind == .sword
                                                    ? .sword
                                                : kind == .wand
                                                    ? .wand : .disk
                                            let ownChange = Self
                                                .attributeChangeValue(
                                                    unit: warpUnitState,
                                                    from: mapAttribute,
                                                    to: attr)
                                            var foeChange = 0
                                            for other in players.indices
                                            where other != player
                                                && !sameTeam(
                                                    other, player) {
                                                for foeUnit in players[other].units {
                                                    foeChange += Self
                                                        .attributeChangeValue(
                                                            unit: foeUnit,
                                                            from: mapAttribute,
                                                            to: attr)
                                                }
                                            }
                                            return -ownChange
                                                + foeChange
                                        default: return 0
                                        }
                                    }
                                    if !pool.isEmpty {
                                        // 143회차 2번: 정수
                                        // 나눗셈 절단 방지.
                                        let sum = pool.map(
                                            kindPenalty)
                                            .reduce(0, +)
                                        penalty += Int(
                                            (Double(sum)
                                                / Double(pool.count))
                                                .rounded())
                                    }
                                case .cup, .sword, .wand, .disk:
                                    let landingAttr:
                                        ChessmanAttribute =
                                        tile(at: landing) == .cup
                                        ? .cup
                                        : tile(at: landing) == .sword
                                            ? .sword
                                        : tile(at: landing) == .wand
                                            ? .wand : .disk
                                    // 139회차 3번: 상대 변화량도.
                                    var foeAttrChange = 0
                                    for other in players.indices
                                    where other != player
                                        && !sameTeam(other, player) {
                                        for foeUnit in players[other]
                                            .units {
                                            foeAttrChange += Self
                                                .attributeChangeValue(
                                                    unit: foeUnit,
                                                    from: mapAttribute,
                                                    to: landingAttr)
                                        }
                                    }
                                    penalty += -Self
                                        .attributeChangeValue(
                                            unit: warpUnitState,
                                            from: mapAttribute,
                                            to: landingAttr)
                                        + foeAttrChange
                                case .forward3, .forward4:
                                    // 198-2: 전진 연쇄 최종 칸의
                                    // 거리·위험까지 평가한다.
                                    let jump = tile(at: landing)
                                        == .forward3 ? 3 : 4
                                    var chainFrontier:
                                        [(NodeRef, Int)] =
                                        [(landing, 0)]
                                    var chainSeen: Set<String> = [
                                        "\(landing.route)-\(landing.index)-0"]
                                    var bestFinal = Int.max
                                    while !chainFrontier.isEmpty {
                                        let (cur, spent) =
                                            chainFrontier
                                                .removeFirst()
                                        if spent == jump {
                                            var risk = goalDistances[cur]
                                                ?? 10_000
                                            if tile(at: cur)
                                                == .jail {
                                                risk += 14
                                            }
                                            if bombs.contains(
                                                where: {
                                                    graph.sameCell(
                                                        $0.position,
                                                        cur)
                                                        && ($0.justInstalledBy != player
                                                            || ($0.justInstalledUnitID != nil
                                                                && $0.justInstalledUnitID != warpUnitState.id))
                                                }) {
                                                risk += 100
                                            }
                                            if let keeper = keepers
                                                .first(where: {
                                                    graph.sameCell(
                                                        $0.position,
                                                        cur)
                                                        && keeperIsHostile(
                                                            $0,
                                                            to: player)
                                                }) {
                                                risk += 4
                                                    + effectiveKeeperDefenseDice(keeper) * 2
                                            }
                                            bestFinal = min(
                                                bestFinal, risk)
                                            continue
                                        }
                                        for nxt in graph
                                            .successors(of: cur) {
                                            let nspent = spent
                                                + graph.stepCost(
                                                    from: cur,
                                                    to: nxt)
                                            guard nspent <= jump
                                            else { continue }
                                            let key = "\(nxt.route)-\(nxt.index)-\(nspent)"
                                            if chainSeen.insert(key)
                                                .inserted {
                                                chainFrontier.append(
                                                    (nxt, nspent))
                                            }
                                        }
                                    }
                                    if bestFinal != Int.max {
                                        penalty += bestFinal
                                            - remaining - 3
                                    } else {
                                        penalty -= 3
                                    }
                                default: break
                                }
                                if let keeper = keepers.first(
                                    where: {
                                        graph.sameCell(
                                            $0.position, landing)
                                            && keeperIsHostile(
                                                $0, to: player)
                                    }) {
                                    penalty += 4
                                        + effectiveKeeperDefenseDice(keeper) * 2
                                }
                                let warpUnitID: Int =
                                    players[player].units[unit].id
                                if bombs.contains(where: {
                                    graph.sameCell(
                                        $0.position, landing)
                                        && ($0.justInstalledBy
                                                != player
                                            || ($0
                                                .justInstalledUnitID
                                                != nil
                                                && $0
                                                .justInstalledUnitID
                                                != warpUnitID))
                                }) { penalty += 100 }
                                let warpUnit =
                                    players[player].units[unit]
                                penalty += opponentLandingPenalty(
                                    player: player, unit: warpUnit,
                                    at: landing)
                                // 합류 보너스는 거절 쌍·감옥
                                // 후보·합류 판단까지 본다
                                // (86회차).
                                if players[player].units.contains(
                                    where: { candidate in
                                        candidate.id != warpUnit.id
                                            && graph.sameCell(
                                                candidate.position,
                                                landing)
                                            && warpUnit.members.count
                                                + candidate.members
                                                    .count
                                                <= PartyRules
                                                    .maxPartySize
                                            && candidate.jailedTurns
                                                <= warpUnit.jailedTurns
                                            && !declinedJoins.contains(
                                                joinKey(
                                                    player: player,
                                                    activeID: warpUnit.id,
                                                    candidateID:
                                                        candidate.id))
                                            && computerShouldJoin(
                                                player: player,
                                                prompt: JoinPrompt(
                                                    player: player,
                                                    activeUnitID:
                                                        warpUnit.id,
                                                    candidateUnitID:
                                                        candidate.id,
                                                    activeNames: warpUnit
                                                        .members
                                                        .map(\.name),
                                                    candidateNames:
                                                        candidate.members
                                                            .map(\.name)))
                                    }) {
                                    penalty -= 4
                                }
                                let score: Int =
                                    remaining + penalty
                                if score < bestScore {
                                    bestScore = score
                                    bestStep = steps
                                }
                            }
                        }
                        // 현재 위치보다 나아지지 않으면
                        // 게이지를 소모하지 않는다(77회차).
                        // 모든 착지가 왕폭탄·감옥·강한
                        // 키퍼면 발동하지 않는다. 감옥
                        // 탈출 가치는 현재 점수에 더한다.
                        // 195-4: 감옥 잔여 턴만큼 현재
                        // 점수를 매겨 잔여 1턴 감옥을 다시
                        // 3턴으로 만들지 않는다.
                        let jailNow = players[player]
                            .units[unit].jailedTurns
                        let currentScore: Int = distance
                            + (jailNow >= 3 ? 14
                                : jailNow == 2 ? 10
                                : jailNow == 1 ? 5 : 0)
                        if bestScore >= currentScore {
                            continue
                        }
                        return .useAbility(
                            memberID: member.id, unit: unit,
                            parameter: bestStep)
                    }
                    return .useAbility(
                        memberID: member.id, unit: unit,
                        parameter: min(maxStep,
                                       max(1, teleportSteps)))
                case .moveA, .moveB, .moveC, .moveD:
                    if jailedWithFree || movementCardLikely(for: unit) { continue }
                    // 전부 감옥이어도 1턴 이동 버프는
                    // 탈출 판정 전에 소모하지 않는다
                    // (77회차). 탈출 실패 시 만료된다.
                    if players[player].units[unit]
                        .jailedTurns > 0,
                       (Self.abilityEffectSpec(ability)?.turns
                        ?? 2) <= 1 {
                        continue
                    }
                    // 이동 주사위 상한 4개에 이미 닿았으면
                    // 이동 A/B급은 늘지 않는다(44회차).
                    if ability == .moveA || ability == .moveB {
                        let unitState = players[player].units[unit]
                        let diceNow = unitState.moveDiceCount
                            + unitState.effectMagnitude(.moveDice)
                            + unitState.effectMagnitude(.goddessShoes)
                        if diceNow >= 4 { continue }
                    }
                    // 140회차 6번: 정확 착지 가치가 있는
                    // 칸(워프·축복·상자·어빌리티·4리프)이
                    // 현재 최소~최대 이동 안에 있는데 등급
                    // 보정으로 최소 이동이 그 칸을 넘어서면
                    // 이번 턴 발동을 보류한다.
                    do {
                        let unitState = players[player].units[unit]
                        let gradeDice = ability == .moveA ? 2
                            : ability == .moveB ? 1 : 0
                        let gradeFinal = ability == .moveC
                            || ability == .moveD ? 4 : 0
                        var diceNow = unitState.moveDiceCount
                            + unitState.effectMagnitude(.moveDice)
                            + unitState.effectMagnitude(
                                .goddessShoes)
                        diceNow = max(1, min(4, diceNow))
                        let finalNow = unitState
                            .effectMagnitude(.moveFinal)
                            + Self.attributeBonus(
                                member: unitState.members[0],
                                role: .disk,
                                mapAttribute: mapAttribute)
                        let minPerDie = unitState
                            .nextRollBias > 0
                            ? unitState.moveDiceSides / 2 : 1
                        let currentMin = max(1,
                            diceNow * minPerDie + finalNow)
                        let buffedMin = max(1,
                            min(4, diceNow + gradeDice)
                                * minPerDie
                                + finalNow + gradeFinal)
                        let currentMax = max(1,
                            diceNow * unitState.moveDiceSides
                                + finalNow)
                        if buffedMin > currentMin {
                            var visited: [NodeRef: Int] = [
                                unitState.position: 0]
                            var frontier: [(NodeRef, Int)] = [
                                (unitState.position, 0)]
                            var exactValueAhead = false
                            while !frontier.isEmpty {
                                let (ref, steps) =
                                    frontier.removeFirst()
                                if steps >= currentMin,
                                   steps < buffedMin,
                                   [.blessing, .box, .ability,
                                    .clover].contains(
                                        tile(at: ref))
                                    || (steps >= currentMin
                                        && steps < buffedMin
                                        && tile(at: ref).isWarp) {
                                    exactValueAhead = true
                                    break
                                }
                                guard steps < currentMax
                                else { continue }
                                for next in graph.successors(
                                    of: ref) {
                                    let nextSteps = steps
                                        + graph.stepCost(
                                            from: ref, to: next)
                                    if nextSteps <= currentMax,
                                       nextSteps
                                        < (visited[next]
                                            ?? Int.max) {
                                        visited[next] = nextSteps
                                        frontier.append(
                                            (next, nextSteps))
                                    }
                                }
                            }
                            if exactValueAhead { continue }
                        }
                    }
                    return .useAbility(memberID: member.id, unit: unit,
                                       parameter: 0)
                case .attackA, .attackB, .attackC, .defenseA, .defenseB,
                     .defenseC, .intellectA, .intellectB, .intellectC,
                     .teamIntellect, .destroy, .block, .gs,
                     .destroyBlock, .valkyrie, .reroll,
                     .opponentMinus,
                     .duckFeet, .change, .oddCurse, .evenCurse:
                    if jailedWithFree { continue }
                    let unitState = players[player].units[unit]
                    // 재굴림은 고정 주사위/평화 기간에는 놀므로
                    // 무장을 미룬다.
                    // 재굴림은 양쪽 고정이 지속 내내 유지될
                    // 때만 막힌다. 한쪽 고정만으로 무장을
                    // 미루지 않는다(84회차).
                    if ability == .reroll,
                       unitState.hasPeace
                        || (unitState.effects.contains {
                                $0.kind == .fixedAttack
                                    && $0.remainingTurns >= 2
                                    && ($0.magnitude == 0
                                        || $0.sourceMemberID
                                            == unitState.members[0]
                                                .id)
                            } && unitState.effects.contains {
                                $0.kind == .fixedDefense
                                    && $0.remainingTurns >= 2
                                    && ($0.magnitude == 0
                                        || $0.sourceMemberID
                                            == (unitState.members
                                                .count > 1
                                                ? unitState.members[1]
                                                    .id
                                                : unitState.members[0]
                                                    .id))
                            }) {
                        continue
                    }
                    // 주사위/지력 상한에 이미 닿은 등급
                    // 어빌리티는 게이지만 소모한다(44회차).
                    switch ability {
                    case .attackA, .attackB:
                        if effectiveAttackDice(
                            player: player, unit: unitState) >= 6 {
                            continue
                        }
                    case .defenseA, .defenseB:
                        if effectiveDefenseDice(
                            player: player, unit: unitState) >= 6 {
                            continue
                        }
                    case .intellectA, .intellectB, .intellectC:
                        // 지원 기여 상한 9. 팀 지력+/반지/
                        // 컵 속성으로 이미 9면 늘지 않는다.
                        let memberIndex = unitState.members
                            .firstIndex { $0.id == member.id }
                        let contribution: Int
                        // 임시 팀 지력 몫은 상한 계산에서
                        // 빼고 본다(84회차). canUseAbility와
                        // 같은 기준이다.
                        if unitState.members.count == 1 {
                            contribution = member.intellect
                                + unitState.effectMagnitude(
                                    .intellect,
                                    sourceMemberID: member.id)
                                + unitState.effectMagnitude(
                                    .teamIntellect)
                                + unitState.effectMagnitude(
                                    .wisdomRing,
                                    sourceMemberID: member.id)
                        } else if memberIndex == 1 {
                            // 방어 참가자는 방어 방향에서는
                            // 컵이 안 붙지만 공격 방향에서는
                            // 지원자라 컵이 붙는다. 낮은
                            // 쪽(컵 없는 방향) 기준으로
                            // 상한을 본다(78회차).
                            contribution = member.intellect
                                + unitState.effectMagnitude(
                                    .intellect,
                                    sourceMemberID: member.id)
                                + unitState.effectMagnitude(
                                    .teamIntellect)
                                + unitState.effectMagnitude(
                                    .wisdomRing,
                                    sourceMemberID: member.id)
                                + min(0, Self.attributeBonus(
                                    member: member, role: .cup,
                                    mapAttribute: mapAttribute))
                        } else {
                            contribution = member.intellect
                                + unitState.effectMagnitude(
                                    .intellect,
                                    sourceMemberID: member.id)
                                + unitState.effectMagnitude(
                                    .teamIntellect)
                                + unitState.effectMagnitude(
                                    .wisdomRing,
                                    sourceMemberID: member.id)
                                + Self.attributeBonus(
                                    member: member, role: .cup,
                                    mapAttribute: mapAttribute)
                        }
                        if contribution >= 9 { continue }
                    case .teamIntellect:
                        // 전원 지력이 반지 포함 상한 9면
                        // 게이지만 소모된다(58회차).
                        // 컵 보정 방향별로 본다. 한 방향에서
                        // 기여도가 9 미만이면 이득이다
                        // (102회차 1번).
                        let defenderIdx = unitState.members
                            .count > 1 ? 1 : 0
                        let allCapped: Bool =
                            [0, defenderIdx].allSatisfy {
                                participantIndex in
                                unitState.members.enumerated()
                                    .allSatisfy { index, member in
                                        let cup = unitState
                                            .members.count > 1
                                            && index
                                                != participantIndex
                                            ? Self.attributeBonus(
                                                member: member,
                                                role: .cup,
                                                mapAttribute:
                                                    mapAttribute)
                                            : 0
                                        return member.intellect
                                            + unitState
                                                .effectMagnitude(
                                                    .wisdomRing,
                                                    sourceMemberID:
                                                        member.id)
                                            + cup >= 9
                                    }
                            }
                        if allCapped { continue }
                    case .valkyrie:
                        // 주사위 상한 6이거나 Destroy/Block
                        // 고정 중이면 추가 주사위가 생기지
                        // 않는다(63회차). GS는 예외다.
                        let defenderID = unitState.members
                            .count > 1
                            ? unitState.members[1].id
                            : unitState.members[0].id
                        let attackGain: Bool =
                            effectiveAttackDice(
                                player: player, unit: unitState)
                                < 6
                            && !unitState.effects.contains {
                                $0.kind == .fixedAttack
                                    && $0.magnitude > 0
                                    && $0.sourceMemberID
                                        == unitState.members[0].id
                            }
                        let defenseGain: Bool =
                            effectiveDefenseDice(
                                player: player, unit: unitState)
                                < 6
                            && !unitState.effects.contains {
                                $0.kind == .fixedDefense
                                    && $0.magnitude > 0
                                    && $0.sourceMemberID
                                        == defenderID
                            }
                        if !attackGain, !defenseGain {
                            continue
                        }
                    default:
                        break
                    }
                    // 공격 전용/방어 전용 버프는 조우 방향이
                    // 맞아야 한다(45회차). 재굴림/상대 주사위-6/
                    // Destroy+Block은 참가 위치 쪽 방향만 본다.
                    let encounterKind: EncounterKind = {
                        switch ability {
                        case .attackA, .attackB, .attackC,
                             .destroy:
                            return .attack
                        case .defenseA, .defenseB, .defenseC,
                             .block:
                            return .defense
                        case .destroyBlock:
                            // 공/방 고정 동시 적용이라
                            // 142회차 8번: 솔로는 양방향,
                            // 파티는 참가 위치 방향만 고정
                            // 적용된다.
                            if unitState.members.count == 1 {
                                return .either
                            }
                            return unitState.members[0].id
                                == member.id
                                ? .attack : .defense
                        case .reroll, .opponentMinus:
                            if unitState.members.count == 1 {
                                return .either
                            }
                            return unitState.members[0].id
                                == member.id ? .attack : .defense
                        default:
                            return .either
                        }
                    }()
                    let turns = Self.abilityEffectSpec(ability)?.turns
                        ?? 2
                    // 전부 감옥이어도 1턴 버프는 탈출
                    // 판정 전에 소모하지 않는다(77회차).
                    if unitState.jailedTurns > 0, turns <= 1 {
                        continue
                    }
                    if !encounterLikely(unit: unit,
                                        distance: distance,
                                        turns: turns,
                                        kind: encounterKind) {
                        continue
                    }
                    // 지속 1턴 버프는 확정 승리 수준으로
                    // 약한 상대/키퍼만 앞에 있으면 아낀다
                    // (64회차).
                    if turns <= 1 {
                        // 약한 상대 판정은 고정 주사위·지원·
                        // 최종값·속성까지 기대값으로 본다
                        // (68회차).
                        func sideExpected(
                            owner: Int, unit: UnitState,
                            attacking: Bool,
                            opponentDice: Int = 2) -> Double {
                            let dice: Int = attacking
                                ? effectiveAttackDice(
                                    player: owner, unit: unit)
                                : effectiveDefenseDice(
                                    player: owner, unit: unit)
                            var total: Double
                            if let fixed = fixedDiceCount(
                                unit: unit, attacking: attacking,
                                current: dice, player: owner) {
                                total = Double(fixed) * 6.0
                                // 185-4: GS 고정은 발키리로
                                // 늘어난 주사위도 고정된다.
                                let fixedKind: TimedEffect.Kind =
                                    attacking ? .fixedAttack
                                    : .fixedDefense
                                if unit.hasEffect(.valkyrie),
                                   unit.effects.contains(where: {
                                       $0.kind == fixedKind
                                           && $0.magnitude == 0
                                   }) {
                                    let added = min(6, dice
                                        + Self.valkyrieExtraDice(
                                            opponentDice:
                                                opponentDice))
                                        - dice
                                    total += Double(max(0, added))
                                        * 6.0
                                }
                            } else {
                                let participant0: Chessman =
                                    attacking
                                    || unit.members.count == 1
                                    ? unit.members[0]
                                    : unit.members[1]
                                let modifier0 = Self.attributeBonus(
                                    member: participant0,
                                    role: attacking
                                        ? .sword : .wand,
                                    mapAttribute: mapAttribute)
                                    + unit.effectMagnitude(
                                        attacking ? .attackFinal
                                            : .defenseFinal)
                                var effectiveDice = dice
                                if unit.hasEffect(.valkyrie) {
                                    effectiveDice = min(6, dice
                                        + Self.valkyrieExtraDice(
                                            opponentDice:
                                                opponentDice))
                                }
                                total = Self.flooredMainExpectation(
                                    dice: effectiveDice,
                                    modifier: modifier0)
                                // 190-2: 재굴림 이득은 발키리
                                // 추가분 포함 주사위 수 기준.
                                if unit.effects.contains(
                                    where: {
                                        $0.kind == .reroll
                                            && $0.sourceMemberID
                                                == participant0.id
                                    }) {
                                    total += Self.rerollExpectedGain(
                                        dice: effectiveDice)
                                }
                            }
                            let participant: Chessman =
                                attacking
                                || unit.members.count == 1
                                ? unit.members[0]
                                : unit.members[1]
                            if fixedDiceCount(
                                unit: unit, attacking: attacking,
                                current: dice, player: owner) != nil {
                                total += Double(
                                    Self.attributeBonus(
                                        member: participant,
                                        role: attacking
                                            ? .sword : .wand,
                                        mapAttribute: mapAttribute))
                                total += Double(unit.effectMagnitude(
                                    attacking ? .attackFinal
                                        : .defenseFinal))
                                total = max(0, total)
                            }
                            total += Double(
                                unit.intellectSupport(
                                    attacking: attacking,
                                    mapAttribute: mapAttribute))
                            total += Double(unit.wisdomRingBonus(
                                attacking: attacking))
                            return total
                        }
                        // 171-5·177-5: 상대 위치로 공격/방어
                        // 방향을 정하고 양쪽 무장 효과를
                        // 반영한 최악 마진으로 약한 상대를 본다.
                        var worstMargin: Double? = nil
                        for other in players.indices
                        where other != player
                            && !sameTeam(other, player) {
                            for foe in players[other].units {
                                let foeDistance: Int =
                                    goalDistances[foe.position]
                                        ?? Int.max
                                let scenarios: [Bool] = {
                                    switch encounterKind {
                                    case .attack:
                                        return foeDistance <= distance
                                            ? [true] : []
                                    case .defense:
                                        return foeDistance >= distance
                                            ? [false] : []
                                    case .either:
                                        if foeDistance < distance {
                                            return [true]
                                        }
                                        if foeDistance > distance {
                                            return [false]
                                        }
                                        return [true, false]
                                    }
                                }()
                                if scenarios.isEmpty { continue }
                                let forcedFoe: Bool =
                                    unitState.hasEffect(
                                        .raiderAura)
                                    || foe.keeperAuraActive(
                                        graph: graph)
                                    || tile(at: foe.position)
                                        == .arena
                                let pathReachable: Bool = {
                                    switch encounterKind {
                                    case .attack:
                                        return canReachCell(
                                            from: unitState.position,
                                            target: foe.position,
                                            maxSteps: 16)
                                    case .defense:
                                        return canReachCell(
                                            from: foe.position,
                                            target: unitState.position,
                                            maxSteps: 16)
                                    case .either:
                                        return canReachCell(
                                                from: unitState
                                                    .position,
                                                target: foe.position,
                                                maxSteps: 16)
                                            || canReachCell(
                                                from: foe.position,
                                                target: unitState
                                                    .position,
                                                maxSteps: 16)
                                    }
                                }()
                                if pathReachable,
                                   abs(foeDistance - distance)
                                       <= 12,
                                   forcedFoe
                                       || (!foe.hasPeace
                                           && !unitState
                                               .hasPeace),
                                   !(foe.jailedTurns > 0
                                       && foeDistance
                                           > distance) {
                                    for ownAttacking in scenarios {
                                        let foeDice = ownAttacking
                                            ? effectiveDefenseDice(
                                                player: other,
                                                unit: foe)
                                            : effectiveAttackDice(
                                                player: other,
                                                unit: foe)
                                        let ownDice = ownAttacking
                                            ? effectiveAttackDice(
                                                player: player,
                                                unit: unitState)
                                            : effectiveDefenseDice(
                                                player: player,
                                                unit: unitState)
                                        let own = sideExpected(
                                            owner: player,
                                            unit: unitState,
                                            attacking: ownAttacking,
                                            opponentDice: foeDice)
                                        let foeTotal = sideExpected(
                                            owner: other, unit: foe,
                                            attacking: !ownAttacking,
                                            opponentDice: ownDice)
                                        let adjusted =
                                            adjustedBattleExpectation(
                                                own: own, foe: foeTotal,
                                                // 189-6: 차감 하한에
                                                // 지혜의반지 몫 포함.
                                                ownFloor: Double(
                                                    unitState
                                                        .intellectSupport(
                                                            attacking:
                                                                ownAttacking,
                                                            mapAttribute:
                                                                mapAttribute)
                                                        + unitState
                                                            .wisdomRingBonus(
                                                                attacking:
                                                                    ownAttacking)),
                                                foeFloor: Double(
                                                    foe.intellectSupport(
                                                        attacking:
                                                            !ownAttacking,
                                                        mapAttribute:
                                                            mapAttribute)
                                                        + foe
                                                            .wisdomRingBonus(
                                                                attacking:
                                                                    !ownAttacking)),
                                                ownArmed: unitState
                                                    .armedBattleEffects(
                                                        attacking:
                                                            ownAttacking),
                                                foeArmed: foe
                                                    .armedBattleEffects(
                                                        attacking:
                                                            !ownAttacking))
                                        let margin = adjusted.foe
                                            - adjusted.own
                                        worstMargin = max(
                                            worstMargin ?? margin,
                                            margin)
                                    }
                                }
                            }
                        }
                        let ownExpected: Double = sideExpected(
                            owner: player, unit: unitState,
                            attacking: encounterKind != .defense)
                        var foeExpected: Double = worstMargin
                            .map { ownExpected + $0 } ?? 0
                        // 139회차 4번: 방어 버프 판정에 앞쪽
                        // 키퍼 기대값을 섞지 않는다.
                        for keeper in keepers
                        where encounterKind != .defense
                            && keeperIsHostile(keeper, to: player) {
                            let keeperDistance: Int =
                                goalDistances[keeper.position]
                                    ?? Int.max
                            if keeperDistance < distance,
                               keeperDistance >= distance - 12,
                               canReachCell(
                                   from: unitState.position,
                                   target: keeper.position,
                                   maxSteps: 16) {
                                // 키퍼 완드 속성 보정 ±2도
                                // 넣는다(76회차).
                                var keeperTotal: Double =
                                    Double(
                                        effectiveKeeperDefenseDice(
                                            keeper)) * 3.5
                                if keeper.attribute == .wand {
                                    if mapAttribute == .wand {
                                        keeperTotal += 2
                                    }
                                    if mapAttribute == .disk {
                                        keeperTotal -= 2
                                    }
                                }
                                // 무장 체인지·오리발·저주·
                                // 상대 주사위-6가 키퍼전을
                                // 뒤집는 만큼 내 기대값에 더한다.
                                let keeperMargin = keeperTotal
                                    - armedKeeperBonus(
                                        unitState.armedBattleEffects(
                                            attacking: true))
                                foeExpected = max(
                                    foeExpected, keeperMargin)
                            }
                        }
                        if foeExpected > 0,
                           ownExpected >= foeExpected + 7 {
                            continue
                        }
                    }
                    return .useAbility(memberID: member.id, unit: unit,
                                       parameter: 0)
                case .teleport:
                    // 워프 포함 거리가 아니라 텔레포트
                    // 칸수로 보고, 영구 패널티 실제 손실
                    // (공/방 주사위가 하한 1보다 큰 쪽 수)에
                    // 따라 기준을 높인다(53회차). 감옥
                    // 탈출용으로는 쓴다.
                    let teleportUnit =
                        players[player].units[unit]
                    // 179-6: 발동 멤버 기준 임계값을 공유한다.
                    var threshold: Int = teleportThreshold(
                        unit: teleportUnit)
                    // 무작위 착지 분포(전방 1~15칸) 안
                    // 왕폭탄·키퍼·감옥 위험만큼 기준을
                    // 높인다(91회차).
                    var landingHazard = 0
                    for steps in 1...15 {
                        // 순간이동 거리(워프 제외)로 착지
                        // 후보를 찾는다(103회차 5번).
                        for keeper in keepers
                        where keeperIsHostile(keeper, to: player)
                            && (teleportDistances[
                                    keeper.position]
                                ?? Int.max)
                                == teleportSteps - steps {
                            // 191-7: 키퍼 방어 주사위 수와
                            // 자기 공격 강도로 위험을 잰다.
                            let keeperDice =
                                effectiveKeeperDefenseDice(keeper)
                            let keeperMod = keeper.attribute
                                == .wand
                                ? (mapAttribute == .wand ? 2
                                    : mapAttribute == .disk
                                        ? -2 : 0)
                                : 0
                            let keeperExpected = Self
                                .flooredMainExpectation(
                                    dice: keeperDice,
                                    modifier: keeperMod)
                            let ownExpected = battleSideExpectation(
                                player: player,
                                unit: teleportUnit,
                                attacking: true,
                                opponentDice: keeperDice).total
                            if keeperExpected > ownExpected + 7 {
                                landingHazard += 2
                            } else if keeperExpected
                                > ownExpected {
                                landingHazard += 1
                            }
                        }
                        if bombs.contains(where: {
                            (teleportDistances[$0.position]
                                ?? Int.max)
                                == teleportSteps - steps
                                && ($0.justInstalledBy != player
                                    || ($0.justInstalledUnitID
                                            != nil
                                        && $0.justInstalledUnitID
                                            != teleportUnit.id))
                        }) { landingHazard += 3 }
                        // 감옥 착지도 위험이다(101회차 6번).
                        for (routeIndex, route)
                            in graph.routes.enumerated() {
                            for (index, node)
                                in route.enumerated()
                            where node.tile == .jail {
                                let ref = NodeRef(
                                    route: routeIndex,
                                    index: index)
                                if (teleportDistances[ref]
                                    ?? Int.max)
                                    == teleportSteps - steps {
                                    landingHazard += 2
                                }
                            }
                        }
                    }
                    threshold += min(6, landingHazard)
                    // 감옥 잔여 1턴이면 한 턴 기다리면 끝나므로
                    // 임계값을 우회하지 않는다(95회차).
                    if teleportUnit.jailedTurns >= 2
                        || teleportSteps > threshold {
                        return .useAbility(memberID: member.id,
                                           unit: unit, parameter: 0)
                    }
                    continue
                case .keeper:
                    // 뒤에서 쫓아오는 상대가 이 칸을 지나갈
                    // 때만 오라가 의미 있다.
                    // 감옥 지연을 반영하고, 실제 경로가 이
                    // 칸을 지나는 상대만 쫓아오는 상대로 본다.
                    // 워프 지름길로 거리차가 커도 경로가 닿으면
                    // 포함한다(66·73회차).
                    let keeperUnit =
                        players[player].units[unit]
                    // 전부 감옥이면 잔여 턴이 오라 지속(3턴)
                    // 안에 탈출할 수 있을 때만 무장한다
                    // (87회차).
                    if !hasFreeUnit,
                       keeperUnit.jailedTurns >= 3 {
                        continue
                    }
                    let chaser = players.indices.contains { owner in
                        owner != player && !sameTeam(owner, player)
                            && players[owner].units.contains { foe in
                                // 고정 15칸이 아니라 상대 이동
                                // 구성으로 3턴 도달 범위를 본다
                                // (93회차). 강한 상대 통과 때는
                                // 오라를 켜지 않는다(92회차).
                                // 감옥 상대도 탈출 뒤 오라
                                // 지속 안에 닿을 수 있고, 단기
                                // 효과는 잔여 턴만큼만, 디스크·
                                // 편향도 반영한다
                                // (102회차 3번, 103회차 4번).
                                var foeReach = 0
                                for turn in 0..<3
                                // 122회차 3번: 첫 탈출 턴 포함.
                                where turn + 1 >= foe.jailedTurns {
                                    var foeDice =
                                        foe.moveDiceCount
                                    foeDice += foe.effects
                                        .filter {
                                            $0.kind == .moveDice
                                                && $0.remainingTurns
                                                    > turn
                                        }.map(\.magnitude)
                                        .max() ?? 0
                                    foeDice += foe.effects
                                        .filter {
                                            $0.kind
                                                == .goddessShoes
                                                && $0.remainingTurns
                                                    > turn
                                        }.map(\.magnitude)
                                        .max() ?? 0
                                    foeDice = max(
                                        1, min(4, foeDice))
                                    if armageddonAffects(
                                        player: owner),
                                       turn < (armageddonTurnsLeft
                                            ?? 0) {
                                        foeDice = max(
                                            1, (foeDice + 1) / 2)
                                    }
                                    let sides = turn
                                        == max(0, foe.jailedTurns - 1)
                                        && foe.nextRollBias < 0
                                        ? foe.moveDiceSides / 2
                                        : foe.moveDiceSides
                                    let final = (foe.effects
                                        .filter {
                                            $0.kind == .moveFinal
                                                && $0.remainingTurns
                                                    > turn
                                        }.map(\.magnitude)
                                        .max() ?? 0)
                                        + Self.attributeBonus(
                                            member: foe
                                                .members[0],
                                            role: .disk,
                                            mapAttribute:
                                                mapAttribute)
                                    foeReach += max(
                                        1, foeDice * sides
                                            + final)
                                }
                                // 171-7·177-7: 고정·발키리·
                                // 지원·최종값·속성·반지·
                                // 재굴림·무장 효과를 넣는다.
                                let ownSide = battleSideExpectation(
                                    player: player,
                                    unit: keeperUnit,
                                    attacking: false,
                                    opponentDice:
                                        effectiveAttackDice(
                                            player: owner,
                                            unit: foe))
                                let foeSide = battleSideExpectation(
                                    player: owner, unit: foe,
                                    attacking: true,
                                    opponentDice:
                                        effectiveDefenseDice(
                                            player: player,
                                            unit: keeperUnit))
                                let adjusted =
                                    adjustedBattleExpectation(
                                        own: ownSide.total,
                                        foe: foeSide.total,
                                        ownFloor: ownSide.floor,
                                        foeFloor: foeSide.floor,
                                        ownArmed: keeperUnit
                                            .armedBattleEffects(
                                                attacking: false),
                                        foeArmed: foe
                                            .armedBattleEffects(
                                                attacking: true))
                                return adjusted.foe
                                    <= adjusted.own + 7
                                    && canReachCell(
                                        from: foe.position,
                                        target: keeperUnit.position,
                                        maxSteps: max(1, foeReach))
                            }
                    }
                    // 발동 뒤 그 말을 굴릴 수밖에 없으면
                    // 오라 칸을 떠나 게이지만 소모된다
                    // (80회차). 솔로 말이거나 다른 말이
                    // 너무 멀어 이 말을 굴릴 수밖에 없으면
                    // 쓰지 않는다. 감옥 말은 머물므로 예외다.
                    // 머무름 판정은 실제 말 선택 점수처럼
                    // 거리·기대 이동·만료 효과를 함께 본다
                    // (96회차). 다른 자유 말이 이 말보다
                    // 점수가 나쁘지 않으면 그 말을 굴린다.
                    func stayScore(_ index: Int) -> Double {
                        let candidate =
                            players[player].units[index]
                        // 185-5: 실제 말 선택처럼 워프 거리
                        // 차이를 60% 되돌리고 Keeper 오라
                        // 칸 말에 +4를 더한다.
                        let warpDist = Double(
                            goalDistances[candidate.position]
                                ?? 10_000)
                        let plainDist = Double(
                            teleportDistances[candidate.position]
                                ?? 10_000)
                        let dist = (plainDist > warpDist
                            ? warpDist
                                + (plainDist - warpDist) * 0.6
                            : warpDist)
                            + (candidate.keeperAuraActive(
                                graph: graph) ? 4.0 : 0.0)
                        var dice = candidate.moveDiceCount
                            + candidate.effectMagnitude(.moveDice)
                            + candidate
                                .effectMagnitude(.goddessShoes)
                        dice = max(1, min(4, dice))
                        // 124회차 8번: 편향·최종값·디스크·
                        // 아마게돈까지 기대 이동에 넣는다.
                        if armageddonAffects(player: player) {
                            dice = max(1, (dice + 1) / 2)
                        }
                        var perDie = candidate.moveDiceSides == 6
                            ? 41.0 / 11.0 : 46.0 / 19.0
                        if candidate.nextRollBias > 0 {
                            perDie = candidate.moveDiceSides == 6
                                ? 5.0 : 3.5
                        } else if candidate.nextRollBias < 0 {
                            perDie = candidate.moveDiceSides == 6
                                ? 2.0 : 1.5
                        }
                        let expected = Double(dice) * perDie
                            + Double(candidate.effectMagnitude(
                                .moveFinal))
                            + Double(Self.attributeBonus(
                                member: candidate.members[0],
                                role: .disk,
                                mapAttribute: mapAttribute))
                        // 199-7: 만료 긴급도는 말 선택과
                        // 같은 종류만 센다.
                        let expiringKinds: [TimedEffect.Kind] = [
                            .attackDice, .attackFinal,
                            .intellect, .moveDice, .moveFinal,
                            .fixedAttack, .goddessShoes,
                            .raiderAura, .reroll,
                            .opponentMinus]
                        let expiring = Set(candidate.effects
                            .filter {
                                $0.remainingTurns <= 1
                                    && expiringKinds
                                        .contains($0.kind)
                            }.map(\.kind)).count
                        // 195-1: 확정 골 말 -50 보정.
                        let minPerDie: Double =
                            candidate.nextRollBias > 0
                            ? (candidate.moveDiceSides == 6
                                ? 4.0 : 3.0) : 1.0
                        let minSteps = max(
                            1.0, Double(dice) * minPerDie
                                + Double(candidate
                                    .effectMagnitude(.moveFinal)
                                    + Self.attributeBonus(
                                        member: candidate
                                            .members[0],
                                        role: .disk,
                                        mapAttribute:
                                            mapAttribute)))
                        let goalBonus: Double =
                            candidate.jailedTurns == 0
                            && plainDist <= minSteps
                            ? -50 : 0
                        return dist - expected + goalBonus
                            - Double(expiring) * 2.0
                            + (candidate.jailedTurns > 0
                                ? 80 : 0)
                    }
                    let mustRollThis: Bool =
                        keeperUnit.jailedTurns == 0
                        && !players[player].units.indices
                            .contains { other in
                                other != unit
                                    && players[player]
                                        .units[other]
                                        .jailedTurns == 0
                                    && stayScore(other)
                                        <= stayScore(unit) + 4
                            }
                    if chaser, !mustRollThis {
                        return .useAbility(memberID: member.id,
                                           unit: unit, parameter: 0)
                    }
                    continue
                case .raider:
                    // 지속 2턴 안에 실제로 닿을 상대가 앞에
                    // 있을 때만 쓴다. 상대도 전진하므로
                    // 간격 상한은 내 2턴 최대 이동-1이다.
                    // 골이 가까우면 확정 골인을 강제 전투로
                    // 바꾸지 않는다(52·56회차).
                    let raiderUnit =
                        players[player].units[unit]
                    var raiderDice: Int =
                        raiderUnit.moveDiceCount
                        + raiderUnit.effectMagnitude(.moveDice)
                        + raiderUnit.effectMagnitude(
                            .goddessShoes)
                    raiderDice = max(1, min(4, raiderDice))
                    if armageddonAffects(player: player) {
                        raiderDice = max(1, (raiderDice + 1) / 2)
                    }
                    // 이동 최종값·디스크 보정까지 도달 범위에
                    // 넣는다(68회차).
                    let raiderFinal: Int =
                        raiderUnit.effectMagnitude(.moveFinal)
                        + Self.attributeBonus(
                            member: raiderUnit.members[0],
                            role: .disk,
                            mapAttribute: mapAttribute)
                    // 불운이면 첫 이동 최대 눈이 절반이다
                    // (80회차).
                    let raiderFirstSides: Int =
                        raiderUnit.nextRollBias < 0
                        ? raiderUnit.moveDiceSides / 2
                        : raiderUnit.moveDiceSides
                    // 잔여 1턴 이동 효과를 2턴 모두에
                    // 적용하지 않는다(93회차). 턴별 주사위/
                    // 최종값을 따로 계산한다.
                    func raiderTurnReach(turn: Int) -> Int {
                        var dice = raiderUnit.moveDiceCount
                        dice += raiderUnit.effects.filter {
                            $0.kind == .moveDice
                                && $0.remainingTurns > turn
                        }.map(\.magnitude).max() ?? 0
                        dice += raiderUnit.effects.filter {
                            $0.kind == .goddessShoes
                                && $0.remainingTurns > turn
                        }.map(\.magnitude).max() ?? 0
                        dice = max(1, min(4, dice))
                        // 144회차 5번
                        if armageddonAffects(player: player),
                           turn < (armageddonTurnsLeft ?? 0) {
                            dice = max(1, (dice + 1) / 2)
                        }
                        let sides = turn == 0
                            ? raiderFirstSides
                            : raiderUnit.moveDiceSides
                        let finalBonus = (raiderUnit.effects
                            .filter {
                                $0.kind == .moveFinal
                                    && $0.remainingTurns > turn
                            }.map(\.magnitude).max() ?? 0)
                            + Self.attributeBonus(
                                member: raiderUnit.members[0],
                                role: .disk,
                                mapAttribute: mapAttribute)
                        return dice * sides + finalBonus
                    }
                    _ = raiderDice
                    _ = raiderFinal
                    let raiderReach: Int = max(
                        1, raiderTurnReach(turn: 0)
                            + raiderTurnReach(turn: 1) - 1)
                    let targetAhead = distance > 8
                        && players.indices.contains { owner in
                        owner != player && !sameTeam(owner, player)
                            && players[owner].units.contains { foe in
                                let other = goalDistances[
                                    foe.position] ?? Int.max
                                // 상대 도주 이동(기대값
                                // 1턴분)을 빼고 본다
                                // (82회차). 빠른 상대에게
                                // 닿지 않는데 소모하지 않는다.
                                var foeDice: Int =
                                    foe.moveDiceCount
                                    + foe.effectMagnitude(
                                        .moveDice)
                                    + foe.effectMagnitude(
                                        .goddessShoes)
                                foeDice = max(
                                    1, min(4, foeDice))
                                if armageddonAffects(
                                    player: owner) {
                                    foeDice = max(
                                        1, (foeDice + 1) / 2)
                                }
                                // 도주량에 아마게돈 반감·디스크
                                // 보정·편향을 반영한다(86회차).
                                // 4면체 편향 기대값은 주사위당
                                // 3.5/1.5다(109회차 2번).
                                let fleePerDie: Double =
                                    foe.nextRollBias < 0
                                    ? (foe.moveDiceSides == 6
                                        ? 2.0 : 1.5)
                                    : foe.nextRollBias > 0
                                    ? (foe.moveDiceSides == 6
                                        ? 5.0 : 3.5)
                                    : (foe.moveDiceSides == 6
                                        ? 4.0 : 3.0)
                                // 124회차 6번: 감옥 상대도 탈출
                                // 확률만큼 도주량을 센다.
                                let jailFleeFactor: Double =
                                    foe.jailedTurns == 0 ? 1.0
                                    : foe.jailedTurns == 1 ? 0.4
                                    : foe.jailedTurns == 2 ? 0.15
                                    : 0.05
                                let foeFlee: Int =
                                    Int((Double(foeDice)
                                            * fleePerDie)
                                        .rounded())
                                        + foe.effectMagnitude(
                                            .moveFinal)
                                        + Self.attributeBonus(
                                            member: foe.members[0],
                                            role: .disk,
                                            mapAttribute:
                                                mapAttribute)
                                let foeFleeAdjusted: Int = Int(
                                    (Double(foeFlee)
                                        * jailFleeFactor).rounded())
                                // 같은 칸 상대도 Raider 대상이고
                                // (93회차), 실제 경로로 닿는
                                // 상대만 본다(86회차). 강한
                                // 상대는 강제 전투로 바꾸지
                                // 않는다(92회차).
                                // 177-6: 무장 체인지·오리발·
                                // 자폭·저주·상대 주사위-6 반영.
                                let ownSide = battleSideExpectation(
                                    player: player,
                                    unit: raiderUnit,
                                    attacking: true,
                                    opponentDice:
                                        effectiveDefenseDice(
                                            player: owner,
                                            unit: foe))
                                let foeSide = battleSideExpectation(
                                    player: owner, unit: foe,
                                    attacking: false,
                                    opponentDice:
                                        effectiveAttackDice(
                                            player: player,
                                            unit: raiderUnit))
                                let adjusted =
                                    adjustedBattleExpectation(
                                        own: ownSide.total,
                                        foe: foeSide.total,
                                        ownFloor: ownSide.floor,
                                        foeFloor: foeSide.floor,
                                        ownArmed: raiderUnit
                                            .armedBattleEffects(
                                                attacking: true),
                                        foeArmed: foe
                                            .armedBattleEffects(
                                                attacking: false))
                                return adjusted.own + 7
                                    >= adjusted.foe
                                    && (graph.sameCell(
                                            foe.position,
                                            raiderUnit.position)
                                        || (other < distance
                                            && canReachCell(
                                                from: raiderUnit
                                                    .position,
                                                target: foe.position,
                                                maxSteps: max(
                                                    1, raiderReach
                                                        - foeFleeAdjusted))))
                            }
                    }
                    // 전부 감옥이면 탈출 전에 만료되지
                    // 않을 때만 무장한다(87회차).
                    if targetAhead,
                       hasFreeUnit
                        || raiderUnit.jailedTurns < 2 {
                        return .useAbility(memberID: member.id,
                                           unit: unit, parameter: 0)
                    }
                    continue
                case .peace:
                    // 강제 전투 상대만 가까이 있으면 Peace로
                    // 피할 수 없어 소모하지 않는다(63회차).
                    let peaceUnit =
                        players[player].units[unit]
                    let opponentNear = players.indices.contains { owner in
                        owner != player && !sameTeam(owner, player)
                            && players[owner].units.contains { foe in
                                let foeDistance =
                                    goalDistances[foe.position]
                                    ?? Int.max
                                // 상대 Peace 잔여가 길면 겹치는
                                // 기간만 소모되고, 뒤에서 갇힌
                                // 상대는 간격만 벌어진다
                                // (66·68회차).
                                let foePeaceRemaining: Int =
                                    foe.effects
                                    .filter { $0.kind == .peace }
                                    .map(\.remainingTurns)
                                    .max() ?? 0
                                // 목표 거리 차이만이 아니라
                                // 실제 경로로 닿는 상대만
                                // 본다(82회차). 다른 분기
                                // 상대 때문에 발동하지 않는다.
                                let reachable: Bool =
                                    canReachCell(
                                        from: foe.position,
                                        target: peaceUnit.position,
                                        maxSteps: 12)
                                    || canReachCell(
                                        from: peaceUnit.position,
                                        target: foe.position,
                                        maxSteps: 12)
                                // 도달 가능 12칸을 확인했으면
                                // 거리 차이 8칸에서 자르지
                                // 않는다(89회차). Raider 잔여가
                                // Peace 지속보다 짧으면 뒤 기간
                                // 회피가 살아 있다(94회차).
                                let raiderRemaining: Int =
                                    peaceUnit.effects.filter {
                                        $0.kind == .raiderAura
                                    }.map(\.remainingTurns)
                                    .max() ?? 0
                                // 훨씬 약한 상대에게는 회피를
                                // 쓰지 않는다(95회차).
                                // 지원·최종값·속성·고정·반지까지
                                // 강도에 넣는다(99회차 4번).
                                // 143회차 1번: 전투 방향별
                                // 강도만 비교한다.
                                let foeBehind = foeDistance
                                    > distance
                                // 173-3·177-2: 발키리·재굴림·
                                // 상대 주사위-6·체인지·오리발·
                                // 저주·자폭까지 반영한다.
                                let ownSide = battleSideExpectation(
                                    player: player, unit: peaceUnit,
                                    attacking: !foeBehind,
                                    opponentDice: foeBehind
                                        ? effectiveAttackDice(
                                            player: owner, unit: foe)
                                        : effectiveDefenseDice(
                                            player: owner, unit: foe))
                                let foeSide = battleSideExpectation(
                                    player: owner, unit: foe,
                                    attacking: foeBehind,
                                    opponentDice: foeBehind
                                        ? effectiveDefenseDice(
                                            player: player,
                                            unit: peaceUnit)
                                        : effectiveAttackDice(
                                            player: player,
                                            unit: peaceUnit))
                                let adjusted =
                                    adjustedBattleExpectation(
                                        own: ownSide.total,
                                        foe: foeSide.total,
                                        ownFloor: ownSide.floor,
                                        foeFloor: foeSide.floor,
                                        ownArmed: peaceUnit
                                            .armedBattleEffects(
                                                attacking: !foeBehind),
                                        foeArmed: foe
                                            .armedBattleEffects(
                                                attacking: foeBehind))
                                let ownStrength = adjusted.own
                                let foeStrength = adjusted.foe
                                return reachable
                                    && abs(foeDistance - distance)
                                        <= 12
                                    // 198-4: 잔여 2턴이어도
                                    // 겹침 뒤 1턴 보호가 남는다.
                                    && foePeaceRemaining <= 2
                                    && !(foeDistance > distance
                                        && foe.jailedTurns > 0)
                                    // Peace 강도 비교 보정
                                    // (99회차 2번, 102회차 2번).
                                    && raiderRemaining < 3
                                    && ownStrength < foeStrength + 4 // 140회차 7번
                                    // 132회차 3번: 잔여가 Peace
                                    // 지속보다 짧으면 후반 회피가 산다.
                                    && !(foe.effects.contains {
                                        $0.kind == .keeperAura
                                            && $0.remainingTurns >= 3
                                    } && foe.keeperAuraActive(
                                        graph: graph))
                                    && !(foe.effects.contains {
                                        $0.kind == .raiderAura
                                            && $0.remainingTurns >= 3
                                    })
                                    // 195-2: 아레나는 같은 칸
                                    // 강제 전투일 때만 제외한다.
                                    && !(graph.sameCell(
                                            foe.position,
                                            peaceUnit.position)
                                        && (tile(at: foe.position)
                                                == .arena
                                            || tile(at: peaceUnit
                                                .position)
                                                == .arena))
                                    // 175-4: 자기 Keeper 오라
                                    // 강제 전투는 Peace로 못 피한다.
                                    && !peaceUnit.keeperAuraActive(
                                        graph: graph)
                            }
                    }
                    if opponentNear,
                       hasFreeUnit
                        || peaceUnit.jailedTurns < 3 {
                        return .useAbility(memberID: member.id,
                                           unit: unit, parameter: 0)
                    }
                    continue
                case .gaugeMinus50, .armageddon:
                    // 전역 어빌리티는 위 선행 패스에서 이미
                    // 판단했다(49·50회차). 여기서 다시
                    // 국소 버프 뒤에 발동하지 않는다.
                    continue
                case .selfDestruct:
                    // 지속 1턴 안에 실제로 닿을 수 있는
                    // 상대/키퍼가 앞에 있을 때만 무장한다.
                    // 도달 칸수는 이동 주사위 최대치, 골이
                    // 가까우면 귀환 손해가 커서 무장하지
                    // 않고, Peace 상대는 전투가 없어 제외한다
                    // (54·64회차).
                    let destructUnit =
                        players[player].units[unit]
                    var destructDice: Int =
                        destructUnit.moveDiceCount
                        + destructUnit.effectMagnitude(.moveDice)
                        + destructUnit.effectMagnitude(
                            .goddessShoes)
                    destructDice = max(1, min(4, destructDice))
                    if armageddonAffects(player: player) {
                        destructDice =
                            max(1, (destructDice + 1) / 2)
                    }
                    // 아마게돈 반감·디스크 보정까지 도달
                    // 범위에 넣는다(70회차).
                    // 불운이면 최대 눈이 절반이다(80회차).
                    let destructSides: Int =
                        destructUnit.nextRollBias < 0
                        ? destructUnit.moveDiceSides / 2
                        : destructUnit.moveDiceSides
                    let destructReach: Int =
                        destructDice * destructSides
                        + destructUnit.effectMagnitude(.moveFinal)
                        + Self.attributeBonus(
                            member: destructUnit.members[0],
                            role: .disk,
                            mapAttribute: mapAttribute)
                    // 최소 이동 칸수에 디스크 보정을 넣는다
                    // (98회차 3번). 최소 이동 칸수보다 가까운 일반 상대는
                    // 지나쳐 착지 전투가 없다(86회차).
                    let destructMin: Int = {
                        var dice = destructUnit.moveDiceCount
                            + destructUnit
                                .effectMagnitude(.moveDice)
                            + destructUnit
                                .effectMagnitude(.goddessShoes)
                        dice = max(1, min(4, dice))
                        if armageddonAffects(player: player) {
                            dice = max(1, (dice + 1) / 2)
                        }
                        let minPerDie = destructUnit
                            .nextRollBias > 0
                            ? (destructUnit.moveDiceSides == 6
                                ? 4 : 3) : 1
                        return max(1, dice * minPerDie
                            + destructUnit
                                .effectMagnitude(.moveFinal)
                            + Self.attributeBonus(
                                member: destructUnit.members[0],
                                role: .disk,
                                mapAttribute: mapAttribute))
                    }()
                    // 125회차 6번: 같은 칸 상대·키퍼는
                    // 거리 12 게이트에 막히지 않는다.
                    let opponentAhead = (players.indices.contains {
                        $0 != player && !sameTeam($0, player)
                            && players[$0].units.contains {
                                let other = goalDistances[$0.position]
                                    ?? Int.max
                                // 자기 Peace 중에는 강제 전투
                                // 상대와만 전투가 있어 1턴 자폭이
                                // 만료될 수 있다(66회차).
                                let forcedBattle: Bool =
                                    tile(at: $0.position) == .arena
                                    || $0.keeperAuraActive(
                                        graph: graph)
                                    || destructUnit.hasEffect(
                                        .raiderAura)
                                // 같은 칸 상대·실제 경로·거리
                                // 차이를 본다(93·94·95회차).
                                // 자기 거리가 상대보다 멀지
                                // 않으면 후퇴로 끝날 패배를
                                // 양쪽 귀환으로 바꾸지 않는다.
                                // 122회차 4번: 최소·최대 이동과
                                // 비교할 간격은 실제 경로 거리다.
                                let gap = pathDistance(
                                    from: destructUnit.position,
                                    target: $0.position,
                                    maxSteps: destructReach) ?? -1
                                // 같은 칸 상대는 거리 조건에
                                // 막히지 않고, 강제 전투 상대는
                                // 최소 이동보다 가까워도 통과
                                // 중 걸린다(99회차 2번,
                                // 105회차 6번).
                                let sameCell = graph.sameCell(
                                    $0.position,
                                    destructUnit.position)
                                // 180-2: 같은 칸 일반 상대는
                                // 전투 없이 출발하므로 강제
                                // 전투·워프 칸일 때만 대상이다.
                                let reachable = (sameCell
                                        && (forcedBattle
                                            || tile(at: $0.position)
                                                .isWarp))
                                    || ((forcedBattle
                                            || gap >= destructMin)
                                        && gap <= destructReach
                                        && canReachCell(
                                            from: destructUnit
                                                .position,
                                            target: $0.position,
                                            maxSteps:
                                                destructReach))
                                return (distance > 12 || sameCell)
                                    && (sameCell
                                        ? distance >= other
                                        : distance >= other + 4)
                                    && reachable
                                    && (forcedBattle
                                        || (!$0.hasPeace
                                            && !destructUnit
                                                .hasPeace))
                            }
                    } || keepers.contains {
                        // 같은 칸 키퍼는 출발 조우에서
                        // 자폭 가능하다(93회차).
                        keeperIsHostile($0, to: player)
                            && (distance > 12
                                || graph.sameCell(
                                    $0.position,
                                    destructUnit.position))
                            && (graph.sameCell(
                                    $0.position,
                                    destructUnit.position)
                                || canReachCell(
                                    from: destructUnit.position,
                                    target: $0.position,
                                    maxSteps: destructReach))
                    })
                    // 1턴 자폭은 감옥 탈출 판정 전에
                    // 소모하지 않는다(77회차).
                    if opponentAhead,
                       destructUnit.jailedTurns == 0 {
                        return .useAbility(
                            memberID: member.id, unit: unit,
                            parameter: 0)
                    }
                    continue
                case .curseTile, .keeperC:
                    // 뒤에서 쫓아오는 상대가 있을 때만 길목에 쓴다.
                    // 신의저주는 아군이 상대보다 먼저 밟을
                    // 칸이면 깔지 않는다(47회차). 소환 키퍼는
                    // 소유자·같은 팀에게 적대적이지 않아
                    // 아군 검사가 필요 없다.
                    // 영구 설치물은 15칸 상한 없이 뒤 상대가
                    // 있으면 설치한다. 감옥 지연과 같은 거리
                    // 일 때 턴 순서를 반영한다(53·58·63회차).
                    func behindInfo(
                        owners: [Int], excludeUnit: Bool
                    ) -> (distance: Int, owner: Int,
                          unit: UnitState)? {
                        var best: (distance: Int, owner: Int,
                                   unit: UnitState)?
                        for owner in owners {
                            for (unitIndex, candidate)
                                in players[owner].units.enumerated()
                            where !(excludeUnit
                                && owner == player
                                && unitIndex == unit) {
                                guard let effective =
                                    installArrivalScore(
                                        owner: owner,
                                        candidate: candidate,
                                        spotDistance: distance,
                                        spot: players[player]
                                            .units[unit].position)
                                else { continue }
                                if best == nil
                                    || effective < best!.distance {
                                    best = (effective, owner,
                                            candidate)
                                }
                            }
                        }
                        return best
                    }
                    let opponentBehind = behindInfo(
                        owners: players.indices.filter {
                            $0 != player && !sameTeam($0, player)
                        }, excludeUnit: false)
                    let allyBehind = behindInfo(
                        owners: players.indices.filter {
                            sameTeam($0, player) || $0 == player
                        }, excludeUnit: true)
                    let allyFirst: Bool = {
                        guard ability == .curseTile,
                              let allyBehind,
                              let opponentBehind else {
                            return false
                        }
                        if allyBehind.distance
                            != opponentBehind.distance {
                            return allyBehind.distance
                                < opponentBehind.distance
                        }
                        let count: Int = players.count
                        let allyTurn: Int =
                            allyBehind.owner == player
                            ? count
                            : (allyBehind.owner - player + count)
                                % count
                        let opponentTurn: Int =
                            (opponentBehind.owner - player + count)
                                % count
                        return allyTurn <= opponentTurn
                    }()
                    // 저주는 감옥·DOA·축복 등 가치 있는
                    // 현재 타일을 덮지 않는다(64회차).
                    // 속성·랜덤 타일도 가치 목록에 넣는다
                    // (90회차).
                    let curseTileValuable: Bool =
                        ability == .curseTile
                        && [.jail, .doa, .blessing, .box,
                            .soulPool, .ability, .clover,
                            .forward3, .forward4, .arena,
                            .cup, .sword, .wand, .disk,
                            .randomOnce, .randomEvery]
                            .contains(tile(
                                at: players[player]
                                    .units[unit].position))
                    // 손패 0장 상대에게는 저주 이득이 없고,
                    // 아군 후행 도착도 본다(92회차).
                    let curseUseful: Bool = {
                        guard ability == .curseTile else {
                            return true
                        }
                        // 123회차 5번: 먼저 도착할 상대가
                        // 손패 0장이면 타일만 소모된다.
                        guard opponentBehind != nil
                        else { return false }
                        // 173-5: 영구 설치물이라 뒤이어 오는
                        // 손패 있는 상대까지 본다.
                        // 182-2·188-6: 설치 칸을 실제 경로로
                        // 지나는 손패 상대만 센다.
                        return players.indices.contains { owner in
                            owner != player
                                && !sameTeam(owner, player)
                                && !players[owner].cards.isEmpty
                                && players[owner].units.contains {
                                    (goalDistances[$0.position]
                                        ?? Int.max) > distance
                                        && canReachCell(
                                            from: $0.position,
                                            target: players[player]
                                                .units[unit].position,
                                            maxSteps: 200)
                                }
                        }
                    }()
                    // 키퍼 C는 먼저 도착할 상대 공격이
                    // 방어 1~2를 압도하면 아낀다(95회차).
                    // 125회차 7번: 재굴림 기대값 포함.
                    let keeperCUseful: Bool = {
                        guard ability == .keeperC,
                              let first = opponentBehind else {
                            return ability != .keeperC
                        }
                        // 먼저 도착할 상대의 전체 공격
                        // 기대값으로 본다(99회차 3번,
                        // 105회차 5번).
                        let foe = first.unit
                        let dice = effectiveAttackDice(
                            player: first.owner, unit: foe)
                        var total: Double
                        if let fixed = fixedDiceCount(
                            unit: foe, attacking: true,
                            current: dice, player: first.owner) {
                            total = Double(fixed) * 6.0
                            // 185-4: GS+발키리 추가분도 고정.
                            if foe.hasEffect(.valkyrie),
                               foe.effects.contains(where: {
                                   $0.kind == .fixedAttack
                                       && $0.magnitude == 0
                               }) {
                                let added = min(6, dice
                                    + Self.valkyrieExtraDice(
                                        opponentDice: 2)) - dice
                                total += Double(max(0, added))
                                    * 6.0
                            }
                        } else {
                            // 190-7: 발키리 추가분 총 6개 상한.
                            // 194-6: 재굴림은 추가분 포함 기준.
                            var effectiveDice = dice
                            if foe.hasEffect(.valkyrie) {
                                effectiveDice = min(6, dice
                                    + Self.valkyrieExtraDice(
                                        opponentDice: 2))
                            }
                            let modifier = Self.attributeBonus(
                                member: foe.members[0],
                                role: .sword,
                                mapAttribute: mapAttribute)
                                + foe.effectMagnitude(
                                    .attackFinal)
                            total = Self.flooredMainExpectation(
                                dice: effectiveDice,
                                modifier: modifier)
                            if foe.armedBattleEffects(
                                attacking: true).reroll {
                                total += Self.rerollExpectedGain(
                                    dice: effectiveDice)
                            }
                        }
                        if fixedDiceCount(
                            unit: foe, attacking: true,
                            current: dice, player: first.owner)
                            != nil {
                            total += Double(Self.attributeBonus(
                                member: foe.members[0],
                                role: .sword,
                                mapAttribute: mapAttribute))
                            total += Double(foe.effectMagnitude(
                                .attackFinal))
                            total = max(0, total)
                        }
                        total += Double(foe.intellectSupport(
                            attacking: true,
                            mapAttribute: mapAttribute))
                        total += Double(foe.wisdomRingBonus(
                            attacking: true))
                        // 173-4·177-3: 무장 상대 주사위-6·
                        // 체인지·오리발·저주가 키퍼를 넘긴다.
                        total += armedKeeperBonus(
                            foe.armedBattleEffects(
                                attacking: true))
                        // 187-3: 키퍼 C 평균 방어 1.5개 기준.
                        return total <= 1.5 * 3.5 + 7
                    }()
                    if opponentBehind != nil, !allyFirst,
                       !curseTileValuable, curseUseful,
                       keeperCUseful {
                        return .useAbility(
                            memberID: member.id, unit: unit,
                            parameter: 0)
                    }
                    continue
                case .ggg:
                    continue
                }
            }
        }
        }
        return nil
    }

    private func computerCardAction(player: Int) -> GameAction? {
        guard !players[player].cardUsedThisTurn else { return nil }
        // 견제 판단은 역할 위치로 발동 가능한 상대 멤버만
        // 본다(44회차).
        func distance(of unit: Int) -> Int {
            goalDistances[players[player].units[unit].position]
                ?? Int.max
        }
        func teleportSteps(of unit: Int) -> Int {
            teleportDistances[players[player].units[unit].position]
                ?? Int.max
        }
        // 역할 위치가 막혀 발동할 수 없는 멤버인지.
        func gaugeFillUsable(member: Chessman, unit: Int) -> Bool {
            let unitState = players[player].units[unit]
            let members = unitState.members
            guard let index = members.firstIndex(
                where: { $0.id == member.id }) else { return false }
            // 이미 무장·고정·등급 효과가 걸려 재발동이 막힌
            // 멤버를 만충 가치로 세지 않는다. 잔여가 사양보다
            // 짧으면 재발동이 가능하므로 effectWouldApply로
            // 본다(68·73·74회차).
            if let ability = member.ability,
               let spec = Self.abilityEffectSpec(ability),
               ability != .keeper,
               !effectWouldApply(
                   unit: unitState, kind: spec.kind,
                   turns: spec.turns, magnitude: spec.magnitude,
                   sourceMemberID: member.id) {
                return false
            }
            // 감옥 말 1턴 등급은 발동이 보류돼 만충
            // 가치가 없다(99회차 5번).
            if unitState.jailedTurns > 0,
               let ability = member.ability,
               let spec = Self.abilityEffectSpec(ability),
               spec.turns <= 1,
               // 131회차 2번·200-1: 감옥 말 자폭도 즉시 발동 가치 없음.
               [.attackA, .defenseA, .intellectA, .moveD,
                .selfDestruct]
                .contains(ability) {
                return false
            }
            switch member.ability {
            case .attackA, .attackB:
                // 아마게돈 반감에서 이득이 없으면 만충 가치가
                // 없다(70회차).
                let base: Int = unitState.attackDiceCount
                    + unitState.effectMagnitude(.attackDice)
                return index == 0
                    && diceCountGain(
                        player: player, base: base, cap: 6,
                        added: max(
                            0, (member.ability == .attackA
                                ? 2 : 1)
                                - unitState.effectMagnitude(
                                    .attackDice)))
            case .attackC:
                return index == 0
            case .destroy:
                return index == 0
                    && encounterWithin(player: player,
                                       unit: unitState,
                                       steps: 12)
            case .defenseA, .defenseB:
                let base: Int = unitState.defenseDiceCount
                    + unitState.effectMagnitude(.defenseDice)
                return (members.count == 1 || index == 1)
                    && diceCountGain(
                        player: player, base: base, cap: 6,
                        added: max(
                            0, (member.ability == .defenseA
                                ? 2 : 1)
                                - unitState.effectMagnitude(
                                    .defenseDice)))
            case .defenseC:
                return members.count == 1 || index == 1
            case .block:
                return (members.count == 1 || index == 1)
                    && encounterWithin(player: player,
                                       unit: unitState,
                                       steps: 12)
            case .intellectA, .intellectB, .intellectC:
                // 방향별 컵 보정(78회차).
                let defenderIndex: Int =
                    members.count > 1 ? 1 : 0
                return (members.count == 1 || index != 0)
                    && [0, defenderIndex].contains {
                        participantIndex in
                        let cupBonus: Int = members.count > 1
                            && index != participantIndex
                            ? Self.attributeBonus(
                                member: member, role: .cup,
                                mapAttribute: mapAttribute)
                            : 0
                        return member.intellect
                            + unitState.effectMagnitude(
                                .wisdomRing,
                                sourceMemberID: member.id)
                            + unitState.effectMagnitude(
                                .intellect,
                                sourceMemberID: member.id)
                            + unitState.effectMagnitude(
                                .teamIntellect)
                            + cupBonus < 9
                    }
            case .destroyBlock:
                // 191-1: 참가 위치 쪽 고정만 이득.
                // 189-3: GS가 덮은 쪽(잔여 2턴·주사위
                // 4개 이상·발키리 없음)은 이득이 아니다.
                let gsAttack = unitState.effects.contains {
                    $0.kind == .fixedAttack
                        && $0.magnitude == 0
                        && $0.remainingTurns >= 2
                } && effectiveAttackDice(
                    player: player, unit: unitState) >= 4
                    && !unitState.hasEffect(.valkyrie)
                let gsDefense = unitState.effects.contains {
                    $0.kind == .fixedDefense
                        && $0.magnitude == 0
                        && $0.remainingTurns >= 2
                } && effectiveDefenseDice(
                    player: player, unit: unitState) >= 4
                    && !unitState.hasEffect(.valkyrie)
                let attackApplies = index == 0 && !gsAttack
                    && effectWouldApply(
                        unit: unitState, kind: .fixedAttack,
                        turns: 2, magnitude: 4,
                        sourceMemberID: member.id)
                let defenseApplies = (members.count == 1
                        || index == 1) && !gsDefense
                    && effectWouldApply(
                        unit: unitState, kind: .fixedDefense,
                        turns: 3, magnitude: 4,
                        sourceMemberID: member.id)
                return attackApplies || defenseApplies
            case .reroll:
                // 189-2: 리더는 공격 고정만, 방어 참가자는
                // 방어 고정만으로 막힌다.
                let defenderID = members.count > 1
                    ? members[1].id : members[0].id
                let attackFixedLong = unitState.effects
                    .contains {
                        $0.kind == .fixedAttack
                            && $0.remainingTurns >= 2
                            && ($0.magnitude == 0
                                || $0.sourceMemberID
                                    == members[0].id)
                    }
                let defenseFixedLong = unitState.effects
                    .contains {
                        $0.kind == .fixedDefense
                            && $0.remainingTurns >= 2
                            && ($0.magnitude == 0
                                || $0.sourceMemberID
                                    == defenderID)
                    }
                if index == 0 { return !attackFixedLong }
                if members.count > 1, index == 1 {
                    return !defenseFixedLong
                }
                return false
            case .opponentMinus:
                // 173-2: 참가 위치(리더/방어)일 때만 충전 가치.
                // 182-4: 조우 근접 조건도 본다.
                return (index == 0
                    || (members.count > 1 && index == 1))
                    && players.indices.contains { other in
                        other != player
                            && !sameTeam(other, player)
                            && players[other].units.contains {
                                canReachCell(
                                    from: unitState.position,
                                    target: $0.position,
                                    maxSteps: 12)
                                    || canReachCell(
                                        from: $0.position,
                                        target: unitState.position,
                                        maxSteps: 12)
                            }
                    }
            case .teleport:
                // 134회차 5번: 착지 위험 가산 임계값 반영.
                let steps = teleportSteps(of: unit)
                var hazard = 0
                for offset in 1...15 {
                    for keeper in keepers
                    where keeperIsHostile(keeper, to: player)
                        && (teleportDistances[keeper.position]
                            ?? Int.max) == steps - offset {
                        hazard += 1
                    }
                    // 187-7: 설치 직후 자기 폭탄 제외.
                    if bombs.contains(where: {
                        (teleportDistances[$0.position]
                            ?? Int.max) == steps - offset
                            && ($0.justInstalledBy != player
                                || ($0.justInstalledUnitID != nil
                                    && $0.justInstalledUnitID
                                        != unitState.id))
                    }) { hazard += 3 }
                }
                return unitState.jailedTurns >= 2
                    // 실제 발동 기준(패널티 쪽수별
                    // 6/10/14)에 착지 위험을 더한다.
                    || steps > teleportThreshold(unit: unitState)
                        + min(6, hazard)
            case .freeWarp, .exWarp:
                // 145회차 3번: 착지 점수가 현재보다
                // 좋아지는 칸이 있을 때만 만충 가치다.
                let maxStep = member.ability == .freeWarp
                    ? 4 : 6
                if teleportSteps(of: unit) <= maxStep {
                    return true
                }
                var frontier: [(NodeRef, Int)] = [
                    (unitState.position, 0)]
                var visited: [NodeRef: Int] = [
                    unitState.position: 0]
                var bestLanding = Int.max
                while !frontier.isEmpty {
                    let (ref, steps) = frontier.removeFirst()
                    if steps > 0 {
                        var score = goalDistances[ref]
                            ?? Int.max
                        // 190-5: 설치 직후 자기 왕폭탄은
                        // 본인에게 발동하지 않는다.
                        if bombs.contains(where: {
                            graph.sameCell($0.position, ref)
                                && ($0.justInstalledBy != player
                                    || ($0.justInstalledUnitID
                                            != nil
                                        && $0.justInstalledUnitID
                                            != unitState.id))
                        }) { score += 100 }
                        if tile(at: ref) == .jail {
                            score += 14
                        }
                        // 185-6: 키퍼 벌점은 방어 주사위 비례.
                        if let keeper = keepers.first(where: {
                            graph.sameCell($0.position, ref)
                                && keeperIsHostile(
                                    $0, to: player)
                        }) {
                            score += 4
                                + effectiveKeeperDefenseDice(
                                    keeper) * 2
                        }
                        bestLanding = min(bestLanding, score)
                    }
                    guard steps < maxStep else { continue }
                    for next in graph.successors(of: ref) {
                        let nextSteps = steps + graph.stepCost(
                            from: ref, to: next)
                        if nextSteps <= maxStep,
                           nextSteps < (visited[next]
                               ?? Int.max) {
                            visited[next] = nextSteps
                            frontier.append((next, nextSteps))
                        }
                    }
                }
                return bestLanding < distance(of: unit)
            case .raider:
                // Raider는 앞쪽·같은 칸 상대에게만
                // 의미가 있다(104회차 5번).
                return players.indices.contains { other in
                    other != player && !sameTeam(other, player)
                        && players[other].units.contains { foe in
                            (goalDistances[foe.position]
                                ?? Int.max)
                                <= (goalDistances[
                                        unitState.position]
                                    ?? Int.max)
                                && canReachCell(
                                    from: unitState.position,
                                    target: foe.position,
                                    maxSteps: 12)
                        }
                }
            // 체인지·오리발·홀짝 저주도 근접 조건을
            // 본다(103회차 2번).
            case .selfDestruct:
                // 200-1: 감옥 말은 자폭 무장 불가.
                if unitState.jailedTurns > 0 { return false }
                let ownDistance = goalDistances[
                    unitState.position] ?? Int.max
                return players.indices.contains { other in
                    other != player && !sameTeam(other, player)
                        && players[other].units.contains { foe in
                            graph.sameCell(
                                foe.position, unitState.position)
                                || (ownDistance > 12
                                    && canReachCell(
                                        from: unitState.position,
                                        target: foe.position,
                                        maxSteps: 12))
                        }
                } || keepers.contains {
                    // 144회차 4번: 도달 가능한 키퍼만.
                    keeperIsHostile($0, to: player)
                        && (graph.sameCell(
                                $0.position, unitState.position)
                            || (ownDistance > 12
                                && canReachCell(
                                    from: unitState.position,
                                    target: $0.position,
                                    maxSteps: 12)))
                }
            case .peace:
                // 197-5: 상대 Peace 잔여·강제 전투·강도까지
                // 실제 발동 게이트로 본다.
                if unitState.effects.contains(where: {
                    $0.kind == .peace
                        && $0.remainingTurns > 1
                }) { return false }
                return players.indices.contains { other in
                    other != player && !sameTeam(other, player)
                        && players[other].units.contains { foe in
                            let foePeace = foe.effects
                                .filter { $0.kind == .peace }
                                .map(\.remainingTurns).max() ?? 0
                            let forced = foe.hasEffect(
                                    .raiderAura)
                                || foe.keeperAuraActive(
                                    graph: graph)
                                || graph.sameCell(
                                    foe.position,
                                    unitState.position)
                                    && tile(at: foe.position)
                                        == .arena
                            guard !forced, foePeace <= 2
                            else { return false }
                            let ownSide = battleSideExpectation(
                                player: player, unit: unitState,
                                attacking: true,
                                opponentDice: effectiveDefenseDice(
                                    player: other, unit: foe),
                                foeArmed: foe.armedBattleEffects(
                                    attacking: false))
                            let foeSide = battleSideExpectation(
                                player: other, unit: foe,
                                attacking: false,
                                opponentDice: effectiveAttackDice(
                                    player: player,
                                    unit: unitState),
                                foeArmed: unitState
                                    .armedBattleEffects(
                                        attacking: true))
                            return ownSide.total
                                < foeSide.total + 4
                                && (canReachCell(
                                        from: unitState.position,
                                        target: foe.position,
                                        maxSteps: 12)
                                    || canReachCell(
                                        from: foe.position,
                                        target: unitState.position,
                                        maxSteps: 12))
                        }
                }
            case .change, .duckFeet, .oddCurse, .evenCurse:
                // 197-7: 조우 성립 조건(Peace·감옥)까지 본다.
                return encounterWithin(player: player,
                                       unit: unitState,
                                       steps: 12)
            case .armageddon:
                // 132회차 5번: 실제 발동 마진 판정.
                return !armageddonActive
                    && armageddonShouldUse(player: player)
            case .keeper:
                // 추격자·기존 오라를 본다(102회차 7번).
                // 오라는 워프 칸에서도 발동된다(73회차).
                // 145회차 6번: 솔로 자유 말은 머물 수 없다.
                // 200-4: 머무름 점수 비교까지 본다.
                return !keeperMustRoll(player: player,
                                       unit: unitState)
                    && !graph.sameCell(
                        unitState.position, graph.start)
                    && !unitState.keeperAuraActive(graph: graph)
                    && players.indices.contains { other in
                        other != player
                            && !sameTeam(other, player)
                            && players[other].units.contains { foe in
                                // 188-8: 감옥 상대는 탈출 지연만큼
                                // 도달 범위가 준다.
                                var foeDice = foe.moveDiceCount
                                    + foe.effectMagnitude(.moveDice)
                                    + foe.effectMagnitude(
                                        .goddessShoes)
                                foeDice = max(1, min(4, foeDice))
                                if armageddonAffects(
                                    player: other) {
                                    foeDice = max(
                                        1, (foeDice + 1) / 2)
                                }
                                // 191-4: 이동 최종값·디스크·
                                // 불운 편향까지 도달 범위에.
                                let foeSides = foe.nextRollBias
                                        < 0
                                    ? foe.moveDiceSides / 2
                                    : foe.moveDiceSides
                                let foeFinal = foe
                                    .effectMagnitude(.moveFinal)
                                    + Self.attributeBonus(
                                        member: foe.members[0],
                                        role: .disk,
                                        mapAttribute:
                                            mapAttribute)
                                let foeMax = max(
                                    1, foeDice * foeSides
                                        + foeFinal)
                                let turns = foe.jailedTurns == 0
                                    ? 3
                                    : max(1, 4 - foe.jailedTurns)
                                return canReachCell(
                                    from: foe.position,
                                    target: unitState.position,
                                    maxSteps: foeMax * turns)
                            }
                    }
            case .curseTile:
                let tileKind: TileKind =
                    tile(at: unitState.position)
                // 182-1: 키퍼·왕폭탄 점유 칸은 발동 불가.
                let occupied = keepers.contains {
                    graph.sameCell($0.position, unitState.position)
                } || bombs.contains {
                    graph.sameCell($0.position, unitState.position)
                }
                return tileKind != .start && tileKind != .goal
                    && tileKind != .curse && !tileKind.isWarp
                    && !occupied
                    && installCellValid(
                        player: player,
                        position: unitState.position,
                        allowOpponent: true)
            case .keeperC:
                let tileKind: TileKind =
                    tile(at: unitState.position)
                let occupied = keepers.contains {
                    graph.sameCell($0.position, unitState.position)
                } || bombs.contains {
                    graph.sameCell($0.position, unitState.position)
                }
                return tileKind != .start && tileKind != .goal
                    && !tileKind.isWarp
                    && !occupied
                    && installCellValid(
                        player: player,
                        position: unitState.position, unit: unit)
            case .teamIntellect:
                let defenderIndex: Int =
                    members.count > 1 ? 1 : 0
                return [0, defenderIndex].contains {
                    participantIndex in
                    members.enumerated().contains {
                        memberIndex, target in
                        let cupBonus: Int = members.count > 1
                            && memberIndex != participantIndex
                            ? Self.attributeBonus(
                                member: target, role: .cup,
                                mapAttribute: mapAttribute)
                            : 0
                        return target.intellect
                            + unitState.effectMagnitude(
                                .wisdomRing,
                                sourceMemberID: target.id)
                            + cupBonus < 9
                    }
                }
            case .moveA, .moveB:
                let base: Int = unitState.moveDiceCount
                    + unitState.effectMagnitude(.moveDice)
                    + unitState.effectMagnitude(.goddessShoes)
                return diceCountGain(
                    player: player, base: base, cap: 4,
                    added: max(
                        0, (member.ability == .moveA ? 2 : 1)
                            - unitState.effectMagnitude(
                                .moveDice)))
            case .valkyrie:
                return valkyrieBenefits(
                    player: player, unit: unitState)
            case .gs:
                // 199-2: 조우 가능성이 있어야 만충 가치.
                return gsBenefits(player: player, unit: unitState)
                    && encounterWithin(player: player,
                                       unit: unitState,
                                       steps: 12)
            case .gaugeMinus50:
                // 실제 발동 기준(강도 80·위협 120)을
                // 본다(98회차 5번).
                return opponentGaugeStrength(player: player)
                        >= 80
                    || opponentGaugeThreat(player: player)
                        >= 120
            default:
                return true
            }
        }
        func usableFillCount(unit: Int, percent: Int) -> Int {
            players[player].units[unit].members.filter {
                gaugeFillUsable(member: $0, unit: unit)
                    && gaugeWillFill(member: $0, percent: percent)
            }.count
        }
        // 충전 가치: 만충 개수와 어빌리티 강도(게이지 상한)를
        // 함께 본다(50회차). 이동 D급(상한30) 1명보다
        // Destroy(60)·GS(74)나 여러 명 동시 만충이 크다.
        func usableFillScore(unit: Int, percent: Int) -> Int {
            players[player].units[unit].members
                .filter {
                    gaugeFillUsable(member: $0, unit: unit)
                        && gaugeWillFill(
                            member: $0, percent: percent)
                }
                .reduce(0) {
                    $0 + 20 + ($1.ability?.gaugeCap ?? 50)
                }
        }
        // 게이지 충전 카드가 실제로 만충시키는지. 충전은
        // 반올림이라 내림 퍼센트 판단으로는 놓친다.
        func gaugeWillFill(member: Chessman, percent: Int) -> Bool {
            let cap = member.ability?.gaugeCap ?? 50
            let raw = players[player].gaugeRaw(member: member)
            guard raw < cap else { return false }
            return raw + (cap * percent + 50) / 100 >= cap
        }
        // 우선순위: 골 도달 이동(4칸 이내면 4칸 전후진 먼저) >
        // 자기 게이지 완성 > 게이지 견제 > 지속 이득 > 방해.
        // 충전 카드는 작은 액면부터 써서 큰 액면을 아낀다.
        // 골 도달 우선순위는 워프 포함 거리가 아니라
        // 텔레포트 칸수로 본다. 날개 확정 골이 워프 거리
        // 4칸 이하인 다른 말 때문에 4칸 전후진에 밀리지
        // 않는다(71회차).
        let nearestTeleportSteps = players[player].units.indices
            .map { teleportSteps(of: $0) }.min() ?? Int.max
        var priorities: [CardKind.Effect] =
            nearestTeleportSteps <= 4
            ? [.fourStep, .wing] : [.wing, .fourStep]
        // 상대가 뒤 8칸 이내(이동 2개 최대)면 설치 기회를
        // 지속 카드가 선점하지 않게 설치를 앞으로 둔다
        // (61회차).
        // 긴급 설치는 실제로 설치 가능한 말 뒤에 경로상
        // 상대가 임박할 때만이다(95회차).
        let urgentInstall = players[player].units.indices
            .contains { unit in
                let spot = players[player].units[unit].position
                let tileKind = tile(at: spot)
                guard tileKind != .start, tileKind != .goal,
                      !tileKind.isWarp,
                      installCellValid(player: player,
                                       position: spot, unit: unit)
                else { return false }
                return players.indices.contains { other in
                    other != player && !sameTeam(other, player)
                        && players[other].units.contains { foe in
                            // 137회차 3번: 감옥 상대는 임박한
                            // 추격자가 아니다.
                            // 181-4: 상대 이동 주사위 최대치까지
                            // 임박한 추격자로 본다.
                            guard foe.jailedTurns == 0,
                                  let gap = pathDistance(
                                from: foe.position, target: spot)
                            else { return false }
                            var foeDice = foe.moveDiceCount
                                + foe.effectMagnitude(.moveDice)
                                + foe.effectMagnitude(
                                    .goddessShoes)
                            foeDice = max(1, min(4, foeDice))
                            if armageddonAffects(player: other) {
                                foeDice = max(1, (foeDice + 1) / 2)
                            }
                            let sides = foe.nextRollBias < 0
                                ? foe.moveDiceSides / 2
                                : foe.moveDiceSides
                            let foeMax = foeDice * sides
                                + foe.effectMagnitude(.moveFinal)
                                + Self.attributeBonus(
                                    member: foe.members[0],
                                    role: .disk,
                                    mapAttribute: mapAttribute)
                            // 198-1: 상대 최대 이동과 무관한
                            // 8칸 하한을 없앤다.
                            return gap > 0 && gap <= foeMax
                        }
                }
            }
        if urgentInstall {
            priorities += [
                .kingBomb, .keeperA, .keeperB, .keeperC,
                .curseTile,
            ]
        }
        // 상대 만충이면 충전보다 견제를 먼저 써서 다음 턴
        // 발동을 막는다(54회차). 턴당 카드 1장 제한이다.
        // 상대 강도 75 이상이면 견제를 충전보다 앞에 둔다
        // (94회차). 만충 저상한 어빌리티도 강도 기준을
        // 낮춰 견제한다(91회차).
        let drainFirst = opponentGaugeStrength(player: player)
                >= 75
            || opponentGaugeThreat(player: player) >= 100
            || players.indices.contains { other in
                other != player && !sameTeam(other, player)
                    && players[other].roster.contains {
                        players[other].gaugeFull(member: $0)
                    }
            }
        // 비둘기·아마게돈이 있으면 충전 카드가 선점하지
        // 않게 앞에 둔다(89회차). 어빌리티를 이미 쓴
        // 턴에도 충전보다 먼저다(95회차).
        let hasDoveOrArma = players[player].cards.contains {
            $0.effect == .dove || $0.effect == .armageddon
        }
        if hasDoveOrArma {
            priorities += [.dove, .armageddon]
        }
        if drainFirst {
            priorities += [
                .gaugeMinus50, .gaugeMinus25,
                .gaugePlus25, .gaugePlus50,
            ]
        } else {
            priorities += [
                .gaugePlus25, .gaugePlus50,
                .gaugeMinus50, .gaugeMinus25,
            ]
        }
        priorities += [
            .goddessShoes, .dove,
            .armageddon, .kingBomb,
            .keeperA, .keeperB, .keeperC, .curseTile,
        ]
        // 126회차 2·3번: 골 도달이 아니면 만충 견제를
        // 날개 위험 회피·긴급 설치보다 앞에 둔다.
        if drainFirst, nearestTeleportSteps > 12 {
            let drain: [CardKind.Effect] = [
                .gaugeMinus50, .gaugeMinus25]
            priorities = drain + priorities.filter {
                !drain.contains($0)
            }
        } else if drainFirst, nearestTeleportSteps > 4 {
            let drain: [CardKind.Effect] = [
                .gaugeMinus50, .gaugeMinus25]
            let head = Array(priorities.prefix(2))
            priorities = head + drain
                + priorities.dropFirst(2).filter {
                    !drain.contains($0)
                }
        }
        // 카드마다 대상 말 후보를 선호 순서로 전부 시도한다.
        // 첫 후보가 무효 칸/이미 효과 보유 등으로 막혀도
        // 유효한 다른 말을 놓치지 않는다.
        func candidateUnits(for effect: CardKind.Effect) -> [Int] {
            let indices = Array(players[player].units.indices)
            let byDistance = indices.sorted {
                distance(of: $0) < distance(of: $1)
            }
            switch effect {
            case .wing, .fourStep:
                let reach = effect == .wing ? 12 : 4
                // 골 도달 가능한 자유 말을 감옥 말보다 먼저.
                // 텔레포트 칸수는 워프 지름길을 빼고 센다.
                let reachingFree = byDistance.filter {
                    players[player].units[$0].jailedTurns == 0
                        && teleportSteps(of: $0) <= reach
                }
                let jailed = byDistance.filter {
                    players[player].units[$0].jailedTurns > 0
                }
                let rest = byDistance.filter {
                    !reachingFree.contains($0)
                        && !jailed.contains($0)
                }
                // 4칸 전후진이 있으면 감옥 탈출은 그쪽으로
                // 하고 희귀한 날개는 자유 말에 아낀다.
                if effect == .wing,
                   players[player].cards.contains(where: {
                       $0.effect == .fourStep
                   }), !rest.isEmpty {
                    return reachingFree + rest + jailed
                }
                return reachingFree + jailed + rest
            case .gaugePlus25, .gaugePlus50:
                let amount = effect == .gaugePlus50 ? 50 : 25
                // 역할 차단 멤버만 차는 말보다 실제로 쓸 수
                // 있는 멤버가 차는 자유 말을 먼저 고르고,
                // 거리순이 아니라 만충 개수·강도 점수순으로
                // 고른다(50회차).
                let filling = byDistance.filter { index in
                    usableFillScore(unit: index,
                                    percent: amount) > 0
                }.sorted { a, b in
                    // 강한 어빌리티가 차는 감옥 말을 약한
                    // 자유 말보다 먼저 충전한다(87회차).
                    // 점수 차이가 크면 감옥 여부보다 우선한다.
                    let scoreA = usableFillScore(
                        unit: a, percent: amount)
                    let scoreB = usableFillScore(
                        unit: b, percent: amount)
                    if abs(scoreA - scoreB) >= 30 {
                        return scoreA > scoreB
                    }
                    let jailedA = players[player].units[a]
                        .jailedTurns > 0
                    let jailedB = players[player].units[b]
                        .jailedTurns > 0
                    if jailedA != jailedB { return !jailedA }
                    if scoreA != scoreB { return scoreA > scoreB }
                    return distance(of: a) < distance(of: b)
                }
                // 137회차 4번: 부분 충전도 역할 차단 멤버만
                // 있는 말을 뒤로 미룬다.
                let rest = byDistance.filter {
                    !filling.contains($0)
                }.sorted { a, b in
                    func partial(_ index: Int) -> Int {
                        players[player].units[index].members
                            .filter {
                                gaugeFillUsable(
                                    member: $0, unit: index)
                                    && !players[player]
                                        .gaugeFull(member: $0)
                            }.count
                    }
                    if partial(a) != partial(b) {
                        return partial(a) > partial(b)
                    }
                    return distance(of: a) < distance(of: b)
                }
                return filling + rest
            case .dove:
                // 130회차 7번: 위협받는 정도 순으로 정렬.
                func threat(_ index: Int) -> Int {
                    let unit = players[player].units[index]
                    var best = 0
                    for other in players.indices
                    where other != player
                        && !sameTeam(other, player) {
                        for foe in players[other].units {
                            // 138회차 1번: 감옥·Peace·강제
                            // 전투 상대는 비둘기 위협이 아니다.
                            // 200-7: 상대 Raider 오라 강제
                            // 전투는 비둘기로 피할 수 없다.
                            guard foe.jailedTurns == 0,
                                  !foe.hasPeace, !unit.hasPeace,
                                  !foe.hasEffect(.raiderAura),
                                  !foe.keeperAuraActive(
                                      graph: graph),
                                  !unit.hasEffect(.raiderAura),
                                  tile(at: foe.position)
                                      != .arena,
                                  tile(at: unit.position)
                                      != .arena,
                                  let gap = pathDistance(
                                from: foe.position,
                                target: unit.position,
                                maxSteps: 12)
                            else { continue }
                            // 173-7: 고정·발키리·최종값·
                            // 속성·지원·반지·무장 효과까지.
                            let foeSide = battleSideExpectation(
                                player: other, unit: foe,
                                attacking: true,
                                opponentDice:
                                    effectiveDefenseDice(
                                        player: player, unit: unit))
                            let ownSide = battleSideExpectation(
                                player: player, unit: unit,
                                attacking: false,
                                opponentDice:
                                    effectiveAttackDice(
                                        player: other, unit: foe))
                            let adjusted =
                                adjustedBattleExpectation(
                                    own: ownSide.total,
                                    foe: foeSide.total,
                                    ownFloor: ownSide.floor,
                                    foeFloor: foeSide.floor,
                                    ownArmed: unit
                                        .armedBattleEffects(
                                            attacking: false),
                                    foeArmed: foe
                                        .armedBattleEffects(
                                            attacking: true))
                            let strength = Int(
                                (adjusted.foe - adjusted.own)
                                    .rounded())
                            best = max(best,
                                (12 - gap) + strength)
                        }
                    }
                    return best
                }
                return byDistance.sorted { a, b in
                    let jailedA = players[player].units[a]
                        .jailedTurns > 0
                    let jailedB = players[player].units[b]
                        .jailedTurns > 0
                    if jailedA != jailedB { return !jailedA }
                    if threat(a) != threat(b) {
                        return threat(a) > threat(b)
                    }
                    return distance(of: a) < distance(of: b)
                }
            case .goddessShoes:
                // 신발로 확정 골에 닿는 말을 먼저, 그다음
                // 이동 1개 말(6면체 기대 이득)을 고른다.
                // 골 거리와 무관하게 이동 주사위 수만으로
                // 정하지 않는다(74회차).
                func goalReachable(_ index: Int) -> Bool {
                    let unit = players[player].units[index]
                    // 이미 걸린 신발 효과도 더한다
                    // (97회차 8번).
                    var dice: Int = unit.moveDiceCount + 1
                        + unit.effectMagnitude(.moveDice)
                        + unit.effectMagnitude(.goddessShoes)
                    dice = max(1, min(4, dice))
                    // 아마게돈 반감도 반영한다(81회차).
                    // 닿지 않는 말을 확정 골로 앞세우지 않는다.
                    if armageddonAffects(player: player) {
                        dice = max(1, (dice + 1) / 2)
                    }
                    // 4리프 최소 눈(6면4·4면3)도 반영한다
                    // (83회차).
                    let minPerDie: Int = unit.nextRollBias > 0
                        ? (unit.moveDiceSides == 6 ? 4 : 3) : 1
                    let minSteps: Int = max(
                        1, dice * minPerDie
                            + unit.effectMagnitude(.moveFinal)
                            + Self.attributeBonus(
                                member: unit.members[0],
                                role: .disk,
                                mapAttribute: mapAttribute))
                    return unit.jailedTurns == 0
                        && teleportSteps(of: index) <= minSteps
                }
                return byDistance.sorted { a, b in
                    let jailedA = players[player].units[a]
                        .jailedTurns > 0
                    let jailedB = players[player].units[b]
                        .jailedTurns > 0
                    if jailedA != jailedB { return !jailedA }
                    let goalA = goalReachable(a)
                    let goalB = goalReachable(b)
                    if goalA != goalB { return goalA }
                    // 132회차 6번: 골 거리를 주사위 수보다 먼저.
                    if abs(distance(of: a) - distance(of: b))
                        > 6 {
                        return distance(of: a) < distance(of: b)
                    }
                    // 184-6: 원시 주사위 수가 아니라 효과·상한·
                    // 아마게돈 뒤 실제 이득으로 비교한다.
                    func shoeGain(_ index: Int) -> Int {
                        let unit = players[player].units[index]
                        var base = unit.moveDiceCount
                            + unit.effectMagnitude(.moveDice)
                            + unit.effectMagnitude(.goddessShoes)
                        base = max(1, min(4, base))
                        var after = max(1, min(4, base + 1))
                        if armageddonAffects(player: player) {
                            base = max(1, (base + 1) / 2)
                            after = max(1, (after + 1) / 2)
                        }
                        return after - base
                    }
                    let gainA = shoeGain(a)
                    let gainB = shoeGain(b)
                    if gainA != gainB { return gainA > gainB }
                    let moveA: Int =
                        players[player].units[a].moveDiceCount
                    let moveB: Int =
                        players[player].units[b].moveDiceCount
                    if moveA != moveB { return moveA < moveB }
                    return distance(of: a) < distance(of: b)
                }
            case .kingBomb, .keeperA, .keeperB, .keeperC, .curseTile:
                // 뒤 상대 간격이 작은(임박한) 칸부터
                // 설치한다. 영구 설치물이라 간격 상한은
                // 두지 않는다(53·61회차).
                func behindGap(_ index: Int) -> Int {
                    // 목표 거리 차이가 아니라 실제 경로·속도
                    // 도착 점수로 정렬한다(86회차).
                    let spotDistance: Int = distance(of: index)
                    var best: Int = Int.max
                    for other in players.indices
                    where other != player
                        && !sameTeam(other, player) {
                        for foe in players[other].units {
                            if let score = installArrivalScore(
                                owner: other, candidate: foe,
                                spotDistance: spotDistance,
                                spot: players[player]
                                    .units[index].position) {
                                best = min(best, score)
                            }
                        }
                    }
                    // 설치 칸 목표 거리를 빼 임박도만으로
                    // 정렬한다(105회차 4번).
                    return best == Int.max
                        ? Int.max : best - spotDistance
                }
                let spots = byDistance.filter {
                    behindGap($0) != Int.max
                }.sorted { behindGap($0) < behindGap($1) }
                return spots + byDistance.filter {
                    !spots.contains($0)
                }
            default:
                return byDistance
            }
        }
        effectLoop: for effect in priorities {
            guard let card = players[player].cards.first(
                where: { $0.effect == effect }) else { continue }
            for unit in candidateUnits(for: effect) {
                let unitDistance = distance(of: unit)
                guard canUseCard(player: player, card: card,
                                 unit: unit) else { continue }
                switch effect {
                case .wing, .fourStep:
                    // 감옥 탈출, 골 도달, 앞쪽 위험 건너뛰기,
                    // 워프 착지 지름길에 쓴다.
                    let reach = effect == .wing ? 12 : 4
                    let stepsToGoal = teleportSteps(of: unit)
                    let unitState = players[player].units[unit]
                    func landings(
                        from ref: NodeRef, steps: Int
                    ) -> [NodeRef] {
                        if steps <= 0 { return [ref] }
                        var result: [NodeRef] = []
                        for next in graph.successors(of: ref) {
                            let cost = graph.stepCost(
                                from: ref, to: next)
                            if cost <= steps {
                                result += landings(
                                    from: next,
                                    steps: steps - cost)
                            } else if steps > 0 {
                                result.append(next)
                            }
                        }
                        return result
                    }
                    func bombTriggersUnit(
                        _ bomb: BombState
                    ) -> Bool {
                        bomb.justInstalledBy != player
                            || (bomb.justInstalledUnitID != nil
                                && bomb.justInstalledUnitID
                                    != unitState.id)
                    }
                    // 실제 전방 경로(분기 포함) 안 키퍼만
                    // 위험으로 본다. 다른 분기 키퍼 때문에
                    // 날개를 쓰지 않는다(56회차).
                    var reachableCells: [NodeRef] = []
                    for steps in 1...reach {
                        reachableCells += landings(
                            from: unitState.position, steps: steps)
                    }
                    // 날개·4칸 전후진 모두 앞쪽 키퍼·왕폭탄·
                    // 강제 전투 상대를 위험 회피 발동 조건으로
                    // 본다(70회차).
                    let hazardAhead: Bool =
                        keepers.contains { keeper in
                            keeperIsHostile(keeper, to: player)
                                && reachableCells.contains {
                                    graph.sameCell(
                                        keeper.position, $0)
                                }
                        } || bombs.contains { bomb in
                            bombTriggersUnit(bomb)
                                && reachableCells.contains {
                                    graph.sameCell(
                                        bomb.position, $0)
                                }
                        } || reachableCells.contains { cell in
                            players.indices.contains { other in
                                other != player
                                    && !sameTeam(other, player)
                                    && players[other].units
                                        .contains {
                                            graph.sameCell(
                                                $0.position, cell)
                                                && (unitState
                                                        .hasEffect(
                                                            .raiderAura)
                                                    || $0
                                                        .keeperAuraActive(
                                                            graph:
                                                                graph)
                                                    || tile(at: cell)
                                                        == .arena)
                                        }
                            }
                        }
                    // 워프 착지로 목표 거리가 크게 줄면
                    // 이동 카드를 쓴다(52회차).
                    var warpBenefit: Bool = false
                    for steps in 1...reach {
                        for cell in landings(
                            from: unitState.position,
                            steps: steps)
                        where tile(at: cell).isWarp
                            && graph.node(cell).linkType == 10 {
                            let target: NodeRef =
                                graph.linkTarget(graph.node(cell))
                            // 137회차 5번: 워프 칸 자체 위험도 본다.
                            if graph.contains(target),
                               !bombs.contains(where: {
                                   graph.sameCell(
                                       $0.position, cell)
                                       && bombTriggersUnit($0)
                               }),
                               !keepers.contains(where: {
                                   graph.sameCell(
                                       $0.position, cell)
                                       && keeperIsHostile(
                                           $0, to: player)
                               }),
                               (goalDistances[target] ?? Int.max)
                                   <= unitDistance - steps - 6 {
                                warpBenefit = true
                            }
                        }
                    }
                    let onKeeperCell = keepers.contains {
                        graph.sameCell(
                            $0.position, unitState.position)
                            && keeperIsHostile($0, to: player)
                    }
                    // 140회차 1번: 전진 타일 연쇄 골도
                    // 발동 조건이다.
                    var forwardGoalBenefit = false
                    for steps in 1...reach {
                        for cell in landings(
                            from: unitState.position,
                            steps: steps)
                        where tile(at: cell) == .forward3
                            || tile(at: cell) == .forward4 {
                            let fwd = tile(at: cell)
                                == .forward3 ? 3 : 4
                            // 180-3: 전진 타일 칸 키퍼·왕폭탄
                            // 조우가 먼저라 연쇄 골이 아니다.
                            // 182-7: 전진 중 골을 지나쳐도 승리.
                            let blocked = keepers.contains {
                                graph.sameCell($0.position, cell)
                                    && keeperIsHostile(
                                        $0, to: player)
                            } || bombs.contains {
                                graph.sameCell($0.position, cell)
                                    && bombTriggersUnit($0)
                            }
                            if !blocked,
                               (1...fwd).contains(where: {
                                   landings(from: cell, steps: $0)
                                       .contains(where: {
                                           tile(at: $0) == .goal
                                       })
                               }) {
                                forwardGoalBenefit = true
                            }
                        }
                    }
                    if effect == .fourStep,
                       unitState.jailedTurns == 0,
                       stepsToGoal > reach, !warpBenefit {
                        let backward = min(
                            reach,
                            backwardStepsAvailable(unit: unitState))
                        if backward > 0 {
                            let history = unitState.history
                            var spent = 0
                            // 후방 착지 칸 왕폭탄·키퍼·상대
                            // 전투까지 보고 후보를 고른다.
                            // 첫 후보에서 멈추지 않는다
                            // (75회차).
                            var candidates: [(steps: Int,
                                               ref: NodeRef,
                                               ally: Bool,
                                               penalty: Int)] = []
                            // 141회차 3번: 중간 칸 위험 누적.
                            var cumulativePenalty = 0
                            var previousRef = unitState.position
                            for ref in history.dropLast()
                                .reversed() {
                                spent += graph.stepCost(
                                    from: ref, to: previousRef)
                                previousRef = ref
                                if spent > backward { break }
                                guard spent > 0,
                                      !graph.sameCell(
                                          ref, graph.start)
                                else { continue }
                                let allyHere = players[player]
                                    .units.indices.contains {
                                        $0 != unit
                                            && players[player]
                                                .units[$0]
                                                .members.count
                                                + unitState
                                                    .members.count
                                                <= PartyRules
                                                    .maxPartySize
                                            && graph.sameCell(
                                                players[player]
                                                    .units[$0]
                                                    .position, ref)
                                            && computerShouldJoin(
                                                player: player,
                                                prompt: JoinPrompt(
                                                    player: player,
                                                    activeUnitID:
                                                        unitState.id,
                                                    candidateUnitID:
                                                        players[player]
                                                            .units[$0]
                                                            .id,
                                                    activeNames:
                                                        unitState
                                                            .members
                                                            .map(\.name),
                                                    candidateNames:
                                                        players[player]
                                                            .units[$0]
                                                            .members
                                                            .map(\.name)))
                                    }
                                var penalty: Int = 0
                                if bombs.contains(where: {
                                    graph.sameCell(
                                        $0.position, ref)
                                        && bombTriggersUnit($0)
                                }) { penalty += 100 }
                                if let keeper = keepers.first(
                                    where: {
                                        graph.sameCell(
                                            $0.position,
                                            ref)
                                            && keeperIsHostile(
                                                $0, to: player)
                                    }) {
                                    penalty += 6
                                        + effectiveKeeperDefenseDice(keeper) * 2
                                }
                                penalty += opponentLandingPenalty(
                                    player: player, unit: unitState,
                                    at: ref)
                                cumulativePenalty += penalty
                                candidates.append(
                                    (spent, ref, allyHere,
                                     cumulativePenalty))
                            }
                            let allyCandidates = candidates
                                .filter { $0.ally }
                            // 합류 후보 벌점에 상한을 둔다
                            // (79회차). 유일 합류 후보가
                            // 왕폭탄 칸이면 후퇴하지 않는다.
                            // 키퍼 칸 탈출용 후퇴도 왕폭탄
                            // 칸으로는 가지 않는다.
                            let pool = allyCandidates.isEmpty
                                ? (onKeeperCell
                                    ? candidates.filter {
                                        $0.penalty < 100
                                    } : [])
                                : allyCandidates.filter {
                                    $0.penalty <= 20
                                }
                            if let landing = pool.min(by: {
                                $0.penalty + $0.steps
                                    < $1.penalty + $1.steps
                            }) {
                                return .useCard(
                                    cardID: card.id, unit: unit,
                                    parameter: -landing.steps)
                            }
                        }
                    }
                    guard unitState.jailedTurns > 0
                        || stepsToGoal <= reach || hazardAhead
                        || onKeeperCell || warpBenefit
                        || forwardGoalBenefit
                    else { continue }
                    var parameter = min(reach, max(1, stepsToGoal))
                    if stepsToGoal > reach {
                        // 착지 평가: 사용 중인 카드를 뺀
                        // 손패, 기존 편향, 지력 지원·고정
                        // 주사위, 워프·전진·랜덤 연쇄까지
                        // 본다(53·55·57·58·60·61·63회차).
                        let handAfter: Int = max(
                            0, players[player].cards.count - 1)
                        func landingPenalty(
                            _ ref: NodeRef, chain: Int = 0
                        ) -> Int {
                            if chain > 3 { return 0 }
                            var penalty = 0
                            switch tile(at: ref) {
                            // 125회차 2번: 분기 선택 벌점과 통일.
                            case .jail: penalty += 14
                            case .doa: penalty += 10
                            case .curse:
                                penalty += handAfter == 0 ? 0
                                    : handAfter >= 4 ? 10
                                    : handAfter >= 2 ? 7 : 4
                            case .misfortune:
                                penalty += Self.biasTilePenalty(
                                    unit: unitState, clover: false,
                                    armageddon: armageddonAffects(player: player))
                            case .arena: penalty += 2
                            case .box:
                                if handAfter < Self.maxCards {
                                    penalty -= 3
                                }
                            case .blessing:
                                if handAfter < Self.maxCards {
                                    penalty -= min(6, max(3, (Self.maxCards - handAfter) * 2))
                                }
                            case .soulPool:
                                penalty += Int(Self
                                    .soulPoolPenalty(
                                        playerState: players[player],
                                        unit: unitState).rounded())
                            case .ability:
                                // 190-4·198-5: 역할 차단 제외,
                                // 성공 확률×부족량.
                                penalty += Int(Self
                                    .abilityTilePenalty(
                                        playerState: players[player],
                                        unit: unitState).rounded())
                            case .cup, .sword, .wand, .disk:
                                // 속성 타일도 평가한다(90회차).
                                let landingAttr:
                                    ChessmanAttribute =
                                    tile(at: ref) == .cup ? .cup
                                    : tile(at: ref) == .sword
                                        ? .sword
                                    : tile(at: ref) == .wand
                                        ? .wand : .disk
                                // 123회차 1번: 역할·현재 맵 속성·
                                // 상대 변화까지 본다.
                                // 143회차 7번: 자기 전 말·팀원.
                                var ownChange = 0
                                for teammate in players.indices
                                where teammate == player
                                || sameTeam(teammate, player) {
                                    for ownUnit in players[teammate]
                                        .units {
                                        ownChange += Self
                                            .attributeChangeValue(
                                                unit: ownUnit,
                                                from: mapAttribute,
                                                to: landingAttr)
                                    }
                                }
                                let foeOwners: [Int] =
                                    players.indices.filter {
                                        $0 != player
                                            && !sameTeam($0, player)
                                    }
                                let foeUnits: [UnitState] =
                                    foeOwners.flatMap {
                                        players[$0].units
                                    }
                                let foeChanges: [Int] =
                                    foeUnits.map {
                                        Self.attributeChangeValue(
                                            unit: $0,
                                            from: mapAttribute,
                                            to: landingAttr)
                                    }
                                // 상대 음수 변화도 이득이다.
                                let foeChange: Int =
                                    foeChanges.reduce(0, +)
                                penalty += -ownChange + foeChange
                            case .clover:
                                penalty += Self.biasTilePenalty(
                                    unit: unitState, clover: true,
                                    armageddon: armageddonAffects(player: player))
                            case .warp1, .warp3, .warp4:
                                // 워프 도착 칸 연쇄 평가.
                                if graph.node(ref).linkType
                                    == 10 {
                                    let target: NodeRef =
                                        graph.linkTarget(
                                            graph.node(ref))
                                    if graph.contains(target) {
                                        penalty += landingPenalty(
                                            target,
                                            chain: chain + 1)
                                    }
                                }
                            case .forward3, .forward4:
                                let forwardSteps: Int =
                                    tile(at: ref) == .forward3
                                    ? 3 : 4
                                let cells: [NodeRef] = landings(
                                    from: ref,
                                    steps: forwardSteps)
                                let forwardGoal = cells.contains {
                                    tile(at: $0) == .goal
                                }
                                if forwardGoal {
                                    penalty -= 10_000
                                } else if let best = cells.map({
                                    // 196-1: 최종 칸 목표 거리까지.
                                    landingPenalty(
                                        $0, chain: chain + 1)
                                        + (goalDistances[$0]
                                            ?? unitDistance)
                                }).min() {
                                    penalty += best
                                        - (goalDistances[ref]
                                            ?? unitDistance) - 3
                                }
                                // 전진 도중 칸 키퍼·왕폭탄·
                                // 아레나 강제 상대도 평가한다.
                                // 실제 전진은 한 칸마다 조우
                                // 판정이다(73회차).
                                var intermediate: [NodeRef] = []
                                if forwardSteps > 1 {
                                    for midSteps
                                        in 1..<(forwardSteps) {
                                        intermediate += landings(
                                            from: ref,
                                            steps: midSteps)
                                    }
                                }
                                // 127회차 5번: 같은 좌표 중복 제거.
                                var seenCells: Set<String> = []
                                intermediate = intermediate.filter {
                                    let node = graph.node($0)
                                    return seenCells.insert(
                                        "\(node.x)-\(node.y)")
                                        .inserted
                                }
                                // 중간 위험은 모든 분기 합집합이
                                // 아니라 피할 수 있는 분기가
                                // 있으면 할인한다(88회차).
                                // 140회차 2번: 경로별 최소
                                // 위험으로 불가피 여부를 본다.
                                // 단일 경로 중간 왕폭탄은
                                // 할인하지 않는다.
                                func pathRisk(
                                    _ ref: NodeRef,
                                    _ left: Int) -> Int {
                                    if left <= 0 { return 0 }
                                    var best = Int.max
                                    for next in graph.successors(
                                        of: ref) {
                                        let cost = graph.stepCost(
                                            from: ref, to: next)
                                        var risk = 0
                                        if left - cost > 0 {
                                            if keepers.contains(
                                                where: {
                                                    keeperIsHostile(
                                                        $0,
                                                        to: player)
                                                        && graph
                                                            .sameCell(
                                                                $0.position,
                                                                next)
                                                }) {
                                                risk += 8
                                            }
                                            if bombs.contains(
                                                where: {
                                                    bombTriggersUnit(
                                                        $0)
                                                        && graph
                                                            .sameCell(
                                                                $0.position,
                                                                next)
                                                }) {
                                                risk += 100
                                            }
                                            if players.indices
                                                .contains(where: {
                                                    other in
                                                    other != player
                                                        && !sameTeam(
                                                            other,
                                                            player)
                                                        && players[
                                                            other]
                                                            .units
                                                            .contains {
                                                                graph
                                                                    .sameCell(
                                                                        $0.position,
                                                                        next)
                                                                    && (tile(at: next) == .arena
                                                                        || unitState.hasEffect(.raiderAura)
                                                                        || $0.keeperAuraActive(graph: graph))
                                                            }
                                                }) {
                                                risk += 6
                                            }
                                        }
                                        best = min(best, risk
                                            + pathRisk(
                                                next,
                                                left - cost))
                                    }
                                    return best == Int.max
                                        ? 0 : best
                                }
                                let forwardPathRisk = pathRisk(
                                    ref, forwardSteps)
                                penalty += forwardPathRisk
                                // 171-4: 골 보너스가 중간
                                // 왕폭탄·키퍼·강제 전투 위험을
                                // 상쇄하지 않게 하한을 둔다.
                                if forwardGoal {
                                    penalty = max(
                                        penalty,
                                        forwardPathRisk - 50)
                                }
                                // 강제 상대 위험은 위 pathRisk에 포함(140회차 2번).
                            case .randomOnce, .randomEvery:
                                // 맵 변환 후보 풀 평균으로
                                // 평가한다(73회차).
                                var excluded: Set<TileKind> = [
                                    .start, .goal, .warp1,
                                    .warp3, .warp4, .practice,
                                    .randomOnce, .randomEvery,
                                    .unknown, .dummy]
                                if tile(at: ref)
                                    == .randomEvery {
                                    excluded.formUnion(
                                        [.jail, .clover,
                                         .misfortune, .arena])
                                }
                                var seen: Set<TileKind> = []
                                var pool: [TileKind] = []
                                for route in graph.routes {
                                    for node in route
                                    where !excluded.contains(
                                        node.tile)
                                        && seen.insert(node.tile)
                                            .inserted {
                                        pool.append(node.tile)
                                    }
                                }
                                // 손패·게이지·편향 상태를
                                // 반영한다(80회차).
                                func randomPenalty(
                                    _ kind: TileKind) -> Int {
                                    switch kind {
                                    case .jail: return 14
                                    case .doa: return 10
                                    case .curse:
                                        return handAfter == 0
                                            ? 0
                                            : handAfter >= 4
                                                ? 10
                                                : handAfter >= 2
                                                    ? 7 : 4
                                    case .misfortune:
                                        return unitState
                                            .nextRollBias < 0
                                            ? 0
                                            : unitState
                                                .nextRollBias > 0
                                                ? 6 : 4
                                    case .arena: return 2
                                    case .box:
                                        return handAfter
                                            < Self.maxCards
                                            ? -3 : 0
                                    case .blessing:
                                        return handAfter
                                            < Self.maxCards
                                            ? -min(6, max(3, (Self.maxCards - handAfter) * 2))
                                            : 0
                                    case .soulPool:
                                        // 128회차 8번·192-4: 재굴림 포함, 역할 차단 제외.
                                        return Int(Self
                                            .soulPoolPenalty(
                                                playerState:
                                                    players[player],
                                                unit: unitState)
                                            .rounded())
                                    case .ability:
                                        // 192-5: 역할 차단 제외,
                                        // 성공 확률×부족량.
                                        return Int(Self
                                            .abilityTilePenalty(
                                                playerState:
                                                    players[player],
                                                unit: unitState)
                                            .rounded())
                                    case .cup, .sword, .wand,
                                         .disk:
                                        let attr: ChessmanAttribute =
                                            kind == .cup ? .cup
                                            : kind == .sword
                                                ? .sword
                                            : kind == .wand
                                                ? .wand : .disk
                                        return -Self
                                            .attributeChangeValue(
                                                unit: unitState,
                                                from: mapAttribute,
                                                to: attr)
                                    case .clover:
                                        return unitState
                                            .nextRollBias > 0
                                            ? 0
                                            : unitState
                                                .nextRollBias < 0
                                                ? -5 : -2
                                    case .forward3, .forward4:
                                        // 193-8: 전진 연쇄 최종
                                        // 착지까지 평가한다.
                                        let jump = kind == .forward3
                                            ? 3 : 4
                                        let finals = landings(
                                            from: ref, steps: jump)
                                        guard let best = finals
                                            .map({
                                                landingPenalty(
                                                    $0,
                                                    chain: chain + 1)
                                                    + (goalDistances[$0]
                                                        ?? unitDistance)
                                            }).min()
                                        else { return -3 }
                                        return best
                                            - (goalDistances[ref]
                                                ?? unitDistance) - 3
                                    default: return 0
                                    }
                                }
                                if pool.isEmpty {
                                    penalty += 2
                                } else {
                                    // 정수 나눗셈 절단으로
                                    // 작은 음수 평균이 0이
                                    // 되지 않게 반올림한다.
                                    let sum = pool.map(
                                        randomPenalty)
                                        .reduce(0, +)
                                    penalty += sum >= 0
                                        ? (sum + pool.count / 2)
                                            / pool.count
                                        : (sum - pool.count / 2)
                                            / pool.count
                                }
                            default: break
                            }
                            if let keeper = keepers.first(
                                where: {
                                    graph.sameCell(
                                        $0.position, ref)
                                        && keeperIsHostile(
                                            $0, to: player)
                                }) {
                                // 키퍼 벌점은 방어 주사위 수에
                                // 비례한다(69회차).
                                penalty += 6
                                    + effectiveKeeperDefenseDice(keeper) * 2
                            }
                            if bombs.contains(where: {
                                graph.sameCell($0.position, ref)
                                    && bombTriggersUnit($0)
                            }) { penalty += 100 }
                            // Peace 중에도 Raider/Keeper
                            // 오라 강제 전투는 벌점이다
                            // (78회차).
                            do {
                                // 내 공격 기대값(고정·지원 포함)
                                var ownDice: Int =
                                    effectiveAttackDice(
                                        player: player,
                                        unit: unitState)
                                // 무장 발키리 추가 주사위도
                                // 기대값에 넣는다(76회차).
                                // 상대 주사위는 아래에서
                                // 개별로 보므로 여기서는
                                // 대표값 2로 근사하고, 상대
                                // 쪽은 내 주사위로 정확히 센다.
                                let ownBaseDice = ownDice
                                // 194-4: 자기 발키리 복사 기준은
                                // 상대별로 아래에서 계산한다.
                                func ownExpected(
                                    foeBaseDice: Int) -> Double {
                                    var dice = ownBaseDice
                                    if unitState.hasEffect(
                                        .valkyrie) {
                                        dice = min(6, dice
                                            + Self.valkyrieExtraDice(
                                                opponentDice:
                                                    foeBaseDice))
                                    }
                                    let modifier = Self
                                        .attributeBonus(
                                            member: unitState
                                                .members[0],
                                            role: .sword,
                                            mapAttribute:
                                                mapAttribute)
                                        + unitState.effectMagnitude(
                                            .attackFinal)
                                    var total: Double
                                    if let fixed = fixedDiceCount(
                                        unit: unitState,
                                        attacking: true,
                                        current: dice,
                                        player: player) {
                                        total = Double(max(
                                            0, fixed * 6
                                                + modifier))
                                    } else {
                                        total = Self
                                            .flooredMainExpectation(
                                                dice: dice,
                                                modifier: modifier)
                                        if unitState.effects
                                            .contains(where: {
                                                $0.kind == .reroll
                                                    && $0.sourceMemberID
                                                        == unitState
                                                            .members[0]
                                                            .id
                                            }) {
                                            total += Self
                                                .rerollExpectedGain(
                                                    dice: dice)
                                        }
                                    }
                                    total += Double(unitState
                                        .intellectSupport(
                                            attacking: true,
                                            mapAttribute:
                                                mapAttribute))
                                    total += Double(unitState
                                        .wisdomRingBonus(
                                            attacking: true))
                                    return total
                                }
                                for other in players.indices
                                where other != player
                                    && !sameTeam(other, player) {
                                    for foe in players[other].units
                                    where graph.sameCell(
                                        foe.position, ref)
                                        && (tile(at: ref) == .arena
                                            || unitState.hasEffect(
                                                .raiderAura)
                                            || foe.hasEffect(
                                                .raiderAura)
                                            || foe
                                                .keeperAuraActive(
                                                    graph: graph)
                                            || (!unitState.hasPeace
                                                && !foe.hasPeace)) {
                                        var foeDice: Int =
                                            effectiveDefenseDice(
                                                player: other,
                                                unit: foe)
                                        let foeBaseDice = foeDice
                                        // 상대 무장 발키리도
                                        // max(1, 내 주사위/2)
                                        // 총 6 상한으로 센다
                                        // (76회차).
                                        if foe.hasEffect(
                                            .valkyrie) {
                                            // 상대 복사는 자기
                                            // 발키리 증가 전 기본
                                            // 주사위 기준이다
                                            // (107회차 5번).
                                            foeDice = min(6, foeDice
                                                + Self
                                                    .valkyrieExtraDice(
                                                        opponentDice:
                                                            ownBaseDice))
                                        }
                                        let foeParticipant =
                                            foe.members.count > 1
                                            ? foe.members[1]
                                            : foe.members[0]
                                        let foeModifier = Self
                                            .attributeBonus(
                                                member:
                                                    foeParticipant,
                                                role: .wand,
                                                mapAttribute:
                                                    mapAttribute)
                                            + foe.effectMagnitude(
                                                .defenseFinal)
                                        var foeTotal: Double
                                        if let fixed =
                                            fixedDiceCount(
                                                unit: foe,
                                                attacking: false,
                                                current: foeDice,
                                                player: other) {
                                            foeTotal = Double(max(
                                                0, fixed * 6
                                                    + foeModifier))
                                        } else {
                                            foeTotal = Self
                                                .flooredMainExpectation(
                                                    dice: foeDice,
                                                    modifier:
                                                        foeModifier)
                                            let participantID =
                                                foeParticipant.id
                                            if foe.effects
                                                .contains(where: {
                                                    $0.kind
                                                        == .reroll
                                                        && $0
                                                            .sourceMemberID
                                                            == participantID
                                                }) {
                                                foeTotal += Self
                                                    .rerollExpectedGain(
                                                        dice: foeDice)
                                            }
                                        }
                                        foeTotal += Double(foe
                                            .intellectSupport(
                                                attacking: false,
                                                mapAttribute:
                                                    mapAttribute))
                                        foeTotal += Double(foe
                                            .wisdomRingBonus(
                                                attacking: false))
                                        // 194-3: 차감 하한 반지 포함,
                                        // 압도 우세면 최소 벌점 없음.
                                        let adjusted =
                                            adjustedBattleExpectation(
                                                own: ownExpected(
                                                    foeBaseDice:
                                                        foeBaseDice),
                                                foe: foeTotal,
                                                ownFloor: Double(
                                                    unitState
                                                        .intellectSupport(
                                                            attacking:
                                                                true,
                                                            mapAttribute:
                                                                mapAttribute)
                                                        + unitState
                                                            .wisdomRingBonus(
                                                                attacking:
                                                                    true)),
                                                foeFloor: Double(
                                                    foe.intellectSupport(
                                                        attacking:
                                                            false,
                                                        mapAttribute:
                                                            mapAttribute)
                                                        + foe
                                                            .wisdomRingBonus(
                                                                attacking:
                                                                    false)),
                                                ownArmed: unitState
                                                    .armedBattleEffects(
                                                        attacking:
                                                            true),
                                                foeArmed: foe
                                                    .armedBattleEffects(
                                                        attacking:
                                                            false))
                                        let diff = adjusted.foe
                                            - adjusted.own
                                        penalty += diff <= -8 ? 0
                                            : max(1, min(12,
                                                4 + Int((diff
                                                    / 2).rounded())))
                                    }
                                }
                            }
                            // 전방 착지 합류 보너스도 본다
                            // (88회차).
                            if players[player].units.contains(
                                where: { candidate in
                                    candidate.id != unitState.id
                                        && graph.sameCell(
                                            candidate.position, ref)
                                        && unitState.members.count
                                            + candidate.members.count
                                            <= PartyRules.maxPartySize
                                        && candidate.jailedTurns
                                            <= unitState.jailedTurns
                                        && !declinedJoins.contains(
                                            joinKey(
                                                player: player,
                                                activeID: unitState.id,
                                                candidateID:
                                                    candidate.id))
                                        && computerShouldJoin(
                                            player: player,
                                            prompt: JoinPrompt(
                                                player: player,
                                                activeUnitID:
                                                    unitState.id,
                                                candidateUnitID:
                                                    candidate.id,
                                                activeNames: unitState
                                                    .members.map(\.name),
                                                candidateNames:
                                                    candidate.members
                                                        .map(\.name)))
                                }) {
                                penalty -= 4
                            }
                            return penalty
                        }
                        var bestSteps = parameter
                        var bestScore = Int.max
                        for steps in 1...reach {
                            let cells = landings(
                                from: unitState.position,
                                steps: steps)
                            guard let best = cells.map({
                                landingPenalty($0)
                                    + (goalDistances[$0]
                                        ?? unitDistance)
                            }).min()
                            else { continue }
                            // 목표 거리 + 벌점이 가장 작은
                            // 착지. 워프 지름길도 반영된다.
                            let score = best
                            if score < bestScore
                                || (score == bestScore
                                    && steps > bestSteps) {
                                bestScore = score
                                bestSteps = steps
                            }
                        }
                        parameter = bestSteps
                        // 위험 회피 발동 뒤 착지가 현재보다
                        // 나쁘면 카드를 아낀다(90회차).
                        // 감옥·키퍼 칸에서 열린 경우도 착지가
                        // 현재보다 나쁘면 아낀다(104회차 4번).
                        // 감옥·키퍼 칸 탈출이 아니면 착지
                        // 점수가 현재 거리보다 실제로 좋아질
                        // 때만 쓴다. 앞쪽 위험 때문에 열렸어도
                        // 위험 앞에 짧게 착지하면 회피가 안 되고
                        // 카드만 낭비된다(2026-12-23 실기기:
                        // 시작 칸에서 4칸 전후진을 1칸만 이동).
                        if !warpBenefit,
                           stepsToGoal > reach,
                           bestScore > unitDistance + 12
                            + (unitState.jailedTurns > 0
                                ? 14 : 0)
                            || (!warpBenefit
                                && stepsToGoal > reach
                                && unitState.jailedTurns == 0
                                && !onKeeperCell
                                && bestScore >= unitDistance) {
                            continue
                        }
                    }
                    return .useCard(cardID: card.id, unit: unit,
                                    parameter: parameter)
                case .gaugeMinus50, .gaugeMinus25:
                    // 액면 선택: 만충 상대는 -50%, 75~99%는
                    // -25%로 충분하다. 그 아래에서는 견제를
                    // 미리 소모하지 않는다.
                    let hasMinus25 = players[player].cards
                        .contains { $0.effect == .gaugeMinus25 }
                    let hasMinus50 = players[player].cards
                        .contains { $0.effect == .gaugeMinus50 }
                    // 다인전 합산 위협도 본다(61회차).
                    let threat: Int =
                        opponentGaugeThreat(player: player)
                    let strength: Int =
                        opponentGaugeStrength(player: player)
                    let useThis = effect == .gaugeMinus50
                        ? (strength >= 100
                            || threat >= 200
                            || ((strength >= 75
                                    || threat >= 100)
                                && !hasMinus25))
                        : ((strength >= 75 || threat >= 100)
                            && (strength < 100 || !hasMinus50))
                    if useThis {
                        return .useCard(cardID: card.id, unit: unit,
                                        parameter: 0)
                    }
                case .gaugePlus50, .gaugePlus25:
                    let amount = effect == .gaugePlus50 ? 50 : 25
                    // +50%가 어느 말에서든 더 큰 충전 가치
                    // (개수·강도)를 만들면 +25%를 먼저 쓰지
                    // 않는다(50회차).
                    if effect == .gaugePlus25,
                       players[player].cards.contains(where: {
                           $0.effect == .gaugePlus50
                       }) {
                        let best25 = players[player]
                            .units.indices.map {
                                usableFillScore(
                                    unit: $0, percent: 25)
                            }.max() ?? 0
                        let best50 = players[player]
                            .units.indices.map {
                                usableFillScore(
                                    unit: $0, percent: 50)
                            }.max() ?? 0
                        if best50 > best25 {
                            continue effectLoop
                        }
                    }
                    if usableFillScore(unit: unit,
                                       percent: amount) > 0 {
                        return .useCard(cardID: card.id, unit: unit,
                                        parameter: 0)
                    }
                    // 132회차 1번: 손패 가득이면 부분 충전으로
                    // 자리를 비운다.
                    // 187-4: 역할 차단 멤버만 안 찬 경우
                    // 부분 충전으로 먼저 소모하지 않는다.
                    if players[player].cards.count
                        >= Self.maxCards,
                       players[player].units[unit].members
                           .contains(where: {
                               gaugeFillUsable(
                                   member: $0, unit: unit)
                                   && !players[player]
                                       .gaugeFull(member: $0)
                           }) {
                        return .useCard(cardID: card.id, unit: unit,
                                        parameter: 0)
                    }
                case .armageddon:
                    if armageddonShouldUse(player: player) {
                        return .useCard(cardID: card.id, unit: unit,
                                        parameter: 0)
                    }
                case .dove:
                    // Peace 잔여 1턴이면 비둘기로 갱신한다
                    // (60회차). 그 이상 남았으면 겹치지 않는다.
                    let doveUnit = players[player].units[unit]
                    let peaceRemaining: Int = doveUnit.effects
                        .filter { $0.kind == .peace }
                        .map(\.remainingTurns).max() ?? 0
                    if peaceRemaining > 1 {
                        continue
                    }
                    // 강제 전투 상대만 가까이 있으면 쓰지
                    // 않는다(63회차).
                    let opponentNear = players.indices.contains { owner in
                        owner != player && !sameTeam(owner, player)
                            && players[owner].units.contains { foe in
                                let foeDistance =
                                    goalDistances[foe.position]
                                    ?? Int.max
                                let foePeaceRemaining: Int =
                                    foe.effects
                                    .filter { $0.kind == .peace }
                                    .map(\.remainingTurns)
                                    .max() ?? 0
                                let reachable: Bool =
                                    canReachCell(
                                        from: foe.position,
                                        target: doveUnit.position,
                                        maxSteps: 12)
                                    || canReachCell(
                                        from: doveUnit.position,
                                        target: foe.position,
                                        maxSteps: 12)
                                let raiderRemaining: Int =
                                    doveUnit.effects.filter {
                                        $0.kind == .raiderAura
                                    }.map(\.remainingTurns)
                                    .max() ?? 0
                                // 177-8: 양방향 무장 체인지·
                                // 오리발·저주·자폭·상대
                                // 주사위-6·발키리·재굴림 반영.
                                func adjustedPair(
                                    ownAttacking: Bool
                                ) -> (own: Double, foe: Double) {
                                    let ownSide =
                                        battleSideExpectation(
                                            player: player,
                                            unit: doveUnit,
                                            attacking: ownAttacking,
                                            opponentDice:
                                                ownAttacking
                                                ? effectiveDefenseDice(
                                                    player: owner,
                                                    unit: foe)
                                                : effectiveAttackDice(
                                                    player: owner,
                                                    unit: foe),
                                            foeArmed: foe
                                                .armedBattleEffects(
                                                    attacking:
                                                        !ownAttacking))
                                    let foeSide =
                                        battleSideExpectation(
                                            player: owner, unit: foe,
                                            attacking: !ownAttacking,
                                            opponentDice:
                                                ownAttacking
                                                ? effectiveAttackDice(
                                                    player: player,
                                                    unit: doveUnit)
                                                : effectiveDefenseDice(
                                                    player: player,
                                                    unit: doveUnit),
                                            foeArmed: doveUnit
                                                .armedBattleEffects(
                                                    attacking:
                                                        ownAttacking))
                                    return adjustedBattleExpectation(
                                        own: ownSide.total,
                                        foe: foeSide.total,
                                        ownFloor: ownSide.floor,
                                        foeFloor: foeSide.floor,
                                        ownArmed: doveUnit
                                            .armedBattleEffects(
                                                attacking:
                                                    ownAttacking),
                                        foeArmed: foe
                                            .armedBattleEffects(
                                                attacking:
                                                    !ownAttacking))
                                }
                                let pairA = adjustedPair(
                                    ownAttacking: true)
                                let pairB = adjustedPair(
                                    ownAttacking: false)
                                let ownStrength = pairA.own
                                    + pairB.own
                                let foeStrength = pairA.foe
                                    + pairB.foe
                                let ownDuck = doveUnit
                                    .hasEffect(.duckFeet)
                                let doveMargin = ownDuck
                                    ? 4.0 : 14.0
                                return reachable
                                    && abs(foeDistance
                                        - unitDistance) <= 12
                                    // 197-6: 잔여 3~4턴이어도
                                    // 겹침 뒤 보호가 남는다.
                                    && foePeaceRemaining <= 4
                                    // 122회차 6번: 비둘기 5턴 안에
                                    // 탈출할 감옥 상대는 추격자로 본다.
                                    && !(foeDistance
                                            > unitDistance
                                        && foe.jailedTurns >= 5)
                                    && raiderRemaining < 5
                                    && ownStrength
                                        < foeStrength + doveMargin
                                    // 132회차 3번: 잔여 5턴 미만
                                    // 강제 오라는 후반 회피가 산다.
                                    && !(foe.effects.contains {
                                        $0.kind == .keeperAura
                                            && $0.remainingTurns >= 5
                                    } && foe.keeperAuraActive(
                                        graph: graph))
                                    && !(foe.effects.contains {
                                        $0.kind == .raiderAura
                                            && $0.remainingTurns >= 5
                                    })
                                    && tile(at: foe.position)
                                        != .arena
                                    && tile(at: doveUnit.position)
                                        != .arena
                            }
                    }
                    if opponentNear {
                        return .useCard(cardID: card.id, unit: unit,
                                        parameter: 0)
                    }
                case .goddessShoes:
                    // 전부 감옥이고 남은 턴이 길면 탈출 전에
                    // 지속이 소진되므로 아낀다(73회차).
                    let shoesUnit = players[player].units[unit]
                    let allJailed = players[player].units
                        .allSatisfy { $0.jailedTurns > 0 }
                    if allJailed, shoesUnit.jailedTurns >= 2 {
                        continue
                    }
                    // 자유 말이 상한 등으로 막혀도 감옥
                    // 잔여가 길면 신발을 아낀다(91회차).
                    if shoesUnit.jailedTurns >= 2,
                       players[player].units.contains(where: {
                           $0.jailedTurns == 0
                       }) {
                        continue
                    }
                    // 131회차 3번: 신발 없이도 확정 골인인
                    // 말에는 쓰지 않는다.
                    if players[player].units.count > 1,
                       shoesUnit.jailedTurns == 0 {
                        var dice = shoesUnit.moveDiceCount
                            + shoesUnit.effectMagnitude(
                                .moveDice)
                            + shoesUnit.effectMagnitude(
                                .goddessShoes)
                        dice = max(1, min(4, dice))
                        if armageddonAffects(player: player) {
                            dice = max(1, (dice + 1) / 2)
                        }
                        let minPerDie = shoesUnit
                            .nextRollBias > 0
                            ? (shoesUnit.moveDiceSides == 6
                                ? 4 : 3) : 1
                        let minSteps = max(1, dice * minPerDie
                            + shoesUnit.effectMagnitude(
                                .moveFinal)
                            + Self.attributeBonus(
                                member: shoesUnit.members[0],
                                role: .disk,
                                mapAttribute: mapAttribute))
                        // 136회차 4번: 워프 포함 거리가
                        // 아니라 텔레포트 거리로 확정 골 판정.
                        if minSteps >= teleportSteps(of: unit) {
                            continue
                        }
                    }
                    return .useCard(cardID: card.id, unit: unit,
                                    parameter: 0)
                case .kingBomb, .keeperA, .keeperB, .keeperC,
                     .curseTile:
                    // 아군 말이 상대보다 먼저 밟을 칸이면
                    // 설치하지 않는다. 단 소환 키퍼는 소유자·
                    // 같은 팀에게 적대적이지 않아 아군이
                    // 먼저 지나가도 손해가 없으므로 제외한다
                    // (47회차).
                    // 영구 설치물은 15칸 상한 없이 뒤 상대를
                    // 보고, 감옥 지연·턴 순서를 반영한다
                    // (53·58·63회차).
                    func behindInfo(
                        owners: [Int], excludeUnit: Bool
                    ) -> (distance: Int, owner: Int)? {
                        var best: (distance: Int, owner: Int)?
                        for owner in owners {
                            for (unitIndex, candidate)
                                in players[owner].units.enumerated()
                            where !(excludeUnit
                                && owner == player
                                && unitIndex == unit) {
                                guard let effective =
                                    installArrivalScore(
                                        owner: owner,
                                        candidate: candidate,
                                        spotDistance: unitDistance,
                                        spot: players[player]
                                            .units[unit].position)
                                else { continue }
                                if best == nil
                                    || effective < best!.distance {
                                    best = (effective, owner)
                                }
                            }
                        }
                        return best
                    }
                    let opponentBehindInfo = behindInfo(
                        owners: players.indices.filter {
                            $0 != player && !sameTeam($0, player)
                        }, excludeUnit: false)
                    let allyBehindInfo = behindInfo(
                        owners: players.indices.filter {
                            sameTeam($0, player) || $0 == player
                        }, excludeUnit: true)
                    let opponentBehindDistance: Int? =
                        opponentBehindInfo?.distance
                    if effect == .kingBomb
                        || effect == .curseTile,
                       let allyBehindInfo,
                       let opponentBehindInfo {
                        let allyFirst: Bool = {
                            if allyBehindInfo.distance
                                != opponentBehindInfo.distance {
                                return allyBehindInfo.distance
                                    < opponentBehindInfo.distance
                            }
                            let count: Int = players.count
                            let allyTurn = allyBehindInfo.owner
                                    == player
                                ? count
                                : (allyBehindInfo.owner - player
                                    + count) % count
                            return allyTurn
                                <= (opponentBehindInfo.owner
                                        - player + count) % count
                        }()
                        if allyFirst { continue }
                    }
                    // 저주는 가치 있는 현재 타일을 덮지
                    // 않는다(64회차).
                    if effect == .curseTile,
                       [.jail, .doa, .blessing, .box,
                        .soulPool, .ability, .clover,
                        .forward3, .forward4, .arena,
                        .cup, .sword, .wand, .disk,
                        .randomOnce, .randomEvery]
                        .contains(tile(
                            at: players[player]
                                .units[unit].position)) {
                        continue
                    }
                    // 손패 0장 상대만 뒤에 있으면 저주
                    // 이득이 없다(92회차).
                    if effect == .curseTile,
                       !players.indices.contains(where: {
                           $0 != player
                               && !sameTeam($0, player)
                               && !players[$0].cards.isEmpty
                               && players[$0].units.contains {
                                   canReachCell(
                                       from: $0.position,
                                       target: players[player]
                                           .units[unit].position)
                               }
                       }) {
                        continue
                    }
                    // 희귀한 키퍼 A(가중치1)는 약하거나 먼
                    // 상대에게 먼저 소모하지 않는다(50회차).
                    // B/C가 있으면 그쪽을 먼저 쓰고, 상대가
                    // 가깝고 강할 때만 A를 쓴다.
                    // 181-3: B/C가 없어도 약하거나 먼 상대에게
                    // 키퍼 A를 먼저 소모하지 않는다(손패 가득
                    // 자리 비우기는 예외).
                    if effect == .keeperA,
                       players[player].cards.contains(where: {
                           $0.effect == .keeperB
                               || $0.effect == .keeperC
                       }) || players[player].cards.count
                           < Self.maxCards,
                       let opponentBehindDistance {
                        let gap = opponentBehindDistance
                            - unitDistance
                        // 상대 원시 공격 주사위만이 아니라
                        // 공격 등급·고정·최종값·지력 지원·
                        // 아마게돈까지 기대값으로 본다
                        // (77회차). 실제 경로로 설치 칸을
                        // 지나는 상대만 센다.
                        // 타입 검사 시간 초과를 피하려고
                        // 체인을 단계별 중간 변수로 나눈다.
                        let keeperAFoeOwners: [Int] =
                            players.indices.filter {
                                $0 != player
                                    && !sameTeam($0, player)
                            }
                        let keeperAFoeUnits:
                            [(Int, UnitState)] =
                            keeperAFoeOwners.flatMap { owner in
                                players[owner].units.map {
                                    (owner, $0)
                                }
                            }
                        let keeperAReachableFoes:
                            [(Int, UnitState)] =
                            keeperAFoeUnits.filter { _, foe in
                                // 목표 거리 뒤쪽만이 아니라
                                // 경로상 곧 지나는 앞쪽 상대도
                                // 센다(84회차).
                                canReachCell(
                                    from: foe.position,
                                    target: players[player]
                                        .units[unit].position)
                                    || canReachCell(
                                        from: players[player]
                                            .units[unit].position,
                                        target: foe.position,
                                        maxSteps: 12)
                            }
                        // 171-6: 무장 발키리(키퍼 A 방어
                        // 6 기준 +3)·재굴림·무장 효과 반영.
                        let keeperAFoeAttackValues: [Double] =
                            keeperAReachableFoes.map {
                                owner, foe in
                                // 192-6: 소환 방어 6/4 평균 5 기준.
                                battleSideExpectation(
                                    player: owner, unit: foe,
                                    attacking: true,
                                    opponentDice: 5).total
                                    + armedKeeperBonus(
                                        foe.armedBattleEffects(
                                            attacking: true))
                            }
                        let opponentAttack: Double =
                            keeperAFoeAttackValues.max() ?? 0
                        // gap은 도착 점수 단위라 약 2턴
                        // (12)까지 임박으로 본다(103회차 6번).
                        if gap > 12 || opponentAttack <= 10 {
                            continue
                        }
                    }
                    // 132회차 2번: 키퍼 B/C는 먼저 도착할
                    // 상대 강도를 본다.
                    if effect == .keeperB || effect == .keeperC {
                        // 187-3: 키퍼 C 평균 방어 1.5개.
                        let defense = effect == .keeperB
                            ? 3.0 : 1.5
                        // 타입 검사 시간 초과를 피하려고
                        // 체인을 단계별 중간 변수로 나눈다.
                        let keeperFoeOwners: [Int] =
                            players.indices.filter {
                                $0 != player
                                    && !sameTeam($0, player)
                            }
                        let keeperFoeUnits:
                            [(Int, UnitState)] =
                            keeperFoeOwners.flatMap { owner in
                                players[owner].units.map {
                                    (owner, $0)
                                }
                            }
                        let keeperReachableFoes:
                            [(Int, UnitState)] =
                            keeperFoeUnits.filter { _, foe in
                                canReachCell(
                                    from: foe.position,
                                    target: players[player]
                                        .units[unit].position)
                            }
                        // 136회차 5번·142회차 7번: 먼저
                        // 도착할 상대의 실제 공격 기대값
                        // (고정·발키리·재굴림·속성·반지 포함).
                        func keeperFoeAttack(
                            owner: Int, foe: UnitState
                        ) -> Double {
                            var dice = effectiveAttackDice(
                                player: owner, unit: foe)
                            if foe.hasEffect(.valkyrie) {
                                dice = min(6, dice + Self
                                    .valkyrieExtraDice(
                                        opponentDice: Int(defense)))
                            }
                            var total: Double
                            if let fixed = fixedDiceCount(
                                unit: foe, attacking: true,
                                current: dice, player: owner) {
                                total = Double(fixed) * 6.0
                            } else {
                                total = Double(dice) * 3.5
                                if foe.effects.contains(where: {
                                    $0.kind == .reroll
                                        && $0.sourceMemberID
                                            == foe.members[0].id
                                }) {
                                    total += Self.rerollExpectedGain(dice: dice)
                                }
                            }
                            total += Double(Self.attributeBonus(
                                member: foe.members[0],
                                role: .sword,
                                mapAttribute: mapAttribute))
                            total += Double(foe.effectMagnitude(
                                .attackFinal))
                            total += Double(foe.intellectSupport(
                                attacking: true,
                                mapAttribute: mapAttribute))
                            total += Double(foe.wisdomRingBonus(
                                attacking: true))
                            // 176-7·177-4: 무장 상대
                            // 주사위-6·체인지·오리발·저주.
                            total += armedKeeperBonus(
                                foe.armedBattleEffects(
                                    attacking: true))
                            return total
                        }
                        let firstArrival = keeperReachableFoes
                            .compactMap { owner, foe
                                -> (Int, Double)? in
                                guard let arrival =
                                    installArrivalScore(
                                        owner: owner,
                                        candidate: foe,
                                        spotDistance: unitDistance,
                                        spot: players[player]
                                            .units[unit].position)
                                else { return nil }
                                return (arrival, keeperFoeAttack(
                                    owner: owner, foe: foe))
                            }.min { $0.0 < $1.0 }
                        let foeAttack: Double =
                            firstArrival?.1 ?? 0
                        if foeAttack > defense * 3.5 + 7 {
                            continue
                        }
                    }
                    // 127회차 7번: 도착이 너무 먼 설치는
                    // 아낀다. 손패가 가득 차면 예외다.
                    // 144회차 3번: 뒤 상대가 없어도 손패
                    // 가득 예외는 작동한다.
                    if players[player].cards.count
                            >= Self.maxCards
                        || (opponentBehindDistance.map {
                                $0 - unitDistance <= 36
                            } ?? false) {
                        return .useCard(cardID: card.id, unit: unit,
                                        parameter: 0)
                    }
                default:
                    return .useCard(cardID: card.id, unit: unit,
                                    parameter: 0)
                }
            }
        }
        return nil
    }

    private func computerBattleAction(player: Int,
                                      context: BattleContext) -> GameAction {
        let cards = battleCards(player: player)
        let isAttacker = player == context.attacker
        let mine = isAttacker ? context.attackTotal : context.defenseTotal
        let theirs = isAttacker ? context.defenseTotal : context.attackTotal
        switch context.stage {
        case .preRoll, .defenderRoll:
            // 방어 측 CPU도 후공 ROLL 단계에서 카드를 고르고
            // 바로 굴린다. 사람 방어 측과 같은 규칙이다.
            let myUnit = players[player].units.first {
                $0.id == (isAttacker ? context.attackerUnitID
                                     : context.defenderUnitID)
            }
            let opponentPlayer = isAttacker
                ? context.defenderPlayer : context.attacker
            let theirUnit: UnitState? = {
                guard let opponentPlayer else { return nil }
                let unitID = isAttacker
                    ? context.defenderUnitID : context.attackerUnitID
                return players[opponentPlayer].units.first {
                    $0.id == unitID
                }
            }()
            let opponentSubmitted = opponentPlayer.flatMap {
                context.submittedEffects?[$0]
            }.flatMap(CardKind.Effect.init(rawValue:))
            func armedActive(_ unit: UnitState?,
                             _ kind: TimedEffect.Kind,
                             _ owner: Int?) -> Bool {
                guard let unit, let owner else { return false }
                return unit.hasEffect(kind)
                    && !context.triggeredEffects.contains(
                        "\(kind)-\(owner)")
            }
            let myBaseDice = isAttacker
                ? (myUnit.map {
                    effectiveAttackDice(player: player, unit: $0)
                } ?? 1)
                : (myUnit.map {
                    effectiveDefenseDice(player: player, unit: $0)
                } ?? 1)
            let theirBaseDice: Int
            if isAttacker {
                if let defender = context.defenderPlayer,
                   let unit = theirUnit {
                    theirBaseDice = effectiveDefenseDice(
                        player: defender, unit: unit)
                } else {
                    theirBaseDice = context.effectiveKeeperDefenseDice
                        ?? (armageddonAffectsKeeper(
                                owner: context.keeperOwner)
                            ? (context.keeperDefenseDice + 1) / 2
                            : context.keeperDefenseDice)
                }
            } else {
                theirBaseDice = theirUnit.map {
                    effectiveAttackDice(player: context.attacker,
                                        unit: $0)
                } ?? 1
            }
            let myValkyrie = (isAttacker
                ? context.attackerValkyrie
                : context.defenderValkyrie)
                || armedActive(myUnit, .valkyrie, player)
            let theirValkyrie = (isAttacker
                ? context.defenderValkyrie
                : context.attackerValkyrie)
                || armedActive(theirUnit, .valkyrie, opponentPlayer)
            let myDice = myValkyrie
                ? min(6, myBaseDice + Self.valkyrieExtraDice(opponentDice: theirBaseDice))
                : myBaseDice
            let theirDice = theirValkyrie
                ? min(6, theirBaseDice + Self.valkyrieExtraDice(opponentDice: myBaseDice))
                : theirBaseDice
            // 기대값: 고정 주사위(취소 반영), 속성, 지력 지원
            // (솔로 상한), 반지, 키퍼 완드 보정, 재굴림까지.
            func expectedTotal(owner: Int, unit: UnitState?,
                               attacking: Bool, dice: Int) -> Double {
                guard let unit else {
                    var modifier = 0
                    if let raw = context.keeperAttributeRaw,
                       ChessmanAttribute(rawValue: raw) == .wand {
                        if mapAttribute == .wand { modifier += 2 }
                        if mapAttribute == .disk { modifier -= 2 }
                    }
                    return Self.flooredMainExpectation(
                        dice: dice, modifier: modifier)
                }
                let participant = attacking || unit.members.count == 1
                    ? unit.members[0] : unit.members[1]
                let fixed = context.fixedDiceCancelled == true
                    ? nil
                    : fixedDiceCount(unit: unit, attacking: attacking,
                                     current: dice, player: owner)
                let attribute = Self.attributeBonus(
                    member: participant,
                    role: attacking ? .sword : .wand,
                    mapAttribute: mapAttribute)
                let final = unit.effectMagnitude(
                    attacking ? .attackFinal : .defenseFinal)
                let main: Double
                if let fixed {
                    main = Double(max(
                        0, fixed * 6 + attribute + final))
                } else {
                    main = Self.flooredMainExpectation(
                        dice: dice,
                        modifier: attribute + final)
                }
                var support = unit.intellectSupport(
                        attacking: attacking,
                        mapAttribute: mapAttribute)
                    + unit.wisdomRingBonus(attacking: attacking)
                if unit.members.count == 1 {
                    support = min(
                        support,
                        max(0, 9 - unit.members[0].intellect))
                }
                var total = main + Double(support)
                // 무장 재굴림은 낮을 때 다시 굴리는 선택권이라
                // 기대값을 올린다(고정 주사위 제외).
                // 재굴림 차단 조건(자기/상대 제출·무장
                // 체인지·오리발·자폭)에서는 기대값을 올리지
                // 않는다(72회차).
                let rerollBlockedExpected: Bool = {
                    if context.selfDestructBy != nil {
                        return true
                    }
                    let submittedValues: [String] =
                        Array((context.submittedEffects
                            ?? [:]).values)
                    if submittedValues.contains(
                        CardKind.Effect.change.rawValue)
                        || submittedValues.contains(
                            CardKind.Effect.duckFeet.rawValue) {
                        return true
                    }
                    let opponentUnit: UnitState? =
                        owner == player ? theirUnit : myUnit
                    let opponentOwner: Int? =
                        owner == player ? opponentPlayer : player
                    func armed(_ target: UnitState?,
                               _ kind: TimedEffect.Kind,
                               _ targetOwner: Int?) -> Bool {
                        guard let target, let targetOwner
                        else { return false }
                        return target.hasEffect(kind)
                            && !context.triggeredEffects
                                .contains(
                                    "\(kind)-\(targetOwner)")
                    }
                    return armed(unit, .change, owner)
                        || armed(unit, .duckFeet, owner)
                        || armed(unit, .selfDestruct, owner)
                        || armed(opponentUnit, .change,
                                 opponentOwner)
                        || armed(opponentUnit, .duckFeet,
                                 opponentOwner)
                        || armed(opponentUnit, .selfDestruct,
                                 opponentOwner)
                }()
                if fixed == nil, !rerollBlockedExpected,
                   unit.effects.contains(where: {
                       $0.kind == .reroll
                           && $0.sourceMemberID == participant.id
                   }),
                   !context.triggeredEffects.contains(
                    "reroll-\(owner)") {
                    total += Self.rerollExpectedGain(dice: dice)
                }
                return total
            }
            var expectedMine = expectedTotal(
                owner: player, unit: myUnit,
                attacking: isAttacker, dice: myDice)
            var expectedTheirs = expectedTotal(
                owner: opponentPlayer ?? player,
                unit: theirUnit, attacking: !isAttacker,
                dice: theirDice)
            // 반지 +1은 지력 상한 9 안 증가분만 센다
            // (87회차).
            func ringGain(owner: Int, unit: UnitState?,
                          attacking: Bool) -> Double {
                guard let unit else { return 1 }
                let participant = attacking
                    || unit.members.count == 1
                    ? unit.members[0] : unit.members[1]
                let permanent = participant.intellect
                    + unit.effectMagnitude(
                        .wisdomRing,
                        sourceMemberID: participant.id)
                // 126회차 6번: 임시 보정이 상한을 채워도
                // 영구 이득은 남는다.
                if permanent >= 9 { return 0 }
                let current = permanent
                    + unit.participantIntellectBonus(
                        attacking: attacking)
                return current >= 9 ? 0.5 : 1
            }
            let myRingGain = ringGain(
                owner: player, unit: myUnit,
                attacking: isAttacker)
            if opponentSubmitted == .wisdomRing {
                expectedTheirs += ringGain(
                    owner: opponentPlayer ?? player,
                    unit: theirUnit, attacking: !isAttacker)
            }
            // 방어 측 후공 결정에서는 왼쪽 공개 총합이
            // 확정값이다. 기대값으로 카드를 고르지 않는다
            // (57회차).
            let revealedTheirs: Bool = !isAttacker
                && context.stage == .defenderRoll
            if revealedTheirs {
                expectedTheirs = Double(context.attackTotal)
                    + (opponentSubmitted == .wisdomRing
                        ? ringGain(
                            owner: opponentPlayer ?? player,
                            unit: theirUnit, attacking: true)
                        : 0.0)
            }
            // 홀짝 저주(제출/무장)는 마지막 주사위 파괴 기대값.
            // 홀짝 저주 파괴 기대값(43회차). 비고정 주사위
            // 총합 홀짝은 사실상 반반이라 기대 파괴량은
            // 약 1.75이고, 고정 주사위는 홀짝이 확정되며
            // 파괴 눈이 6이다.
            func curseExpectedLoss(
                submitted: CardKind.Effect?,
                unit: UnitState?, owner: Int?,
                targetUnit: UnitState?, targetOwner: Int?,
                targetAttacking: Bool,
                targetDice: Int,
                targetTotal: Double) -> Double {
                // 제출 저주와 반대 홀짝 무장 저주가 함께
                // 있으면 홀짝과 무관하게 한 개가 확정
                // 파괴된다(50회차). 한쪽만 보면 기대값을
                // 절반으로 낮게 잡는다.
                var parities: Set<Int> = []
                if submitted == .oddCurse { parities.insert(1) }
                if submitted == .evenCurse { parities.insert(0) }
                if armedActive(unit, .oddCurse, owner) {
                    parities.insert(1)
                }
                if armedActive(unit, .evenCurse, owner) {
                    parities.insert(0)
                }
                guard !parities.isEmpty else { return 0 }
                // 141회차 5번: 파괴할 주사위가 없으면 0.
                if targetDice <= 0 { return 0 }
                // 파괴는 지력 지원 하한 아래로 내려가지
                // 않으므로 기대 손실을 그만큼으로 자른다
                // (54회차).
                var supportFloor: Double = 0
                if let targetUnit {
                    var support: Int = targetUnit
                        .intellectSupport(
                            attacking: targetAttacking,
                            mapAttribute: mapAttribute)
                        + targetUnit.wisdomRingBonus(
                            attacking: targetAttacking)
                    if targetUnit.members.count == 1 {
                        support = min(
                            support,
                            max(0, 9 - targetUnit
                                .members[0].intellect))
                    }
                    supportFloor = Double(support)
                }
                let maxLoss: Double = max(
                    0, targetTotal - supportFloor)
                if let targetUnit, let targetOwner,
                   context.fixedDiceCancelled != true,
                   fixedDiceCount(
                       unit: targetUnit,
                       attacking: targetAttacking,
                       current: targetDice,
                       player: targetOwner) != nil {
                    let parity = Int(targetTotal.rounded()) % 2
                    return parities.contains(parity)
                        ? min(6.0, maxLoss) : 0
                }
                // 143회차 3번: 한쪽 홀짝이면 마지막 눈
                // 홀짝이 강제돼 기대 손실은 1.5 또는 2.0.
                if parities.count > 1 {
                    return min(3.5, maxLoss)
                }
                let restParity = Int(
                    (targetTotal
                        - Double(targetDice) * 3.5)
                        .rounded()) & 1
                let forcedParity = (parities.first! - restParity
                    + 2) % 2
                return min(forcedParity == 1 ? 1.5 : 2.0,
                           maxLoss)
            }
            expectedMine -= curseExpectedLoss(
                submitted: opponentSubmitted,
                unit: theirUnit, owner: opponentPlayer,
                targetUnit: myUnit, targetOwner: player,
                targetAttacking: isAttacker,
                targetDice: myDice,
                targetTotal: expectedMine)
            if revealedTheirs {
                // 182-5: 공개 총합은 홀짝이 확정이라 실제
                // 마지막 주사위 눈만큼만 파괴된다.
                var parities: Set<Int> = []
                if armedActive(myUnit, .oddCurse, player) {
                    parities.insert(1)
                }
                if armedActive(myUnit, .evenCurse, player) {
                    parities.insert(0)
                }
                if parities.contains(
                    Int(expectedTheirs.rounded()) % 2),
                   let last = context.attackRolls.last {
                    let floor = theirUnit.map {
                        Double($0.intellectSupport(
                            attacking: true,
                            mapAttribute: mapAttribute)
                            + $0.wisdomRingBonus(
                                attacking: true))
                    } ?? 0
                    expectedTheirs = max(
                        floor, expectedTheirs - Double(last))
                }
            } else {
                expectedTheirs -= curseExpectedLoss(
                    submitted: nil, unit: myUnit, owner: player,
                    targetUnit: theirUnit,
                    targetOwner: opponentPlayer,
                    targetAttacking: !isAttacker,
                    targetDice: theirDice,
                    targetTotal: expectedTheirs)
            }
            // 172-3: 양쪽 무장 상대 주사위-6(참가 위치 출처)를
            // 기대값에 반영한다. 지원 하한 아래로는 안 내려간다.
            func supportFloor(unit: UnitState?,
                              attacking: Bool) -> Double {
                guard let unit else { return 0 }
                var support = unit.intellectSupport(
                    attacking: attacking,
                    mapAttribute: mapAttribute)
                    + unit.wisdomRingBonus(attacking: attacking)
                if unit.members.count == 1 {
                    support = min(
                        support,
                        max(0, 9 - unit.members[0].intellect))
                }
                return Double(support)
            }
            func armedOpponentMinus(unit: UnitState?,
                                    owner: Int?,
                                    attacking: Bool) -> Bool {
                guard let unit, let owner else { return false }
                return unit.armedBattleEffects(
                    attacking: attacking).opponentMinus
                    && !context.triggeredEffects.contains(
                        "opponentMinus-\(owner)")
            }
            if armedOpponentMinus(unit: theirUnit,
                                  owner: opponentPlayer,
                                  attacking: !isAttacker) {
                expectedMine = max(
                    supportFloor(unit: myUnit,
                                 attacking: isAttacker),
                    expectedMine - 6)
            }
            if armedOpponentMinus(unit: myUnit, owner: player,
                                  attacking: isAttacker) {
                expectedTheirs = max(
                    supportFloor(unit: theirUnit,
                                 attacking: !isAttacker),
                    expectedTheirs - 6)
            }
            let armedDuck = armedActive(myUnit, .duckFeet, player)
            let armedChange = armedActive(myUnit, .change, player)
            let opponentArmedChange = armedActive(
                theirUnit, .change, opponentPlayer)
            let opponentArmedDuck = armedActive(
                theirUnit, .duckFeet, opponentPlayer)
            // 상대 체인지(제출/무장)에는 이득 카드를 내지 않고,
            // 방어 측이면 오리발로 무효화 반격한다.
            // 137회차 1번: 무장 체인지는 소유자가 질 때만.
            if opponentSubmitted == .change
                || (opponentArmedChange
                    && expectedMine > expectedTheirs) {
                // 171-2: 오리발 무효화 반격은 방어 측일
                // 때만 성립한다. 공격 측은 카드만 소모된다.
                if !isAttacker,
                   expectedMine > expectedTheirs + 2,
                   let card = cards.first(where: {
                       $0.effect == .duckFeet
                   }) {
                    return .battleCard(cardID: card.id)
                }
                // 반지는 분류8이라 체인지보다 먼저 적용돼
                // 영구 지력이 남는다. 이미 지고 있거나
                // 써도 지면 무료 이득이라 낸다(90회차).
                if expectedMine <= expectedTheirs,
                   myRingGain > 0,
                   let card = cards.first(where: {
                       $0.effect == .wisdomRing
                   }) {
                    return .battleCard(cardID: card.id)
                }
                // 125회차 5번: 체인지로 뒤집히고 상대가
                // 골에 훨씬 가까우면 자폭으로 양쪽 귀환.
                if expectedMine > expectedTheirs + 2,
                   let myUnit, let theirUnit,
                   (goalDistances[theirUnit.position]
                        ?? Int.max) + 8
                       < (goalDistances[myUnit.position]
                           ?? Int.max),
                   let card = cards.first(where: {
                       $0.effect == .selfDestruct
                   }) {
                    return .battleCard(cardID: card.id)
                }
                return .passBattle
            }
            // 상대 오리발/자폭 제출 시 이득 카드는 소모만 된다.
            // 상대 무장 자폭도 마찬가지다(48회차). 총합을
            // 올려 상대를 지게 만들면 양쪽이 시작 지점으로
            // 돌아가므로, 상대가 골에 훨씬 가까워 그 손해가
            // 이득일 때만 예외로 둔다.
            let opponentArmedSelfDestruct = armedActive(
                theirUnit, .selfDestruct, opponentPlayer)
            let selfDestructBenefitsMe: Bool = {
                guard opponentArmedSelfDestruct,
                      let myUnit, let theirUnit
                else { return false }
                let mine = goalDistances[myUnit.position]
                    ?? Int.max
                let theirs = goalDistances[theirUnit.position]
                    ?? Int.max
                return theirs + 8 < mine
            }()
            // 137회차 2번: 무장 오리발·자폭도 소유자가
            // 질 때만 발동한다.
            // 173-1: 제출 오리발도 소유자가 질 때만
            // 무효화된다. 이기게 만들면 발동하지 않는다.
            let opponentEndsBattle =
                (opponentSubmitted == .duckFeet
                    && expectedTheirs < expectedMine)
                || opponentSubmitted == .selfDestruct
                || (opponentArmedDuck
                    && expectedTheirs < expectedMine)
                || (opponentArmedSelfDestruct
                    && expectedTheirs < expectedMine
                    && !selfDestructBenefitsMe)
            // 자폭: 기대값으로 hopeless하고 위치 손해가
            // 감수할 만할 때만. 상대가 이미 자폭을 냈으면
            // 중복 제출하지 않고, 발키리로 역전 가능하면
            // 자폭보다 발키리를 쓴다(58·60회차).
            // GS 고정 중 발키리 추가 주사위는 전부 6이라
            // 개당 이득이 3.5가 아니라 6이다(65회차).
            let valkyriePerDie: Double = {
                guard let myUnit,
                      context.fixedDiceCancelled != true
                else { return 3.5 }
                let kind: TimedEffect.Kind = isAttacker
                    ? .fixedAttack : .fixedDefense
                return myUnit.effects.contains {
                    $0.kind == kind && $0.magnitude == 0
                } ? 6.0 : 3.5
            }()
            var valkyrieGain: Double = {
                guard cards.contains(where: {
                    $0.effect == .valkyrie
                }) else { return 0 }
                let addedDice = min(6, myDice
                    + Self.valkyrieExtraDice(
                        opponentDice: theirBaseDice))
                if valkyriePerDie == 6.0 {
                    return Double(addedDice - myDice) * 6.0
                }
                // 191-2: 주 총합 0 하한 분포 차이로 계산.
                let participant = myUnit.map {
                    isAttacker || $0.members.count == 1
                        ? $0.members[0] : $0.members[1]
                }
                let modifier = participant.map {
                    Self.attributeBonus(
                        member: $0,
                        role: isAttacker ? .sword : .wand,
                        mapAttribute: mapAttribute)
                } ?? 0
                let final = myUnit?.effectMagnitude(
                    isAttacker ? .attackFinal
                        : .defenseFinal) ?? 0
                return Self.flooredMainExpectation(
                    dice: addedDice,
                    modifier: modifier + final)
                    - Self.flooredMainExpectation(
                        dice: myDice,
                        modifier: modifier + final)
            }()
            // 142회차 3번: GS 고정 총합에 발키리를 더해
            // 상대 저주 홀짝이 새로 맞으면 파괴 6을 뺀다.
            if valkyrieGain > 0, valkyriePerDie == 6.0 {
                let curseParity: Int? =
                    opponentSubmitted == .oddCurse ? 1
                    : opponentSubmitted == .evenCurse ? 0
                    : armedActive(theirUnit, .oddCurse,
                                  opponentPlayer) ? 1
                    : armedActive(theirUnit, .evenCurse,
                                  opponentPlayer) ? 0 : nil
                if let curseParity,
                   Int((expectedMine + valkyrieGain)
                       .rounded()) % 2 == curseParity,
                   Int(expectedMine.rounded()) % 2
                       != curseParity {
                    valkyrieGain = max(0, valkyrieGain - 6)
                }
            }
            // 184-7: 비고정에서도 발키리로 늘어난 마지막
            // 주사위가 저주 파괴 대상이 될 수 있다.
            if valkyrieGain > 0, valkyriePerDie == 3.5 {
                let curseParities: Set<Int> = {
                    var set: Set<Int> = []
                    if opponentSubmitted == .oddCurse
                        || armedActive(theirUnit, .oddCurse,
                                       opponentPlayer) {
                        set.insert(1)
                    }
                    if opponentSubmitted == .evenCurse
                        || armedActive(theirUnit, .evenCurse,
                                       opponentPlayer) {
                        set.insert(0)
                    }
                    return set
                }()
                // 196-2: 양쪽 홀짝 저주는 발키리 전후 모두
                // 한 개 파괴라 증분 손실이 0이다.
                if curseParities.count == 1,
                   curseParities.contains(
                        Int((expectedMine + valkyrieGain)
                            .rounded()) % 2) {
                    valkyrieGain = max(
                        0, valkyrieGain - 1.75)
                }
            }
            let armedSelfDestructEarly = armedActive(
                myUnit, .selfDestruct, player)
            if let card = cards.first(where: {
                $0.effect == .selfDestruct
            }), !armedDuck, !armedChange,
               !armedSelfDestructEarly,
               context.selfDestructBy == nil,
               !cards.contains { $0.effect == .change },
               // 오리발로 자기 말만 지킬 수 있으면 자폭을
               // 먼저 소모하지 않는다(92회차).
               !cards.contains { $0.effect == .duckFeet },
               opponentSubmitted != .selfDestruct,
               !opponentArmedSelfDestruct,
               expectedMine + valkyrieGain
                   < expectedTheirs - 6 {
                let myDistance = myUnit.map {
                    goalDistances[$0.position] ?? Int.max
                } ?? Int.max
                let opponentDistance = theirUnit.map {
                    goalDistances[$0.position] ?? Int.max
                } ?? Int.max
                if opponentPlayer == nil {
                    // 차이 7 이상이면 어차피 시작 귀환이라
                    // 거리와 무관하게 키퍼 제거 이득이 있다
                    // (55회차).
                    if myDistance >= 20
                        || expectedTheirs - expectedMine >= 7 {
                        return .battleCard(cardID: card.id)
                    }
                } else if myDistance >= opponentDistance + 4
                    // 141회차 2번: 차이 7 이상 패배 확정이고
                    // 상대가 골에 가까우면 같은 칸에서도 자폭.
                    || (expectedTheirs - expectedMine >= 7
                        && opponentDistance <= 12) {
                    return .battleCard(cardID: card.id)
                }
            }
            // 자기 무장 체인지/오리발/자폭이 걸려 있으면
            // 발키리로 늘린 총합이 상대에게 넘어가거나
            // 전투가 무효/자폭으로 끝나 카드만 소모된다
            // (44회차). 자폭 무장은 기대값에도 반영한다.
            let armedSelfDestruct = armedActive(
                myUnit, .selfDestruct, player)
            // 발키리·반지로도 역전이 안 되면 체인지·
            // 오리발을 먼저 제출한다. 슬롯 소모로 역전
            // 카드를 놓치지 않는다(52회차).
            // 저주 카드로 역전할 수 있으면 오리발·체인지를
            // 먼저 제출하지 않는다(67회차).
            // 전투 카드는 한 장만 낼 수 있어 발키리 이득과
            // 반지 +1을 합산하지 않는다(89회차).
            let bestSingleGain = max(valkyrieGain,
                                     cards.contains {
                                         $0.effect == .wisdomRing
                                     } ? myRingGain : 0)
            // 저주와 발키리·반지는 한 장만 낼 수 있어
            // 합산하지 않는다(104회차 2번).
            // 127회차 4번: 지원 하한·주사위 0개·고정
            // 홀짝을 반영한 실제 파괴 기대값으로 본다.
            // 136회차 6번·141회차 4번: 무장 저주가 이미
            // 파괴한 몫을 빼고, 손패에서 맞는 홀짝을 고른다.
            let curseLoss: Double = {
                let baseline = curseExpectedLoss(
                    submitted: nil,
                    unit: myUnit, owner: player,
                    targetUnit: theirUnit,
                    targetOwner: opponentPlayer,
                    targetAttacking: !isAttacker,
                    targetDice: theirDice,
                    targetTotal: expectedTheirs
                        + curseExpectedLoss(
                            submitted: nil,
                            unit: myUnit, owner: player,
                            targetUnit: theirUnit,
                            targetOwner: opponentPlayer,
                            targetAttacking: !isAttacker,
                            targetDice: theirDice,
                            targetTotal: expectedTheirs))
                return cards.filter {
                    $0.effect == .oddCurse
                        || $0.effect == .evenCurse
                }.map { curseCard in
                    max(0, curseExpectedLoss(
                        submitted: curseCard.effect,
                        unit: myUnit, owner: player,
                        targetUnit: theirUnit,
                        targetOwner: opponentPlayer,
                        targetAttacking: !isAttacker,
                        targetDice: theirDice,
                        targetTotal: expectedTheirs + baseline)
                        - baseline)
                }.max() ?? 0
            }()
            let curseCanReverse: Bool =
                curseLoss > 0
                && expectedMine
                    >= expectedTheirs - curseLoss
            // 193-4: 발키리로 기대 동점까지만 가도 체인지
            // 선행 제출을 한다.
            if !opponentEndsBattle, !curseCanReverse,
               expectedMine < expectedTheirs - 0.5,
               expectedMine + bestSingleGain
                   < expectedTheirs + 0.5 {
                if !armedChange,
                   let card = cards.first(where: {
                       $0.effect == .change
                   }) {
                    return .battleCard(cardID: card.id)
                }
                if !armedDuck, !armedChange,
                   let card = cards.first(where: {
                       $0.effect == .duckFeet
                   }) {
                    return .battleCard(cardID: card.id)
                }
            }
            // 이미 크게 앞선 상황에서는 발키리를 아낀다
            // (54회차).
            // 발키리로 역전하면 자기 무장 오리발·체인지·
            // 자폭은 지고 있을 때만 발동하므로 막히지
            // 않는다(78회차). 차이 7 이상으로 밀어 시작
            // 귀환시키는 경우도 쓴다(79회차). 단 상대가
            // 이미 멀리 뒤처져 귀환 손해가 작으면 아낀다.
            // 140회차 4번: 키퍼전 차이 7 귀환은 없다.
            let marginSevenValkyrie: Bool =
                opponentPlayer != nil
                && expectedMine >= expectedTheirs + 2
                && expectedMine < expectedTheirs + 7
                && expectedMine + valkyrieGain
                    >= expectedTheirs + 7
                && ((theirUnit.map {
                        goalDistances[$0.position] ?? Int.max
                    } ?? Int.max)
                        <= (myUnit.map {
                            goalDistances[$0.position]
                                ?? Int.max
                        } ?? Int.max) + 12)
            // 185-7: 발키리로 역전하면 상대 무장 체인지가
            // 새로 발동해 다시 지므로 제출하지 않는다.
            if !opponentEndsBattle,
               !(opponentArmedChange
                   && expectedMine < expectedTheirs
                   && expectedMine + valkyrieGain
                       >= expectedTheirs),
               (!armedDuck && !armedChange
                   && !armedSelfDestruct)
                   || expectedMine + valkyrieGain
                       >= expectedTheirs,
               // 199-4: 이미 앞선 전투에는 발키리를 아낀다
               // (차이 7 귀환 구간 제외).
               expectedMine <= expectedTheirs
                   || marginSevenValkyrie,
               let card = cards.first(where: {
                   $0.effect == .valkyrie
               }) {
                return .battleCard(cardID: card.id)
            }
            // 자기 무장 체인지가 걸린 말에 반지를 내면
            // +1이 먼저 총합에 얹혀 동점이 되거나 교환 뒤
            // 상대에게 넘어간다(48회차). 반지는 다음
            // 전투로 아낀다.
            // 상대 오리발이어도 반지 영구 이득은 남는다.
            // 상대 무장 자폭만 구분한다(90회차). 여유·열세와
            // 무관하게 즉시 소모하지 않고, 접전이거나
            // 참가자 지력이 낮을 때 낸다(91회차).
            let ringWorthwhile: Bool =
                // 139회차 7번: 차이 7 귀환 구간 반지.
                (opponentPlayer != nil
                    && expectedMine >= expectedTheirs + 6
                    && expectedMine < expectedTheirs + 7
                    && myRingGain >= 1)
                || expectedMine < expectedTheirs + 4
                || (myUnit.map {
                    let participant = isAttacker
                        || $0.members.count == 1
                        ? $0.members[0] : $0.members[1]
                    return participant.intellect <= 5
                } ?? false)
            if !opponentArmedSelfDestruct,
               opponentSubmitted != .selfDestruct,
               // 196-3: 반지가 상대 무장 체인지를 새로
               // 발동시켜 역전당하면 내지 않는다.
               !(opponentArmedChange
                   && expectedMine <= expectedTheirs
                   && expectedMine + myRingGain
                       > expectedTheirs),
               ringWorthwhile, myRingGain > 0,
               !armedChange
                   || expectedMine + 1 >= expectedTheirs,
               let card = cards.first(where: {
                   $0.effect == .wisdomRing
               }) {
                // 반지로 고정 주사위 홀짝이 맞아 상대 저주
                // 파괴가 확정되면 내지 않는다. 비고정이면
                // 기대 손실은 반지와 무관하다(43회차).
                let curseLossNow = curseExpectedLoss(
                    submitted: opponentSubmitted,
                    unit: theirUnit, owner: opponentPlayer,
                    targetUnit: myUnit, targetOwner: player,
                    targetAttacking: isAttacker,
                    targetDice: myDice,
                    targetTotal: expectedMine)
                let curseLossAfterRing = curseExpectedLoss(
                    submitted: opponentSubmitted,
                    unit: theirUnit, owner: opponentPlayer,
                    targetUnit: myUnit, targetOwner: player,
                    targetAttacking: isAttacker,
                    targetDice: myDice,
                    // 142회차 5번: 0.5 영구 이득은 즉시
                    // 총합 홀짝을 바꾸지 않는다.
                    targetTotal: expectedMine
                        + (myRingGain >= 1 ? 1 : 0))
                if curseLossAfterRing <= curseLossNow {
                    return .battleCard(cardID: card.id)
                }
            }
            // 상대 저주 뒤에 지게 되면 무장 오리발·체인지가
            // 발동하지 않은 채 카드가 이득이다(50회차).
            let opponentCurseThreat =
                opponentSubmitted == .oddCurse
                || opponentSubmitted == .evenCurse
                || armedActive(theirUnit, .oddCurse,
                               opponentPlayer)
                || armedActive(theirUnit, .evenCurse,
                               opponentPlayer)
            // 체인지가 오리발보다 먼저: 교환으로 역전할 수
            // 있으면 무효화보다 이득이다.
            if expectedMine < expectedTheirs - 0.5,
               !armedChange,
               opponentCurseThreat || !armedDuck,
               let card = cards.first(where: { $0.effect == .change }) {
                return .battleCard(cardID: card.id)
            }
            // 196-4: 저주로 역전 가능하면 오리발이 가로채지 않는다.
            if expectedMine < expectedTheirs - 0.5,
               !armedChange, !curseCanReverse,
               opponentCurseThreat || !armedDuck,
               let card = cards.first(where: { $0.effect == .duckFeet }) {
                return .battleCard(cardID: card.id)
            }
            // 134회차 1번: 앞섰어도 패배 후퇴 경로에
            // 왕폭탄·키퍼가 있으면 오리발 보험을 낸다.
            if expectedMine >= expectedTheirs,
               expectedMine < expectedTheirs + 7,
               !armedDuck, !armedChange,
               let myUnit,
               let card = cards.first(where: {
                   $0.effect == .duckFeet
               }) {
                // 179-7: 이력 항목 수가 아니라 실제 후퇴
                // 칸수 6칸까지 보고, 설치 직후 자기 폭탄은
                // 제외한다. 181-2: 약하고 먼 키퍼는 보험
                // 대상이 아니다.
                var retreatCells: [(NodeRef, Int)] = []
                var spentSteps = 0
                var previousRef = myUnit.position
                for cell in myUnit.history.dropLast()
                    .reversed() {
                    spentSteps += graph.stepCost(
                        from: cell, to: previousRef)
                    previousRef = cell
                    if spentSteps > 6 { break }
                    if spentSteps > 0 {
                        retreatCells.append((cell, spentSteps))
                    }
                }
                let hazard = retreatCells.contains {
                    cell, distance in
                    bombs.contains {
                        graph.sameCell($0.position, cell)
                            && ($0.justInstalledBy != player
                                || ($0.justInstalledUnitID != nil
                                    && $0.justInstalledUnitID
                                        != myUnit.id))
                    } || keepers.contains { keeper in
                        graph.sameCell(keeper.position, cell)
                            && keeperIsHostile(keeper, to: player)
                            && (distance <= 3
                                || Double(effectiveKeeperDefenseDice(
                                    keeper)) * 3.5
                                    >= expectedMine - 3.5)
                    }
                }
                if hazard {
                    return .battleCard(cardID: card.id)
                }
            }
            // 저주는 비등하거나 뒤질 때 쓴다. 자기 무장
            // 체인지가 뒤집을 전투에서는 가로채지 않는다
            // (74회차).
            // 상대 무장 오리발·자폭과 확정 자폭이 있으면
            // 저주 전에 전투가 끝나 카드만 소모된다
            // (76회차). 순서 반지→무장→저주→오리발이다.
            if !armedChange, !opponentEndsBattle,
               // 199-3: 무장 오리발이 구제할 전투에 저주를
               // 먼저 소모하지 않는다.
               !(armedDuck && expectedMine < expectedTheirs),
               !(armedSelfDestruct
                   && expectedMine < expectedTheirs),
               context.selfDestructBy == nil,
               expectedMine < expectedTheirs + 7,
               expectedMine > expectedTheirs - 7,
               opponentSubmitted != .duckFeet {
                var fixedParity: Int? = nil
                if revealedTheirs {
                    // 공개 총합 홀짝에 맞는 저주만 낸다.
                    fixedParity = Int(expectedTheirs) % 2
                } else if let theirUnit, let opponentPlayer,
                   context.fixedDiceCancelled != true,
                   let fixed = fixedDiceCount(
                       unit: theirUnit, attacking: !isAttacker,
                       current: theirDice, player: opponentPlayer) {
                    let participant = !isAttacker
                        || theirUnit.members.count == 1
                        ? theirUnit.members[0] : theirUnit.members[1]
                    let attribute = Self.attributeBonus(
                        member: participant,
                        role: isAttacker ? .wand : .sword,
                        mapAttribute: mapAttribute)
                    let final = theirUnit.effectMagnitude(
                        isAttacker ? .defenseFinal : .attackFinal)
                    var total = max(0, fixed * 6 + attribute + final)
                        + theirUnit.intellectSupport(
                            attacking: !isAttacker,
                            mapAttribute: mapAttribute)
                        + theirUnit.wisdomRingBonus(
                            attacking: !isAttacker)
                    // 반지 이득은 공격 참가자 기준이다
                    // (97회차 1번, 106회차 4번).
                    if opponentSubmitted == .wisdomRing {
                        total += Int(ringGain(
                            owner: opponentPlayer,
                            unit: theirUnit,
                            attacking: !isAttacker))
                    }
                    fixedParity = total % 2
                }
                let curseCards = cards.filter {
                    $0.effect == .oddCurse || $0.effect == .evenCurse
                }
                // 기대 차이 7 이상이면 저주를 아낀다
                // (108회차 4번). 이미 앞선 전투에서는 저주로 차이 7
                // 이상을 만들어 시작 귀환시킬 때만 쓴다
                // (79회차).
                if expectedMine >= expectedTheirs + 4 {
                    // 140회차 4번: 키퍼전 차이 7용 저주 소모 금지.
                    if opponentPlayer == nil {
                        return .passBattle
                    }
                    // 181-1: 지원 하한 아래로는 파괴되지
                    // 않는다(상대 주사위-6 반영 뒤 총합 기준).
                    let curseLoss: Double = min(
                        fixedParity != nil ? 6.0 : 1.75,
                        max(0, expectedTheirs
                            - supportFloor(
                                unit: theirUnit,
                                attacking: !isAttacker)))
                    let foeFarBehind: Bool =
                        opponentPlayer != nil
                        && (theirUnit.map {
                            goalDistances[$0.position]
                                ?? Int.max
                        } ?? Int.max)
                            > (myUnit.map {
                                goalDistances[$0.position]
                                    ?? Int.max
                            } ?? Int.max) + 12
                    if foeFarBehind
                        || expectedMine - expectedTheirs >= 7
                        || expectedMine
                            - (expectedTheirs - curseLoss)
                            < 7 {
                        return .passBattle
                    }
                }
                if let fixedParity {
                    if let card = curseCards.first(where: {
                        ($0.effect == .oddCurse) == (fixedParity == 1)
                    }) {
                        return .battleCard(cardID: card.id)
                    }
                } else if let card = curseCards.first {
                    return .battleCard(cardID: card.id)
                }
            }
            return .passBattle
        case .response:
            if mine < theirs {
                if let card = cards.first(where: { $0.effect == .change }) {
                    return .battleCard(cardID: card.id)
                }
                if let card = cards.first(where: { $0.effect == .duckFeet }) {
                    return .battleCard(cardID: card.id)
                }
                if let card = cards.first(where: {
                    $0.effect == .oddCurse || $0.effect == .evenCurse
                }) {
                    return .battleCard(cardID: card.id)
                }
            }
            return .passBattle
        }
    }


    // 컴퓨터 합류 정책: 기본은 합류한다. 단, 합류하면 이동 주사위
    // 2개가 1개로 줄어드는 경우(이동 주사위 수가 서로 다름)에는
    // 따로 행동하는 편을 택한다.
    private func computerShouldJoin(player: Int, prompt: JoinPrompt) -> Bool {
        guard let active = players[player].units.first(where: { $0.id == prompt.activeUnitID }),
              let candidate = players[player].units.first(where: { $0.id == prompt.candidateUnitID })
        else { return false }
        // 후보 왕폭탄 설치 예외는 앞선 거절 조건보다
        // 우선한다(98회차 4번).
        // 124회차 7번: 가상 착지 평가는 후보(착지) 칸 기준.
        if bombs.contains(where: {
            graph.sameCell($0.position, candidate.position)
                && $0.justInstalledBy == player
                && $0.justInstalledUnitID == candidate.id
        }) {
            return true
        }
        // 132회차 7번: 양쪽 감옥이면 탈출 기회가 준다.
        if candidate.jailedTurns > 0, active.jailedTurns > 0 {
            return false
        }
        // 감옥 후보와 합류하면 파티 전체가 더 오래 갇히므로 피한다.
        if candidate.jailedTurns > active.jailedTurns {
            return false
        }
        // 반대도 마찬가지다(78회차). 활성 말이 감옥이고
        // 후보가 자유면 max 승계로 후보까지 갇힌다.
        if active.jailedTurns > candidate.jailedTurns {
            return false
        }
        let combined = active.members + candidate.members
        // 팀 이동 주사위는 멤버 최솟값이다. 나야트레이
        // 이동 3이 섞여도 최솟값이 유지되면 줄지 않는다
        // (45회차).
        let combinedMoveDice = max(
            1, combined.map(\.moveDice).min() ?? 1)
        // 어느 쪽이든 이동 주사위 2개 단위가 합류로
        // 사라지면 따로 행동하는 편을 택한다.
        // 139회차 5번: 이동 효과 보정까지 본다.
        func effectiveMoveDice(_ unit: UnitState) -> Int {
            unit.moveDiceCount
                + unit.effectMagnitude(.moveDice)
                + unit.effectMagnitude(.goddessShoes)
        }
        let joinedMoveEffect = max(
            active.effectMagnitude(.moveDice)
                + active.effectMagnitude(.goddessShoes),
            candidate.effectMagnitude(.moveDice)
                + candidate.effectMagnitude(.goddessShoes))
        // 186-4: 개수만이 아니라 면수까지 본 기대 이동으로
        // 비교한다(시라노 2d6 + 나야트레이 3d4 = 2d6).
        // 191-6·192-7·193-5: 리더 디스크 보정, 편향
        // 상쇄, 아마게돈 반감까지 기대 이동에 넣는다.
        func moveExpected(dice: Int, sides: Int,
                          leader: Chessman,
                          bias: Int) -> Double {
            var count = max(1, min(4, dice))
            if armageddonAffects(player: player) {
                count = max(1, (count + 1) / 2)
            }
            let perDie: Double
            if bias > 0 {
                perDie = sides == 6 ? 5.0 : 3.5
            } else if bias < 0 {
                perDie = sides == 6 ? 2.0 : 1.5
            } else {
                perDie = sides == 6
                    ? 41.0 / 11.0 : 46.0 / 19.0
            }
            let disc = Self.attributeBonus(
                member: leader, role: .disk,
                mapAttribute: mapAttribute)
            return max(1.0, Double(count) * perDie
                + Double(disc))
        }
        let joinedLeader = Self.joinedMembers(
            active: active.members,
            candidate: candidate.members)[0]
        let joinedBias = active.nextRollBias
                * candidate.nextRollBias < 0
            ? 0
            : (active.nextRollBias != 0
                ? active.nextRollBias
                : candidate.nextRollBias)
        let joinedMoveExpected = moveExpected(
            dice: combinedMoveDice + joinedMoveEffect,
            sides: combined.map(\.moveDiceSides).max() ?? 6,
            leader: joinedLeader, bias: joinedBias)
        let separateMoveExpected = max(
            moveExpected(dice: effectiveMoveDice(active),
                         sides: active.moveDiceSides,
                         leader: active.members[0],
                         bias: active.nextRollBias),
            moveExpected(dice: effectiveMoveDice(candidate),
                         sides: candidate.moveDiceSides,
                         leader: candidate.members[0],
                         bias: candidate.nextRollBias))
        if joinedMoveExpected < separateMoveExpected - 0.01 {
            return false
        }
        // 합류 뒤 모습으로 공격 기대값과 주사위 패널티를 본다.
        // 솔로끼리 합류하면 후보가 공격 위치가 돼 활성 말의
        // 강한 공격이 지력 지원으로 밀릴 수 있고, 후보의
        // 순간이동 영구 패널티는 합류 말 전체에 전파된다.
        var joined = UnitState(
            id: active.id,
            members: Self.joinedMembers(active: active.members,
                                        candidate: candidate.members),
            position: candidate.position, history: active.history,
            jailedTurns: max(active.jailedTurns,
                             candidate.jailedTurns),
            // 활성 편향이 0이면 후보 편향을 상속한다
            // (80회차). 실제 합류와 같은 규칙이다.
            nextRollBias: joinedBias)
        // 실제 합류와 같은 mergeEffects로 종류당 하나만
        // 남겨 무장형 중복 손실을 기대값에 반영한다
        // (86회차).
        joined.effects = Self.mergeEffects(
            active.effects + candidate.effects,
            position: candidate.position, graph: graph)
        joined.permanentDicePenalty = active.permanentDicePenalty
        for (memberID, penalty) in candidate.permanentDicePenalty {
            joined.permanentDicePenalty[memberID, default: 0]
                += penalty
        }
        // 공격/방어 기대값(속성 보정, 고정 주사위, 재굴림
        // 포함)으로 합류 뒤와 따로일 때를 비교한다. 방어
        // 역할 교체로 Block 고정 24가 사라지는 경우도 잡힌다.
        func battleExpectation(_ unit: UnitState) -> Double {
            func side(attacking: Bool) -> Double {
                let participant = attacking
                    || unit.members.count == 1
                    ? unit.members[0] : unit.members[1]
                // 공격/방어 등급 효과와 아마게돈 반감,
                // 최종값 +4까지 실제 전투와 같게 센다
                // (42회차).
                var dice = attacking
                    ? effectiveAttackDice(player: player,
                                          unit: unit)
                    : effectiveDefenseDice(player: player,
                                           unit: unit)
                // 171-8: 무장 발키리는 상대 주사위 대표값
                // 2 기준 +1이다. 대표값 4로 양쪽 +2 고정하면
                // 상대 주사위 1개 전투를 과대평가한다.
                if unit.hasEffect(.valkyrie) {
                    dice = min(6, dice + Self.valkyrieExtraDice(
                        opponentDice: 2))
                }
                let modifier = Self.attributeBonus(
                    member: participant,
                    role: attacking ? .sword : .wand,
                    mapAttribute: mapAttribute)
                    + unit.effectMagnitude(
                        attacking ? .attackFinal
                            : .defenseFinal)
                var total: Double
                if let fixed = fixedDiceCount(
                    unit: unit, attacking: attacking,
                    current: dice, player: player) {
                    total = Double(max(
                        0, fixed * 6 + modifier))
                } else {
                    // 194-5: 주 총합 0 하한 분포.
                    total = Self.flooredMainExpectation(
                        dice: dice, modifier: modifier)
                    if unit.effects.contains(where: {
                        $0.kind == .reroll
                            && $0.sourceMemberID == participant.id
                    }) {
                        total += Self.rerollExpectedGain(dice: dice)
                    }
                }
                total += Double(unit.intellectSupport(
                    attacking: attacking,
                    mapAttribute: mapAttribute))
                total += Double(unit.wisdomRingBonus(
                    attacking: attacking))
                return total
            }
            return side(attacking: true) + side(attacking: false)
        }
        // 합류 뒤 역할 위치가 바뀌어 만충 어빌리티를
        // 영원히 못 쓰게 되면 합류하지 않는다(48회차).
        // 파티는 분리되지 않아 게이지가 그대로 묶인다.
        func roleUsable(member: Chessman,
                        members: [Chessman]) -> Bool {
            guard let index = members.firstIndex(
                where: { $0.id == member.id }) else { return false }
            switch member.ability {
            case .attackA, .attackB, .attackC, .destroy:
                return index == 0
            case .defenseA, .defenseB, .defenseC, .block:
                return members.count == 1 || index == 1
            case .intellectA, .intellectB, .intellectC:
                return members.count == 1 || index != 0
            case .destroyBlock, .reroll, .opponentMinus:
                return index == 0
                    || (members.count > 1 && index == 1)
            default:
                return true
            }
        }
        for unit in [active, candidate] {
            for member in unit.members
            where roleUsable(member: member,
                             members: unit.members)
                && !roleUsable(member: member,
                               members: joined.members) {
                // 만충뿐 아니라 만충 직전(90% 이상)도
                // 합류 뒤 역할 차단으로 영원히 못 쓴다
                // (62회차).
                // 게이지 비율만큼 손실로 본다. 50% 이상이면
                // 합류 뒤 영원히 못 쓰는 손실이 크다
                // (90회차).
                let percent = players[player]
                    .gaugePercent(member: member)
                if percent >= 90 {
                    return false
                }
                if percent >= 50,
                   battleExpectation(joined)
                    <= max(battleExpectation(active),
                           battleExpectation(candidate))
                        + Double(percent) / 10.0 {
                    return false
                }
            }
        }
        // 반대 편향 상쇄: 활성 말 높은 눈 편향이 후보
        // 낮은 눈 편향과 합쳐 사라지는 손실을 본다
        // (58회차).
        // 활성 불운+후보 4리프 상쇄는 이득이라 손실로
        // 보지 않는다(101회차 7번). 종전 조건은
        // 상쇄 방향을 거꾸로 봤다.
        /* || (active.nextRollBias < 0
                && candidate.nextRollBias > 0) */
        if active.nextRollBias > 0
                && candidate.nextRollBias < 0,
           battleExpectation(joined)
               <= max(battleExpectation(active),
                      battleExpectation(candidate)) + 3.5 {
            return false
        }
        // 양쪽 무장 발키리는 합류하면 종류당 하나만
        // 남아 하나가 사라진다(77회차). 그 손실을
        // 기대값 비교에 반영한다.
        if active.hasEffect(.valkyrie),
           candidate.hasEffect(.valkyrie),
           battleExpectation(joined)
               <= max(battleExpectation(active),
                      battleExpectation(candidate)) + 7 {
            return false
        }
        // 같은 칸 상대/키퍼와 즉시 전투하면 합류 뒤
        // 공격 기대값이 이길 전투를 지게 만들 수 있다
        // (63회차).
        // 상대 방어 고정·등급·아마게돈·무장 발키리와 자기
        // 속성·최종값·반지·발키리까지 실제 전투 기대값으로
        // 본다(66회차).
        func sideExpectation(owner: Int, unit: UnitState,
                             attacking: Bool,
                             opponentDice: Int) -> Double {
            var dice: Int = attacking
                ? effectiveAttackDice(player: owner, unit: unit)
                : effectiveDefenseDice(player: owner, unit: unit)
            if unit.hasEffect(.valkyrie) {
                dice = min(6, dice + Self.valkyrieExtraDice(
                    opponentDice: opponentDice))
            }
            let participant: Chessman =
                attacking || unit.members.count == 1
                ? unit.members[0] : unit.members[1]
            let modifier = Self.attributeBonus(
                member: participant,
                role: attacking ? .sword : .wand,
                mapAttribute: mapAttribute)
                + unit.effectMagnitude(
                    attacking ? .attackFinal : .defenseFinal)
            var total: Double
            if let fixed = fixedDiceCount(
                unit: unit, attacking: attacking,
                current: dice, player: owner) {
                total = Double(max(0, fixed * 6 + modifier))
            } else {
                total = Self.flooredMainExpectation(
                    dice: dice, modifier: modifier)
                if unit.effects.contains(where: {
                    $0.kind == .reroll
                        && $0.sourceMemberID == participant.id
                }) {
                    total += Self.rerollExpectedGain(dice: dice)
                }
            }
            total += Double(unit.intellectSupport(
                attacking: attacking,
                mapAttribute: mapAttribute))
            total += Double(unit.wisdomRingBonus(
                attacking: attacking))
            return total
        }
        var foeDefense: Double = 0
        var foeDefenseSeparate: Double = 0
        var foeDefenseTotal: Double = 0
        var foeMaxDice: Int = 0
        var foeFirstDice: Int? = nil
        var foeArmedChange = false
        var foeArmedDuck = false
        var foeArmedSelfDestruct = false
        var foeArmedCurse = false
        var foeArmedOddCurse = false
        var foeArmedEvenCurse = false
        var foeArmedOpponentMinus = false
        var foeFloor: Double = 0
        // 남은 이동이 있으면 통과 중 일반 상대와는
        // 전투가 없다(107회차 7번).
        let passingThrough: Bool = pendingContinuation
            .contains {
                switch $0 {
                case .movement(_, let steps, _),
                     .teleportMovement(_, let steps),
                     .retreat(_, let steps, _):
                    return steps > 0
                default:
                    return false
                }
            }
        // 합류 뒤 Peace는 후보 Peace까지 승계된다.
        let joinedPeace: Bool = active.hasPeace
            || candidate.hasPeace
        // 133회차 4번: 같은 칸 왕폭탄이면 거절해 후보를 남긴다.
        // 138회차 4번: 활성 말 설치 예외면 거절하지 않는다.
        if bombs.contains(where: {
            graph.sameCell($0.position, candidate.position)
                && $0.justInstalledUnitID != active.id
                && $0.justInstalledUnitID != candidate.id
        }) {
            return false
        }
        // 136회차 7번: 패배 후퇴 마지막 칸 상대는 즉시
        // 전투 상대로 세지 않는다.
        let joinAfterRetreat = pendingContinuation.contains {
            if case .encounter(_, _, _, let retreating) = $0 {
                return retreating
            }
            return false
        }
        for other in players.indices
        where other != player && !sameTeam(other, player) {
            for foe in players[other].units
            where !joinAfterRetreat
                && graph.sameCell(foe.position, candidate.position)
                // 133회차 5번: 건너뛰기 키 상대 제외.
                && !skipEncounterKeys.contains(
                    skipKey(unitPlayer: other,
                            unitID: foe.id, attacker: player))
                // 강제 전투(싸움 타일·Raider·Keeper 오라)는
                // Peace를 무시한다(76회차).
                && (tile(at: candidate.position) == .arena
                    || joined.hasEffect(.raiderAura)
                    || foe.hasEffect(.raiderAura)
                    || foe.keeperAuraActive(graph: graph)
                    || tile(at: candidate.position).isWarp
                    || (!passingThrough
                        && !foe.hasPeace && !joinedPeace)) {
                // 상대 발키리 복사는 합류 뒤 공격 주사위
                // 기준이다(106회차 5번).
                let foeValue = sideExpectation(
                    owner: other, unit: foe,
                    attacking: false,
                    opponentDice: effectiveAttackDice(
                        player: player, unit: joined))
                foeDefense = max(foeDefense, foeValue)
                foeDefenseSeparate = max(
                    foeDefenseSeparate,
                    sideExpectation(
                        owner: other, unit: foe,
                        attacking: false,
                        opponentDice: effectiveAttackDice(
                            player: player, unit: active)))
                // 연속 전투 누적 위험도 본다(83회차).
                foeDefenseTotal += foeValue
                foeMaxDice = max(
                    foeMaxDice,
                    effectiveDefenseDice(player: other, unit: foe))
                // 142회차 6번: 첫 전투 상대 주사위 기준.
                if foeFirstDice == nil {
                    foeFirstDice = effectiveDefenseDice(
                        player: other, unit: foe)
                }
                // 134회차 2번: 상대 무장형도 본다.
                if foeValue >= foeDefense - 0.001 {
                    foeFloor = Double(foe.intellectSupport(
                        attacking: false,
                        mapAttribute: mapAttribute)
                        + foe.wisdomRingBonus(
                            attacking: false))
                    foeArmedChange = foe.hasEffect(.change)
                    foeArmedDuck = foe.hasEffect(.duckFeet)
                    foeArmedSelfDestruct =
                        foe.hasEffect(.selfDestruct)
                    foeArmedCurse = foe.hasEffect(.oddCurse)
                        || foe.hasEffect(.evenCurse)
                    foeArmedOddCurse = foe.hasEffect(.oddCurse)
                    foeArmedEvenCurse = foe.hasEffect(.evenCurse)
                    foeArmedOpponentMinus = foe
                        .armedBattleEffects(attacking: false)
                        .opponentMinus
                }
            }
        }
        for keeper in keepers
        where graph.sameCell(keeper.position, candidate.position)
            // 138회차 3번: 오리발 건너뛰기 키퍼 제외.
            && !skipEncounterKeys.contains(
                skipKey(keeperID: keeper.id, attacker: player))
            && keeperIsHostile(keeper, to: player) {
            // 190-1: 완드 -2 주 총합 0 하한 분포.
            let keeperModifier = keeper.attribute == .wand
                ? (mapAttribute == .wand ? 2
                    : mapAttribute == .disk ? -2 : 0)
                : 0
            let keeperTotal: Double = Self
                .flooredMainExpectation(
                    dice: effectiveKeeperDefenseDice(keeper),
                    modifier: keeperModifier)
            // 185-8: 키퍼가 가장 강하면 약한 상대의 무장
            // 플래그를 키퍼전에 적용하지 않는다.
            if keeperTotal >= foeDefense {
                foeFloor = 0
                foeArmedChange = false
                foeArmedDuck = false
                foeArmedSelfDestruct = false
                foeArmedCurse = false
                foeArmedOddCurse = false
                foeArmedEvenCurse = false
                foeArmedOpponentMinus = false
            }
            foeDefense = max(foeDefense, keeperTotal)
            foeDefenseTotal += keeperTotal
            foeMaxDice = max(
                foeMaxDice,
                effectiveKeeperDefenseDice(keeper))
            foeFirstDice = effectiveKeeperDefenseDice(keeper)
        }
        if foeDefense > 0 {
            // 발키리 복사 기준은 실제 상대 주사위다
            // (83회차). 고정 4로 보지 않는다.
            func attackExpectation(_ unit: UnitState) -> Double {
                sideExpectation(
                    owner: player, unit: unit, attacking: true,
                    opponentDice: max(1, foeFirstDice ?? foeMaxDice))
            }
            // 134회차 2번: 양쪽 무장 체인지·저주·자폭·
            // 오리발을 즉시 전투 판정에 반영한다.
            var joinedAttack = attackExpectation(joined)
            var foeEffective = foeDefense
            // 175-2: 양쪽 무장 상대 주사위-6 반영.
            // 189-4: 차감 하한은 지원+반지다.
            let joinedFloor = Double(joined.intellectSupport(
                attacking: true, mapAttribute: mapAttribute)
                + joined.wisdomRingBonus(attacking: true))
            if joined.armedBattleEffects(attacking: true)
                .opponentMinus {
                foeEffective = max(foeFloor, foeEffective - 6)
            }
            if foeArmedOpponentMinus {
                joinedAttack = max(
                    joinedFloor, joinedAttack - 6)
            }
            // 186-8: 양쪽 홀짝 저주는 기대 손실 3.5다.
            let joinedCurseLoss: Double =
                joined.hasEffect(.oddCurse)
                    && joined.hasEffect(.evenCurse) ? 3.5
                : (joined.hasEffect(.oddCurse)
                    || joined.hasEffect(.evenCurse)
                    ? 1.75 : 0)
            foeEffective = max(
                foeFloor, foeEffective - joinedCurseLoss)
            if foeArmedOddCurse && foeArmedEvenCurse {
                joinedAttack = max(
                    joinedFloor, joinedAttack - 3.5)
            } else if foeArmedCurse {
                joinedAttack = max(
                    joinedFloor, joinedAttack - 1.75)
            }
            // 193-6: 체인지는 한 라운드 한 번만 적용된다.
            var changeApplied = false
            if joined.hasEffect(.change),
               joinedAttack < foeEffective {
                joinedAttack = foeEffective + 0.5
                changeApplied = true
            }
            if joined.hasEffect(.duckFeet),
               joinedAttack < foeEffective {
                joinedAttack = foeEffective
            }
            if foeArmedChange, !changeApplied,
               foeEffective < joinedAttack {
                foeEffective = joinedAttack + 0.5
            }
            if foeArmedSelfDestruct,
               foeEffective < joinedAttack {
                joinedAttack = foeEffective - 1
            }
            if foeArmedDuck, foeEffective < joinedAttack {
                joinedAttack = foeEffective
            }
            if joinedAttack < foeEffective,
               max(attackExpectation(active),
                   attackExpectation(candidate))
                   >= foeDefenseSeparate {
                return false
            }
            if foeDefenseTotal > foeDefense + 7,
               attackExpectation(joined)
                < foeDefenseTotal / 2 {
                return false
            }
        }
        let joinedExpectation = battleExpectation(joined)
        let separateExpectation = max(
            battleExpectation(active),
            battleExpectation(candidate))
        if joinedExpectation + 3.5 < separateExpectation {
            return false
        }
        // 179-3: 활성·후보 중 강한 쪽 단독 합과 비교하고
        // 양쪽 패널티를 모두 본다. 합류 기대값이 충분히
        // 높으면 거절하지 않는다.
        let diceDrop = max(
            active.attackDiceCount + active.defenseDiceCount,
            candidate.attackDiceCount
                + candidate.defenseDiceCount)
            - (joined.attackDiceCount + joined.defenseDiceCount)
        if (active.totalDicePenalty > 0
                || candidate.totalDicePenalty > 0),
           diceDrop >= 2,
           joinedExpectation <= separateExpectation + 3.5 {
            return false
        }
        // 후보 왕폭탄 설치 예외는 합류해야 승계된다.
        // 거절하면 폭탄이 활성 말에게 발동하므로 합류를
        // 우선한다(95회차).
        if bombs.contains(where: {
            graph.sameCell($0.position, candidate.position)
                && $0.justInstalledBy == player
                && $0.justInstalledUnitID == candidate.id
        }) {
            return true
        }
        // 분리 상태의 위치 선택지·설치 지점 점유 이점과
        // 어빌리티 타일 판정자 교체, 리더 디스크 보정
        // 변화를 기대값 마진에 반영한다(87·91·93회차).
        var joinMargin = 0.0
        // 124회차 3번: 같은 좌표 다른 NodeRef는 분리 아님.
        if !graph.sameCell(active.position, candidate.position) {
            joinMargin += 1.0
        }
        let activeJudgeEyes = ((active.members.last?
            .successMask ?? 0) & 0x3F).nonzeroBitCount
        let joinedJudgeEyes = ((joined.members.last?
            .successMask ?? 0) & 0x3F).nonzeroBitCount
        if joinedJudgeEyes < activeJudgeEyes {
            joinMargin += Double(activeJudgeEyes
                - joinedJudgeEyes)
        }
        let activeDisk = Self.attributeBonus(
            member: active.members[0], role: .disk,
            mapAttribute: mapAttribute)
        let joinedDisk = Self.attributeBonus(
            member: joined.members[0], role: .disk,
            mapAttribute: mapAttribute)
        if joinedDisk < activeDisk {
            joinMargin += Double(activeDisk - joinedDisk)
        }
        // 140회차 8번: 후보 판정자·디스크 보정 손실도 본다.
        let candidateJudgeEyes = ((candidate.members.last?
            .successMask ?? 0) & 0x3F).nonzeroBitCount
        if joinedJudgeEyes < candidateJudgeEyes {
            joinMargin += Double(candidateJudgeEyes
                - joinedJudgeEyes)
        }
        let candidateDisk = Self.attributeBonus(
            member: candidate.members[0], role: .disk,
            mapAttribute: mapAttribute)
        if joinedDisk < candidateDisk {
            joinMargin += Double(candidateDisk - joinedDisk)
        }
        if joinedExpectation + 3.5
            < separateExpectation + joinMargin {
            return false
        }
        return true
    }

    // MARK: 턴 진행

    private mutating func roll(player: Int) {
        if players[player].jailedTurns > 0 {
            // 감옥 판정 최대 3회. 두 번째 주사위 범위는 시도
            // 횟수가 늘수록 첫 눈 근처로 좁아진다(0x13ca0):
            // 1회 1~6, 2회 첫 눈 ±2, 3회 첫 눈 ±1.
            let attempt = 4 - players[player].jailedTurns
            let a = rng.die(sides: 6)
            let spread = attempt >= 3 ? 1 : (attempt == 2 ? 2 : 5)
            let b = rng.int(in: max(1, a - spread)...min(6, a + spread))
            if a == b {
                players[player].jailedTurns = 0
                log("\(name(player)) 감옥 탈출 판정 성공 (\(a), \(b))",
                    sound: .dice,
                    presentation: present(.dice, player: player,
                                          rolls: [a, b], label: "감옥: 같은 눈이면 탈출"))
            } else {
                players[player].jailedTurns -= 1
                log("\(name(player)) 감옥에 갇혀 있음 (\(a), \(b)), 남은 \(players[player].jailedTurns)턴", sound: .jail,
                    presentation: present(.dice, player: player,
                                          rolls: [a, b], label: "감옥: 같은 눈이면 탈출"))
                endTurn(after: player)
                return
            }
        }

        let unit = players[player].activeUnit
        var diceCount = players[player].moveDiceCount
            + unit.effectMagnitude(.moveDice)
            + unit.effectMagnitude(.goddessShoes)
        diceCount = max(1, min(4, diceCount))
        if armageddonAffects(player: player) {
            // 아마게돈: 주사위 수 올림 절반(0x2710).
            // 팀플레이에서는 사용자 팀을 제외한다.
            diceCount = max(1, (diceCount + 1) / 2)
        }
        let sides = unit.moveDiceSides
        let bias = players[player].nextRollBias
        players[player].nextRollBias = 0
        let rolls = (0..<diceCount).map { _ in biasedDie(sides: sides, bias: bias) }
        // 이동 역할 속성(디스크) 보정. 최소 1칸이다(0x16b80).
        let attributeBonus = Self.attributeBonus(
            member: unit.members[0], role: .disk,
            mapAttribute: mapAttribute)
        let finalBonus = unit.effectMagnitude(.moveFinal) + attributeBonus
        let steps = max(1, rolls.reduce(0, +) + finalBonus)
        if finalBonus != 0 {
            log("\(name(player)) 주사위 \(rolls) + 이동 보정 \(finalBonus) = \(steps)칸",
                sound: .dice,
                presentation: present(.dice, player: player, rolls: rolls,
                                      sides: sides,
                                      label: "주사위 \(rolls) + \(finalBonus) = \(steps)칸"))
        } else {
            log("\(name(player)) 주사위 \(rolls) = \(steps)칸", sound: .dice,
                presentation: present(.dice, player: player, rolls: rolls,
                                      sides: sides,
                                      label: "주사위 \(rolls) = \(steps)칸"))
        }
        continueMovement(player: player, remainingSteps: steps,
                         fromRollStart: true)
    }

    private mutating func biasedDie(sides: Int, bias: Int) -> Int {
        // 4리프/불운: 각 주사위 눈 범위가 정확히 절반으로
        // 제한되고 그 안에서 균일하다(0x9cb8/0x9c9e).
        if bias > 0 {
            return sides == 6 ? rng.int(in: 4...6) : rng.int(in: 3...4)
        }
        if bias < 0 {
            return sides == 6 ? rng.int(in: 1...3) : rng.int(in: 1...2)
        }
        // 일반 이동 주사위는 가중 테이블을 쓴다(0xb4e4).
        // 6면체 가중치 [1,2,2,2,2,2]/11, 4면체 [5,5,5,4]/19.
        if sides == 6 {
            let roll = rng.int(in: 1...11)
            return roll == 1 ? 1 : (roll + 2) / 2
        }
        let roll = rng.int(in: 1...19)
        return roll <= 15 ? (roll + 4) / 5 : 4
    }

    private mutating func continueMovement(player: Int, remainingSteps: Int,
                                           chargesGauge: Bool = true,
                                           fromRollStart: Bool = false) {
        if winner != nil { return }
        if tile(at: players[player].position) == .goal {
            finish(winner: player)
            return
        }
        guard remainingSteps > 0 else {
            land(player: player)
            return
        }
        // 이동을 시작하는 칸에 배치 몬스터/키퍼/폭탄/강제
        // 전투 상대가 이미 있으면 먼저 조우 판정을 한다.
        // 일반 상대 체스맨은 주사위 숫자가 상대 위치보다
        // 크면 그냥 지나가고 위치에 딱 맞게 착지할 때만
        // 전투하므로(사용자 확인 원작 규칙), 출발 칸에
        // 겹친 일반 상대와는 전투 없이 출발한다.
        if hasCellEncounter(player: player, passing: true) {
            encounterCheck(
                player: player,
                rest: [.movement(player: player,
                                  remainingSteps: remainingSteps,
                                  chargesGauge: chargesGauge)],
                movementStart: fromRollStart)
            return
        }
        let options = graph.successors(of: players[player].position)
        if options.isEmpty {
            log("\(name(player)) 더 갈 곳이 없음")
            land(player: player)
            return
        }
        if options.count > 1 {
            branchChargesGauge = chargesGauge
            phase = .awaitingBranch(
                player: player, unit: players[player].activeUnitIndex,
                options: options, remainingSteps: remainingSteps)
            log("\(name(player)) 분기 선택 대기", sound: .branch,
                presentation: present(.branch, player: player,
                                      label: "분기 선택"))
            return
        }
        moveStep(player: player, to: options[0],
                 chargesGauge: chargesGauge,
                 continuation: [.movement(
                    player: player,
                    remainingSteps: remainingSteps
                        - graph.stepCost(
                            from: players[player].position,
                            to: options[0]),
                    chargesGauge: chargesGauge)])
    }

    // 설치한 칸을 떠나면 왕폭탄 설치 직후 예외를 푼다.
    // 일반 이동뿐 아니라 후퇴/귀환/착지 워프도 마찬가지다.
    private mutating func clearJustInstalledBomb(
        player: Int, at destination: NodeRef) {
        let unitID = players[player].activeUnit.id
        for index in bombs.indices
        where bombs[index].justInstalledBy == player
            && (bombs[index].justInstalledUnitID == nil
                || bombs[index].justInstalledUnitID == unitID)
            && !graph.sameCell(bombs[index].position, destination) {
            bombs[index].justInstalledBy = nil
            bombs[index].justInstalledUnitID = nil
        }
    }

    // 이 폭탄이 player의 현재 말에게 발동하는지.
    private func bombTriggers(_ bomb: BombState, player: Int) -> Bool {
        if bomb.justInstalledBy != player { return true }
        guard let unitID = bomb.justInstalledUnitID else {
            return false
        }
        return players[player].activeUnit.id != unitID
    }

    // 텔레포트성 이동(날개/순간이동/FreeWarp/ExWarp). 중간 칸의
    // 조우/합류/폭탄/키퍼/아레나에 개입하지 않고 착지 칸만
    // 처리한다. 분기에서는 경로 선택만 묻는다. 원본 근거는
    // 확정하지 못해 추정으로 둔다(RULES.md 참고).
    private mutating func teleportMovement(player: Int,
                                           remainingSteps: Int,
                                           segmentFrom: NodeRef? = nil) {
        if winner != nil { return }
        let segmentFrom = segmentFrom ?? players[player].position
        guard remainingSteps > 0 else {
            land(player: player)
            return
        }
        let options = graph.successors(of: players[player].position)
        if options.isEmpty {
            land(player: player)
            return
        }
        if options.count > 1 {
            if !graph.sameCell(segmentFrom, players[player].position) {
                log("", presentation: present(
                    .warp, player: player, from: segmentFrom,
                    to: players[player].position, label: "이동"))
            }
            branchTeleport = true
            branchChargesGauge = false
            phase = .awaitingBranch(
                player: player, unit: players[player].activeUnitIndex,
                options: options, remainingSteps: remainingSteps)
            log("\(name(player)) 분기 선택 대기", sound: .branch,
                presentation: present(.branch, player: player,
                                      label: "분기 선택"))
            return
        }
        teleportStep(player: player, to: options[0],
                     remainingSteps: remainingSteps
                        - graph.stepCost(
                            from: players[player].position,
                            to: options[0]),
                     segmentFrom: segmentFrom)
    }

    // 후방 텔레포트성 이동(FreeWarp/ExWarp 음수 parameter).
    // 지나온 경로(history)를 거슬러 가며, 중간 칸 조우/합류에
    // 개입하지 않고 착지 칸만 처리한다. 더미 연결 노드는
    // 칸수를 세지 않는다. 경로가 모자라면 시작 칸에서 멈춘다
    // (원본 근거 미확정, 추정).
    private mutating func teleportBackward(player: Int, steps: Int) {
        if winner != nil { return }
        let from = players[player].position
        var remaining = steps
        // 더미 연결 노드에 주차하지 않는다(79회차).
        // 칸수를 다 써도 더미면 한 칸 더 거슬러 간다.
        while remaining > 0
            || graph.isDummyConnector(
                players[player].position),
              players[player].history.count > 1 {
            let previous = players[player].position
            players[player].history.removeLast()
            let destination = players[player].history.last ?? graph.start
            players[player].position = destination
            remaining -= graph.stepCost(
                from: destination, to: previous)
            if !graph.sameCell(previous, destination) {
                clearSkipKeys(attacker: player)
            }
            clearJustInstalledBomb(player: player, at: destination)
        }
        log("", presentation: present(.warp, player: player,
                                      from: from,
                                      to: players[player].position,
                                      label: "이동"))
        // 착지 조우/타일 효과 전에 합류부터 판정한다.
        // 일반 이동의 칸마다 합류 -> 조우 순서와 맞춘다.
        // 후방 착지는 타일 효과를 적용하지 않는다.
        // 워프 칸이어도 재발동하지 않는다(50회차).
        attemptJoin(player: player,
                    continuation: [.afterLandMerge(player: player)])
    }

    private mutating func teleportStep(player: Int, to ref: NodeRef,
                                       remainingSteps: Int,
                                       segmentFrom: NodeRef) {
        let from = segmentFrom
        let previous = players[player].position
        players[player].position = ref
        // 같은 좌표 합류 전환에서는 오리발 건너뛰기를
        // 지우지 않는다(50회차).
        if !graph.sameCell(previous, ref) {
            clearSkipKeys(attacker: player)
        }
        if !graph.sameCell(ref, graph.start) {
            players[player].units[players[player].activeUnitIndex]
                .hasLeftStart = true
        }
        players[player].history.append(ref)
        trimHistory(player: player)
        clearJustInstalledBomb(player: player, at: ref)
        if remainingSteps > 0 {
            // 중간 칸은 지나칠 뿐 판정하지 않는다. 연출은
            // 구간 전체를 한 번의 워프로 보여준다.
            teleportMovement(player: player,
                             remainingSteps: remainingSteps,
                             segmentFrom: segmentFrom)
        } else {
            log("", presentation: present(.warp, player: player,
                                          from: from, to: ref,
                                          label: "이동"))
            attemptJoin(player: player,
                        continuation: [.afterWarp(player: player)])
        }
    }

    // 이동 카드/어빌리티로 감옥을 벗어난다. 그 턴의 이동을
    // 대신하므로 다음 주사위 편향(4리프/불운)도 함께 소비한다.
    // 원본 근거 미확정, 추정이다.
    private mutating func escapeJailForMovement(player: Int) {
        // 주사위를 굴리지 않은 이동 효과로 4리프/불운
        // 편향까지 사라지면 안 된다. 감옥 탈출 때만
        // 편향을 함께 소비한다.
        if players[player].jailedTurns > 0 {
            players[player].jailedTurns = 0
            players[player].nextRollBias = 0
            log("\(name(player)) 이동 효과로 감옥 탈출", sound: .warp)
        }
    }

    // 한 칸 이동하고, 그 칸에서 아군과 만나면 합류 선택을 묻는다.
    // 선택이 끝나면 continuation으로 남은 처리를 이어간다.
    private mutating func moveStep(player: Int, to ref: NodeRef,
                                   chargesGauge: Bool = true,
                                   continuation: [Continuation]) {
        let from = players[player].position
        players[player].position = ref
        if !graph.sameCell(from, ref) {
            clearSkipKeys(attacker: player)
        }
        if !graph.sameCell(ref, graph.start) {
            players[player].units[players[player].activeUnitIndex]
                .hasLeftStart = true
        }
        log("",
            presentation: present(.move, player: player,
                                  from: from, to: ref))
        players[player].history.append(ref)
        trimHistory(player: player)
        // 게이지 +1/칸은 일반 전진 이동뿐이다. 카드 이동과
        // 후퇴는 차지 않는다(원본 분석). 전진 타일은 일반
        // 전진으로 충전한다(Dice.dll flag=0 호출).
        pendingStepGaugeCharge = chargesGauge
            && graph.stepCost(from: from, to: ref) > 0
        if pendingStepGaugeCharge == true {
            chargeTeam(player: player,
                       unit: players[player].activeUnit, raw: 1)
        }
        clearJustInstalledBomb(player: player, at: ref)
        // 합류 선택 뒤 폭탄/키퍼/강제 전투를 판정하고 남은 처리를 잇는다.
        attemptJoin(player: player,
                    continuation: [.encounter(player: player, rest: continuation,
                                          retreating: false,
                                          movementStart: false)])
    }

    // MARK: 합류 선택

    private func joinKey(player: Int, activeID: Int, candidateID: Int) -> String {
        "\(player):\(activeID):\(candidateID)"
    }

    // 현재 칸에서 합류 가능한 아군 말이 있으면 선택을 기다린다.
    // 없으면 곧바로 continuation을 실행한다. 시작 지점에서는
    // 전투 패배 후퇴로 되돌아온 경우를 포함해 어느 경로로
    // 도착해도 파티를 맺지 않는다(2026-12-21 사용자 확인).
    private mutating func attemptJoin(player: Int, continuation: [Continuation]) {
        let active = players[player].activeUnit
        if graph.sameCell(active.position, graph.start) {
            execute(continuation)
            return
        }
        let candidate = players[player].units.first {
            $0.id != active.id
                && graph.sameCell($0.position, active.position)
                && active.members.count + $0.members.count <= PartyRules.maxPartySize
                && !declinedJoins.contains(
                    joinKey(player: player, activeID: active.id, candidateID: $0.id))
        }
        guard let candidate else {
            execute(continuation)
            return
        }
        let prompt = JoinPrompt(
            player: player,
            activeUnitID: active.id,
            candidateUnitID: candidate.id,
            activeNames: active.members.map(\.name),
            candidateNames: candidate.members.map(\.name),
            resultingNames: Self.joinedMembers(
                active: active.members,
                candidate: candidate.members).map(\.name))
        pendingContinuation = continuation
        phase = .awaitingJoin(player: player, prompt: prompt)
        log("\(candidateNamesText(prompt))와(과) 만났다. 합류할까?",
            sound: .joinPrompt,
            presentation: present(.joinPrompt, player: player,
                                  label: "\(candidateNamesText(prompt))와(과) 합류할까?"))
    }

    // 합류 뒤 members 순서. 콤비 합류는 먼저 있던 쪽(candidate)이
    // 공격 위치, 이동해 온 쪽(active)이 방어 위치다(0x2be0).
    // 한쪽이 이미 파티면 기존 파티 순서를 유지하고 새 멤버를
    // 뒤에 붙인다. 합류창 이름 순서도 이 순서를 쓴다.
    static func joinedMembers(active: [Chessman],
                              candidate: [Chessman]) -> [Chessman] {
        if active.count == 1 {
            return candidate + active
        }
        return active + candidate
    }

    private func candidateNamesText(_ prompt: JoinPrompt) -> String {
        prompt.candidateNames.joined(separator: ", ")
    }

    private mutating func resolveJoin(player: Int, prompt: JoinPrompt, join: Bool) {
        var continuation = pendingContinuation
        pendingContinuation = []
        // 구세이브 합류창이 시작 지점에 열려 있어도 합류하지 않는다.
        let atStart = players[player].units.first(
            where: { $0.id == prompt.activeUnitID }).map {
                graph.sameCell($0.position, graph.start)
            } ?? false
        if join, !atStart,
           let activeIndex = players[player].units.firstIndex(
               where: { $0.id == prompt.activeUnitID }),
           let candidateIndex = players[player].units.firstIndex(
               where: { $0.id == prompt.candidateUnitID }),
           players[player].units[activeIndex].members.count
               + players[player].units[candidateIndex].members.count
               <= PartyRules.maxPartySize {
            players[player].activeUnitIndex = activeIndex
            players[player].units[activeIndex].hasLeftStart =
                players[player].units[activeIndex].hasLeftStart
                || players[player].units[candidateIndex].hasLeftStart
            players[player].units[activeIndex].members =
                Self.joinedMembers(
                    active: players[player].units[activeIndex].members,
                    candidate: players[player]
                        .units[candidateIndex].members)
            // 후보 말 상태 승계: 감옥은 더 오래 남은 쪽, 편향은
            // 활성 말 우선(반대 편향끼리는 상쇄), 이동 이력은
            // 더 긴 쪽(후퇴 경로 보존), 지속효과는 중첩 규칙으로
            // 합친다. 후보 상태가 합류로 사라지거나 겹치지 않게 한다.
            let candidateUnit = players[player].units[candidateIndex]
            players[player].units[activeIndex].jailedTurns = max(
                players[player].units[activeIndex].jailedTurns,
                candidateUnit.jailedTurns)
            let activeBias =
                players[player].units[activeIndex].nextRollBias
            if activeBias == 0 {
                players[player].units[activeIndex].nextRollBias =
                    candidateUnit.nextRollBias
            } else if candidateUnit.nextRollBias != 0,
                      candidateUnit.nextRollBias != activeBias {
                players[player].units[activeIndex].nextRollBias = 0
            }
            if candidateUnit.history.count
                > players[player].units[activeIndex].history.count {
                var adopted = candidateUnit.history
                // 마지막 원소를 교체하면 직전 칸 후계가
                // 후보 NodeRef뿐이라 인접성 검사가 깨진다.
                // 같은 좌표 활성 위치를 뒤에 붙인다
                // (100회차 2번).
                let activePosition =
                    players[player].units[activeIndex].position
                if adopted.last != activePosition {
                    adopted.append(activePosition)
                }
                if adopted.count > 128 {
                    adopted = Array(adopted.suffix(128))
                }
                players[player].units[activeIndex].history = adopted
            }
            players[player].units[activeIndex].effects = Self.mergeEffects(
                players[player].units[activeIndex].effects
                    + candidateUnit.effects,
                position: players[player].units[activeIndex].position,
                graph: graph)
            for (memberID, penalty)
                in players[player].units[candidateIndex].permanentDicePenalty {
                players[player].units[activeIndex]
                    .permanentDicePenalty[memberID, default: 0] += penalty
            }
            // 이 스텝 이동으로 합류한 후보 멤버도 게이지
            // +1을 받는다(충전은 합류 선택 전에 일어났다).
            if pendingStepGaugeCharge == true {
                for member in candidateUnit.members {
                    addGauge(player: player, member: member, raw: 1)
                }
            }
            // 후보 말이 설치한 왕폭탄의 설치 직후 예외는
            // 합쳐진 말로 승계한다. 안 그러면 설치 멤버를
            // 포함한 파티 전체가 폭탄에 걸린다.
            for index in bombs.indices
            where bombs[index].justInstalledUnitID
                == candidateUnit.id {
                bombs[index].justInstalledUnitID =
                    players[player].units[activeIndex].id
            }
            // 감옥 후보와 합류해 파티가 갇히면 남은 이동은
            // 멈추고 이 칸 착지로 마감한다.
            if candidateUnit.jailedTurns > 0 {
                // 감옥 파티는 착지 전진·워프 타일로 다시
                // 이동하지 않고(land에서 이동 타일 제외),
                // 남은 후퇴도 이어가지 않는다(49회차).
                // 지나가며 합류하면 멈추는 것과 같은 취급이다.
                func stopMovement(
                    _ frames: [Continuation]
                ) -> [Continuation] {
                    frames.flatMap { frame -> [Continuation] in
                        switch frame {
                        case .movement(let framePlayer, let steps, _),
                             .teleportMovement(let framePlayer, let steps):
                            // 174-2: 다른 플레이어의 남은
                            // 이동은 착지로 바꾸지 않는다.
                            guard framePlayer == player else {
                                return [frame]
                            }
                            _ = steps
                            return [.afterWarp(
                                player: framePlayer)]
                        case .retreat(let framePlayer, _, _):
                            // 178-4: 다른 플레이어의 남은
                            // 후퇴 프레임은 삭제하지 않는다.
                            guard framePlayer == player else {
                                return [frame]
                            }
                            return []
                        case .encounter(let framePlayer, let rest,
                                        let retreating,
                                        let movementStart):
                            return [.encounter(
                                player: framePlayer,
                                rest: stopMovement(rest),
                                retreating: retreating,
                                movementStart: movementStart)]
                        default:
                            return [frame]
                        }
                    }
                }
                continuation = stopMovement(continuation)
            }
            players[player].units.remove(at: candidateIndex)
            if candidateIndex < activeIndex {
                players[player].activeUnitIndex = activeIndex - 1
            }
            let names = players[player].party.map(\.name).joined(separator: ", ")
            log("\(name(player)) 파티 합류 (\(names))", sound: .join,
                presentation: present(.join, player: player,
                                      label: "파티 합류"))
        } else {
            declinedJoins.insert(joinKey(
                player: player, activeID: prompt.activeUnitID,
                candidateID: prompt.candidateUnitID))
            log("\(candidateNamesText(prompt))와(과) 합류하지 않고 따로 행동",
                sound: .declineJoin,
                presentation: present(.decline, player: player,
                                      label: "합류하지 않음"))
        }
        // 같은 칸에 또 다른 아군 말이 있으면 이어서 묻고,
        // 없으면 멈춰 있던 처리를 재개한다.
        attemptJoin(player: player, continuation: continuation)
    }

    // 합류 시 지속효과 병합. 말 전체 효과는 종류당 하나(가장
    // 강하고 오래 남은 것, Keeper 오라는 현재 칸 것 우선),
    // 멤버별 효과는 종류+멤버당 하나, 지혜의반지는 누적이라
    // 전부 유지한다.
    static func mergeEffects(_ effects: [TimedEffect],
                             position: NodeRef,
                             graph: RouteGraph) -> [TimedEffect] {
        var out: [TimedEffect] = []
        for effect in effects {
            if effect.kind == .wisdomRing {
                out.append(effect)
                continue
            }
            func sameSlot(_ other: TimedEffect) -> Bool {
                other.kind == effect.kind
                    && (effect.kind.isUnitWide
                        || other.sourceMemberID == effect.sourceMemberID)
                    && !((effect.kind == .fixedAttack
                            || effect.kind == .fixedDefense)
                        && (other.magnitude == 0)
                            != (effect.magnitude == 0))
            }
            // Keeper 오라는 하나만 남긴다. 현재 칸 것이
            // 우선하고, 둘 다 다른 칸이면 오래 남은 쪽이다.
            // 서로 다른 타일 오라가 둘 남으면 어느 타일로
            // 돌아가도 강제 전투가 된다.
            if effect.kind == .keeperAura {
                let effectHere = effect.position.map {
                    graph.sameCell($0, position)
                } ?? false
                if let existingIndex = out.firstIndex(
                    where: sameSlot) {
                    let existing = out[existingIndex]
                    let existingHere = existing.position.map {
                        graph.sameCell($0, position)
                    } ?? false
                    let replace = (effectHere && !existingHere)
                        || (effectHere == existingHere
                            && effect.remainingTurns
                                > existing.remainingTurns)
                    if replace {
                        out[existingIndex] = effect
                    }
                    continue
                }
                out.append(effect)
                continue
            }
            // 완전히 지배되는 효과는 버리고, 강한 단기+
            // 약한 장기처럼 서로 지배하지 않으면 둘 다 남긴다.
            if out.contains(where: {
                sameSlot($0)
                    && $0.magnitude >= effect.magnitude
                    && $0.remainingTurns >= effect.remainingTurns
            }) { continue }
            out.removeAll {
                sameSlot($0)
                    && $0.magnitude <= effect.magnitude
                    && $0.remainingTurns <= effect.remainingTurns
            }
            out.append(effect)
        }
        return out
    }

    private mutating func execute(_ continuation: [Continuation]) {
        guard let first = continuation.first else { return }
        let rest = Array(continuation.dropFirst())
        switch first {
        case .movement(let player, let remaining, let charges):
            // 이동 프레임은 항상 단독으로 쌓인다(rest는 비어 있다).
            continueMovement(player: player, remainingSteps: remaining,
                             chargesGauge: charges)
        case .teleportMovement(let player, let remaining):
            teleportMovement(player: player, remainingSteps: remaining)
            execute(rest)
        case .encounter(let player, let innerRest, let retreating,
                        let movementStart):
            // 183-1: 바깥쪽 남은 프레임도 버리지 않는다.
            encounterCheck(player: player,
                           rest: innerRest + rest,
                           retreating: retreating,
                           movementStart: movementStart)
        case .afterWarp(let player):
            // 워프 도착 칸도 착지 칸이다. 조우 판정과 도착
            // 타일 효과를 land가 다시 적용하되, 워프 자체는
            // 재발동하지 않는다(쌍 워프 왕복 방지).
            land(player: player)
            execute(rest)
        case .afterLandMerge(let player):
            afterLandMerge(player: player)
            execute(rest)
        case .battleAndEnd(let player):
            battleAndEnd(player: player)
            execute(rest)
        case .retreat(let player, let remaining, let voluntary):
            retreat(player: player, steps: remaining,
                    continuation: rest, voluntary: voluntary)
        case .endTurn(let player):
            endTurn(after: player)
            execute(rest)
        }
    }

    private mutating func land(player: Int) {
        pendingStepGaugeCharge = nil
        if winner != nil { return }
        let chain = (landChainCount ?? 0) + 1
        landChainCount = chain
        if chain > 32 {
            // 순환 연쇄로 판단하고 타일 효과를 멈춘다.
            landChainCount = 0
            afterLandMerge(player: player)
            return
        }
        // 착지 칸에 배치된 적/키퍼/폭탄이 있으면 타일 효과
        // (워프/전진 등)보다 먼저 조우 판정을 한다. 이동
        // 마지막 칸은 encounterCheck를 거치지만, 착지 경로가
        // 달라도 적을 무시하고 지나가지 않게 여기서도 막는다.
        // 오리발 무효화 상대는 skipEncounterKeys로 건너뛴다.
        if tile(at: players[player].position) != .goal,
           hasCellEncounter(player: player) {
            encounterCheck(
                player: player,
                rest: [.movement(player: player, remainingSteps: 0,
                                  chargesGauge: true)])
            return
        }
        // 비둘기/Peace로 상대 전투를 피한 착지는 타일 효과
        // (신의저주 등)보다 먼저 이유를 보여준다. 예전에는
        // 저주 로그 뒤에 generic한 회피 로그만 남아 전투가
        // 누락된 것처럼 보였다.
        peaceAvoidanceLogged = nil
        var tile = tile(at: players[player].position)

        // 랜덤 타일은 먼저 변환한다. 후보는 그 맵 타일표에 들어
        // 있는 타일 종류에서 제외 목록을 뺀 것이다(0x7700/0x74f0).
        if tile == .randomOnce || tile == .randomEvery {
            // 더미로 고정되면 영구 무효과 칸이 되므로 제외한다.
            var excluded: Set<TileKind> = [.start, .goal, .warp1,
                .warp3, .warp4, .practice, .randomOnce, .randomEvery,
                .unknown, .dummy]
            if tile == .randomEvery {
                excluded.formUnion([.jail, .clover, .misfortune, .arena])
            }
            var seen: Set<TileKind> = []
            var pool: [TileKind] = []
            for route in graph.routes {
                for node in route
                where !excluded.contains(node.tile)
                    && seen.insert(node.tile).inserted {
                    pool.append(node.tile)
                }
            }
            if pool.isEmpty { pool = [.box] }
            let changed = pool[rng.int(in: 0...(pool.count - 1))]
            if tile == .randomOnce {
                setTileOverride(at: players[player].position, tile: changed)
            }
            log("\(name(player)) 랜덤 타일이 \(changed.rawValue)(으)로 바뀜",
                sound: .tile,
                presentation: present(.tile, player: player,
                                      label: "랜덤 타일"))
            tile = changed
        }
        // 134회차 8번: 랜덤 변환 뒤에 회피 로그를 낸다.
        // 싸움 타일로 바뀌면 강제 전투라 회피가 아니다.
        if tile != .arena {
            logPeaceAvoidanceIfNeeded(player: player)
        }

        if !tile.isWarp { consecutiveWarpCount = 0 }
        // 감옥 파티 착지에서는 전진·워프·DOA 이동 타일을
        // 적용하지 않는다(49회차). 감옥 후보와 합류한
        // 착지에서 다시 이동·게이지 충전되지 않게 한다.
        if players[player].jailedTurns > 0,
           tile == .forward3 || tile == .forward4
            || tile.isWarp || tile == .doa {
            afterLandMerge(player: player)
            return
        }
        switch tile {
        case .goal:
            finish(winner: player)
            return
        case .warp1, .warp3, .warp4:
            let node = graph.node(players[player].position)
            let target = graph.linkTarget(node)
            let chain = (consecutiveWarpCount ?? 0) + 1
            // 워프는 한 번만 발동한다. 워프1/워프3은 같은 종류끼리
            // 쌍으로 연결돼 있어 도착 칸에서 다시 발동하면 A↔B를
            // 왕복한다(실기기 로그 16회 반복 확인). 도착 칸이
            // 워프 타일이어도 재발동하지 않고 착지로 마감한다.
            // 174-3: 도착점이 더미 연결 노드면 후계 노드를
            // 따라 실제 칸까지 통과시킨다.
            var resolvedTarget = target
            var warpPath: [NodeRef] = []
            var guardCount = 0
            while graph.contains(resolvedTarget),
                  graph.node(resolvedTarget).linkType == 12,
                  self.tile(at: resolvedTarget) == .dummy,
                  guardCount < 32 {
                warpPath.append(resolvedTarget)
                guard let next = graph.successors(
                    of: resolvedTarget).first else { break }
                resolvedTarget = next
                guardCount += 1
            }
            let warpTargetValid = graph.contains(resolvedTarget)
                && !(graph.node(resolvedTarget).linkType == 12
                    && self.tile(at: resolvedTarget) == .dummy)
            if warpTargetValid, chain <= 1 {
                consecutiveWarpCount = chain
                let from = players[player].position
                let target = resolvedTarget
                players[player].position = target
                clearSkipKeys(attacker: player)
                clearJustInstalledBomb(player: player, at: target)
                if !graph.sameCell(target, graph.start) {
                    players[player].units[
                        players[player].activeUnitIndex]
                        .hasLeftStart = true
                }
                log("\(name(player)) 워프", sound: .warp,
                    presentation: present(.warp, player: player,
                                          from: from, to: target,
                                          label: "워프"))
                for node in warpPath {
                    players[player].history.append(node)
                }
                players[player].history.append(target)
                trimHistory(player: player)
                attemptJoin(player: player,
                            continuation: [.afterWarp(player: player)])
                return
            }
        case .forward3:
            log("\(name(player)) 3칸 전진", sound: .tile,
                presentation: present(.tile, player: player,
                                      label: "3칸 전진"))
            continueMovement(player: player, remainingSteps: 3)
            return
        case .forward4:
            log("\(name(player)) 4칸 전진", sound: .tile,
                presentation: present(.tile, player: player,
                                      label: "4칸 전진"))
            continueMovement(player: player, remainingSteps: 4)
            return
        case .jail:
            // 감옥 후보와 합류해 남은 턴을 승계한 경우
            // 3턴으로 재설정하지 않는다(83회차).
            if players[player].jailedTurns == 0 {
                players[player].jailedTurns = 3
            }
            log("\(name(player)) 감옥에 갇힘 (3턴)", sound: .jail,
                presentation: present(.tile, player: player,
                                      label: "감옥"))
        case .box:
            // 상자는 먼저 뽑고 나서 소지 한도를 검사한다.
            // 가득이면 카드는 버려지지만 뽑기는 소비된다(0xa550).
            if players[player].cards.count >= Self.maxCards {
                if !cardPool.isEmpty {
                    _ = Self.weightedCard(pool: cardPool, rng: &rng)
                }
                log("\(name(player)) 카드가 가득 차 더 들고 갈 수 없음",
                    sound: .tile,
                    presentation: present(.tile, player: player,
                                          label: "상자"))
            } else {
                drawCards(player: player, count: 1)
            }
        case .blessing:
            // 신의축복은 손패가 정확히 5장이 되게 채운다.
            let drawn = drawCards(player: player,
                                  count: Self.maxCards)
            log("\(name(player)) 신의 축복으로 카드 \(drawn)장 보충",
                sound: .blessing,
                presentation: present(.tile, player: player,
                                      label: "신의 축복"))
        case .curse:
            players[player].cards = []
            log("\(name(player)) 신의 저주로 카드를 전부 잃음", sound: .curse,
                presentation: present(.tile, player: player,
                                      label: "신의 저주"))
        case .ability:
            // 어빌리티 타일(ID 106): 주사위 1개 판정. 팀 마지막
            // 멤버의 성공 눈 마스크(CHR 플래그)에 굴린 눈이
            // 있으면 성공이다(0x14500). 실패해도 굴린 눈/2
            // 내림만큼 팀 전원 원시 게이지가 차고, 성공하면
            // 거기에 추가 100%가 찬다.
            let judge = players[player].party.last
                ?? players[player].leader
            let roll = rng.die(sides: 6)
            // 183-2: 구버전 nil 마스크는 불러오기에서
            // 카탈로그 값으로 복원된다(이미 반영 확인).
            let mask = judge.successMask ?? 0
            chargeTeam(player: player,
                       unit: players[player].activeUnit,
                       raw: roll / 2)
            if mask & (1 << (roll - 1)) != 0 {
                chargeTeamPercent(player: player,
                                  unit: players[player].activeUnit,
                                  percent: 100)
                log("\(name(player)) 어빌리티 판정 성공 (\(roll)), "
                    + "게이지 +\(roll / 2) 후 100%",
                    sound: .ability,
                    presentation: present(.tile, player: player,
                                          rolls: [roll],
                                          label: "어빌리티 판정 성공"))
            } else {
                log("\(name(player)) 어빌리티 판정 실패 (\(roll)), "
                    + "게이지 +\(roll / 2)",
                    sound: .tile,
                    presentation: present(.tile, player: player,
                                          rolls: [roll],
                                          label: "어빌리티 판정 실패"))
            }
        case .soulPool:
            // 소울풀: 판정 없이 팀 전원 게이지 +25%(0xa880).
            chargeTeamPercent(player: player,
                              unit: players[player].activeUnit,
                              percent: 25)
            log("\(name(player)) 소울풀, 어빌리티 게이지 +25%",
                sound: .ability,
                presentation: present(.tile, player: player,
                                      label: "소울풀 게이지 +25%"))
        case .clover:
            players[player].nextRollBias = 1
            log("\(name(player)) 다음 주사위는 높은 눈", sound: .blessing,
                presentation: present(.tile, player: player,
                                      label: "4리프"))
        case .misfortune:
            players[player].nextRollBias = -1
            log("\(name(player)) 다음 주사위는 낮은 눈", sound: .curse,
                presentation: present(.tile, player: player,
                                      label: "불운"))
        case .cup:
            mapAttribute = .cup
            log("맵 속성이 CUP으로 바뀜", sound: .tile,
                presentation: present(.tile, player: player,
                                      label: "맵 속성 CUP"))
        case .sword:
            mapAttribute = .sword
            log("맵 속성이 SWORD로 바뀜", sound: .tile,
                presentation: present(.tile, player: player,
                                      label: "맵 속성 SWORD"))
        case .wand:
            mapAttribute = .wand
            log("맵 속성이 WAND로 바뀜", sound: .tile,
                presentation: present(.tile, player: player,
                                      label: "맵 속성 WAND"))
        case .disk:
            mapAttribute = .disk
            log("맵 속성이 DISK로 바뀜", sound: .tile,
                presentation: present(.tile, player: player,
                                      label: "맵 속성 DISK"))
        case .doa:
            // 왼쪽 2~6, 오른쪽 1~6. 오른쪽이 높으면 실패다(0x14030).
            let a = rng.int(in: 2...6)
            let b = rng.die(sides: 6)
            let diff = b - a
            log("\(name(player)) DOA 판정: 오른쪽이 높으면 실패 (\(a), \(b))", sound: .tile,
                presentation: present(.tile, player: player,
                                      label: "DOA: 오른쪽이 높으면 실패"))
            // 후퇴/귀환 뒤에는 합류창이나 착지 칸 상대 전투를
            // 새로 걸지 않고 턴을 마친다. 후퇴 경로의 키퍼/
            // 폭탄 판정은 retreat가 그대로 한다.
            if diff >= 3 {
                returnToStart(player: player,
                              continuation: [.endTurn(player: player)])
                return
            } else if diff == 1 {
                retreat(player: player, steps: 3,
                        continuation: [.endTurn(player: player)])
                return
            } else if diff == 2 {
                retreat(player: player, steps: 6,
                        continuation: [.endTurn(player: player)])
                return
            }
        case .arena:
            // 전투 시작 이벤트가 .battle 소리를 내므로
            // 아레나 안내에서 같은 소리를 겹치지 않는다.
            log("\(name(player)) 아레나 타일",
                presentation: present(.tile, player: player,
                                      label: "아레나"))
        default:
            break
        }

        afterLandMerge(player: player)
    }

    // 착지 시점 합류 확인 뒤 전투와 턴 종료로 이어진다.
    private mutating func afterLandMerge(player: Int) {
        attemptJoin(player: player,
                    continuation: [.battleAndEnd(player: player)])
    }

    private mutating func battleAndEnd(player: Int) {
        if winner != nil { return }
        // 시작 칸에서는 전투를 걸지 않는다(빌드 #35 피드백).
        if isStartCell(player: player) {
            endTurn(after: player)
            return
        }
        // 착지 칸의 폭탄/키퍼가 먼저, 그다음 같은 칸 상대와 전투한다.
        if checkBomb(player: player) { return }
        if let keeper = keepers.first(where: {
            graph.sameCell($0.position, players[player].position)
                && keeperIsHostile($0, to: player)
                && !skipEncounterKeys.contains(skipKey(keeperID: $0.id, attacker: player))
        }) {
            startBattle(attacker: player, defenderPlayer: nil,
                        defenderUnitID: nil, keeper: keeper,
                        continuation: [.endTurn(player: player)],
                        resumeMovement: nil)
            return
        }
        // 비둘기로 피할 수 있는 상대 뒤에 일반 상대가 겹쳐 있어도
        // 그 상대와는 전투한다. 강제 전투(Raider/Keeper)와
        // 싸움 타일 강제 전투는 비둘기/Peace를 무시한다.
        // 상대가 싸움 타일에 서 있는데 비둘기를 쓴 말이
        // 지나가도 전투해야 한다(2026-12-22 실기기 로그).
        let onArena = tile(at: players[player].position) == .arena
        let candidates = encounterCandidates(player: player)
        let eligible = candidates.filter {
            $0.forced || onArena
                || (!players[player].activeUnit.hasPeace
                    && !$0.unit.hasPeace)
        }
        if let opponent = eligible.first(where: { $0.forced })
            ?? eligible.first {
            startBattle(attacker: player, defenderPlayer: opponent.player,
                        defenderUnitID: opponent.unit.id, keeper: nil,
                        continuation: [.endTurn(player: player)],
                        resumeMovement: nil)
        } else {
            // 착지 타일 효과 전에 이미 회피 이유를 냈으면
            // 중복으로 내지 않는다. 후방 이동처럼 land를
            // 거치지 않은 착지는 여기서 처음 낸다.
            if peaceAvoidanceLogged == true {
                peaceAvoidanceLogged = nil
            } else {
                logPeaceAvoidanceIfNeeded(player: player)
                peaceAvoidanceLogged = nil
            }
            endTurn(after: player)
        }
    }

    // 시작 칸인지. 전원이 겹쳐 출발하는 칸이라 시작
    // 칸에서는 상대 말/키퍼/폭탄 조우를 판정하지 않는다.
    // 한쪽이 출발했거나 시작 칸으로 돌아온 말이어도
    // 마찬가지다. 예외를 미출발 말끼리로 좁혔더니 2턴에
    // 시작 칸에서 전투가 발생했다(빌드 #35 피드백).
    // 원본 DMO 배치 몬스터 501개 중 시작 칸 배치는
    // 0개라, 이 예외로 배치 몬스터를 놓치지 않는다.
    private func isStartCell(player: Int) -> Bool {
        graph.sameCell(players[player].position, graph.start)
    }

    // 이 키퍼가 player와 전투하는지. 맵 배치 몬스터(owner -1)는
    // 항상 전투하고, 자기/같은 팀 소유 키퍼는 전투하지 않는다.
    private func keeperIsHostile(_ keeper: KeeperState,
                                 to player: Int) -> Bool {
        keeper.owner != player
            && !(keeper.owner >= 0 && sameTeam(keeper.owner, player))
    }

    // 후퇴 중 조우 전투/폭탄 뒤에 이어갈 처리. 남은 후퇴는
    // 새 후퇴/귀환으로 대체되므로 버리고, 그 뒤의 원래 처리
    // (공격 측 재조우, 원래 턴 종료 등)를 이어간다. 후퇴
    // 맥락이 아니면 자기 턴 종료다.
    private func afterRetreatEncounterContinuation(
        player: Int, rest: [Continuation]) -> [Continuation] {
        // 후퇴 착지에서 상대 체스맨과 새 전투를 걸지 않는다
        // (65회차). 4칸 전후진 중 키퍼에게 져 후퇴한 착지의
        // afterLandMerge/battleAndEnd는 턴 종료로 바꾼다.
        func stripped(
            _ stack: [Continuation]) -> [Continuation] {
            let kept = stack.filter { frame in
                switch frame {
                case .afterLandMerge(let framePlayer),
                     .battleAndEnd(let framePlayer):
                    return framePlayer != player
                default:
                    return true
                }
            }
            return kept.isEmpty
                ? [.endTurn(player: player)] : kept
        }
        switch rest.first {
        case .retreat(let retreatPlayer, _, _):
            return retreatPlayer == player
                ? stripped(Array(rest.dropFirst()))
                : [.endTurn(player: player)]
        case .encounter:
            return stripped(rest)
        default:
            return [.endTurn(player: player)]
        }
    }

    // 현재 칸의 상대 말 전부. 플레이어당 첫 말만 보면 같은
    // 칸에 겹친 다른 말(강제 전투 말 포함)을 놓치고 지나간다.
    private func encounterCandidates(player: Int)
        -> [(player: Int, unit: UnitState, forced: Bool)] {
        if isStartCell(player: player) { return [] }
        let position = players[player].position
        let raider = players[player].activeUnit.hasEffect(.raiderAura)
        var out: [(player: Int, unit: UnitState, forced: Bool)] = []
        // 같은 팀끼리는 전투하지 않는다(강제 전투 포함).
        for other in players.indices
        where other != player && !sameTeam(other, player) {
            for unit in players[other].units
            where graph.sameCell(unit.position, position)
                && !skipEncounterKeys.contains(skipKey(unitPlayer: other, unitID: unit.id, attacker: player)) {
                // 179-5: 상대 Raider/Keeper 오라도 강제 전투다.
                out.append((other, unit,
                            raider
                                || unit.hasEffect(.raiderAura)
                                || unit.keeperAuraActive(graph: graph)))
            }
        }
        return out
    }

    // 같은 칸 상대가 있는데 비둘기/Peace 때문에 전투가
    // 성립하지 않으면, 누구 효과로 누구를 피했는지 연출과
    // 함께 남긴다. 강제 전투 상대나 싸움 타일이 섞여
    // 실제로 전투할 상대가 있으면 내지 않는다.
    private mutating func logPeaceAvoidanceIfNeeded(player: Int) {
        guard !isStartCell(player: player),
              tile(at: players[player].position) != .goal,
              tile(at: players[player].position) != .arena
        else { return }
        let candidates = encounterCandidates(player: player)
        let moverHasPeace = players[player].activeUnit.hasPeace
        let avoided = candidates.filter {
            !$0.forced && (moverHasPeace || $0.unit.hasPeace)
        }
        let eligible = candidates.filter {
            $0.forced
                || (!moverHasPeace && !$0.unit.hasPeace)
        }
        guard !avoided.isEmpty, eligible.isEmpty else { return }
        let opponentNames = avoided.map { candidate in
            name(candidate.player,
                 unit: players[candidate.player].units
                    .firstIndex(where: {
                        $0.id == candidate.unit.id
                    })
                    ?? players[candidate.player].activeUnitIndex)
        }.joined(separator: ", ")
        let text = moverHasPeace
            ? "\(name(player)) 비둘기 효과로 \(opponentNames)와(과) 전투 회피"
            : "\(opponentNames)의 Peace 효과로 \(name(player))와(과) 전투 회피"
        log(text, sound: .card,
            presentation: present(.card, player: player,
                                  label: "비둘기 전투 회피"))
        peaceAvoidanceLogged = true
    }

    // 현재 칸에 조우 판정이 필요한 상대가 있는지. 비둘기
    // 효과로 피할 수 있는 상대만 있으면 false다.
    // passing(이동 중 통과/출발)이면 일반 상대 체스맨은
    // 판정 대상이 아니다. 배치 몬스터/키퍼/폭탄/강제
    // 전투 상대(Raider/Keeper)와 싸움 타일 상대만 막는다.
    // 단 워프 타일 위에 선 상대는 통과 중에도 막는다.
    // PK 맵 0-7 워프1에 워프해 선 워락을 살라딘2(C)가
    // 같은 칸을 밟고도 그냥 지나간 실기기 보고
    // (2026-12-23) 때문이다. 비둘기/Peace는 그대로 피한다.
    private func hasCellEncounter(player: Int,
                                  passing: Bool = false) -> Bool {
        if isStartCell(player: player) { return false }
        let position = players[player].position
        if bombs.contains(where: {
            graph.sameCell($0.position, position)
                && bombTriggers($0, player: player)
        }) { return true }
        if keepers.contains(where: {
            graph.sameCell($0.position, position)
                && keeperIsHostile($0, to: player)
                && !skipEncounterKeys.contains(skipKey(keeperID: $0.id, attacker: player))
        }) { return true }
        let onArena = tile(at: position) == .arena
        let onWarp = tile(at: position).isWarp
        return encounterCandidates(player: player).contains {
            $0.forced || onArena
                || (!players[player].activeUnit.hasPeace
                    && !$0.unit.hasPeace
                    && (!passing || onWarp))
        }
    }

    // 한 칸 이동 뒤 판정: 골 > 폭탄 > 키퍼 > 상대 말 전투.
    // 맵 배치 몬스터와 소환 키퍼는 못 지나가고 무조건
    // 전투다. 일반 상대 체스맨은 주사위 숫자가 상대
    // 위치보다 크면 그냥 지나가고, 위치에 딱 맞게
    // 착지할 경우에만 전투다(사용자 확인 원작 규칙).
    // 싸움 타일/Raider/Keeper 강제 전투는 통과 중에도
    // 걸리고, 비둘기 효과 중 일반 상대는 착지해도 피한다.
    // 워프 타일 위에 선 일반 상대도 통과 중에 전투한다
    // (2026-12-23 실기기 보고, 비둘기/Peace는 피한다).
    private mutating func encounterCheck(player: Int,
                                         rest: [Continuation],
                                         retreating: Bool = false,
                                         movementStart: Bool = false) {
        pendingStepGaugeCharge = nil
        if winner != nil { return }
        if tile(at: players[player].position) == .goal {
            finish(winner: player)
            return
        }
        // 시작 칸에서는 전투 없이 남은 처리를 이어간다.
        if isStartCell(player: player) {
            execute(rest)
            return
        }
        if checkBomb(player: player,
                     continuation: afterRetreatEncounterContinuation(
                        player: player, rest: rest)) { return }
        let remaining: Int? = {
            if case .movement(_, let steps, _) = rest.first {
                return steps
            }
            return nil
        }()
        // 통과 중인지 착지인지. 이 칸에 들어온 뒤 남은
        // 이동/후퇴가 있으면 통과, 없으면 정확한 착지다.
        // 턴 종료 등 이동이 아닌 후속 처리는 착지로 본다.
        let passing: Bool = {
            switch rest.first {
            case .movement(_, let steps, _),
                 .retreat(_, let steps, _):
                return steps > 0
            default:
                return false
            }
        }()
        if let keeper = keepers.first(where: {
            graph.sameCell($0.position, players[player].position)
                && keeperIsHostile($0, to: player)
                && !skipEncounterKeys.contains(skipKey(keeperID: $0.id, attacker: player))
        }) {
            startBattle(
                attacker: player, defenderPlayer: nil,
                defenderUnitID: nil, keeper: keeper,
                continuation: rest, resumeMovement: remaining,
                loserContinuation: afterRetreatEncounterContinuation(
                    player: player, rest: rest),
                movementStart: movementStart,
                retreating: retreating)
            return
        }
        // 싸움 타일은 지나는 중 상대가 있으면 전투가 강제되고
        // 남은 이동이 취소된다(0x9cf0). 키퍼화가 아니다.
        // 비둘기/Peace를 쓴 말도, 상대가 비둘기/Peace여도
        // 싸움 타일 강제 전투는 피할 수 없다.
        let arenaCandidates = encounterCandidates(player: player)
        // 전투 패배 후퇴로 상대 체스맨 칸에 착지해도 일반
        // 전투는 걸지 않는다(빌드 #83 실기기 피드백).
        // 179-5: 싸움 타일·Raider/Keeper 오라 강제 전투는
        // 후퇴 착지에서도 성립한다.
        if retreating,
           tile(at: players[player].position) != .arena,
           !arenaCandidates.contains(where: { $0.forced }) {
            execute(rest)
            return
        }
        if tile(at: players[player].position) == .arena,
           let opponent = arenaCandidates.first(where: { $0.forced })
            ?? arenaCandidates.first {
            // 전투 시작 이벤트에서만 .battle 소리를 낸다.
            // 조우 로그에도 붙이면 연출 뒤 trailing cue로
            // 같은 1841이 0.05초 뒤 겹쳐 펑 소리가 커진다.
            log("싸움 타일에서 강제 전투")
            // 지나는 중이면 남은 이동은 취소된다. 단 이동을
            // 시작하는 칸의 아레나 전투에서 이기면 아직
            // 굴린 칸을 하나도 안 쓴 상태라 남은 이동을 잇는다.
            let after = movementStart
                ? rest
                : afterRetreatEncounterContinuation(
                    player: player, rest: rest)
            startBattle(attacker: player,
                        defenderPlayer: opponent.player,
                        defenderUnitID: opponent.unit.id, keeper: nil,
                        continuation: after,
                        resumeMovement: movementStart
                            ? remaining : nil,
                        loserContinuation: afterRetreatEncounterContinuation(
                            player: player, rest: rest),
                        movementStart: movementStart)
            return
        }
        // 같은 칸 상대 말을 전부 본다. 비둘기로 피할 수 있는
        // 말 뒤에 강제 전투 말이 겹쳐 있어도 놓치지 않는다.
        let candidates = encounterCandidates(player: player)
        let ordered = candidates.filter { $0.forced }
            + candidates.filter { !$0.forced }
        let onWarp = tile(at: players[player].position).isWarp
        for opponent in ordered {
            if retreating, !opponent.forced,
               tile(at: players[player].position) != .arena {
                continue
            }
            if passing, !opponent.forced, !onWarp {
                continue // 일반 상대 체스맨은 통과한다.
            }
            if !opponent.forced,
               players[player].activeUnit.hasPeace
                || opponent.unit.hasPeace {
                continue // 비둘기 효과 중에는 전투 없이 지나간다.
            }
            log(opponent.forced
                    && players[player].activeUnit.hasEffect(.raiderAura)
                    ? "Raider 어빌리티로 강제 전투"
                    : opponent.forced
                        ? "Keeper 어빌리티로 강제 전투"
                        : passing && onWarp
                            ? "워프 타일 위 상대 체스맨과 전투"
                            : "상대 체스맨과 같은 칸에 착지, 전투")
            startBattle(
                attacker: player,
                defenderPlayer: opponent.player,
                defenderUnitID: opponent.unit.id, keeper: nil,
                continuation: rest, resumeMovement: remaining,
                loserContinuation: afterRetreatEncounterContinuation(
                    player: player, rest: rest),
                movementStart: movementStart)
            return
        }
        execute(rest)
    }

    // 폭탄을 밟으면 시작 지점으로 돌아간다. 후퇴 중이면
    // 원래 턴 종료로 이어지는 continuation을 받는다.
    private mutating func checkBomb(
        player: Int,
        continuation: [Continuation]? = nil) -> Bool {
        // 왕폭탄은 소유자 검사 없이 밟으면 발동한다(0x9290).
        // 설치 직후 그 칸에 서 있는 동안만 예외다.
        guard let index = bombs.firstIndex(where: {
            graph.sameCell($0.position, players[player].position)
                && bombTriggers($0, player: player)
        }) else { return false }
        bombs.remove(at: index)
        log("\(name(player)) 왕폭탄에 걸려 시작 지점으로 돌아감", sound: .curse)
        returnToStart(
            player: player,
            continuation: continuation ?? [.endTurn(player: player)])
        return true
    }

    private mutating func startBattle(attacker: Int, defenderPlayer: Int?,
                                      defenderUnitID: Int?,
                                      keeper: KeeperState?,
                                      continuation: [Continuation],
                                      resumeMovement: Int?,
                                      loserContinuation: [Continuation]? = nil,
                                      movementStart: Bool = false,
                                      retreating: Bool = false) {
        battleContinuation = continuation
        battleLoserContinuation = loserContinuation
            ?? [.endTurn(player: attacker)]
        battleResumeMovement = resumeMovement
        if case .movement(_, _, let charges) = continuation.first {
            battleResumeChargesGauge = charges
        } else {
            battleResumeChargesGauge = nil
        }
        var context = BattleContext(
            attacker: attacker,
            attackerUnitID: players[attacker].activeUnit.id,
            defenderPlayer: defenderPlayer,
            defenderUnitID: defenderUnitID,
            keeperID: keeper?.id,
            keeperName: keeper?.name,
            keeperDefenseDice: keeper?.defenseDice ?? 0,
            keeperObjectID: keeper?.resolvedObjectID,
            keeperOwner: keeper?.owner,
            decisionPlayer: attacker)
        context.keeperAttributeRaw = keeper?.attributeRaw
        context.movementStartBattle = movementStart ? true : nil
        context.retreatingBattle = retreating ? true : nil
        // 방어 측 활성 말도 전투 말로 맞춰 로그/연출 기준을
        // 실제 전투 말과 일치시킨다.
        if let defenderPlayer {
            setActiveUnit(player: defenderPlayer,
                          unitID: defenderUnitID)
        }
        // 고정 주사위 여부를 굴리기 전부터 읽을 수 있게 채운다.
        // 정확한 개수는 발키리까지 반영해 굴릴 때 확정한다.
        let attackerUnit = players[attacker].activeUnit
        context.attackerFixedDice = fixedDiceCount(
            unit: attackerUnit, attacking: true,
            current: effectiveAttackDice(player: attacker,
                                         unit: attackerUnit),
            player: attacker) != nil
        if let defenderPlayer, let defenderUnitID,
           let defenderUnit = players[defenderPlayer].units.first(
            where: { $0.id == defenderUnitID }) {
            context.defenderFixedDice = fixedDiceCount(
                unit: defenderUnit, attacking: false,
                current: effectiveDefenseDice(player: defenderPlayer,
                                              unit: defenderUnit),
                player: defenderPlayer) != nil
        } else {
            context.defenderFixedDice = false
        }
        if let keeper {
            context.effectiveKeeperDefenseDice =
                effectiveKeeperDefenseDice(keeper)
        }
        phase = .awaitingBattle(player: attacker, context: context)
        var battleStart = present(.battle, player: attacker,
                                  label: "전투 시작")
        battleStart.battleDefenderPlayer = defenderPlayer
        battleStart.battleDefenderUnitID = defenderUnitID
        battleStart.battleKeeperID = keeper?.id
        battleStart.battleKeeperName = keeper?.name
        battleStart.battleKeeperDefenseDice =
            keeper?.defenseDice ?? 0
        battleStart.battleKeeperObjectID = keeper?.resolvedObjectID
        log("전투 시작: \(name(attacker)) vs "
            + (keeper?.name ?? defenderPlayer.map { name($0) } ?? "상대"),
            sound: .battle,
            presentation: battleStart)
    }

    private mutating func passBattle(player: Int) {
        guard case .awaitingBattle(_, var context) = phase else { return }
        log("\(name(player)) 전투 카드 안 냄")
        advanceBattle(context: &context)
    }

    private mutating func useBattleCard(player: Int, cardID: Int) -> Bool {
        guard case .awaitingBattle(let current, var context) = phase,
              current == player,
              !context.usedCardPlayers.contains(player),
              let index = players[player].cards.firstIndex(
                  where: { $0.id == cardID }),
              battleCardUsable(player: player,
                               card: players[player].cards[index],
                               context: context)
        else { return false }
        let card = players[player].cards.remove(at: index)
        context.usedCardPlayers.insert(player)
        // 분류 4(발키리/자폭)는 굴리기 전, 분류 8/9/11(반지/
        // 홀짝/오리발/체인지)은 제출해 두고 굴린 뒤 자동
        // 발동한다. 조건이 안 맞으면 그대로 소모된다.
        switch card.effect {
        case .valkyrie, .selfDestruct:
            var applied = context.appliedBattleCardIDs ?? [:]
            applied[player] = card.id
            context.appliedBattleCardIDs = applied
            applyBattleEffect(effect: card.effect, player: player,
                              context: &context, source: card.name)
        default:
            var submitted = context.submittedEffects ?? [:]
            submitted[player] = card.effect.rawValue
            context.submittedEffects = submitted
            var submittedIDs = context.submittedCardIDs ?? [:]
            submittedIDs[player] = card.id
            context.submittedCardIDs = submittedIDs
            log("\(name(player)) \(card.name) 제출", sound: .card,
                presentation: present(.card, player: player,
                                      label: card.name))
        }
        advanceBattle(context: &context)
        return true
    }

    // 저주로 상대 마지막 주사위를 파괴한다. 파괴할 주사위가
    // 없으면 실패이고, 지력 지원/반지 몫은 깎지 않는다.
    // 같은 대상에게 무장+카드 저주가 겹쳐 두 개를 파괴하지
    // 않게 대상별로 한 번만 적용한다.
    private mutating func destroyLastDie(
        context: inout BattleContext, attackerSide: Bool) -> Bool {
        let marker = attackerSide ? "curseDestroyed-defense"
            : "curseDestroyed-attack"
        if context.triggeredEffects.contains(marker) { return false }
        if attackerSide {
            guard let last = context.defenseRolls.last else {
                return false
            }
            context.defenseRolls.removeLast()
            let floor = context.defenseSupportTotal ?? 0
            context.defenseTotal = max(
                floor, context.defenseTotal - last)
        } else {
            guard let last = context.attackRolls.last else {
                return false
            }
            context.attackRolls.removeLast()
            let floor = context.attackSupportTotal ?? 0
            context.attackTotal = max(
                floor, context.attackTotal - last)
        }
        context.triggeredEffects.insert(marker)
        return true
    }

    // 카드/어빌리티 공통 전투 효과 적용. 실제로 발동했으면 true.
    @discardableResult
    private mutating func applyBattleEffect(effect: CardKind.Effect,
                                            player: Int,
                                            context: inout BattleContext,
                                            source: String,
                                            bypassParityCheck: Bool = false)
        -> Bool {
        let isAttacker = player == context.attacker
        switch effect {
        case .valkyrie:
            if isAttacker { context.attackerValkyrie = true }
            else { context.defenderValkyrie = true }
            // 동점 재대결에서 적용 카드 기록이 비워져도
            // 발키리 출처가 남게 마커를 찍는다(50회차).
            context.triggeredEffects.insert(
                "valkyrie-\(player)")
            log("\(name(player)) \(source) 사용: 상대 주사위 절반 복사",
                sound: .card,
                presentation: present(.card, player: player, label: source))
            return true
        case .selfDestruct:
            context.selfDestructBy = player
            log("\(name(player)) \(source) 사용: 자폭", sound: .battle,
                presentation: present(.card, player: player, label: source))
            return true
        case .wisdomRing:
            // 참가 체스맨 지력 +1 영구(상한 9). 이번 전투 총합에도
            // 즉시 반영한다. 동점 재대결에서는 총합 계산에 이미
            // 포함되므로 한 번만 적용한다.
            let marker = "wisdomRing-\(player)"
            if context.triggeredEffects.contains(marker) {
                return true
            }
            context.triggeredEffects.insert(marker)
            let unitID = isAttacker ? context.attackerUnitID
                : context.defenderUnitID
            if let unitIndex = players[player].units.firstIndex(
                where: { $0.id == unitID }) {
                let unit = players[player].units[unitIndex]
                let participant = isAttacker || unit.members.count == 1
                    ? unit.members[0] : unit.members[1]
                let before = unit.wisdomRingBonus(attacking: isAttacker)
                players[player].units[unitIndex].effects.append(
                    TimedEffect(kind: .wisdomRing,
                                remainingTurns: 999, magnitude: 1,
                                sourceMemberID: participant.id))
                let after = players[player].units[unitIndex]
                    .wisdomRingBonus(attacking: isAttacker)
                if isAttacker {
                    context.attackTotal += after - before
                    context.attackSupportTotal =
                        (context.attackSupportTotal ?? 0)
                        + after - before
                } else {
                    context.defenseTotal += after - before
                    context.defenseSupportTotal =
                        (context.defenseSupportTotal ?? 0)
                        + after - before
                }
            }
            log("\(name(player)) \(source) 사용: 지력 +1 "
                + "(\(context.attackTotal) vs \(context.defenseTotal))",
                sound: .card,
                presentation: present(.card, player: player, label: source))
            return true
        case .change:
            swap(&context.attackTotal, &context.defenseTotal)
            log("\(name(player)) \(source) 사용: 최종값 교환 "
                + "(\(context.attackTotal) vs \(context.defenseTotal))",
                sound: .card,
                presentation: present(.card, player: player, label: source))
            return true
        case .duckFeet:
            let mine = isAttacker ? context.attackTotal
                : context.defenseTotal
            let theirs = isAttacker ? context.defenseTotal
                : context.attackTotal
            if mine < theirs {
                log("\(name(player)) \(source) 사용: 전투 무효화",
                    sound: .card,
                    presentation: present(.card, player: player,
                                          label: source))
                context.selfDestructBy = -2 // 무효화 표시로 재사용한다
                context.nullifiedBy = player
                return true
            }
            log("\(name(player)) \(source) 조건 불충족으로 소모",
                sound: .card)
            return false
        case .oddCurse, .evenCurse:
            let theirs = isAttacker ? context.defenseTotal
                : context.attackTotal
            let matches = bypassParityCheck
                || (effect == .oddCurse
                    ? theirs % 2 == 1 : theirs % 2 == 0)
            guard matches,
                  destroyLastDie(context: &context,
                                 attackerSide: isAttacker) else {
                log("\(name(player)) \(source) 조건 불충족으로 소모",
                    sound: .card)
                return false
            }
            log("\(name(player)) \(source) 사용: 상대 마지막 주사위 파괴 "
                + "(\(context.attackTotal) vs \(context.defenseTotal))",
                sound: .curse,
                presentation: present(.card, player: player, label: source))
            return true
        default:
            return false
        }
    }

    // 결정 순서를 넘긴다. 공격 측 카드+선공 ROLL ->
    // 왼쪽(덮친 쪽) 굴림 공개 -> 방어 측 카드+후공 ROLL ->
    // 오른쪽 굴림 공개 -> 판정. 원본 영상(video4)도 왼쪽
    // 주사위·합계가 먼저 확정된 뒤 오른쪽이 이어진다.
    // 방어 측 카드 결정은 후공 ROLL 단계에 붙어 있어,
    // CPU가 덮치면 플레이어 확인 없이 CPU가 알아서
    // 선공한다(2026-12-22 실기기: "카드 없이 확인"에서
    // 멈춰 선공 CPU가 공격하지 않았다).
    private mutating func advanceBattle(context: inout BattleContext) {
        switch context.stage {
        case .preRoll:
            rollBattle(context: &context)
        case .defenderRoll:
            revealDefenderRoll(context: &context)
        case .response:
            advanceBattleResponse(context: &context)
        }
    }

    private func effectiveAttackDice(player: Int, unit: UnitState) -> Int {
        // 보정 뒤 상한 6, 아마게돈이면 올림 절반(0x2790).
        // 등급 효과는 합류로 참가 위치가 바뀌어도 말에 남는다.
        var count = min(6, unit.attackDiceCount
            + unit.effectMagnitude(.attackDice))
        if armageddonAffects(player: player) {
            count = (count + 1) / 2
        }
        return max(0, count)
    }

    private func effectiveDefenseDice(player: Int, unit: UnitState) -> Int {
        var count = min(6, unit.defenseDiceCount
            + unit.effectMagnitude(.defenseDice))
        if armageddonAffects(player: player) {
            count = (count + 1) / 2
        }
        return max(0, count)
    }

    private mutating func rollBattle(context: inout BattleContext) {
        let attacker = context.attacker
        // 활성 말이 아니라 전투에 참가한 말로 판정한다.
        let attackUnit = players[attacker].units.first {
            $0.id == context.attackerUnitID
        } ?? players[attacker].activeUnit
        var attackDice = effectiveAttackDice(player: attacker, unit: attackUnit)
        var defenseDice: Int
        var defenseUnit: UnitState?
        if let defender = context.defenderPlayer,
           let unitID = context.defenderUnitID,
           let unit = players[defender].units.first(where: { $0.id == unitID }) {
            defenseUnit = unit
            defenseDice = effectiveDefenseDice(player: defender, unit: unit)
        } else {
            // 키퍼/배치 몬스터 방어 주사위도 아마게돈 반감
            // 대상이다(사용자 팀 소유 키퍼는 제외).
            defenseDice = armageddonAffectsKeeper(
                owner: context.keeperOwner)
                ? (context.keeperDefenseDice + 1) / 2
                : context.keeperDefenseDice
            context.effectiveKeeperDefenseDice = defenseDice
        }
        // 발키리: 공격 측 먼저, 방어 측은 복사된 수까지 포함해 복사한다.
        let armedAttackValkyrie = attackUnit.hasEffect(.valkyrie)
            && !context.triggeredEffects.contains("valkyrie-\(attacker)")
        let armedDefenseValkyrie = (defenseUnit?.hasEffect(.valkyrie) ?? false)
            && !(context.defenderPlayer.map {
                context.triggeredEffects.contains("valkyrie-\($0)")
            } ?? true)
        // 발키리 추가 = max(1, 상대 주사위/2), 총 6개 상한(0x11fe0).
        // 양쪽 발키리는 서로 복사된 수까지 다시 복사하지
        // 않게 기본 주사위 수 기준으로 동시에 계산한다.
        let baseAttackDice = attackDice
        let baseDefenseDice = defenseDice
        if context.attackerValkyrie || armedAttackValkyrie {
            attackDice = min(6, attackDice + max(1, baseDefenseDice / 2))
            // 무장 발키리도 전투 플래그로 옮겨 동점 재대결에서
            // 유지한다(재발동 로그/소모는 한 번만).
            context.attackerValkyrie = true
            context.triggeredEffects.insert("valkyrie-\(attacker)")
            if armedAttackValkyrie {
                log("\(name(attacker)) 발키리의창 어빌리티 발동", sound: .ability)
            }
        }
        if context.defenderValkyrie || armedDefenseValkyrie {
            defenseDice = min(6, defenseDice + max(1, baseAttackDice / 2))
            context.defenderValkyrie = true
            context.defenderValkyrieDiceApplied = true
            if let defender = context.defenderPlayer {
                context.triggeredEffects.insert("valkyrie-\(defender)")
                if armedDefenseValkyrie {
                    log("\(name(defender)) 발키리의창 어빌리티 발동",
                        sound: .ability)
                }
            }
        }

        // Destroy/Block/GS는 총합 고정이 아니라 주사위를 전부
        // 6으로 고정한다(0x1744/0x178e). Destroy/Block은 4개
        // (아마게돈 중 2개), GS는 현재 주사위 수만큼이다.
        if context.fixedDiceCancelled != true,
           let fixed = fixedDiceCount(unit: attackUnit, attacking: true,
                                      current: attackDice,
                                      player: attacker) {
            attackDice = fixed
            context.attackerFixedDice = true
            context.attackerFixedDiceCount = fixed
            context.attackRolls = Array(repeating: 6, count: fixed)
        } else {
            context.attackerFixedDice = false
            context.attackerFixedDiceCount = nil
            context.attackRolls = (0..<attackDice).map { _ in rng.die(sides: 6) }
        }
        if context.fixedDiceCancelled != true,
           let defenseUnit,
           let defender = context.defenderPlayer,
           let fixed = fixedDiceCount(unit: defenseUnit,
                                      attacking: false,
                                      current: defenseDice,
                                      player: defender) {
            defenseDice = fixed
            context.defenderFixedDice = true
            context.defenderFixedDiceCount = fixed
            context.defenseRolls = Array(repeating: 6, count: fixed)
        } else {
            context.defenderFixedDice = false
            context.defenderFixedDiceCount = nil
            context.defenseRolls = (0..<defenseDice).map { _ in rng.die(sides: 6) }
        }
        // 주 총합은 역할 속성 보정(공격 검/방어 완드)을 더해
        // 0 이상으로 자른 뒤 지력 지원을 더한다(0x10950).
        let attackBonus = Self.attributeBonus(
                member: attackUnit.members[0], role: .sword,
                mapAttribute: mapAttribute)
            + attackUnit.effectMagnitude(.attackFinal)
        let attackMain = max(0, context.attackRolls.reduce(0, +)
            + attackBonus)
        var attackSupport = attackUnit.intellectSupport(
            attacking: true, mapAttribute: mapAttribute)
            + attackUnit.wisdomRingBonus(attacking: true)
        if attackUnit.members.count == 1 {
            // 솔로 지력 보정+반지 합산도 지력 상한 9를 넘지 않는다.
            attackSupport = min(
                attackSupport,
                max(0, 9 - attackUnit.members[0].intellect))
        }
        context.attackSupportTotal = attackSupport
        context.attackTotal = attackMain + attackSupport
        context.defenseTotal = context.defenseRolls.reduce(0, +)
        var defenseBonus = 0
        var defenseSupport = 0
        if let defender = context.defenderPlayer, let defenseUnit {
            let participant = defenseUnit.members.count > 1
                ? defenseUnit.members[1] : defenseUnit.members[0]
            defenseBonus = Self.attributeBonus(
                    member: participant, role: .wand,
                    mapAttribute: mapAttribute)
                + defenseUnit.effectMagnitude(.defenseFinal)
            let defenseMain = max(0, context.defenseTotal
                + defenseBonus)
            defenseSupport = defenseUnit.intellectSupport(
                attacking: false, mapAttribute: mapAttribute)
                + defenseUnit.wisdomRingBonus(attacking: false)
            if defenseUnit.members.count == 1 {
                defenseSupport = min(
                    defenseSupport,
                    max(0, 9 - defenseUnit.members[0].intellect))
            }
            context.defenseSupportTotal = defenseSupport
            context.defenseTotal = defenseMain + defenseSupport
            _ = defender
        } else if let raw = context.keeperAttributeRaw,
                  let keeperAttribute = ChessmanAttribute(rawValue: raw),
                  keeperAttribute != .none {
            // 배치 몬스터 속성이 있으면 방어 역할(완드)
            // 속성 보정을 같은 규칙으로 적용한다.
            let bonus: Int
            if keeperAttribute == .wand, mapAttribute == .wand {
                bonus = 2
            } else if keeperAttribute == .wand,
                      mapAttribute == .disk {
                bonus = -2
            } else {
                bonus = 0
            }
            defenseBonus = bonus
            context.defenseTotal = max(0, context.defenseTotal + bonus)
            context.defenseSupportTotal = 0
        }
        // 나야트레이 재굴림(원작 외 추가): 무장한 전투에서
        // 상대보다 숫자가 낮게 나오면 자기 주사위를 같은
        // 개수로 한 번 더 굴려 그 결과로 바꾼다. 속성 보정과
        // 지력 지원은 그대로 다시 더한다. 고정 주사위
        // (전부 6)는 다시 굴리면 손해라 제외한다. 양쪽 다
        // 무장했으면 공격 측부터 각 한 번씩 판정한다.
        // 동점 재대결에서도 전투당 한 번씩만 발동한다.
        func rerollArmed(unit: UnitState, participant: Chessman,
                         player: Int,
                         triggered: Set<String>) -> Bool {
            unit.effects.contains {
                $0.kind == .reroll
                    && $0.sourceMemberID == participant.id
            } && !triggered.contains("reroll-\(player)")
        }
        // 제출 카드/무장 효과 판정보다 먼저 발동하므로,
        // 뒤집기(체인지)·무효화(오리발)·자폭이 걸린 전투와
        // 반지/저주 반영 뒤에는 이미 이기는 전투에서는
        // 재굴림을 소모하지 않는다. 최대 재굴림 총합으로도
        // 동점이 불가능하면 역시 발동하지 않는다.
        func submitted(_ player: Int) -> CardKind.Effect? {
            context.submittedEffects?[player]
                .flatMap(CardKind.Effect.init(rawValue:))
        }
        func armedKind(_ unit: UnitState?, _ kind: TimedEffect.Kind,
                       _ player: Int) -> Bool {
            (unit?.hasEffect(kind) ?? false)
                && !context.triggeredEffects.contains(
                    "\(kind)-\(player)")
        }
        func rerollBlocked(player: Int, unit: UnitState) -> Bool {
            // 상대 제출·무장 체인지/오리발/자폭도 재굴림을
            // 소모하지 않는다(71회차).
            let opponent: Int? = player == attacker
                ? context.defenderPlayer : attacker
            let opponentUnit: UnitState? = player == attacker
                ? defenseUnit : attackUnit
            func blockedSide(owner: Int,
                             sideUnit: UnitState?) -> Bool {
                let effect = submitted(owner)
                if effect == .change || effect == .duckFeet {
                    return true
                }
                guard let sideUnit else { return false }
                return armedKind(sideUnit, .change, owner)
                    || armedKind(sideUnit, .duckFeet, owner)
                    || armedKind(sideUnit, .selfDestruct, owner)
            }
            if blockedSide(owner: player, sideUnit: unit) {
                return true
            }
            if let opponent,
               blockedSide(owner: opponent,
                           sideUnit: opponentUnit) {
                return true
            }
            return context.selfDestructBy != nil
        }
        // 반지 +1과 상대 저주 파괴를 반영한 판정용 총합.
        func adjustedTotal(isAttackerSide: Bool) -> Int {
            var total = isAttackerSide
                ? context.attackTotal : context.defenseTotal
            let owner = isAttackerSide
                ? attacker : (context.defenderPlayer ?? -1)
            let opponent = isAttackerSide
                ? (context.defenderPlayer ?? -1) : attacker
            if owner >= 0, submitted(owner) == .wisdomRing {
                // 지력 상한 9에 막힌 반지 +1은 세지 않는다
                // (100회차 8번).
                let unit: UnitState? = isAttackerSide
                    ? attackUnit : defenseUnit
                if let unit {
                    let participant = isAttackerSide
                        || unit.members.count == 1
                        ? unit.members[0] : unit.members[1]
                    let current = participant.intellect
                        + unit.effectMagnitude(
                            .wisdomRing,
                            sourceMemberID: participant.id)
                        + unit.participantIntellectBonus(
                            attacking: isAttackerSide)
                    if current < 9 { total += 1 }
                } else {
                    total += 1
                }
            }
            // 제출 저주뿐 아니라 상대 무장 홀짝 저주 파괴도
            // 판정 총합에 반영한다(67회차).
            if opponent >= 0 {
                var parities: Set<Int> = []
                if let curse = submitted(opponent) {
                    if curse == .oddCurse { parities.insert(1) }
                    if curse == .evenCurse { parities.insert(0) }
                }
                let opponentUnit: UnitState? = isAttackerSide
                    ? defenseUnit : attackUnit
                if let opponentUnit {
                    if armedKind(opponentUnit, .oddCurse,
                                 opponent) {
                        parities.insert(1)
                    }
                    if armedKind(opponentUnit, .evenCurse,
                                 opponent) {
                        parities.insert(0)
                    }
                }
                if parities.contains(total % 2) {
                    let rolls = isAttackerSide
                        ? context.attackRolls
                        : context.defenseRolls
                    let floor = (isAttackerSide
                        ? context.attackSupportTotal
                        : context.defenseSupportTotal) ?? 0
                    total = max(floor,
                                total - (rolls.last ?? 0))
                }
                // 172-4: 상대 무장 상대 주사위-6 반영.
                if let opponentUnit,
                   opponentUnit.armedBattleEffects(
                       attacking: !isAttackerSide).opponentMinus,
                   !context.triggeredEffects.contains(
                       "opponentMinus-\(opponent)") {
                    let floor = (isAttackerSide
                        ? context.attackSupportTotal
                        : context.defenseSupportTotal) ?? 0
                    total = max(floor, total - 6)
                }
            }
            return total
        }
        var attackerRerolled = false
        // 공격 측 최대 총합도 상대 저주 파괴를 뺀다
        // (106회차 7번).
        var attackerCurseParities: Set<Int> = []
        if let defender = context.defenderPlayer {
            if let curse = submitted(defender) {
                if curse == .oddCurse {
                    attackerCurseParities.insert(1)
                }
                if curse == .evenCurse {
                    attackerCurseParities.insert(0)
                }
            }
            if let defenseUnit {
                if armedKind(defenseUnit, .oddCurse, defender) {
                    attackerCurseParities.insert(1)
                }
                if armedKind(defenseUnit, .evenCurse, defender) {
                    attackerCurseParities.insert(0)
                }
            }
        }
        if adjustedTotal(isAttackerSide: true)
            < adjustedTotal(isAttackerSide: false),
           max(attackSupport,
               max(0, attackDice * 6 + attackBonus)
                   + attackSupport
                   - (attackerCurseParities.count > 1 ? 6 : 0)
                   - ((defenseUnit?.armedBattleEffects(
                       attacking: false).opponentMinus
                       ?? false) ? 6 : 0))
            // 반지 상한 증가분만 센다(102회차 5번).
            + (submitted(attacker) == .wisdomRing
                && attackUnit.members[0].intellect
                    + attackUnit.effectMagnitude(
                        .wisdomRing,
                        sourceMemberID: attackUnit.members[0].id)
                    + attackUnit.participantIntellectBonus(
                        attacking: true) < 9 ? 1 : 0)
            >= adjustedTotal(isAttackerSide: false),
           context.attackerFixedDice != true,
           // 178-3: 방어 측이 있으면 후공 카드·발키리
           // 뒤(revealDefenderRoll)에 판정한다.
           context.defenderPlayer == nil,
           !rerollBlocked(player: attacker, unit: attackUnit),
           rerollArmed(unit: attackUnit,
                       participant: attackUnit.members[0],
                       player: attacker,
                       triggered: context.triggeredEffects) {
            attackerRerolled = true
            context.triggeredEffects.insert("reroll-\(attacker)")
            let before = context.attackRolls
            context.attackRolls = (0..<attackDice).map {
                _ in rng.die(sides: 6)
            }
            context.attackTotal = max(
                0, context.attackRolls.reduce(0, +) + attackBonus)
                + attackSupport
            log("\(name(attacker)) 재굴림 어빌리티 발동: "
                + "\(before) -> \(context.attackRolls) "
                + "합 \(context.attackTotal)",
                sound: .ability,
                presentation: present(.ability, player: attacker,
                                      label: "재굴림"))
        }
        // 방어 측 재굴림은 후공 카드 결정 뒤 오른쪽 공개
        // 시점에 발동한다. 카드 결정 전에 결과까지 로그로
        // 공개하지 않는다(57회차). revealDefenderRoll 참고.
        _ = attackerRerolled
        // 전투 게이지: 총합 절반만큼 팀 전원 충전(0x10950).
        // 자폭이 확정되면 충전하지 않으려고, 금액만 기록해
        // 판정 단계로 미룬다. 동점 재대결에서는 중복
        // 충전하지 않는다.
        if context.gaugeCharged != true,
           context.pendingGaugeCharges == nil {
            var pending: [Int: Int] = [
                attacker: max(0, context.attackTotal / 2)
            ]
            if let defender = context.defenderPlayer, defenseUnit != nil {
                pending[defender] = max(0, context.defenseTotal / 2)
            }
            context.pendingGaugeCharges = pending
        }
        // 양쪽 주사위는 공격 측 선공 시점에 함께 확정하되
        // 공개는 왼쪽(덮친 쪽) 먼저, 오른쪽(방어 측)은 그쪽
        // 카드+ROLL 뒤에 한다. 왼쪽 공개 이벤트 문구에
        // 오른쪽 주사위·합계를 싣지 않는다.
        logBattleRoll(context: context, side: 0)
        if let defender = context.defenderPlayer {
            context.stage = .defenderRoll
            context.decisionPlayer = defender
            phase = .awaitingBattle(player: defender,
                                    context: context)
        } else {
            // 키퍼/배치 몬스터는 ROLL을 누를 사람이 없어
            // 왼쪽 공개 뒤 바로 오른쪽 공개로 이어간다.
            revealDefenderRoll(context: &context)
        }
    }

    private mutating func logBattleRoll(
        context: BattleContext, side: Int
    ) {
        let attacker = context.attacker
        let defenderLabel = context.keeperName
            ?? context.defenderPlayer.map { name($0) } ?? "상대"
        // 175-7: 왼쪽 공개 이벤트에는 아직 공개되지 않은
        // 방어 주사위·총합을 싣지 않는다.
        var battlePresentation = present(
            .dice, player: attacker,
            rolls: context.attackRolls,
            secondaryRolls: side == 0
                ? [] : context.defenseRolls,
            primaryTotal: context.attackTotal,
            secondaryTotal: side == 0
                ? nil : context.defenseTotal,
            label: "전투 주사위")
        battlePresentation.primaryFixedDice = context.attackerFixedDice
        battlePresentation.secondaryFixedDice = context.defenderFixedDice
        battlePresentation.primaryFixedDiceCount =
            context.attackerFixedDiceCount
        battlePresentation.secondaryFixedDiceCount =
            context.defenderFixedDiceCount
        battlePresentation.battleDefenderPlayer =
            context.defenderPlayer
        battlePresentation.battleDefenderUnitID =
            context.defenderUnitID
        battlePresentation.battleKeeperID = context.keeperID
        battlePresentation.battleKeeperName = context.keeperName
        battlePresentation.battleKeeperDefenseDice =
            context.effectiveKeeperDefenseDice
            ?? context.keeperDefenseDice
        battlePresentation.battleKeeperObjectID =
            context.keeperObjectID
        battlePresentation.battleRollSide = side
        if side == 0 {
            log("전투 \(name(attacker)) \(context.attackRolls) "
                + "합 \(context.attackTotal)",
                sound: .battle,
                presentation: battlePresentation)
        } else {
            log("전투 \(name(attacker)) \(context.attackRolls) 합 \(context.attackTotal) vs "
                + "\(defenderLabel) \(context.defenseRolls) 합 \(context.defenseTotal)",
                sound: .battle,
                presentation: battlePresentation)
        }
    }

    // 오른쪽(방어 측) ROLL 뒤 공개하고 판정으로 넘긴다.
    private mutating func revealDefenderRoll(
        context: inout BattleContext
    ) {
        // 방어 측이 후공 ROLL 단계에서 발키리의창을 냈으면
        // 추가 주사위를 지금 굴린다. 왼쪽 공개 시점에는
        // 아직 제출 전이라 주사위 수에 반영되지 않았다.
        if context.defenderValkyrie,
           context.defenderValkyrieDiceApplied != true,
           let defender = context.defenderPlayer,
           let unitID = context.defenderUnitID,
           let defenseUnit = players[defender].units.first(
               where: { $0.id == unitID }) {
            // GS(전부 6)는 발키리로 늘린 개수까지 6이 돼
            // 추가 주사위가 생긴다. Destroy/Block(4개
            // 고정)은 증가분이 고정 개수로 교체돼 없다
            // (57회차).
            let hasGS: Bool = context.fixedDiceCancelled != true
                && defenseUnit.effects.contains {
                    $0.kind == .fixedDefense && $0.magnitude == 0
                }
            let fixedFour: Bool =
                context.defenderFixedDice == true && !hasGS
            if !fixedFour {
            let attackUnit = players[context.attacker].units.first {
                $0.id == context.attackerUnitID
            } ?? players[context.attacker].activeUnit
            let baseAttackDice = effectiveAttackDice(
                player: context.attacker, unit: attackUnit)
            // 복사량은 고정 적용 전 기본 방어 주사위 기준이다.
            // GS+Block 고정 4개에 다시 더해 5개가 되지 않게
            // 한다(65회차).
            let baseDefenseDice = effectiveDefenseDice(
                player: defender, unit: defenseUnit)
            // GS+Block 고정 4개면 목표값이 그보다 작아져
            // 고정 개수를 실제보다 작게 기록하지 않는다
            // (105회차 7번).
            let target = max(
                context.defenseRolls.count,
                min(6, baseDefenseDice
                    + max(1, baseAttackDice / 2)))
            while context.defenseRolls.count < target {
                context.defenseRolls.append(
                    hasGS ? 6 : rng.die(sides: 6))
            }
            if hasGS {
                context.defenderFixedDice = true
                context.defenderFixedDiceCount = target
            }
            let participant = defenseUnit.members.count > 1
                ? defenseUnit.members[1] : defenseUnit.members[0]
            let bonus = Self.attributeBonus(
                    member: participant, role: .wand,
                    mapAttribute: mapAttribute)
                + defenseUnit.effectMagnitude(.defenseFinal)
            context.defenseTotal = max(
                0, context.defenseRolls.reduce(0, +) + bonus)
                + (context.defenseSupportTotal ?? 0)
            context.defenderValkyrieDiceApplied = true
            refreshPendingBattleGauge(context: &context, allowIncrease: true) // 107회차 6번
            } else {
                context.defenderValkyrieDiceApplied = true
            }
        }
        // 178-3: 공격 측 재굴림은 방어 측 후공 카드·
        // 발키리 추가 주사위 뒤에 판정한다.
        if let defender = context.defenderPlayer,
           let unitID = context.defenderUnitID,
           let defenseUnit = players[defender].units.first(
               where: { $0.id == unitID }),
           context.attackerFixedDice != true,
           context.selfDestructBy == nil,
           let attackUnit = players[context.attacker].units
               .first(where: {
                   $0.id == context.attackerUnitID
               }) {
            func submittedEffect(
                _ owner: Int
            ) -> CardKind.Effect? {
                context.submittedEffects?[owner]
                    .flatMap(CardKind.Effect.init(rawValue:))
            }
            func armedKind(_ unit: UnitState,
                           _ kind: TimedEffect.Kind,
                           _ owner: Int) -> Bool {
                unit.hasEffect(kind)
                    && !context.triggeredEffects.contains(
                        "\(kind)-\(owner)")
            }
            let blocked: Bool =
                submittedEffect(context.attacker) == .change
                || submittedEffect(context.attacker) == .duckFeet
                || submittedEffect(defender) == .change
                || submittedEffect(defender) == .duckFeet
                || armedKind(attackUnit, .change,
                             context.attacker)
                || armedKind(attackUnit, .duckFeet,
                             context.attacker)
                || armedKind(attackUnit, .selfDestruct,
                             context.attacker)
                || armedKind(defenseUnit, .change, defender)
                || armedKind(defenseUnit, .duckFeet, defender)
                || armedKind(defenseUnit, .selfDestruct,
                             defender)
            func adjusted(isAttackerSide: Bool) -> Int {
                var total: Int = isAttackerSide
                    ? context.attackTotal : context.defenseTotal
                let owner: Int = isAttackerSide
                    ? context.attacker : defender
                let opponent: Int = isAttackerSide
                    ? defender : context.attacker
                if submittedEffect(owner) == .wisdomRing {
                    let unit: UnitState = isAttackerSide
                        ? attackUnit : defenseUnit
                    let participant = isAttackerSide
                        || unit.members.count == 1
                        ? unit.members[0] : unit.members[1]
                    let current = participant.intellect
                        + unit.effectMagnitude(
                            .wisdomRing,
                            sourceMemberID: participant.id)
                        + unit.participantIntellectBonus(
                            attacking: isAttackerSide)
                    if current < 9 { total += 1 }
                }
                var parities: Set<Int> = []
                if let curse = submittedEffect(opponent) {
                    if curse == .oddCurse { parities.insert(1) }
                    if curse == .evenCurse { parities.insert(0) }
                }
                let opponentUnit: UnitState = isAttackerSide
                    ? defenseUnit : attackUnit
                if armedKind(opponentUnit, .oddCurse, opponent) {
                    parities.insert(1)
                }
                if armedKind(opponentUnit, .evenCurse,
                             opponent) {
                    parities.insert(0)
                }
                if parities.contains(total % 2) {
                    let rolls: [Int] = isAttackerSide
                        ? context.attackRolls
                        : context.defenseRolls
                    let floor: Int = (isAttackerSide
                        ? context.attackSupportTotal
                        : context.defenseSupportTotal) ?? 0
                    total = max(floor,
                                total - (rolls.last ?? 0))
                }
                if opponentUnit.armedBattleEffects(
                    attacking: !isAttackerSide).opponentMinus,
                   !context.triggeredEffects.contains(
                       "opponentMinus-\(opponent)") {
                    let floor: Int = (isAttackerSide
                        ? context.attackSupportTotal
                        : context.defenseSupportTotal) ?? 0
                    total = max(floor, total - 6)
                }
                return total
            }
            let bonus: Int = Self.attributeBonus(
                    member: attackUnit.members[0],
                    role: .sword, mapAttribute: mapAttribute)
                + attackUnit.effectMagnitude(.attackFinal)
            // 182-6: 제출 지혜의반지 +1도 최대 총합에 넣는다.
            let ringBonus: Int = {
                guard submittedEffect(context.attacker)
                        == .wisdomRing else { return 0 }
                let participant = attackUnit.members[0]
                let current = participant.intellect
                    + attackUnit.effectMagnitude(
                        .wisdomRing,
                        sourceMemberID: participant.id)
                    + attackUnit.participantIntellectBonus(
                        attacking: true)
                return current < 9 ? 1 : 0
            }()
            var maxTotal: Int =
                max(0, context.attackRolls.count * 6 + bonus)
                + (context.attackSupportTotal ?? 0)
                + ringBonus
            if defenseUnit.armedBattleEffects(
                attacking: false).opponentMinus,
               !context.triggeredEffects.contains(
                   "opponentMinus-\(defender)") {
                maxTotal = max(
                    context.attackSupportTotal ?? 0,
                    maxTotal - 6)
            }
            if !blocked,
               adjusted(isAttackerSide: true)
                   < adjusted(isAttackerSide: false),
               maxTotal >= adjusted(isAttackerSide: false),
               attackUnit.armedBattleEffects(
                   attacking: true).reroll,
               !context.triggeredEffects.contains(
                   "reroll-\(context.attacker)") {
                context.triggeredEffects.insert(
                    "reroll-\(context.attacker)")
                let before: [Int] = context.attackRolls
                context.attackRolls =
                    (0..<context.attackRolls.count).map {
                        _ in rng.die(sides: 6)
                    }
                context.attackTotal = max(
                    0, context.attackRolls.reduce(0, +)
                        + bonus)
                    + (context.attackSupportTotal ?? 0)
                log("\(name(context.attacker)) 재굴림 어빌리티 발동: "
                    + "\(before) -> \(context.attackRolls) "
                    + "합 \(context.attackTotal)",
                    sound: .ability,
                    presentation: present(
                        .ability, player: context.attacker,
                        label: "재굴림"))
                refreshPendingBattleGauge(
                    context: &context, allowIncrease: true)
            }
        }
        // 방어 측 재굴림(나야트레이): 후공 카드 결정이
        // 끝난 뒤, 발키리 추가 주사위까지 포함해 굴리고
        // 오른쪽 공개 로그에 함께 싣는다(57회차).
        if let defender = context.defenderPlayer,
           let unitID = context.defenderUnitID,
           let defenseUnit = players[defender].units.first(
               where: { $0.id == unitID }),
           context.defenderFixedDice != true,
           context.selfDestructBy == nil {
            let participant = defenseUnit.members.count > 1
                ? defenseUnit.members[1] : defenseUnit.members[0]
            func submittedEffect(
                _ owner: Int
            ) -> CardKind.Effect? {
                context.submittedEffects?[owner]
                    .flatMap(CardKind.Effect.init(rawValue:))
            }
            func armedKind(_ unit: UnitState,
                           _ kind: TimedEffect.Kind,
                           _ owner: Int) -> Bool {
                unit.hasEffect(kind)
                    && !context.triggeredEffects.contains(
                        "\(kind)-\(owner)")
            }
            // 상대(공격 측) 제출·무장 체인지/오리발/자폭도
            // 재굴림을 소모하지 않는다(71회차).
            let attackerUnitForReroll: UnitState? =
                players[context.attacker].units.first {
                    $0.id == context.attackerUnitID
                }
            let blocked: Bool =
                submittedEffect(defender) == .change
                || submittedEffect(defender) == .duckFeet
                || submittedEffect(context.attacker) == .change
                || submittedEffect(context.attacker) == .duckFeet
                || armedKind(defenseUnit, .change, defender)
                || armedKind(defenseUnit, .duckFeet, defender)
                || armedKind(defenseUnit, .selfDestruct,
                             defender)
                || (attackerUnitForReroll.map {
                        armedKind($0, .change, context.attacker)
                            || armedKind($0, .duckFeet,
                                         context.attacker)
                            || armedKind($0, .selfDestruct,
                                         context.attacker)
                    } ?? false)
            func adjusted(isAttackerSide: Bool) -> Int {
                var total: Int = isAttackerSide
                    ? context.attackTotal : context.defenseTotal
                let owner: Int = isAttackerSide
                    ? context.attacker : defender
                let opponent: Int = isAttackerSide
                    ? defender : context.attacker
                if submittedEffect(owner) == .wisdomRing {
                    let unit: UnitState? = isAttackerSide
                        ? attackerUnitForReroll : defenseUnit
                    if let unit {
                        let participant = isAttackerSide
                            || unit.members.count == 1
                            ? unit.members[0] : unit.members[1]
                        let current = participant.intellect
                            + unit.effectMagnitude(
                                .wisdomRing,
                                sourceMemberID: participant.id)
                            + unit.participantIntellectBonus(
                                attacking: isAttackerSide)
                        if current < 9 { total += 1 }
                    } else {
                        total += 1
                    }
                }
                // 상대 무장 홀짝 저주 파괴도 반영한다
                // (67회차).
                var parities: Set<Int> = []
                if let curse = submittedEffect(opponent) {
                    if curse == .oddCurse { parities.insert(1) }
                    if curse == .evenCurse { parities.insert(0) }
                }
                let opponentUnit: UnitState? = isAttackerSide
                    ? defenseUnit : attackerUnitForReroll
                if let opponentUnit {
                    if armedKind(opponentUnit, .oddCurse,
                                 opponent) {
                        parities.insert(1)
                    }
                    if armedKind(opponentUnit, .evenCurse,
                                 opponent) {
                        parities.insert(0)
                    }
                }
                if parities.contains(total % 2) {
                    let rolls: [Int] = isAttackerSide
                        ? context.attackRolls
                        : context.defenseRolls
                    let floor: Int = (isAttackerSide
                        ? context.attackSupportTotal
                        : context.defenseSupportTotal) ?? 0
                    total = max(floor,
                                total - (rolls.last ?? 0))
                }
                // 172-4: 상대 무장 상대 주사위-6 반영.
                if let opponentUnit,
                   opponentUnit.armedBattleEffects(
                       attacking: !isAttackerSide).opponentMinus,
                   !context.triggeredEffects.contains(
                       "opponentMinus-\(opponent)") {
                    let floor: Int = (isAttackerSide
                        ? context.attackSupportTotal
                        : context.defenseSupportTotal) ?? 0
                    total = max(floor, total - 6)
                }
                return total
            }
            let bonus: Int = Self.attributeBonus(
                    member: participant, role: .wand,
                    mapAttribute: mapAttribute)
                + defenseUnit.effectMagnitude(.defenseFinal)
            var maxTotal: Int =
                max(0, context.defenseRolls.count * 6 + bonus)
                + (context.defenseSupportTotal ?? 0)
                + (submittedEffect(defender) == .wisdomRing
                    && participant.intellect
                        + defenseUnit.effectMagnitude(
                            .wisdomRing,
                            sourceMemberID: participant.id)
                        + defenseUnit.participantIntellectBonus(
                            attacking: false) < 9 ? 1 : 0)
            // 상대 저주 파괴 뒤 최대 총합으로 본다
            // (106회차 7번). 양쪽 홀짝이면 마지막 주사위
            // 6이 확정 파괴되고, 한쪽이면 홀짝을 피해
            // 1만 낮추면 된다.
            var curseParities: Set<Int> = []
            if let curse = submittedEffect(context.attacker) {
                if curse == .oddCurse { curseParities.insert(1) }
                if curse == .evenCurse { curseParities.insert(0) }
            }
            if let attackerUnitForReroll {
                if armedKind(attackerUnitForReroll, .oddCurse,
                             context.attacker) {
                    curseParities.insert(1)
                }
                if armedKind(attackerUnitForReroll, .evenCurse,
                             context.attacker) {
                    curseParities.insert(0)
                }
            }
            if curseParities.count > 1 {
                maxTotal = max(
                    context.defenseSupportTotal ?? 0,
                    maxTotal - 6)
            } else if curseParities.contains(
                        maxTotal % 2) {
                // 172-6: 지원 하한 아래로 내려가지 않는다.
                maxTotal = max(
                    context.defenseSupportTotal ?? 0,
                    maxTotal - 1)
            }
            if let attackerUnitForReroll,
               attackerUnitForReroll.armedBattleEffects(
                   attacking: true).opponentMinus,
               !context.triggeredEffects.contains(
                   "opponentMinus-\(context.attacker)") {
                maxTotal = max(
                    context.defenseSupportTotal ?? 0,
                    maxTotal - 6)
            }
            if !blocked,
               adjusted(isAttackerSide: false)
                   < adjusted(isAttackerSide: true),
               maxTotal >= adjusted(isAttackerSide: true),
               defenseUnit.effects.contains(where: {
                   $0.kind == .reroll
                       && $0.sourceMemberID == participant.id
               }),
               !context.triggeredEffects.contains(
                   "reroll-\(defender)") {
                context.triggeredEffects.insert("reroll-\(defender)")
                let before: [Int] = context.defenseRolls
                context.defenseRolls =
                    (0..<context.defenseRolls.count).map {
                        _ in rng.die(sides: 6)
                    }
                context.defenseTotal = max(
                    0, context.defenseRolls.reduce(0, +)
                        + bonus)
                    + (context.defenseSupportTotal ?? 0)
                log("\(name(defender)) 재굴림 어빌리티 발동: "
                    + "\(before) -> \(context.defenseRolls) "
                    + "합 \(context.defenseTotal)",
                    sound: .ability,
                    presentation: present(
                        .ability, player: defender,
                        label: "재굴림"))
                refreshPendingBattleGauge(context: &context, allowIncrease: true) // 107회차 6번
            }
        }
        logBattleRoll(context: context, side: 1)
        // 제출 카드/무장 어빌리티 발동 순서는 판정 단계에서
        // 분류 8 반지 -> 어빌리티 -> 9 홀짝 -> 11 오리발/체인지로
        // 처리한다(resolveBattle, Dice.dll 0x10cf0).
        context.stage = .response
        context.decisionPlayer = context.attacker
        // 주사위 결과가 나온 뒤 낼 수 있는 대응 카드가 없으면
        // ROLL을 한 번 더 누르게 하지 않고 바로 판정한다.
        // 원본 참고 영상도 결과 뒤 보정/WIN·LOSE/죽는 연출로
        // 자동 진행한다. 대응 카드가 있을 때만 결정을 기다린다.
        advanceBattleResponse(context: &context,
                              startingWithAttacker: true)
    }

    // 굴린 뒤 카드 결정. 낼 수 있는 카드가 없는 쪽은 건너뛰고,
    // 양쪽 다 없으면(키퍼전 포함) 바로 판정한다.
    private mutating func advanceBattleResponse(
        context: inout BattleContext,
        startingWithAttacker: Bool = false
    ) {
        let attacker = context.attacker
        let defender = context.defenderPlayer
        if startingWithAttacker {
            if hasBattleResponseCard(player: attacker,
                                     context: context) {
                context.decisionPlayer = attacker
                phase = .awaitingBattle(player: attacker,
                                        context: context)
                return
            }
            if let defender,
               hasBattleResponseCard(player: defender,
                                     context: context) {
                context.decisionPlayer = defender
                phase = .awaitingBattle(player: defender,
                                        context: context)
                return
            }
            resolveBattle(context: context)
            return
        }
        // 공격 측이 방금 결정했다. 방어 측 카드가 있을 때만 기다리고,
        // 방어 측까지 결정했으면 바로 판정한다.
        if context.decisionPlayer == attacker, let defender,
           hasBattleResponseCard(player: defender,
                                 context: context) {
            context.decisionPlayer = defender
            phase = .awaitingBattle(player: defender,
                                    context: context)
        } else {
            resolveBattle(context: context)
        }
    }

    private func hasBattleResponseCard(
        player: Int, context: BattleContext
    ) -> Bool {
        guard !context.usedCardPlayers.contains(player),
              players.indices.contains(player) else { return false }
        return players[player].cards.contains {
            battleCardUsable(player: player, card: $0,
                             context: context)
        }
    }

    // 전부 6으로 고정되는 주사위 개수. magnitude 4는
    // Destroy/Block(아마게돈 반감 대상이면 2개), 0은
    // GS(현재 개수)다. 둘 다 있으면 더 많은 쪽을 쓴다.
    private func fixedDiceCount(unit: UnitState, attacking: Bool,
                                current: Int, player: Int) -> Int? {
        let participant = attacking || unit.members.count == 1
            ? unit.members[0] : unit.members[1]
        let kind: TimedEffect.Kind = attacking ? .fixedAttack : .fixedDefense
        // GS(magnitude 0)는 공/방 모두 말 전체에 적용된다.
        // Destroy/Block(magnitude 4)은 참가 멤버 본인만이다.
        let values = unit.effects.filter { effect in
            guard effect.kind == kind else { return false }
            if effect.magnitude == 0 { return true }
            // 베라모드 Destroy+Block도 참가 위치 쪽만 고정한다.
            // 서포트 위치로 밀리면 양쪽 다 닿지 않는다(73회차).
            return effect.sourceMemberID == participant.id
        }.map(\.magnitude)
        guard !values.isEmpty else { return nil }
        return values.map { value in
            value <= 0
                ? current
                : (armageddonAffects(player: player)
                    ? (value + 1) / 2 : value)
        }.max()
    }

    // 전투 게이지 예정량을 현재 총합 기준으로 갱신한다.
    // 카드 효과(반지/저주/체인지)가 반영된 뒤 금액이다.
    private func refreshPendingBattleGauge(
        context: inout BattleContext,
        allowIncrease: Bool = false) {
        guard context.gaugeCharged != true,
              context.pendingGaugeCharges != nil,
              context.gaugePendingLocked != true else { return }
        var pending: [Int: Int] = [
            context.attacker: max(0, context.attackTotal / 2)
        ]
        if let defender = context.defenderPlayer {
            pending[defender] = max(0, context.defenseTotal / 2)
        }
        // 체인지 교환·저주 파괴 뒤 총합으로 충전량이
        // 늘어나지 않게 기존 예정량을 상한으로 둔다.
        // 원본 반영 전후 기준 미확정이라 보수적으로
        // 적용한다(94회차, 부분).
        // 방어 발키리·재굴림으로 늘어난 총합은 예정량에
        // 반영한다(107회차 6번). 체인지·저주 경로는
        // 기존 상한을 유지한다.
        if !allowIncrease,
           let existing = context.pendingGaugeCharges {
            for key in Array(pending.keys) {
                if let old = existing[key] {
                    pending[key] = min(pending[key] ?? 0, old)
                }
            }
        }
        context.pendingGaugeCharges = pending
    }

    // 미뤄 둔 전투 게이지 충전을 실제로 적용한다.
    private mutating func applyPendingBattleGauge(
        context: inout BattleContext) {
        refreshPendingBattleGauge(context: &context)
        guard context.gaugeCharged != true,
              let pending = context.pendingGaugeCharges else { return }
        context.gaugeCharged = true
        context.pendingGaugeCharges = nil
        for (player, raw) in pending.sorted(by: { $0.key < $1.key }) {
            let unitID = player == context.attacker
                ? context.attackerUnitID : context.defenderUnitID
            if let unit = players[player].units.first(
                where: { $0.id == unitID }) {
                chargeTeam(player: player, unit: unit, raw: raw)
            }
        }
    }

    // 자폭 확정 시 상대 카드 선소모 방지: 아직 발동하지 않은
    // 제출 카드와 상대 발키리 카드를 손패로 돌린다. 이미
    // 적용된 지혜의반지(영구 효과)와 자폭 카드 자체는
    // 돌리지 않는다. 전투 게이지 충전 예정량도 버린다.
    private mutating func refundCardsForSelfDestruct(
        context: inout BattleContext, by: Int) {
        context.pendingGaugeCharges = nil
        for (player, cardID) in (context.submittedCardIDs ?? [:])
            .sorted(by: { $0.key < $1.key }) {
            let effect = context.submittedEffects?[player]
                .flatMap(CardKind.Effect.init(rawValue:))
            if effect == .wisdomRing,
               context.triggeredEffects.contains(
                "wisdomRing-\(player)") {
                continue
            }
            if let card = cardPool.first(where: { $0.id == cardID }),
               players[player].cards.count < Self.maxCards {
                players[player].cards.append(card)
                log("\(name(player)) 전투 취소로 \(card.name) 소모 없이 반환",
                    sound: .card)
            }
        }
        context.submittedEffects = nil
        context.submittedCardIDs = nil
        for (player, cardID) in (context.appliedBattleCardIDs ?? [:])
            .sorted(by: { $0.key < $1.key }) where player != by {
            if let card = cardPool.first(where: { $0.id == cardID }),
               card.effect == .valkyrie,
               players[player].cards.count < Self.maxCards {
                players[player].cards.append(card)
                log("\(name(player)) 전투 취소로 \(card.name) 소모 없이 반환",
                    sound: .card)
            }
        }
        context.appliedBattleCardIDs = nil
    }

    private mutating func resolveBattle(context: BattleContext) {
        var context = context
        let attacker = context.attacker
        let continuation = battleContinuation
        let loserContinuation = battleLoserContinuation
            ?? [.endTurn(player: attacker)]
        let resume = battleResumeMovement
        battleContinuation = []
        battleResumeMovement = nil

        // 자폭/무효화는 최종값 판정보다 먼저다.
        if context.selfDestructBy == -2 {
            // 무효화된 전투는 자폭과 같이 게이지를 충전하지
            // 않는다. 아직 발동하지 않은 제출 카드와 상대
            // 발키리만 돌려준다(성공한 오리발/이미 적용된
            // 저주·체인지는 소모).
            refundCardsForSelfDestruct(
                context: &context,
                by: context.nullifiedBy ?? context.attacker)
            battleLoserContinuation = nil
            log("전투 무효화, 아무도 물러나지 않음", sound: .card)
            let skipEncounterKey = context.keeperID.map {
                    skipKey(keeperID: $0, attacker: attacker)
                }
                ?? context.defenderPlayer.map {
                    skipKey(unitPlayer: $0,
                            unitID: context.defenderUnitID ?? -1,
                            attacker: attacker)
                }
            finishBattle(attackerWon: true, attacker: attacker,
                         continuation: continuation,
                         resumeMovement: resume,
                         skipKey: skipEncounterKey,
                         retreating: context.retreatingBattle == true,
                         movementStart:
                            context.movementStartBattle == true)
            return
        }
        if let by = context.selfDestructBy {
            // 상대 카드/게이지를 먼저 소모하지 않는다.
            refundCardsForSelfDestruct(context: &context, by: by)
            battleLoserContinuation = nil
            log("\(name(by)) 자폭으로 양쪽 모두 시작 지점으로", sound: .battle)
            if let keeperID = context.keeperID {
                keepers.removeAll { $0.id == keeperID }
            }
            // 상대 먼저 보내고, 자폭한 쪽이 턴 종료를 이어간다.
            if let defender = context.defenderPlayer, defender != by {
                setActiveUnit(player: defender, unitID: context.defenderUnitID)
                returnToStart(player: defender, continuation: [])
            }
            if by != attacker {
                setActiveUnit(player: attacker, unitID: context.attackerUnitID)
                returnToStart(player: attacker, continuation: [])
            }
            setActiveUnit(player: by,
                          unitID: by == attacker ? context.attackerUnitID
                                                 : context.defenderUnitID)
            // 후퇴 중 조우 전투의 자폭이면 원래 턴 종료로 잇는다.
            returnToStart(player: by,
                          continuation: loserContinuation)
            return
        }

        // 발동 순서(Dice.dll 0x10cf0 분류): 8 지혜의반지 ->
        // 무장 어빌리티 -> 9 홀짝 저주 -> 11 오리발/체인지.
        // 각 분류 안에서는 공격 측 먼저다. 체인지는 출처와
        // 무관하게 한 라운드에 한 번만 적용해 양쪽 체인지가
        // 서로 되돌리며 이중 소모되지 않게 한다.
        var changeApplied = false
        let sides = [attacker, context.defenderPlayer ?? -1]
            .filter { $0 >= 0 }
        func submittedEffect(_ player: Int) -> CardKind.Effect? {
            context.submittedEffects?[player]
                .flatMap(CardKind.Effect.init(rawValue:))
        }
        // 분류 8: 지혜의반지(총합 즉시 반영, 재대결 중복 없음).
        for player in sides where submittedEffect(player) == .wisdomRing {
            applyBattleEffect(effect: .wisdomRing, player: player,
                              context: &context,
                              source: CardKind.Effect.wisdomRing.displayName)
        }
        // 어빌리티 단계: 무장 효과는 전투당 한 번만 발동한다.
        if applyArmedBattleEffects(context: &context,
                                   continuation: continuation,
                                   resumeMovement: resume,
                                   changeApplied: &changeApplied) {
            return // 무효화/자폭이 재귀 호출에서 이미 처리됐다.
        }
        // 분류 9: 홀짝 저주 카드. 양쪽 저주는 서로 파괴한
        // 뒤 총합이 아니라 적용 전 총합 홀짝으로 판정한다.
        let curseSnapshot = (context.attackTotal, context.defenseTotal)
        for player in sides {
            guard let effect = submittedEffect(player),
                  effect == .oddCurse || effect == .evenCurse
            else { continue }
            let theirs = player == attacker
                ? curseSnapshot.1 : curseSnapshot.0
            let matches = effect == .oddCurse
                ? theirs % 2 == 1 : theirs % 2 == 0
            if matches {
                // 174-6: 무장 저주가 이미 파괴해 마커 때문에
                // 제출 저주가 효과를 못 내면 카드를 돌려준다.
                let marker = player == attacker
                    ? "curseDestroyed-defense"
                    : "curseDestroyed-attack"
                if context.triggeredEffects.contains(marker) {
                    if let cardID =
                        context.submittedCardIDs?[player],
                       let card = cardPool.first(
                           where: { $0.id == cardID }),
                       players[player].cards.count
                           < Self.maxCards {
                        players[player].cards.append(card)
                    }
                    context.submittedEffects?[player] = nil
                    context.submittedCardIDs?[player] = nil
                    log("\(name(player)) \(effect.displayName) "
                        + "무장 저주와 겹쳐 소모하지 않음",
                        sound: .card)
                    continue
                }
                applyBattleEffect(effect: effect, player: player,
                                  context: &context,
                                  source: effect.displayName,
                                  bypassParityCheck: true)
            } else {
                applyBattleEffect(effect: effect, player: player,
                                  context: &context,
                                  source: effect.displayName)
            }
        }
        // 분류 11: 오리발/체인지 카드(공격 측 먼저).
        var processed11: Set<Int> = []
        for player in sides {
            guard let effect = submittedEffect(player),
                  effect == .duckFeet || effect == .change
            else { continue }
            if effect == .change, changeApplied {
                // 이미 체인지가 적용돼 두 번째 체인지는 소모하지
                // 않고 손패로 돌린다.
                if let cardID = context.submittedCardIDs?[player],
                   let card = cardPool.first(where: { $0.id == cardID }),
                   players[player].cards.count < Self.maxCards {
                    players[player].cards.append(card)
                }
                context.submittedEffects?[player] = nil
                context.submittedCardIDs?[player] = nil
                log("\(name(player)) 체인지 중복이라 소모하지 않음",
                    sound: .card)
                continue
            }
            let applied = applyBattleEffect(
                effect: effect, player: player,
                context: &context, source: effect.displayName)
            processed11.insert(player)
            if applied {
                if effect == .change { changeApplied = true }
                if context.selfDestructBy == -2 {
                    // 성공한 오리발과 이미 적용된 저주/체인지/
                    // 반지는 소모로 확정하고, 아직 처리 안 된
                    // 상대 제출만 반환 대상으로 남긴다.
                    for submittedPlayer in Array(
                        (context.submittedEffects ?? [:]).keys) {
                        let submitted = submittedEffect(
                            submittedPlayer)
                        if processed11.contains(submittedPlayer)
                            || submitted == .oddCurse
                            || submitted == .evenCurse
                            || submitted == .wisdomRing {
                            context.submittedEffects?[
                                submittedPlayer] = nil
                            context.submittedCardIDs?[
                                submittedPlayer] = nil
                        }
                    }
                    battleContinuation = continuation
                    battleResumeMovement = resume
                    resolveBattle(context: context)
                    return
                }
            }
        }

        if context.attackTotal == context.defenseTotal {
            // 양쪽 주사위가 0개면 다시 굴려도 영원히 동점이다.
            // 무효화로 마감해 무한 재귀를 막는다.
            // 178-2: 저주로 파괴돼 비게 된 경우는 원래
            // 0개와 구분해 동점 재대결로 보낸다.
            if context.attackRolls.isEmpty
                && context.defenseRolls.isEmpty
                && !context.triggeredEffects.contains(
                    "curseDestroyed-attack")
                && !context.triggeredEffects.contains(
                    "curseDestroyed-defense") {
                context.selfDestructBy = -2
                battleContinuation = continuation
                battleResumeMovement = resume
                resolveBattle(context: context)
                return
            }
            // 흑태자/철가면/데미안은 동점 재대결 특수 대사가
            // 있다(원본 Dice.dll 문자열). 참가 멤버 본인만
            // 해당하고, 이름 부분일치(팬텀 데미안 등)는 제외한다.
            let specialNames = ["흑태자", "철가면", "데미안"]
            let attackerUnit = players[attacker].units.first {
                $0.id == context.attackerUnitID
            } ?? players[attacker].activeUnit
            var participants = [attackerUnit.members[0]]
            if let defender = context.defenderPlayer,
               let defenderUnit = players[defender].units.first(
                where: { $0.id == context.defenderUnitID }) {
                participants.append(
                    defenderUnit.members.count > 1
                        ? defenderUnit.members[1]
                        : defenderUnit.members[0])
            }
            if let special = participants.first(where: {
                specialNames.contains($0.name)
            }) {
                log("\(special.name): 이렇게 싸우다간 승부가 안 나겠소, "
                    + "어빌리티를 쓰지 않고 상대해 드리지요",
                    sound: .battle)
                // 대사대로 양쪽 무장 어빌리티를 취소한다.
                // 카드로 낸 발키리는 제출 카드라 유지한다.
                for player in sides {
                    let cardValkyrie = context
                        .appliedBattleCardIDs?[player]
                        .flatMap { cardID in
                            cardPool.first { $0.id == cardID }
                        }?.effect == .valkyrie
                        || context.triggeredEffects.contains(
                            "valkyrieCard-\(player)")
                    if !cardValkyrie {
                        if player == attacker {
                            context.attackerValkyrie = false
                        } else {
                            context.defenderValkyrie = false
                        }
                    }
                    for kind in [TimedEffect.Kind.valkyrie, .duckFeet,
                                 .change, .oddCurse, .evenCurse,
                                 .selfDestruct, .reroll,
                                 .opponentMinus] {
                        context.triggeredEffects.insert(
                            "\(kind)-\(player)")
                    }
                }
            } else {
                log("전투 동점, 다시 굴림", sound: .battle)
            }
            // 양쪽 고정 주사위(Destroy 24 대 Block 24 등)면
            // 다시 굴려도 매번 동점이라 고정 효과를 취소하고
            // 일반 주사위로 재대결한다.
            if context.attackerFixedDice == true,
               context.defenderFixedDice == true {
                context.fixedDiceCancelled = true
                log("고정 주사위 동점이라 고정 효과를 취소하고 다시 굴림",
                    sound: .battle)
            }
            // 제출 카드/즉시 적용 카드는 이번 라운드에 이미
            // 발동했다. 재대결에서 다시 발동하거나, 뒤늦은
            // 자폭으로 반환되지 않게 비운다. 발키리 플래그와
            // 지혜의반지 영구 효과는 유지한다.
            // 카드 발키리 출처를 마커로 남겨 두 번째
            // 특수 동점에서도 취소되지 않게 한다
            // (106회차 6번).
            for (owner, cardID)
                in context.appliedBattleCardIDs ?? [:]
            where cardPool.first(where: {
                $0.id == cardID
            })?.effect == .valkyrie {
                context.triggeredEffects.insert(
                    "valkyrieCard-\(owner)")
            }
            context.submittedEffects = nil
            context.submittedCardIDs = nil
            context.appliedBattleCardIDs = nil
            // 재대결에서 새로 낸 반지/저주가 이전 라운드
            // 마커에 걸려 소모만 되지 않게 지운다. 무장
            // 효과 마커는 전투당 한 번이라 유지한다.
            context.triggeredEffects = context.triggeredEffects
                .filter {
                    !$0.hasPrefix("wisdomRing-")
                        && !$0.hasPrefix("curseDestroyed-")
                }
            // 전투 게이지는 첫 롤 총합(카드 효과 반영) 기준
            // 한 번만 충전한다. 재대결에서 자폭/무효화되면
            // 충전하지 않는다.
            refreshPendingBattleGauge(context: &context)
            context.gaugePendingLocked = true
            // 재대결도 굴리기 전 카드 제출 기회를 다시 준다.
            context.stage = .preRoll
            context.decisionPlayer = attacker
            context.selfDestructBy = nil
            context.nullifiedBy = nil
            context.usedCardPlayers = []
            context.attackRolls = []
            context.defenseRolls = []
            context.attackTotal = 0
            context.defenseTotal = 0
            context.attackSupportTotal = nil
            context.defenseSupportTotal = nil
            context.defenderValkyrieDiceApplied = nil
            battleContinuation = continuation
            battleResumeMovement = resume
            phase = .awaitingBattle(player: attacker,
                                    context: context)
            return
        }

        // 자폭/무효화가 아니므로 미뤄 둔 전투 게이지를 충전한다.
        applyPendingBattleGauge(context: &context)

        let attackerWon = context.attackTotal > context.defenseTotal
        let diff = abs(context.attackTotal - context.defenseTotal)
        if attackerWon {
            // 말판에 서 있는 몬스터에게 이기면 남은
            // 주사위 칸만큼 더 이동하지 않고 그 자리에
            // 그대로 선다. DMO 배치 몬스터(owner -1)뿐
            // 아니라 상대가 소환해 말판에 세운 키퍼도
            // 같다(2026-12-21 실기기 로그: 4칸 전진 중
            // 소환 좀비를 이긴 뒤 남은 칸을 걸어감).
            // 상대 말 전투는 기존대로 남은 이동을
            // 이어간다. 몬스터는 남은 칸을 0으로 만들고,
            // 그 칸 타일 효과도 발동하지 않은 채 그 자리에
            // 선다(2026-12-22 실기기 로그: 좀비가 3칸 전진
            // 칸에 있어 격파 뒤 3칸 더 이동). 합류 판정과
            // 같은 칸 다른 조우만 거쳐 턴을 마친다.
            var resume = resume
            var keeperVictoryRest: [Continuation]? = nil
            if let keeperID = context.keeperID {
                // 단 이동 시작 칸에서 걸린 전투는 굴린 칸을
                // 아직 안 썼으므로 이기면 남은 이동을 잇는다.
                if resume != nil,
                   context.movementStartBattle != true {
                    resume = 0
                    keeperVictoryRest = [
                        .afterLandMerge(player: attacker)]
                }
                keepers.removeAll { $0.id == keeperID }
                log("키퍼 \(context.keeperName ?? "") 격파") // 격파 전용 소리는 원본에서 확인되지 않아 무음
            } else if let defender = context.defenderPlayer {
                battleLoserContinuation = nil
                setActiveUnit(player: defender, unitID: context.defenderUnitID)
                // 진 방어 측 후퇴 경로/도착 칸 조우를 판정한다.
                // 같은 칸에 다른 상대가 또 있으면 후퇴 뒤
                // 조우 판정을 다시 한다. 남은 이동이 있으면
                // 일반 상대는 통과하고 착지일 때만 전투다.
                retreatLoser(
                    player: defender, diff: diff,
                    continuation: [.encounter(
                        player: attacker,
                        rest: continuation,
                        retreating: false,
                        movementStart:
                            context.movementStartBattle == true)])
                return
            }
            battleLoserContinuation = nil
            // 키퍼를 잡은 뒤 같은 칸 상대는 남은 이동이 없을
            // 때만 전투한다. 후퇴 중 키퍼전이었다면 상대
            // 전투 면역을 유지한다.
            encounterCheck(
                player: attacker,
                rest: keeperVictoryRest ?? resume.map {
                    [.movement(player: attacker, remainingSteps: $0,
                               chargesGauge:
                                   battleResumeChargesGauge ?? true)]
                } ?? continuation,
                retreating: context.retreatingBattle == true,
                movementStart:
                    context.movementStartBattle == true)
        } else {
            battleLoserContinuation = nil
            setActiveUnit(player: attacker, unitID: context.attackerUnitID)
            // 후퇴 중 조우 전투에서 지면 원래 처리로 이어진다.
            retreatLoser(player: attacker, diff: diff,
                         continuation: loserContinuation)
        }
    }

    // 전투에서 이긴 공격 측은 남은 이동을 이어가고, 착지 전투면
    // 턴을 마친다. 무효화도 같은 취급이다.
    private mutating func finishBattle(attackerWon: Bool, attacker: Int,
                                       continuation: [Continuation],
                                       resumeMovement: Int?,
                                       skipKey: String? = nil,
                                       retreating: Bool = false,
                                       movementStart: Bool = false) {
        // 무효화된 상대만 건너뛰고, 같은 칸의 다른 키퍼/상대와는
        // 연속 전투를 판정한다.
        if let skipKey { skipEncounterKeys.insert(skipKey) }
        if let resumeMovement {
            if resumeMovement > 0 {
                continueMovement(
                    player: attacker,
                    remainingSteps: resumeMovement,
                    chargesGauge: battleResumeChargesGauge ?? true,
                    fromRollStart: movementStart)
            } else {
                land(player: attacker)
            }
        } else {
            encounterCheck(player: attacker, rest: continuation,
                           retreating: retreating,
                           movementStart: movementStart)
        }
    }

    private mutating func retreatLoser(player: Int, diff: Int,
                                       continuation: [Continuation]) {
        if diff >= 7 {
            log("\(name(player)) 차이 \(diff)로 시작 지점으로 돌아감",
                sound: .lose)
            returnToStart(player: player, continuation: continuation)
        } else {
            log("\(name(player)) \(diff)칸 후진")
            retreat(player: player, steps: diff, continuation: continuation)
        }
    }

    private mutating func setActiveUnit(player: Int, unitID: Int?) {
        guard let unitID,
              let index = players[player].units.firstIndex(
                  where: { $0.id == unitID }) else { return }
        players[player].activeUnitIndex = index
    }

    private func isArmed(unit: UnitState, kind: TimedEffect.Kind,
                         player: Int, context: BattleContext) -> Bool {
        // 172-2: 재굴림·상대 주사위-6는 참가 멤버 본인
        // 출처일 때만 발동한다.
        if kind == .reroll || kind == .opponentMinus {
            let attacking = player == context.attacker
            let armed = unit.armedBattleEffects(
                attacking: attacking)
            let active = kind == .reroll
                ? armed.reroll : armed.opponentMinus
            return active
                && !context.triggeredEffects.contains(
                    "\(kind)-\(player)")
        }
        return unit.hasEffect(kind)
            && !context.triggeredEffects.contains(
                "\(kind)-\(player)")
    }

    // 무장한 아이템 계열 어빌리티 자동 발동. 무효화/자폭처럼
    // 판정을 끝내는 효과가 재귀 처리됐으면 true를 돌려준다.
    private mutating func applyArmedBattleEffects(
        context: inout BattleContext,
        continuation: [Continuation],
        resumeMovement: Int?,
        changeApplied: inout Bool) -> Bool {
        let sides: [(player: Int, unit: UnitState?)] = [
            (context.attacker, players[context.attacker].units.first {
                $0.id == context.attackerUnitID
            } ?? players[context.attacker].activeUnit),
            (context.defenderPlayer ?? -1,
             context.defenderPlayer.flatMap { defender in
                 players[defender].units.first {
                     $0.id == context.defenderUnitID
                 }
             }),
        ]
        // 124회차 2번: 분류 9 저주를 양쪽 먼저 판정하고
        // 분류 11 오리발/체인지/자폭을 그 뒤에 판정한다.
        for pass in 0..<2 {
        for (player, unit) in sides {
            guard player >= 0, let unit else { continue }
            let isAttacker = player == context.attacker
            // 총합은 효과마다 바뀌므로 매번 다시 읽는다.
            if pass == 1, (isAttacker ? context.attackTotal : context.defenseTotal)
                < (isAttacker ? context.defenseTotal : context.attackTotal), isArmed(unit: unit, kind: .duckFeet, player: player, context: context) {
                context.triggeredEffects.insert("duckFeet-\(player)")
                log("\(name(player)) 오리발 어빌리티 발동: 전투 무효화",
                    sound: .ability)
                context.selfDestructBy = -2
                context.nullifiedBy = player
                battleContinuation = continuation
                battleResumeMovement = resumeMovement
                resolveBattle(context: context)
                return true
            }
            if pass == 1, (isAttacker ? context.attackTotal : context.defenseTotal)
                < (isAttacker ? context.defenseTotal : context.attackTotal), isArmed(unit: unit, kind: .change, player: player, context: context), !changeApplied {
                context.triggeredEffects.insert("change-\(player)")
                changeApplied = true
                swap(&context.attackTotal, &context.defenseTotal)
                log("\(name(player)) 체인지 어빌리티 발동: 최종값 교환 "
                    + "(\(context.attackTotal) vs \(context.defenseTotal))",
                    sound: .ability)
            }
            // 시라노 상대 주사위-6: 저주 판정 전에 상대
            // 주사위 몫에서 6을 뺀다. 지력 지원 몫은
            // 빼지 않는다(하한은 지원 총합).
            if pass == 0, isArmed(unit: unit,
                                  kind: .opponentMinus,
                                  player: player,
                                  context: context) {
                // 175-5: 지원 하한 때문에 실제로 줄지 않으면
                // 전투당 한 번 마커를 소모하지 않는다.
                let before = isAttacker
                    ? context.defenseTotal : context.attackTotal
                if isAttacker {
                    let floor = context.defenseSupportTotal ?? 0
                    context.defenseTotal = max(
                        floor, context.defenseTotal - 6)
                } else {
                    let floor = context.attackSupportTotal ?? 0
                    context.attackTotal = max(
                        floor, context.attackTotal - 6)
                }
                let after = isAttacker
                    ? context.defenseTotal : context.attackTotal
                if after < before {
                    context.triggeredEffects.insert(
                        "opponentMinus-\(player)")
                    log("\(name(player)) 상대 주사위-6 어빌리티 발동 "
                        + "(\(context.attackTotal) vs "
                        + "\(context.defenseTotal))",
                        sound: .ability)
                }
            }
            let curseKind: TimedEffect.Kind? =
                (isAttacker ? context.defenseTotal : context.attackTotal) % 2 == 1 && isArmed(unit: unit, kind: .oddCurse, player: player, context: context) ? .oddCurse
                : (isAttacker ? context.defenseTotal : context.attackTotal) % 2 == 0 && isArmed(unit: unit, kind: .evenCurse, player: player, context: context) ? .evenCurse : nil
            if pass == 0, let curseKind,
               destroyLastDie(context: &context,
                              attackerSide: isAttacker) {
                context.triggeredEffects.insert("\(curseKind)-\(player)")
                log("\(name(player)) \(curseKind == .oddCurse ? "홀수" : "짝수")저주 어빌리티 발동 "
                    + "(\(context.attackTotal) vs \(context.defenseTotal))",
                    sound: .ability)
            }
            if pass == 1, isArmed(unit: unit, kind: .selfDestruct, player: player, context: context), (isAttacker ? context.attackTotal : context.defenseTotal)
                < (isAttacker ? context.defenseTotal : context.attackTotal) {
                context.triggeredEffects.insert("selfDestruct-\(player)")
                context.selfDestructBy = player
                log("\(name(player)) 자폭 어빌리티 발동", sound: .ability)
                battleContinuation = continuation
                battleResumeMovement = resumeMovement
                resolveBattle(context: context)
                return true
            }
        }
        }
        return false
    }

    private mutating func retreat(player: Int, steps: Int,
                                  continuation: [Continuation],
                                  voluntary: Bool = false) {
        // 후진도 한 칸씩 거슬러 가며, 지나가는 칸마다 합류를
        // 묻고 조우를 판정한다. 시작 지점에서는 합류를 묻지
        // 않는다(attemptJoin). 단 상대 체스맨과는 후퇴
        // 경로/도착 칸에서 새 전투를 걸지 않는다(빌드 #83
        // 실기기 피드백: 몬스터전 패배 후 2칸 후진 착지에서
        // CPU와 전투가 발생). 배치 몬스터·키퍼·왕폭탄
        // 판정은 그대로 한다.
        // 조우에서 이기면 남은 후퇴를 이어가고, 지면 새
        // 후퇴 뒤 원래 처리(공격 측 재조우/원래 턴 종료)로
        // 이어진다(encounterCheck의 loserContinuation).
        // 전투 패배 후퇴만 상대 체스맨 전투를 건너뛴다.
        // 4칸 전후진 후방 이동은 일반 조우다(71회차).
        func encounterFrame(
            rest: [Continuation]) -> Continuation {
            voluntary
                ? .encounter(player: player, rest: rest,
                             retreating: false,
                             movementStart: false)
                : .encounter(player: player, rest: rest,
                             retreating: true,
                             movementStart: false)
        }
        var remaining = steps
        while remaining > 0, players[player].history.count > 1 {
            let from = players[player].position
            var destination = from
            // 더미 노드와 같은 좌표 합류 전환은 칸수를
            // 세지 않고 그 칸에서 조우를 다시 판정하지
            // 않는다(50회차). 키퍼에게 져서 같은 좌표
            // 합류 노드로 돌아가면 같은 키퍼와 재전투가
            // 되는 것을 막는다.
            // 더미 연결 노드는 통과 노드라 후퇴 목적지가
            // 될 수 없다(79회차). 전진 A→더미(0)→B(1)
            // 뒤 B에서 1칸 후퇴하면 더미를 지나 A까지
            // 거슬러 간다. 칸수를 다 써도 더미면 계속 간다.
            while remaining > 0
                || graph.isDummyConnector(
                    players[player].position),
                  players[player].history.count > 1 {
                let previous = players[player].position
                players[player].history.removeLast()
                destination = players[player].history.last
                    ?? graph.start
                let cost = graph.stepCost(
                    from: destination, to: previous)
                remaining -= cost
                players[player].position = destination
                if !graph.sameCell(previous, destination) {
                    clearSkipKeys(attacker: player)
                }
                clearJustInstalledBomb(
                    player: player, at: destination)
                if cost > 0,
                   !graph.isDummyConnector(destination) {
                    break
                }
            }
            log("",
                presentation: present(.retreat, player: player,
                                      from: from,
                                      to: destination))
            let rest: [Continuation] = remaining > 0
                ? [.retreat(player: player,
                            remainingSteps: remaining,
                            voluntary: voluntary)]
                    + continuation
                : continuation
            // 시작 칸은 encounterCheck가 조우 없이 rest를
            // 실행하므로 여기서 따로 건너뛰지 않는다.
            attemptJoin(
                player: player,
                continuation: [encounterFrame(rest: rest)])
            return
        }
        players[player].position = players[player].history.last ?? graph.start
        clearJustInstalledBomb(
            player: player, at: players[player].position)
        attemptJoin(
            player: player,
            continuation: [encounterFrame(
                rest: continuation)])
    }

    private mutating func returnToStart(player: Int,
                                        continuation: [Continuation]) {
        let from = players[player].position
        players[player].position = graph.start
        players[player].history = [graph.start]
        clearSkipKeys(attacker: player)
        clearJustInstalledBomb(player: player, at: graph.start)
        if from != graph.start {
            // 시작 칸으로 돌아온 말도 시작 칸에서는
            // 전투를 걸지 않는다(빌드 #35 피드백).
            players[player].units[players[player].activeUnitIndex]
                .hasLeftStart = true
        }
        if from != graph.start {
            log("", presentation: present(.returnToStart, player: player,
                                          from: from, to: graph.start,
                                          label: "시작 지점으로"))
        }
        // 시작 지점에서는 합류창을 열지 않는다. 양쪽
        // 자폭처럼 연속 귀환하면 먼저 연 합류 선택이
        // 다음 처리로 덮여 사라지는 문제도 함께 피한다.
        execute(continuation)
    }

    @discardableResult
    private mutating func drawCards(player: Int, count: Int) -> Int {
        guard count > 0, !cardPool.isEmpty else { return 0 }
        // 손패가 상한을 넘는 상태(조작 스냅샷)에서도
        // 음수 범위로 크래시하지 않는다.
        let room = max(0, Self.maxCards - players[player].cards.count)
        let drawn = min(count, room)
        for _ in 0..<drawn {
            players[player].cards.append(
                Self.weightedCard(pool: cardPool, rng: &rng))
        }
        if drawn > 0 {
            log("\(name(player)) 카드 \(drawn)장 획득 (소지 \(players[player].cards.count)장)", sound: .card,
                presentation: present(.card, player: player,
                                      label: "카드 \(drawn)장 획득"))
        }
        return drawn
    }

    // MARK: 카드 사용 (자기 턴)

    private mutating func useCard(player: Int, cardID: Int,
                                  parameter: Int) -> Bool {
        guard let index = players[player].cards.firstIndex(
                where: { $0.id == cardID }),
              canUseCard(player: player,
                         card: players[player].cards[index])
        else { return false }
        let card = players[player].cards[index]
        if let range = card.effect.parameterRange {
            guard range.contains(parameter), parameter != 0 else { return false }
        }
        // 후방 가능 칸수보다 많이 고르면 초과분이
        // 소멸하므로 카드 소모 전에 거부한다(50회차).
        if card.effect == .fourStep, parameter < 0,
           -parameter > backwardStepsAvailable(
            unit: players[player].activeUnit) {
            return false
        }
        // 처리할 수 없는 효과는 소모 전에 거부한다.
        switch card.effect {
        case .gaugePlus25, .gaugePlus50, .gaugeMinus25, .gaugeMinus50,
             .goddessShoes, .dove, .armageddon, .curseTile, .kingBomb,
             .keeperA, .keeperB, .keeperC, .wing, .fourStep:
            break
        default:
            return false
        }
        players[player].cards.remove(at: index)
        players[player].cardUsedThisTurn = true
        declinedJoins = []
        log("\(name(player)) 카드 사용: \(card.name)", sound: .card,
            presentation: present(.card, player: player, label: card.name))
        switch card.effect {
        case .gaugePlus25, .gaugePlus50:
            // 양수는 활성 말(+0xa0)의 +0x70이라 합류 팀이면
            // 멤버 전원에게 퍼진다(원본 분석).
            let amount = card.effect == .gaugePlus25 ? 25 : 50
            chargeTeamPercent(player: player,
                              unit: players[player].activeUnit,
                              percent: amount)
        case .gaugeMinus25, .gaugeMinus50:
            // 음수는 상대 전 플레이어의 모든 체스맨에 적용된다.
            // 같은 팀원은 제외한다.
            let amount = card.effect == .gaugeMinus25 ? 25 : 50
            for other in players.indices
            where other != player && !sameTeam(other, player) {
                for member in players[other].roster {
                    addGaugePercent(player: other, member: member,
                                    percent: -amount)
                }
            }
            log("상대 전 체스맨 어빌리티 게이지 -\(amount)%",
                sound: .curse)
        case .goddessShoes:
            addEffect(player: player, kind: .goddessShoes,
                      turns: 3, magnitude: 1,
                      sourceMemberID: players[player].leader.id)
        case .dove:
            // 비둘기는 활성 체스맨(말) 단위 지속 5다(0xefb4).
            addEffect(player: player, kind: .peace, turns: 5,
                      magnitude: 1,
                      sourceMemberID: players[player].leader.id)
            log("\(name(player)) 비둘기: 이 말은 5턴간 전투 회피",
                sound: .card)
        case .armageddon:
            applyArmageddon(user: player)
        case .curseTile:
            setTileOverride(at: players[player].position, tile: .curse)
            log("지금 타일이 신의저주 타일로 바뀜", sound: .curse)
        case .kingBomb:
            bombs.append(BombState(
                id: nextBombID, owner: player,
                position: players[player].position,
                justInstalledBy: player,
                justInstalledUnitID: players[player].activeUnit.id))
            nextBombID += 1
            log("\(name(player)) 왕폭탄 설치", sound: .tile)
        case .keeperA, .keeperB, .keeperC:
            summonKeeper(player: player, effect: card.effect)
        case .wing:
            // 날개는 텔레포트성 이동이라 중간 칸에 개입하지
            // 않는다. 이동 카드는 그 턴의 이동을 대신하고
            // 게이지는 차지 않는다(원본 분석).
            escapeJailForMovement(player: player)
            teleportMovement(player: player, remainingSteps: parameter)
        case .fourStep:
            escapeJailForMovement(player: player)
            if parameter > 0 {
                // 카드 이동 출발 칸 키퍼를 이기면 아직 안 쓴
                // 카드 칸을 이어간다. 주사위 출발과 같은
                // 취급이다(41회차).
                continueMovement(player: player,
                                 remainingSteps: parameter,
                                 chargesGauge: false,
                                 fromRollStart: true)
            } else {
                retreat(player: player, steps: -parameter,
                        continuation: [.afterLandMerge(player: player)],
                        voluntary: true)
            }
        default:
            return false
        }
        return true
    }

    private mutating func applyArmageddon(user: Int) {
        // 전역 단일 상태. 재발동은 덮어쓰고, 사용자 턴 종료마다
        // 줄어 발동 턴 포함 3번째 사용자 턴 종료까지 간다.
        armageddonTurnsLeft = 3
        armageddonUser = user
        log("아마게돈: 전원 주사위 수 올림 절반", sound: .curse)
    }

    private mutating func summonKeeper(player: Int,
                                       effect: CardKind.Effect) {
        let keeperName: String
        let defense: Int
        // 소환 몬스터는 등급별 무작위다(0x9080).
        switch effect {
        case .keeperA:
            if rng.int(in: 0...1) == 0 {
                keeperName = "마장기"; defense = 6
            } else {
                keeperName = "해골 선장"; defense = 4
            }
        case .keeperB:
            keeperName = ["고렘", "리치", "아지다하카"][rng.int(in: 0...2)]
            defense = 3
        default:
            let table = [("슬라임", 1), ("박쥐", 1),
                         ("좀비", 2), ("해골병사", 2)]
            let pick = table[rng.int(in: 0...3)]
            keeperName = pick.0; defense = pick.1
        }
        keepers.append(KeeperState(
            id: nextKeeperID, owner: player, name: keeperName,
            defenseDice: defense, position: players[player].position,
            objectID: KeeperState.summonObjectIDs[keeperName],
            attributeRaw:
                KeeperState.summonAttributeRaws[keeperName]))
        nextKeeperID += 1
        log("\(name(player)) \(keeperName) 소환 (방어 주사위 \(defense))",
            sound: .battle,
            presentation: present(.ability, player: player,
                                  label: "\(keeperName) 소환"))
    }

    private mutating func addEffect(player: Int, kind: TimedEffect.Kind,
                                    turns: Int, magnitude: Int,
                                    sourceMemberID: Int,
                                    position: NodeRef? = nil) {
        let unit = players[player].activeUnitIndex
        func matches(_ effect: TimedEffect) -> Bool {
            effect.kind == kind
                && (kind.isUnitWide
                    || effect.sourceMemberID == sourceMemberID)
                // 고정 주사위는 GS(magnitude 0)와 Destroy/Block
                // (magnitude 4)이 서로를 지우지 않는다.
                && !((kind == .fixedAttack || kind == .fixedDefense)
                    && (effect.magnitude == 0) != (magnitude == 0))
        }
        // 재발동한 효과가 기존보다 약하면(크기가 작거나, 크기가
        // 같고 지속이 짧거나 같으면) 기존 효과를 유지한다.
        // Keeper 오라는 발동 타일이 바뀌므로 항상 교체한다.
        if kind != .keeperAura,
           players[player].units[unit].effects.contains(where: {
               matches($0)
                   && ($0.magnitude > magnitude
                       || ($0.magnitude == magnitude
                           && $0.remainingTurns >= turns))
           }) {
            log("기존 지속효과가 더 강해 유지함", sound: .ability)
            return
        }
        // 강한 단기 효과가 약한 장기 효과를 지우지 않는다.
        // 새 효과에 완전히 지배되는(크기/지속 모두 이하)
        // 기존 효과만 제거하고 나머지는 남겨, 단기 효과가
        // 끝나면 장기 효과가 이어지게 한다. 적용 크기는
        // effectMagnitude가 가장 강한 하나만 센다.
        if kind == .keeperAura {
            players[player].units[unit].effects.removeAll(where: matches)
        } else {
            players[player].units[unit].effects.removeAll {
                matches($0)
                    && $0.magnitude <= magnitude
                    && $0.remainingTurns <= turns
            }
        }
        players[player].units[unit].effects.append(TimedEffect(
            kind: kind, remainingTurns: turns, magnitude: magnitude,
            sourceMemberID: sourceMemberID, position: position))
    }

    // MARK: 어빌리티 발동 (게이지 100%)

    private mutating func useAbility(player: Int, memberID: Int,
                                     parameter: Int) -> Bool {
        let unitIndex = players[player].activeUnitIndex
        guard let member = players[player].units[unitIndex].members.first(
                where: { $0.id == memberID }),
              canUseAbility(player: player, unit: unitIndex, member: member),
              let ability = member.ability
        else { return false }
        if let range = ability.parameterRange {
            guard range.contains(parameter), parameter != 0
            else { return false }
        }
        if (ability == .freeWarp || ability == .exWarp),
           parameter < 0,
           -parameter > backwardStepsAvailable(
            unit: players[player].units[unitIndex]) {
            return false
        }
        // 발동한 체스맨 게이지만 0이 된다(0x2a50).
        var gauges = players[player].memberGauges ?? [:]
        gauges[memberID] = 0
        players[player].memberGauges = gauges
        players[player].abilityUsedThisTurn = true
        declinedJoins = []
        log("\(member.name) 어빌리티 발동: \(ability.displayName)",
            sound: .ability,
            presentation: present(.ability, player: player,
                                  label: ability.displayName))
        switch ability {
        case .intellectA:
            addEffect(player: player, kind: .intellect, turns: 1,
                      magnitude: 4, sourceMemberID: memberID)
        case .intellectB:
            addEffect(player: player, kind: .intellect, turns: 2,
                      magnitude: 3, sourceMemberID: memberID)
        case .intellectC:
            addEffect(player: player, kind: .intellect, turns: 3,
                      magnitude: 2, sourceMemberID: memberID)
        case .teamIntellect:
            addEffect(player: player, kind: .teamIntellect, turns: 2,
                      magnitude: 3, sourceMemberID: memberID)
        case .moveA:
            addEffect(player: player, kind: .moveDice, turns: 1,
                      magnitude: 2, sourceMemberID: memberID)
        case .moveB:
            addEffect(player: player, kind: .moveDice, turns: 2,
                      magnitude: 1, sourceMemberID: memberID)
        case .moveC:
            addEffect(player: player, kind: .moveFinal, turns: 3,
                      magnitude: 4, sourceMemberID: memberID)
        case .moveD:
            addEffect(player: player, kind: .moveFinal, turns: 1,
                      magnitude: 4, sourceMemberID: memberID)
        case .attackA:
            addEffect(player: player, kind: .attackDice, turns: 1,
                      magnitude: 2, sourceMemberID: memberID)
        case .attackB:
            addEffect(player: player, kind: .attackDice, turns: 2,
                      magnitude: 1, sourceMemberID: memberID)
        case .attackC:
            addEffect(player: player, kind: .attackFinal, turns: 3,
                      magnitude: 4, sourceMemberID: memberID)
        case .defenseA:
            // ABL +324 지속값 2/3/4를 그대로 쓴다. 공격 A/B/C
            // 1/2/3보다 1 큰 것은 방어 전투가 상대 턴에 일어나
            // 그 턴까지 덮기 위한 값으로 해석한다(근거는 ABL
            // 원시값, 해석은 추정).
            addEffect(player: player, kind: .defenseDice, turns: 2,
                      magnitude: 2, sourceMemberID: memberID)
        case .defenseB:
            addEffect(player: player, kind: .defenseDice, turns: 3,
                      magnitude: 1, sourceMemberID: memberID)
        case .defenseC:
            addEffect(player: player, kind: .defenseFinal, turns: 4,
                      magnitude: 4, sourceMemberID: memberID)
        case .destroy:
            addEffect(player: player, kind: .fixedAttack, turns: 2,
                      magnitude: 4, sourceMemberID: memberID)
        case .block:
            // ABL +324 지속값 3.
            addEffect(player: player, kind: .fixedDefense, turns: 3,
                      magnitude: 4, sourceMemberID: memberID)
        case .destroyBlock:
            // 철가면 Destroy(2턴)와 데미안 Block(3턴)을
            // 그대로 함께 건다. 각 4개 전부 6이라 단독
            // 베라모드(각성)는 공격/방어 주사위 합이 24다.
            addEffect(player: player, kind: .fixedAttack, turns: 2,
                      magnitude: 4, sourceMemberID: memberID)
            addEffect(player: player, kind: .fixedDefense, turns: 3,
                      magnitude: 4, sourceMemberID: memberID)
        case .gs:
            // GS는 현재 공/방 주사위 수만큼 전부 6이다.
            addEffect(player: player, kind: .fixedAttack, turns: 2,
                      magnitude: 0, sourceMemberID: memberID)
            addEffect(player: player, kind: .fixedDefense, turns: 2,
                      magnitude: 0, sourceMemberID: memberID)
        case .valkyrie:
            addEffect(player: player, kind: .valkyrie, turns: 2,
                      magnitude: 1, sourceMemberID: memberID)
        case .reroll:
            addEffect(player: player, kind: .reroll, turns: 2,
                      magnitude: 1, sourceMemberID: memberID)
        case .opponentMinus:
            addEffect(player: player, kind: .opponentMinus,
                      turns: 2, magnitude: 6,
                      sourceMemberID: memberID)
        case .duckFeet:
            addEffect(player: player, kind: .duckFeet, turns: 2,
                      magnitude: 1, sourceMemberID: memberID)
        case .change:
            addEffect(player: player, kind: .change, turns: 2,
                      magnitude: 1, sourceMemberID: memberID)
        case .oddCurse:
            addEffect(player: player, kind: .oddCurse, turns: 3,
                      magnitude: 1, sourceMemberID: memberID)
        case .evenCurse:
            addEffect(player: player, kind: .evenCurse, turns: 3,
                      magnitude: 1, sourceMemberID: memberID)
        case .selfDestruct:
            addEffect(player: player, kind: .selfDestruct, turns: 1,
                      magnitude: 1, sourceMemberID: memberID)
        case .keeper:
            addEffect(player: player, kind: .keeperAura, turns: 3,
                      magnitude: 1, sourceMemberID: memberID,
                      position: players[player].position)
        case .raider:
            addEffect(player: player, kind: .raiderAura, turns: 2,
                      magnitude: 1, sourceMemberID: memberID)
        case .teleport:
            // rand()%20+1, 15 초과 시 -10이라 6~10 확률이
            // 두 배다(0xebc3).
            var steps = rng.int(in: 1...20)
            if steps > 15 { steps -= 10 }
            players[player].units[unitIndex]
                .permanentDicePenalty[memberID, default: 0] += 1
            log("\(member.name) 순간이동 \(steps)칸, 공/방 주사위 각 -1 지속",
                sound: .warp)
            escapeJailForMovement(player: player)
            teleportMovement(player: player, remainingSteps: steps)
        case .freeWarp, .exWarp:
            // 양수는 전방(분기 선택 포함), 음수는 후방이다.
            log("\(member.name) \(parameter > 0 ? "전방" : "후방") "
                + "\(abs(parameter))칸 자유 이동", sound: .warp)
            escapeJailForMovement(player: player)
            if parameter > 0 {
                teleportMovement(player: player,
                                 remainingSteps: parameter)
            } else {
                teleportBackward(player: player, steps: -parameter)
            }
        case .gaugeMinus50:
            for other in players.indices
            where other != player && !sameTeam(other, player) {
                for member in players[other].roster {
                    addGaugePercent(player: other, member: member,
                                    percent: -50)
                }
            }
            log("상대 전 체스맨 어빌리티 게이지 -50%", sound: .curse)
        case .armageddon:
            applyArmageddon(user: player)
        case .peace:
            // ABL +324 지속값 3. 비둘기 카드(5턴)와 다르다.
            addEffect(player: player, kind: .peace, turns: 3,
                      magnitude: 1, sourceMemberID: memberID)
            log("\(name(player)) Peace: 이 말은 3턴간 전투 회피",
                sound: .card)
        case .curseTile:
            setTileOverride(at: players[player].position, tile: .curse)
            log("지금 타일이 신의저주 타일로 바뀜", sound: .curse)
        case .keeperC:
            summonKeeper(player: player, effect: .keeperC)
        case .ggg:
            return false
        }
        return true
    }

    // 합류 선택 중에는 currentPlayer가 선택 중인 플레이어라,
    // 턴을 마치는 플레이어를 명시해서 넘긴다.
    private mutating func endTurn(after player: Int) {
        if winner != nil { return }
        consecutiveWarpCount = 0
        landChainCount = 0
        peaceAvoidanceLogged = nil
        declinedJoins = []
        // 방어 측 후퇴 중 생긴 건너뛰기 키는 공격자가
        // 방어 측이라 턴 종료 플레이어 키만 지우면
        // 다음 차례 대기까지 남는다(79회차). 턴이
        // 끝나면 전부 지운다.
        skipEncounterKeys = []
        // 아마게돈은 사용자 턴 종료마다 줄어든다.
        if armageddonUser == player, armageddonActive {
            armageddonTurnsLeft = (armageddonTurnsLeft ?? 0) - 1
            if !armageddonActive { armageddonUser = nil }
        }
        let next = (player + 1) % players.count
        if next == 0 { turn += 1 }
        beginTurn(player: next)
        expectedRollPlayer = next
        phase = .awaitingRoll(player: next)
    }

    // 자기 턴 시작에 지속 효과를 한 턴 줄인다. 발동한 턴을 포함해
    // 세므로 1턴 효과는 다음 자기 턴 시작에 사라진다.
    private mutating func beginTurn(player: Int) {
        peaceAvoidanceLogged = nil
        declinedJoins = []
        skipEncounterKeys = []
        players[player].cardUsedThisTurn = false
        players[player].abilityUsedThisTurn = false
        for unit in players[player].units.indices {
            players[player].units[unit].effects = players[player].units[unit]
                .effects.compactMap { effect in
                    // 지혜의반지는 영구 효과라 줄이지 않는다.
                    if effect.kind == .wisdomRing { return effect }
                    var effect = effect
                    effect.remainingTurns -= 1
                    return effect.remainingTurns > 0 ? effect : nil
                }
        }
    }

    private mutating func finish(winner: Int) {
        phase = .finished(winner: winner)
        // 팀플레이에서는 먼저 골에 닿은 플레이어의 팀이
        // 승리한 것으로 본다(원본 승패 판정 추정).
        if let team = players[winner].team {
            log("\(name(winner)) GOAL 도달, 팀 \(team + 1) 승리",
                sound: .goal,
                presentation: present(.win, player: winner,
                                      label: "팀 \(team + 1) 승리!"))
        } else {
            log("\(name(winner)) GOAL 도달, 승리", sound: .goal,
                presentation: present(.win, player: winner, label: "승리!"))
        }
    }

    private func name(_ player: Int) -> String {
        name(player, unit: players[player].activeUnitIndex)
    }

    private func name(_ player: Int, unit: Int) -> String {
        let leader = players[player].units[unit].leader.name
        let label = players[player].displayName
        if players[player].kind == .human {
            // 한 기기 다인전/방 대전에서 같은 리더를 고르면
            // 로그에서 구분이 안 된다(43회차). 사람이
            // 한 명뿐인 오프라인은 기존 표기를 유지한다.
            let humanCount = players.filter {
                $0.kind == .human
            }.count
            if humanCount > 1, !label.isEmpty {
                return "\(label)(\(leader))"
            }
            return leader
        }
        return label.isEmpty ? "컴퓨터 \(player)(\(leader))"
            : "\(label)(\(leader))"
    }

    private mutating func log(_ text: String, sound: SoundCue? = nil,
                              presentation: PresentationEvent? = nil) {
        events.append(GameEvent(id: nextEventID, text: text,
                                sound: sound, presentation: presentation))
        nextEventID += 1
        if events.count > Self.maxRetainedEvents {
            events.removeFirst(events.count - 1536)
        }
    }

    // 현재 활성 말 위치를 기준으로 연출 이벤트를 만든다.
    private func present(_ kind: PresentationKind, player: Int,
                         from: NodeRef? = nil, to: NodeRef? = nil,
                         rolls: [Int] = [], secondaryRolls: [Int] = [],
                         primaryTotal: Int? = nil,
                         secondaryTotal: Int? = nil,
                         sides: Int = 6, label: String? = nil)
        -> PresentationEvent {
        let unit = players[player].activeUnit
        return PresentationEvent(
            kind: kind, player: player, unitID: unit.id,
            from: from, to: to ?? unit.position,
            rolls: rolls, secondaryRolls: secondaryRolls,
            primaryTotal: primaryTotal,
            secondaryTotal: secondaryTotal,
            sides: sides, label: label)
    }
}

// MARK: - 이어하기 저장 (직렬화)
//
// 엔진 전체 상태(말 위치/합류, 턴, 손패, 게이지, 지속 효과,
// 왕폭탄/키퍼, RNG 상태, 행동 로그, 중단 지점의 후속 처리까지)를
// 그대로 저장한다. goalDistances만 그래프에서 다시 계산한다.

// hasLeftStart가 없는 구버전 저장도 읽을 수 있게 직접
// 디코딩한다. 없으면 지나온 칸 수로 추정한다.
// 181-5: 중첩 구조 디코딩 상한.
extension PlayerState {
    private enum CodingKeys: String, CodingKey {
        case id, kind, displayName, units, activeUnitIndex
        case cards, memberGauges, wisdomRings, peaceTurns
        case armageddonTurns, cardUsedThisTurn
        case abilityUsedThisTurn, team
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        kind = try c.decode(PlayerKind.self, forKey: .kind)
        displayName = try c.decodeIfPresent(
            String.self, forKey: .displayName) ?? ""
        units = try c.boundedArray(
            UnitState.self, forKey: .units, limit: 4)
        activeUnitIndex = try c.decode(
            Int.self, forKey: .activeUnitIndex)
        cards = try c.boundedArray(
            CardKind.self, forKey: .cards, limit: 16)
        memberGauges = try c.boundedDictionaryIfPresent(
            [Int: Int].self, forKey: .memberGauges, limit: 16)
        wisdomRings = try c.decodeIfPresent(
            Int.self, forKey: .wisdomRings) ?? 0
        peaceTurns = try c.decodeIfPresent(
            Int.self, forKey: .peaceTurns) ?? 0
        armageddonTurns = try c.decodeIfPresent(
            Int.self, forKey: .armageddonTurns) ?? 0
        cardUsedThisTurn = try c.decodeIfPresent(
            Bool.self, forKey: .cardUsedThisTurn) ?? false
        abilityUsedThisTurn = try c.decodeIfPresent(
            Bool.self, forKey: .abilityUsedThisTurn)
        team = try c.decodeIfPresent(Int.self, forKey: .team)
    }
}

extension JoinPrompt {
    private enum CodingKeys: String, CodingKey {
        case player, activeUnitID, candidateUnitID
        case activeNames, candidateNames, resultingNames
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        player = try c.decode(Int.self, forKey: .player)
        activeUnitID = try c.decode(
            Int.self, forKey: .activeUnitID)
        candidateUnitID = try c.decode(
            Int.self, forKey: .candidateUnitID)
        activeNames = try c.boundedArray(
            String.self, forKey: .activeNames, limit: 3)
        candidateNames = try c.boundedArray(
            String.self, forKey: .candidateNames, limit: 3)
        resultingNames = try c.boundedArrayIfPresent(
            String.self, forKey: .resultingNames, limit: 3)
    }
}

extension PresentationEvent {
    private enum CodingKeys: String, CodingKey {
        case kind, player, unitID, from, to, rolls
        case secondaryRolls, primaryTotal, secondaryTotal
        case sides, label, primaryFixedDice
        case secondaryFixedDice, primaryFixedDiceCount
        case secondaryFixedDiceCount, battleDefenderPlayer
        case battleDefenderUnitID, battleKeeperID
        case battleKeeperName, battleKeeperDefenseDice
        case battleKeeperObjectID, battleRollSide
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(
            PresentationKind.self, forKey: .kind)
        player = try c.decode(Int.self, forKey: .player)
        unitID = try c.decodeIfPresent(
            Int.self, forKey: .unitID)
        from = try c.decodeIfPresent(
            NodeRef.self, forKey: .from)
        to = try c.decodeIfPresent(NodeRef.self, forKey: .to)
        rolls = try c.boundedArrayIfPresent(
            Int.self, forKey: .rolls, limit: 12) ?? []
        secondaryRolls = try c.boundedArrayIfPresent(
            Int.self, forKey: .secondaryRolls, limit: 12) ?? []
        primaryTotal = try c.decodeIfPresent(
            Int.self, forKey: .primaryTotal)
        secondaryTotal = try c.decodeIfPresent(
            Int.self, forKey: .secondaryTotal)
        sides = try c.decodeIfPresent(
            Int.self, forKey: .sides) ?? 6
        label = try c.decodeIfPresent(
            String.self, forKey: .label)
        primaryFixedDice = try c.decodeIfPresent(
            Bool.self, forKey: .primaryFixedDice)
        secondaryFixedDice = try c.decodeIfPresent(
            Bool.self, forKey: .secondaryFixedDice)
        primaryFixedDiceCount = try c.decodeIfPresent(
            Int.self, forKey: .primaryFixedDiceCount)
        secondaryFixedDiceCount = try c.decodeIfPresent(
            Int.self, forKey: .secondaryFixedDiceCount)
        battleDefenderPlayer = try c.decodeIfPresent(
            Int.self, forKey: .battleDefenderPlayer)
        battleDefenderUnitID = try c.decodeIfPresent(
            Int.self, forKey: .battleDefenderUnitID)
        battleKeeperID = try c.decodeIfPresent(
            Int.self, forKey: .battleKeeperID)
        battleKeeperName = try c.decodeIfPresent(
            String.self, forKey: .battleKeeperName)
        battleKeeperDefenseDice = try c.decodeIfPresent(
            Int.self, forKey: .battleKeeperDefenseDice)
        battleKeeperObjectID = try c.decodeIfPresent(
            Int.self, forKey: .battleKeeperObjectID)
        battleRollSide = try c.decodeIfPresent(
            Int.self, forKey: .battleRollSide)
    }
}

extension BattleContext {
    private enum CodingKeys: String, CodingKey {
        case attacker, attackerUnitID, defenderPlayer
        case defenderUnitID, keeperID, keeperName
        case keeperDefenseDice, keeperObjectID, keeperOwner
        case stage, decisionPlayer, attackRolls, defenseRolls
        case attackTotal, defenseTotal, attackerValkyrie
        case defenderValkyrie, selfDestructBy, usedCardPlayers
        case submittedEffects, submittedCardIDs, gaugeCharged
        case triggeredEffects, attackerFixedDice
        case defenderFixedDice, attackerFixedDiceCount
        case defenderFixedDiceCount
        case effectiveKeeperDefenseDice, pendingGaugeCharges
        case appliedBattleCardIDs, fixedDiceCancelled
        case gaugePendingLocked, attackSupportTotal
        case defenseSupportTotal, keeperAttributeRaw
        case nullifiedBy, movementStartBattle
        case retreatingBattle, defenderValkyrieDiceApplied
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        attacker = try c.decode(Int.self, forKey: .attacker)
        attackerUnitID = try c.decode(
            Int.self, forKey: .attackerUnitID)
        defenderPlayer = try c.decodeIfPresent(
            Int.self, forKey: .defenderPlayer)
        defenderUnitID = try c.decodeIfPresent(
            Int.self, forKey: .defenderUnitID)
        keeperID = try c.decodeIfPresent(
            Int.self, forKey: .keeperID)
        keeperName = try c.decodeIfPresent(
            String.self, forKey: .keeperName)
        keeperDefenseDice = try c.decode(
            Int.self, forKey: .keeperDefenseDice)
        keeperObjectID = try c.decodeIfPresent(
            Int.self, forKey: .keeperObjectID)
        keeperOwner = try c.decodeIfPresent(
            Int.self, forKey: .keeperOwner)
        stage = try c.decodeIfPresent(
            Stage.self, forKey: .stage) ?? .preRoll
        decisionPlayer = try c.decode(
            Int.self, forKey: .decisionPlayer)
        attackRolls = try c.boundedArrayIfPresent(
            Int.self, forKey: .attackRolls, limit: 12) ?? []
        defenseRolls = try c.boundedArrayIfPresent(
            Int.self, forKey: .defenseRolls, limit: 12) ?? []
        attackTotal = try c.decodeIfPresent(
            Int.self, forKey: .attackTotal) ?? 0
        defenseTotal = try c.decodeIfPresent(
            Int.self, forKey: .defenseTotal) ?? 0
        attackerValkyrie = try c.decodeIfPresent(
            Bool.self, forKey: .attackerValkyrie) ?? false
        defenderValkyrie = try c.decodeIfPresent(
            Bool.self, forKey: .defenderValkyrie) ?? false
        selfDestructBy = try c.decodeIfPresent(
            Int.self, forKey: .selfDestructBy)
        usedCardPlayers = Set(try c.boundedArrayIfPresent(
            Int.self, forKey: .usedCardPlayers, limit: 8) ?? [])
        submittedEffects = try c.boundedDictionaryIfPresent(
            [Int: String].self,
            forKey: .submittedEffects, limit: 8)
        submittedCardIDs = try c.boundedDictionaryIfPresent(
            [Int: Int].self,
            forKey: .submittedCardIDs, limit: 8)
        gaugeCharged = try c.decodeIfPresent(
            Bool.self, forKey: .gaugeCharged)
        triggeredEffects = Set(try c.boundedArrayIfPresent(
            String.self, forKey: .triggeredEffects,
            limit: 32) ?? [])
        attackerFixedDice = try c.decodeIfPresent(
            Bool.self, forKey: .attackerFixedDice)
        defenderFixedDice = try c.decodeIfPresent(
            Bool.self, forKey: .defenderFixedDice)
        attackerFixedDiceCount = try c.decodeIfPresent(
            Int.self, forKey: .attackerFixedDiceCount)
        defenderFixedDiceCount = try c.decodeIfPresent(
            Int.self, forKey: .defenderFixedDiceCount)
        effectiveKeeperDefenseDice = try c.decodeIfPresent(
            Int.self, forKey: .effectiveKeeperDefenseDice)
        pendingGaugeCharges = try c.boundedDictionaryIfPresent(
            [Int: Int].self,
            forKey: .pendingGaugeCharges, limit: 8)
        appliedBattleCardIDs = try c.boundedDictionaryIfPresent(
            [Int: Int].self,
            forKey: .appliedBattleCardIDs, limit: 8)
        fixedDiceCancelled = try c.decodeIfPresent(
            Bool.self, forKey: .fixedDiceCancelled)
        gaugePendingLocked = try c.decodeIfPresent(
            Bool.self, forKey: .gaugePendingLocked)
        attackSupportTotal = try c.decodeIfPresent(
            Int.self, forKey: .attackSupportTotal)
        defenseSupportTotal = try c.decodeIfPresent(
            Int.self, forKey: .defenseSupportTotal)
        keeperAttributeRaw = try c.decodeIfPresent(
            Int.self, forKey: .keeperAttributeRaw)
        nullifiedBy = try c.decodeIfPresent(
            Int.self, forKey: .nullifiedBy)
        movementStartBattle = try c.decodeIfPresent(
            Bool.self, forKey: .movementStartBattle)
        retreatingBattle = try c.decodeIfPresent(
            Bool.self, forKey: .retreatingBattle)
        defenderValkyrieDiceApplied = try c.decodeIfPresent(
            Bool.self, forKey: .defenderValkyrieDiceApplied)
    }
}

extension UnitState: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, members, position, history, jailedTurns
        case nextRollBias, hasLeftStart, effects
        case permanentDicePenalty
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        members = try container.boundedArray(
            Chessman.self, forKey: .members, limit: 3)
        position = try container.decode(NodeRef.self,
                                        forKey: .position)
        history = try container.boundedArray(
            NodeRef.self, forKey: .history, limit: 128)
        jailedTurns = try container.decode(Int.self,
                                           forKey: .jailedTurns)
        nextRollBias = try container.decode(Int.self,
                                            forKey: .nextRollBias)
        hasLeftStart = try container.decodeIfPresent(
            Bool.self, forKey: .hasLeftStart) ?? (history.count > 1)
        effects = try container.boundedArrayIfPresent(
            TimedEffect.self, forKey: .effects, limit: 64) ?? []
        permanentDicePenalty = try container
            .boundedDictionaryIfPresent(
                [Int: Int].self,
                forKey: .permanentDicePenalty, limit: 16) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(members, forKey: .members)
        try container.encode(position, forKey: .position)
        try container.encode(history, forKey: .history)
        try container.encode(jailedTurns, forKey: .jailedTurns)
        try container.encode(nextRollBias, forKey: .nextRollBias)
        try container.encode(hasLeftStart, forKey: .hasLeftStart)
        try container.encode(effects, forKey: .effects)
        try container.encode(permanentDicePenalty,
                             forKey: .permanentDicePenalty)
    }
}

extension GameEngine.Continuation: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, player, remainingSteps, rest, chargesGauge, retreating
        case voluntary, movementStart
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)
        let player = try container.decode(Int.self, forKey: .player)
        switch kind {
        case "movement":
            self = .movement(
                player: player,
                remainingSteps: try container.decode(
                    Int.self, forKey: .remainingSteps),
                chargesGauge: try container.decodeIfPresent(
                    Bool.self, forKey: .chargesGauge) ?? true)
        case "teleportMovement":
            self = .teleportMovement(
                player: player,
                remainingSteps: try container.decode(
                    Int.self, forKey: .remainingSteps))
        case "encounter":
            self = .encounter(
                player: player,
                rest: try container.decode(
                    [GameEngine.Continuation].self, forKey: .rest),
                retreating: try container.decodeIfPresent(
                    Bool.self, forKey: .retreating) ?? false,
                movementStart: try container.decodeIfPresent(
                    Bool.self, forKey: .movementStart) ?? false)
        case "afterWarp":
            self = .afterWarp(player: player)
        case "afterLandMerge":
            self = .afterLandMerge(player: player)
        case "battleAndEnd":
            self = .battleAndEnd(player: player)
        case "retreat":
            self = .retreat(
                player: player,
                remainingSteps: try container.decode(
                    Int.self, forKey: .remainingSteps),
                voluntary: try container.decodeIfPresent(
                    Bool.self, forKey: .voluntary) ?? false)
        case "endTurn":
            self = .endTurn(player: player)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: container,
                debugDescription: "알 수 없는 후속 처리: \(kind)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .movement(let player, let remainingSteps, let charges):
            try container.encode("movement", forKey: .kind)
            try container.encode(player, forKey: .player)
            try container.encode(remainingSteps, forKey: .remainingSteps)
            try container.encode(charges, forKey: .chargesGauge)
        case .teleportMovement(let player, let remainingSteps):
            try container.encode("teleportMovement", forKey: .kind)
            try container.encode(player, forKey: .player)
            try container.encode(remainingSteps, forKey: .remainingSteps)
        case .encounter(let player, let rest, let retreating,
                        let movementStart):
            try container.encode("encounter", forKey: .kind)
            try container.encode(player, forKey: .player)
            try container.encode(rest, forKey: .rest)
            try container.encode(retreating, forKey: .retreating)
            try container.encode(movementStart,
                                 forKey: .movementStart)
        case .afterWarp(let player):
            try container.encode("afterWarp", forKey: .kind)
            try container.encode(player, forKey: .player)
        case .afterLandMerge(let player):
            try container.encode("afterLandMerge", forKey: .kind)
            try container.encode(player, forKey: .player)
        case .battleAndEnd(let player):
            try container.encode("battleAndEnd", forKey: .kind)
            try container.encode(player, forKey: .player)
        case .retreat(let player, let remainingSteps,
                      let voluntary):
            try container.encode("retreat", forKey: .kind)
            try container.encode(player, forKey: .player)
            try container.encode(remainingSteps, forKey: .remainingSteps)
            try container.encode(voluntary, forKey: .voluntary)
        case .endTurn(let player):
            try container.encode("endTurn", forKey: .kind)
            try container.encode(player, forKey: .player)
        }
    }
}

extension GameEngine: Codable {
    private enum CodingKeys: String, CodingKey {
        case graph, cardPool, players, phase, turn, actionLog, events
        case mapAttribute, keepers, bombs, nextKeeperID, nextBombID
        case battleContinuation, battleResumeMovement, rng
        case tileOverrides, pendingContinuation, declinedJoins
        case armageddonTurnsLeft, armageddonUser
        case battleResumeChargesGauge, branchChargesGauge
        case branchTeleport, skipEncounterKey, skipEncounterKeys
        case pendingStepGaugeCharge, landChainCount
        case peaceAvoidanceLogged
        case battleLoserContinuation, consecutiveWarpCount
        case skipStartEncounterOnce, totalActionCount, nextEventID
        case expectedRollPlayer
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 174-8: 거대 배열은 개수 상한을 넘으면 요소
        // 디코딩을 중단하고 즉시 거부한다.
        func bounded<T: Decodable>(
            _ type: T.Type, forKey key: CodingKeys,
            limit: Int) throws -> [T] {
            var nested = try container.nestedUnkeyedContainer(
                forKey: key)
            var result: [T] = []
            while !nested.isAtEnd {
                if result.count >= limit {
                    throw DecodingError.dataCorrupted(
                        DecodingError.Context(
                            codingPath: container.codingPath,
                            debugDescription:
                                "배열 개수 상한 초과"))
                }
                result.append(try nested.decode(T.self))
            }
            return result
        }
        graph = try container.decode(RouteGraph.self, forKey: .graph)
        cardPool = try bounded(CardKind.self, forKey: .cardPool,
                               limit: 21)
        players = try bounded(PlayerState.self, forKey: .players,
                              limit: 8)
        phase = try container.decode(GamePhase.self, forKey: .phase)
        turn = try container.decode(Int.self, forKey: .turn)
        actionLog = try bounded(GameAction.self,
                                forKey: .actionLog,
                                limit: Self.maxRetainedActions)
        events = try bounded(GameEvent.self, forKey: .events,
                             limit: Self.maxRetainedEvents)
        mapAttribute = try container.decode(
            ChessmanAttribute.self, forKey: .mapAttribute)
        keepers = try bounded(KeeperState.self, forKey: .keepers,
                              limit: 10_000)
        bombs = try bounded(BombState.self, forKey: .bombs,
                            limit: 10_000)
        nextKeeperID = try container.decode(Int.self, forKey: .nextKeeperID)
        nextBombID = try container.decode(Int.self, forKey: .nextBombID)
        battleContinuation = try bounded(
            Continuation.self, forKey: .battleContinuation,
            limit: 100)
        battleResumeMovement = try container.decodeIfPresent(
            Int.self, forKey: .battleResumeMovement)
        rng = try container.decode(SeededRNG.self, forKey: .rng)
        // 181-5: tileOverrides도 개수 상한을 둔다.
        tileOverrides = try container.boundedDictionary(
            [NodeRef: TileKind].self,
            forKey: .tileOverrides, limit: 4096)
        pendingContinuation = try bounded(
            Continuation.self, forKey: .pendingContinuation,
            limit: 100)
        declinedJoins = Set(try bounded(
            String.self, forKey: .declinedJoins, limit: 64))
        armageddonTurnsLeft = try container.decodeIfPresent(
            Int.self, forKey: .armageddonTurnsLeft)
        armageddonUser = try container.decodeIfPresent(
            Int.self, forKey: .armageddonUser)
        battleResumeChargesGauge = try container.decodeIfPresent(
            Bool.self, forKey: .battleResumeChargesGauge)
        branchChargesGauge = try container.decodeIfPresent(
            Bool.self, forKey: .branchChargesGauge)
        branchTeleport = try container.decodeIfPresent(
            Bool.self, forKey: .branchTeleport)
        // 구버전 단일 키는 공격자 구분이 없어 버린다.
        // 무효화 직후 저장된 경우에만 같은 상대와 한 번
        // 더 전투할 수 있지만, 다음 플레이어까지
        // 건너뛰는 누수보다는 낫다.
        _ = try container.decodeIfPresent(
            String.self, forKey: .skipEncounterKey)
        if container.contains(.skipEncounterKeys),
           !(try container.decodeNil(forKey: .skipEncounterKeys)) {
            skipEncounterKeys = Set(try bounded(
                String.self, forKey: .skipEncounterKeys, limit: 64))
        } else {
            skipEncounterKeys = []
        }
        pendingStepGaugeCharge = try container.decodeIfPresent(
            Bool.self, forKey: .pendingStepGaugeCharge)
        landChainCount = try container.decodeIfPresent(
            Int.self, forKey: .landChainCount)
        peaceAvoidanceLogged = try container.decodeIfPresent(
            Bool.self, forKey: .peaceAvoidanceLogged)
        if container.contains(.battleLoserContinuation),
           !(try container.decodeNil(
               forKey: .battleLoserContinuation)) {
            battleLoserContinuation = try bounded(
                Continuation.self,
                forKey: .battleLoserContinuation, limit: 100)
        } else {
            battleLoserContinuation = nil
        }
        consecutiveWarpCount = try container.decodeIfPresent(
            Int.self, forKey: .consecutiveWarpCount)
        skipStartEncounterOnce = try container.decodeIfPresent(
            Bool.self, forKey: .skipStartEncounterOnce) ?? false
        totalActionCount = try container.decodeIfPresent(
            Int.self, forKey: .totalActionCount) ?? actionLog.count
        // 135회차 2번: 차례 중복 기록도 저장에 남긴다.
        expectedRollPlayer = try container.decodeIfPresent(
            Int.self, forKey: .expectedRollPlayer)
        nextEventID = try container.decodeIfPresent(
            Int.self, forKey: .nextEventID)
            ?? ((events.map(\.id).max() ?? -1) + 1)
        // 구버전의 긴 로그도 불러올 때 상한으로 줄인다.
        if actionLog.count > Self.maxRetainedActions {
            actionLog = Array(actionLog.suffix(Self.maxRetainedActions))
        }
        if events.count > Self.maxRetainedEvents {
            events = Array(events.suffix(Self.maxRetainedEvents))
        }
        goalDistances = graph.goalDistances()
        teleportDistances = graph.goalDistances(
            includeWarp: false)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(graph, forKey: .graph)
        try container.encode(cardPool, forKey: .cardPool)
        try container.encode(players, forKey: .players)
        try container.encode(phase, forKey: .phase)
        try container.encode(turn, forKey: .turn)
        try container.encode(actionLog, forKey: .actionLog)
        try container.encode(events, forKey: .events)
        try container.encode(totalActionCount, forKey: .totalActionCount)
        try container.encode(nextEventID, forKey: .nextEventID)
        try container.encode(mapAttribute, forKey: .mapAttribute)
        try container.encode(keepers, forKey: .keepers)
        try container.encode(bombs, forKey: .bombs)
        try container.encode(nextKeeperID, forKey: .nextKeeperID)
        try container.encode(nextBombID, forKey: .nextBombID)
        try container.encode(battleContinuation, forKey: .battleContinuation)
        try container.encodeIfPresent(
            battleResumeMovement, forKey: .battleResumeMovement)
        try container.encode(rng, forKey: .rng)
        try container.encode(tileOverrides, forKey: .tileOverrides)
        try container.encode(pendingContinuation, forKey: .pendingContinuation)
        try container.encode(declinedJoins, forKey: .declinedJoins)
        try container.encodeIfPresent(
            armageddonTurnsLeft, forKey: .armageddonTurnsLeft)
        try container.encodeIfPresent(
            armageddonUser, forKey: .armageddonUser)
        try container.encodeIfPresent(
            battleResumeChargesGauge,
            forKey: .battleResumeChargesGauge)
        try container.encodeIfPresent(
            branchChargesGauge,
            forKey: .branchChargesGauge)
        try container.encodeIfPresent(
            branchTeleport,
            forKey: .branchTeleport)
        try container.encode(
            skipEncounterKeys,
            forKey: .skipEncounterKeys)
        try container.encodeIfPresent(
            pendingStepGaugeCharge,
            forKey: .pendingStepGaugeCharge)
        try container.encodeIfPresent(
            landChainCount,
            forKey: .landChainCount)
        try container.encodeIfPresent(
            peaceAvoidanceLogged,
            forKey: .peaceAvoidanceLogged)
        try container.encodeIfPresent(
            battleLoserContinuation,
            forKey: .battleLoserContinuation)
        try container.encodeIfPresent(
            consecutiveWarpCount,
            forKey: .consecutiveWarpCount)
        try container.encode(
            skipStartEncounterOnce,
            forKey: .skipStartEncounterOnce)
        try container.encodeIfPresent(
            expectedRollPlayer,
            forKey: .expectedRollPlayer)
    }
}

// 저장 슬롯 하나에 들어가는 내용. 버전과 dice.pak 지문을 함께 남겨
// pak이 바뀌었거나 형식이 안 맞으면 크래시 없이 걸러낸다.
struct GameSaveSnapshot: Codable {
    // 새 필드는 전부 옵셔널/기본값이라 버전 1 안에서
    // 구버전 저장과 호환된다(팀 배정 없는 저장은 노멀).
    static let currentVersion = 1

    var version: Int
    var savedAt: Date
    var mapID: Int
    var mapName: String
    var budget: Int
    var archiveFingerprint: String
    var engine: GameEngine
    // 저장 시점까지의 플레이 시간(초). TOTAL TIME 이어하기용.
    // 구버전 저장에는 없어 옵셔널이다.
    var elapsedSeconds: Double? = nil

    // 현재 pak 기준으로 이어서 해도 안전한지 검사한다.
    // 문제가 있으면 이유를, 없으면 nil을 돌려준다.
    func validationError(currentGraph: RouteGraph,
                         chessmanCatalog: [Chessman],
                         cardCatalog: [CardKind],
                         placedKeepers: [KeeperState]? = nil)
        -> String? {
        let chessmanIDs = Set(chessmanCatalog.map(\.id))
        let cardIDs = Set(cardCatalog.map(\.id))
        guard version == Self.currentVersion else {
            return "저장 버전이 맞지 않아 (저장 \(version), 현재 \(Self.currentVersion))"
        }
        guard engine.graph == currentGraph else {
            return "맵 데이터가 저장할 때와 달라서 이어할 수 없어"
        }
        let players = engine.players
        guard (2...8).contains(players.count) else {
            return "인원수가 범위를 벗어났어"
        }
        // 오프라인 저장은 앞쪽 사람 1~8명 + 나머지
        // 컴퓨터다(한 기기 다인전 포함). 원격 종류나
        // 컴퓨터 뒤에 사람이 끼면 깨진 저장이다.
        let humanCount = players.prefix(while: {
            $0.kind == .human
        }).count
        guard humanCount >= 1,
              players.dropFirst(humanCount)
                  .allSatisfy({ $0.kind == .computer })
        else { return "플레이어 종류가 깨졌어" }
        guard (1...100_000_000).contains(engine.turn) else {
            return "턴 정보가 깨졌어"
        }
        guard PartyRules.budgets.contains(budget) else {
            return "소환 수치 정보가 깨졌어"
        }
        // 130회차 3·4번: 저장 시각 범위와 빈 카탈로그 구분.
        if chessmanCatalog.isEmpty {
            return "체스맨 목록을 불러오지 못했어"
        }
        guard mapName.count <= 100, !mapName.isEmpty,
              savedAt.timeIntervalSince1970 >= 1_577_836_800,
              savedAt.timeIntervalSinceNow <= 86_400,
              archiveFingerprint.count <= 128,
              (elapsedSeconds.map {
                  $0.isFinite && $0 >= 0 && $0 <= 100_000_000
              } ?? true)
        else { return "저장 정보가 깨졌어" }
        guard engine.events.count <= GameEngine.maxRetainedEvents,
              engine.actionLog.count <= GameEngine.maxRetainedActions,
              (0...100_000_000).contains(engine.totalActionCount),
              engine.totalActionCount >= engine.actionLog.count,
              (0...100_000_000).contains(engine.nextEventID),
              engine.nextEventID >= engine.events.count,
              engine.events.allSatisfy({
                  $0.id >= 0 && $0.id < engine.nextEventID
              }),
              zip(engine.events, engine.events.dropFirst())
                .allSatisfy({ $0.id < $1.id })
        else { return "기록이 너무 커" }
        // 행동 기록 항목 범위도 방 검증과 같게 본다
        // (50회차). 재생에는 쓰지 않지만 진단 표시 전용
        // 기록에 조작값이 남지 않게 한다.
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
            case .chooseJoin, .passBattle:
                break
            case .useCard(let cardID, let unit, let parameter):
                guard cardIDs.isEmpty
                        || cardIDs.contains(cardID),
                      (0...7).contains(unit),
                      (-12...12).contains(parameter) else {
                    return "행동 기록이 깨졌어"
                }
            case .useAbility(let memberID, let unit,
                             let parameter):
                guard chessmanIDs.isEmpty
                        || chessmanIDs.contains(memberID),
                      (0...7).contains(unit),
                      (-12...12).contains(parameter) else {
                    return "행동 기록이 깨졌어"
                }
            case .battleCard(let cardID):
                guard cardIDs.isEmpty
                        || cardIDs.contains(cardID) else {
                    return "행동 기록이 깨졌어"
                }
            }
        }
        for event in engine.events {
            guard event.text.count <= 1000,
                  (event.presentation?.label?.count ?? 0) <= 200
            else {
                return "기록이 너무 커"
            }
            if let presentation = event.presentation {
                // 숫자 필드도 방 스냅샷과 같은 범위로 본다
                // (47회차). 표시 전용이라 조작·손상 세이브
                // 에서 연출 표시만 깨지는 것을 막는다.
                guard players.indices.contains(presentation.player),
                      presentation.from.map({
                          currentGraph.contains($0)
                      }) ?? true,
                      presentation.to.map({
                          currentGraph.contains($0)
                      }) ?? true,
                      presentation.rolls.count <= 12,
                      presentation.secondaryRolls.count <= 12,
                      presentation.rolls.allSatisfy({
                          (1...6).contains($0)
                      }),
                      presentation.secondaryRolls.allSatisfy({
                          (1...6).contains($0)
                      }),
                      presentation.sides == 4
                        || presentation.sides == 6,
                      (presentation.primaryTotal.map {
                          (-50...200).contains($0)
                      } ?? true),
                      (presentation.secondaryTotal.map {
                          (-50...200).contains($0)
                      } ?? true),
                      (presentation.unitID.map {
                          (0...1_000_000).contains($0)
                      } ?? true),
                      (presentation.primaryFixedDiceCount.map {
                          (0...6).contains($0)
                      } ?? true),
                      (presentation.secondaryFixedDiceCount.map {
                          (0...6).contains($0)
                      } ?? true),
                      (presentation.battleDefenderPlayer.map {
                          players.indices.contains($0)
                      } ?? true),
                      (presentation.battleDefenderUnitID.map {
                          (0...1_000_000).contains($0)
                      } ?? true),
                      (presentation.battleKeeperID.map {
                          (0...1_000_000).contains($0)
                      } ?? true),
                      (presentation.battleKeeperName?.count ?? 0)
                        <= 100,
                      (presentation.battleRollSide.map {
                          (0...1).contains($0)
                      } ?? true),
                      (presentation.battleKeeperDefenseDice.map {
                          (0...12).contains($0)
                      } ?? true),
                      (presentation.battleKeeperObjectID.map {
                          (0...10000).contains($0)
                      } ?? true)
                else { return "연출 기록이 깨졌어" }
            }
        }
        // 카드 풀 자체도 검사한다. 빈 풀/거대 가중치는
        // 상자/축복 뽑기에서 크래시가 될 수 있다.
        // 원본 CardList 풀은 21종, 뽑기 가중치 최대 4다.
        // 133회차 7번: 21종 미만 풀 저장도 이어할 수 있게.
        guard (0...21).contains(engine.cardPool.count),
              Set(engine.cardPool.map(\.id)).count
                == engine.cardPool.count,
              engine.cardPool.allSatisfy({
                  // 141회차 8번: 카탈로그가 비어도 원본
                  // 카드 ID 범위(1...50) 밖 가짜 카드는 거부.
                  (cardIDs.isEmpty
                      ? (1...50).contains($0.id)
                          && !$0.name.isEmpty
                      : cardIDs.contains($0.id))
                      && $0.name.count <= 50
                      && ($0.weight.map { (1...4).contains($0) }
                          ?? true)
                      && ($0.category.map { (0...20).contains($0) }
                          ?? true)
                      && ($0.effectID.map { (0...50).contains($0) }
                          ?? true)
              })
        else { return "카드 정보가 깨졌어" }
        // 192-8: 빈 풀인데 손패가 있으면 전투 카드 환불이
        // 풀에서 찾지 못해 카드가 사라진다.
        if engine.cardPool.isEmpty,
           players.contains(where: { !$0.cards.isEmpty }) {
            return "카드 정보가 깨졌어"
        }
        // 카드풀 가중치까지 원본 카탈로그와 대조한다
        // (43회차). 구버전 저장의 옵셔널 필드 없음은
        // 허용하되, 있으면 카탈로그와 같아야 한다.
        // 175-3: 빈 카드풀로 시작한 게임도 카드 없이
        // 이어할 수 있게 카탈로그 대조를 건너뛴다.
        if !cardCatalog.isEmpty, !engine.cardPool.isEmpty {
            // 순서까지 원본 CardList와 같아야 한다. 첫 카드만
            // 뽑기 가중치가 1/65 더 붙어 순서 조작으로
            // 확률이 이동한다(44회차).
            guard engine.cardPool.map(\.id)
                    == cardCatalog.map(\.id)
            else { return "카드 정보가 깨졌어" }
            let catalogByID = Dictionary(
                uniqueKeysWithValues: cardCatalog.map {
                    ($0.id, $0)
                })
            for card in engine.cardPool {
                guard let original = catalogByID[card.id],
                      card.name == original.name,
                      card.category == nil
                        || card.category == original.category,
                      card.effectID == nil
                        || card.effectID == original.effectID,
                      // 175-8: 카탈로그 가중치가 있으면
                      // nil로 파일 번호 기본값을 쓰지 못한다.
                      card.weight == original.weight
                        || (card.weight == nil
                            && original.weight == nil)
                else { return "카드 정보가 깨졌어" }
            }
        }
        // 타일 오버라이드는 맵 안 좌표만, 같은 좌표 중복 없음.
        // 정상 경로는 랜덤한번 칸 변환(16종)과 저주 변환뿐이라
        // 임의 칸 종료/종료 칸 저주를 막는다.
        var overrideCells: Set<String> = []
        let randomOnceKinds: Set<TileKind> = [
            .forward3, .forward4, .jail, .box, .cup, .sword,
            .wand, .disk, .ability, .soulPool, .blessing,
            .curse, .clover, .misfortune, .doa, .arena]
        for (ref, tile) in engine.tileOverrides {
            guard currentGraph.contains(ref)
            else { return "타일 정보가 깨졌어" }
            let node = currentGraph.node(ref)
            if tile == .curse {
                // 워프·더미 칸 저주는 착지에서 워프 대신
                // 손패 상실이 돼 정상 경로에 없다(54회차).
                // 더미 타일 일반 칸 저주 설치는 정상이다.
                // 더미 연결 노드만 막는다(108회차 1번).
                guard node.tile != .start, node.tile != .goal,
                      node.tile != .curse, !node.tile.isWarp,
                      !currentGraph.isDummyConnector(ref)
                else { return "타일 정보가 깨졌어" }
            } else {
                // 변환 풀은 그 맵 타일에 있는 종류뿐이다
                // (62회차).
                let mapPool: Set<TileKind> = Set(
                    currentGraph.routes.flatMap { $0 }
                        .map(\.tile))
                guard node.tile == .randomOnce,
                      randomOnceKinds.contains(tile),
                      mapPool.contains(tile)
                else { return "타일 정보가 깨졌어" }
            }
            guard overrideCells.insert("\(node.x),\(node.y)").inserted
            else { return "타일 정보가 깨졌어" }
        }
        guard engine.declinedJoins.count <= 64,
              engine.skipEncounterKeys.count <= 64,
              // 워프는 착지당 한 번이라 정상값은 0/1이다
              // (93회차).
              (engine.consecutiveWarpCount ?? 0) >= 0,
              (engine.consecutiveWarpCount ?? 0) <= 1,
              (engine.battleResumeMovement ?? 0) >= 0,
              (engine.battleResumeMovement ?? 0) <= 30,
              (engine.landChainCount ?? 0) >= 0,
              // 착지 연쇄 32는 다음 타일 효과를 억제하므로
              // 정상 연쇄 상한 안으로 제한한다(96회차).
              // 착지 연쇄 32까지 정상이다(100회차 1번).
              (engine.landChainCount ?? 0) <= 32
        else { return "진행 정보가 깨졌어" }
        // 일시 상태 플래그는 현재 단계와 맞아야 한다.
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
        if isRollPhase, (engine.landChainCount ?? 0) != 0 {
            return "진행 정보가 깨졌어"
        }
        if isRollPhase, (engine.consecutiveWarpCount ?? 0) != 0 {
            return "진행 정보가 깨졌어"
        }
        // 138회차 8번: 분기 단계에서는 워프 직후 상태가
        // 아니므로 연속 워프 1이 정상이 아니다.
        if isBranchPhase,
           (engine.consecutiveWarpCount ?? 0) != 0 {
            return "진행 정보가 깨졌어"
        }
        if engine.branchTeleport == true {
            guard isBranchPhase,
                  engine.branchChargesGauge == false
            else { return "진행 정보가 깨졌어" }
        }
        if isBranchPhase, engine.branchChargesGauge == nil {
            return "진행 정보가 깨졌어"
        }
        if engine.pendingStepGaugeCharge == true, !isJoinPhase {
            return "진행 정보가 깨졌어"
        }
        // 게이지 +1/칸은 일반 전진만이다. 후퇴 후속과
        // 조합된 합류 단계는 조작이다(97회차 6번).
        if engine.pendingStepGaugeCharge == true {
            func hasRetreat(
                _ stack: [GameEngine.Continuation]) -> Bool {
                stack.contains {
                    switch $0 {
                    case .retreat:
                        return true
                    case .encounter(_, let rest, _, _):
                        return hasRetreat(rest)
                    default:
                        return false
                    }
                }
            }
            if hasRetreat(engine.pendingContinuation) {
                return "진행 정보가 깨졌어"
            }
            // 195-7: 텔레포트/날개 착지 합류(afterWarp)는
            // 일반 전진 충전이 아니다.
            func firstIsAfterWarp(
                _ stack: [GameEngine.Continuation]) -> Bool {
                guard let first = stack.first else {
                    return false
                }
                switch first {
                case .afterWarp:
                    return true
                case .encounter(_, let rest, _, _):
                    return firstIsAfterWarp(rest)
                default:
                    return false
                }
            }
            if firstIsAfterWarp(engine.pendingContinuation) {
                return "진행 정보가 깨졌어"
            }
        }
        // 비활성 아마게돈 잔여·사용자도 범위 안이어야
        // 한다(108회차 7번).
        if !engine.armageddonActive {
            guard (engine.armageddonTurnsLeft ?? 0) >= 0,
                  (engine.armageddonTurnsLeft ?? 0) <= 3,
                  engine.armageddonUser.map({
                      players.indices.contains($0)
                  }) ?? true
            else { return "아마게돈 정보가 깨졌어" }
        }
        if isBattlePhase {
            // 178-5: encounter로 감싼 이동의 충전 플래그도
            // battleResumeChargesGauge와 대조한다.
            func firstMovementCharges(
                _ stack: [GameEngine.Continuation]
            ) -> Bool? {
                guard let first = stack.first else {
                    return nil
                }
                switch first {
                case .movement(_, _, let charges):
                    return charges
                case .encounter(_, let rest, _, _):
                    return firstMovementCharges(rest)
                default:
                    return nil
                }
            }
            if let charges = firstMovementCharges(
                engine.battleContinuation) {
                guard engine.battleResumeChargesGauge == charges
                else { return "진행 정보가 깨졌어" }
            } else {
                guard engine.battleResumeChargesGauge == nil
                else { return "진행 정보가 깨졌어" }
            }
        }
        if engine.armageddonActive {
            guard let user = engine.armageddonUser,
                  players.indices.contains(user),
                  (1...3).contains(engine.armageddonTurnsLeft ?? 0)
            else { return "아마게돈 정보가 깨졌어" }
            // 137회차 8번: 잔여 3턴인데 차례 대기가
            // 사용자 차례가 아니면 발동 직후가 아니다.
            // 사용자 차례 진행 중 단계는 허용한다.
            // 196-5: 분기·합류·전투 단계도 같은 관계다.
            let phasePlayer: Int? = {
                switch engine.phase {
                case .awaitingRoll(let player),
                     .awaitingBranch(let player, _, _, _),
                     .awaitingJoin(let player, _),
                     .awaitingBattle(let player, _):
                    return player
                case .finished:
                    return nil
                }
            }()
            if engine.armageddonTurnsLeft == 3,
               let phasePlayer, phasePlayer != user {
                return "아마게돈 정보가 깨졌어"
            }
        }
        // 후속 처리 스택 검사(플레이어/칸수/깊이).
        func continuationError(
            _ stack: [GameEngine.Continuation], depth: Int
        ) -> Bool {
            if depth > 100 || stack.count > 100 { return true }
            for (index, item) in stack.enumerated() {
                switch item {
                case .movement(let player, let steps, _):
                    // 129회차 7번: 이동 프레임 뒤 프레임은
                    // 실행에서 버려지므로 마지막이어야 한다.
                    if !players.indices.contains(player)
                        || !(0...30).contains(steps)
                        || index != stack.count - 1 {
                        return true
                    }
                case .teleportMovement:
                    // 생성 경로가 없는 프레임이라 조작
                    // 세이브로 끼워넣을 수 없다(79회차).
                    return true
                case .endTurn(let player):
                    // 턴 종료 뒤에 다른 프레임이 오면
                    // 턴을 넘긴 뒤 이전 플레이어가 다시
                    // 움직일 수 있다(79회차).
                    if !players.indices.contains(player)
                        || index != stack.count - 1 {
                        return true
                    }
                case .retreat(let player, let steps, _):
                    // 전투 후퇴 최대 6, DOA 3/6, 후방 최대
                    // 4칸뿐이다(92회차).
                    if !players.indices.contains(player)
                        || !(0...6).contains(steps) { return true }
                case .encounter(let player, let rest,
                                let retreating,
                                let movementStart):
                    if !players.indices.contains(player)
                        || continuationError(rest, depth: depth + 1) {
                        return true
                    }
                    // 후퇴 조우 뒤에 일반 이동을 이어 붙여
                    // 상대 전투를 피할 수 없다(104회차 6번).
                    if retreating, rest.contains(where: {
                        if case .movement = $0 { return true }
                        if case .teleportMovement = $0 {
                            return true
                        }
                        return false
                    }) { return true }
                    if retreating, movementStart { return true }
                    // 192-3: 착지 프레임을 품은 조우 뒤에
                    // 다른 프레임이 오면 착지 처리 뒤 바로
                    // 턴 종료 등으로 덮을 수 있다.
                    func containsLandingFrame(
                        _ stack: [GameEngine.Continuation]
                    ) -> Bool {
                        stack.contains {
                            switch $0 {
                            case .afterWarp, .afterLandMerge,
                                 .battleAndEnd:
                                return true
                            case .encounter(_, let inner,
                                            _, _):
                                return containsLandingFrame(
                                    inner)
                            default:
                                return false
                            }
                        }
                    }
                    if containsLandingFrame(rest),
                       index != stack.count - 1 {
                        return true
                    }
                case .afterWarp(let player),
                     .afterLandMerge(let player),
                     .battleAndEnd(let player):
                    if !players.indices.contains(player) { return true }
                    // 착지 프레임 뒤 후속 프레임으로 전투·
                    // 합류 단계를 덮을 수 없다(100회차 5번).
                    if index != stack.count - 1 { return true }
                }
            }
            return false
        }
        guard !continuationError(engine.pendingContinuation, depth: 0),
              !continuationError(engine.battleContinuation, depth: 0),
              !continuationError(
                engine.battleLoserContinuation ?? [], depth: 0)
        else { return "진행 정보가 깨졌어" }
        // 후속 처리 프레임 소유자 검사(70회차). 이동·후퇴·
        // 착지 프레임은 스택 소유자 것이어야 하고, 조우
        // 프레임 안쪽은 그 조우 플레이어 기준으로 다시 본다.
        // 합류·패자 후속 처리도 첫 프레임만 보지 않는다.
        func framesBelong(
            _ stack: [GameEngine.Continuation],
            owner: Int,
            allowEncounterSwitch: Bool = true,
            switchDepth: Int = 0,
            rootOwner: Int? = nil,
            allowedSwitchOwners: Set<Int>? = nil) -> Bool {
            let root = rootOwner ?? owner
            for item in stack {
                switch item {
                case .movement(let framePlayer, _, _),
                     .teleportMovement(let framePlayer, _),
                     .afterWarp(let framePlayer),
                     .afterLandMerge(let framePlayer),
                     .battleAndEnd(let framePlayer),
                     .retreat(let framePlayer, _, _):
                    if framePlayer != owner {
                        return false
                    }
                case .encounter(let framePlayer, let rest, _, _):
                    // 전투 중 후퇴한 방어 측이 키퍼와 싸우면
                    // 원래 공격 측 조우 프레임이 안쪽에 남는다.
                    // 합류 후속 처리는 소유자 전환을 허용하지
                    // 않는다.
                    if !allowEncounterSwitch,
                       framePlayer != owner {
                        return false
                    }
                    // 135회차 3번: 재귀에도 전환 금지와
                    // 전환 횟수를 전달한다. 정상 경로는
                    // 방어 측 후퇴 뒤 공격 측 복귀까지
                    // 최대 2회 전환이면 충분하고, 제3자로
                    // 계속 갈아타는 중첩은 조작이다.
                    let switched = framePlayer != owner
                    if switched, switchDepth >= 2 {
                        return false
                    }
                    if switched,
                       let allowedSwitchOwners,
                       !allowedSwitchOwners
                           .contains(framePlayer) {
                        return false
                    }
                    if !framesBelong(
                        rest, owner: framePlayer,
                        allowEncounterSwitch:
                            allowEncounterSwitch,
                        switchDepth: switchDepth
                            + (switched ? 1 : 0),
                        rootOwner: root,
                        allowedSwitchOwners:
                            allowedSwitchOwners) {
                        return false
                    }
                case .endTurn(let framePlayer):
                    // 131회차 6번: 턴 소유자만 종료할 수 있다.
                    // 135회차 3번: 조우로 소유자가 바뀌어도
                    // 턴 종료 대상은 원래 턴 플레이어다.
                    if framePlayer != root {
                        return false
                    }
                }
            }
            return true
        }
        if case .awaitingBattle(_, let battleContext) =
                engine.phase {
            let battleOwners: Set<Int> = {
                var owners: Set<Int> = [battleContext.attacker]
                if let defender = battleContext.defenderPlayer {
                    owners.insert(defender)
                }
                return owners
            }()
            guard framesBelong(
                    engine.battleContinuation,
                    owner: battleContext.attacker,
                    allowedSwitchOwners: battleOwners),
                  framesBelong(
                    engine.battleLoserContinuation ?? [],
                    owner: battleContext.attacker,
                    allowedSwitchOwners: battleOwners)
            else { return "진행 정보가 깨졌어" }
        }
        // 후속 처리 스택은 해당 단계에서만 살아 있어야 한다.
        if !engine.pendingContinuation.isEmpty {
            let firstPlayer: Int? = {
                switch engine.pendingContinuation.first {
                case .movement(let player, _, _),
                     .teleportMovement(let player, _),
                     .encounter(let player, _, _, _),
                     .afterWarp(let player),
                     .afterLandMerge(let player),
                     .battleAndEnd(let player),
                     .retreat(let player, _, _),
                     .endTurn(let player):
                    return player
                case nil:
                    return nil
                }
            }()
            guard case .awaitingJoin(let joinPlayer, _) =
                    engine.phase,
                  firstPlayer == joinPlayer,
                  framesBelong(engine.pendingContinuation,
                               owner: joinPlayer,
                               allowEncounterSwitch: false)
            else { return "진행 정보가 깨졌어" }
        }
        if !engine.battleContinuation.isEmpty, !isBattlePhase {
            return "진행 정보가 깨졌어"
        }
        // 136회차 2번: 패자 후속에는 이동 프레임이
        // 정상 경로에 없다(후퇴 뒤 턴 종료/조우만).
        func containsMovement(
            _ stack: [GameEngine.Continuation]) -> Bool {
            stack.contains {
                switch $0 {
                case .movement, .teleportMovement:
                    return true
                case .encounter(_, let rest, _, _):
                    return containsMovement(rest)
                default:
                    return false
                }
            }
        }
        if containsMovement(
            engine.battleLoserContinuation ?? []) {
            return "진행 정보가 깨졌어"
        }
        // 178-6: 패자 후속에 착지 프레임을 넣어 후퇴 착지
        // 타일 효과를 얻을 수 없다.
        func containsLanding(
            _ stack: [GameEngine.Continuation]) -> Bool {
            stack.contains {
                switch $0 {
                case .afterWarp, .afterLandMerge, .battleAndEnd:
                    return true
                case .encounter(_, let rest, _, _):
                    return containsLanding(rest)
                default:
                    return false
                }
            }
        }
        if containsLanding(
            engine.battleLoserContinuation ?? []) {
            return "진행 정보가 깨졌어"
        }
        // 139회차 1번: 합류 후속 첫 프레임은 착지/조우/
        // 전투 후속 종류뿐이다. movement/endTurn/retreat
        // 직접 삽입으로 조우를 건너뛸 수 없다.
        if isJoinPhase,
           let first = engine.pendingContinuation.first {
            switch first {
            case .afterLandMerge, .afterWarp, .encounter,
                 .battleAndEnd:
                break
            default:
                return "진행 정보가 깨졌어"
            }
        }
        if isJoinPhase, engine.pendingContinuation.isEmpty {
            return "진행 정보가 깨졌어"
        }
        // 빈 전투 후속은 조작이다(104회차 7번,
        // 108회차 6번).
        if isBattlePhase, engine.battleContinuation.isEmpty {
            return "진행 정보가 깨졌어"
        }
        if engine.battleLoserContinuation?.isEmpty == true {
            return "진행 정보가 깨졌어"
        }
        if engine.battleLoserContinuation != nil, !isBattlePhase {
            return "진행 정보가 깨졌어"
        }
        // 전투 재개 칸수는 후속 처리 첫 이동 칸수와 같거나
        // 없어야 한다(50회차). 어긋나면 이긴 뒤 엉뚱한
        // 칸수만큼 이동이 재개된다.
        if isBattlePhase {
            // 142회차 4번: encounter로 감싼 이동 프레임도
            // 재개 칸수와 대조한다.
            func firstMovementSteps(
                _ stack: [GameEngine.Continuation]
            ) -> Int? {
                guard let first = stack.first else {
                    return nil
                }
                switch first {
                case .movement(_, let steps, _):
                    return steps
                case .encounter(_, let rest, _, _):
                    return firstMovementSteps(rest)
                default:
                    return nil
                }
            }
            let expectedResume: Int? =
                firstMovementSteps(engine.battleContinuation)
            guard engine.battleResumeMovement
                    == expectedResume
            else { return "진행 정보가 깨졌어" }
            // 139회차 2번: 전투 후속 afterWarp는 감옥
            // 후보와 합류한 공격자만 정상이다.
            func containsAfterWarp(
                _ stack: [GameEngine.Continuation]) -> Bool {
                stack.contains {
                    switch $0 {
                    case .afterWarp:
                        return true
                    case .encounter(_, let rest, _, _):
                        return containsAfterWarp(rest)
                    default:
                        return false
                    }
                }
            }
            if containsAfterWarp(engine.battleContinuation),
               case .awaitingBattle(_, let battleCtx)
                    = engine.phase,
               players.indices.contains(battleCtx.attacker),
               players[battleCtx.attacker]
                    .activeUnit.jailedTurns == 0 {
                return "진행 정보가 깨졌어"
            }
        } else {
            guard engine.battleResumeMovement == nil
            else { return "진행 정보가 깨졌어" }
        }
        // 종료 단계 세이브는 이어하기로 수용하지 않는다.
        // 승리 종료 시 슬롯이 삭제돼야 하므로 남은 종료
        // 세이브는 조작·구버전이다(71회차).
        if case .finished = engine.phase {
            return "종료된 게임은 이어할 수 없어"
        } else {
            for player in players {
                for unit in player.units {
                    // 범위 검사 전에 인덱싱하면 조작 세이브
                    // 검증 자체가 크래시한다(52회차).
                    guard currentGraph.contains(unit.position)
                    else {
                        return "말 위치가 맵 범위를 벗어났어"
                    }
                    if currentGraph.node(unit.position).tile
                        == .goal {
                        return "말 위치가 맵 범위를 벗어났어"
                    }
                }
            }
        }
        // 카드·어빌리티 사용 플래그 초기화 조작은
        // 미사용 정상 상태와 구분할 증거가 없어
        // 부분 적용으로 남긴다(109회차 8번).
        // 오프라인 세이브는 팀 배정이 없어야 한다. 팀플레이는
        // 방 설정이고 방 게임은 자동저장하지 않으므로, 팀
        // 배정이 든 오프라인 세이브는 조작이다(65회차).
        guard players.allSatisfy({ $0.team == nil })
        else { return "팀 배정 정보가 깨졌어" }
        for (index, player) in players.enumerated() {
            // 플레이어끼리는 같은 체스맨을 중복 선택할 수
            // 있어 중복 검사는 플레이어 안에서만 한다.
            var seenChessmen: Set<Int> = []
            // 129회차 8번: 이름이 플레이어 종류와 맞아야 한다.
            guard player.id == index,
                  player.displayName.count <= 50,
                  player.kind == .computer
                    ? (player.displayName.isEmpty
                        || player.displayName
                            .hasPrefix("컴퓨터"))
                    : !player.displayName.hasPrefix("컴퓨터")
            else { return "플레이어 순서가 깨졌어" }
            guard !player.units.isEmpty,
                  player.units.indices.contains(player.activeUnitIndex)
            else { return "말 정보가 깨졌어" }
            guard (1...PartyRules.maxRoster)
                    .contains(player.roster.count),
                  player.cards.count <= GameEngine.maxCards,
                  // 187-8: 미사용 레거시 필드 범위.
                  (0...9).contains(player.wisdomRings),
                  (0...3).contains(player.peaceTurns),
                  (0...3).contains(player.armageddonTurns),
                  player.units.count <= PartyRules.maxRoster,
                  Set(player.units.map(\.id)).count
                    == player.units.count,
                  player.units.allSatisfy({
                      (0...1_000_000).contains($0.id)
                  }),
                  player.cards.allSatisfy({ card in
                      // 손패 이름·분류·효과ID·가중치도
                      // 카탈로그와 대조한다(66·74회차).
                      guard card.name.count <= 50 else {
                          return false
                      }
                      if cardCatalog.isEmpty {
                          // 141회차 8번
                          return (1...50).contains(card.id)
                              && !card.name.isEmpty
                      }
                      guard let original = cardCatalog.first(
                          where: { $0.id == card.id })
                      else { return false }
                      return card.name == original.name
                          && (card.category == nil
                              || card.category
                                  == original.category)
                          && (card.effectID == nil
                              || card.effectID
                                  == original.effectID)
                          && (card.weight == nil
                              || card.weight == original.weight)
                  })
            else {
                return "파티 인원이 범위를 벗어났어"
            }
            // 로스터 소환수치가 저장 예산을 넘으면 안 된다.
            // 합산 전에 범위를 봐야 Int.max 조작값이 검증
            // 자체를 오버플로로 터뜨리지 않는다. 로스터는
            // 말 멤버 합집합이라 따로 대조할 원본이 없다.
            guard player.roster.allSatisfy({
                (0...1000).contains($0.summonPoint)
            }) else { return "체스맨 능력치가 깨졌어" }
            if PartyRules.totalSummonPoint(player.roster) > budget {
                return "파티 소환수치가 예산을 벗어났어"
            }
            let rosterIDs = Set(player.roster.map(\.id))
            if let gauges = player.memberGauges {
                for (memberID, raw) in gauges {
                    guard rosterIDs.contains(memberID),
                          let member = player.roster.first(
                            where: { $0.id == memberID }),
                          raw >= 0,
                          raw <= (member.ability?.gaugeCap ?? 50)
                    else { return "게이지 정보가 깨졌어" }
                }
            }
            for unit in player.units {
                guard (1...PartyRules.maxPartySize).contains(unit.members.count)
                else { return "합류 상태가 깨졌어" }
                // 더미 연결 노드는 통과 노드라 말이
                // 주차할 수 없다(65회차). 합류 대기만
                // 예외다(109회차 3번).
                let joinDummyOK: Bool = {
                    guard case .awaitingJoin(
                        let joinPlayer, let prompt)
                        = engine.phase,
                          joinPlayer == index
                    else { return false }
                    return unit.id == prompt.activeUnitID
                        || unit.id == prompt.candidateUnitID
                }()
                guard currentGraph.contains(unit.position),
                      !currentGraph.isDummyConnector(
                          unit.position) || joinDummyOK,
                      !unit.history.isEmpty,
                      // 실제 유지 상한은 최근 128개다(73회차).
                      unit.history.count <= 128,
                      // 마지막 노드는 좌표만이 아니라
                      // NodeRef까지 현재 위치와 같아야 한다
                      // (87회차). 합류 채택도 마지막을 현재
                      // 위치로 맞춘다. 같은 좌표 다른
                      // 노드도 허용해 unit.history.last == unit.position
                      // 등호 검사를 sameCell로 넓힌다
                      // (100회차 2번).
                      unit.history.last.map({
                          currentGraph.sameCell(
                              $0, unit.position)
                      }) ?? false,
                      unit.history.allSatisfy({ currentGraph.contains($0) }),
                      (0...3).contains(unit.jailedTurns),
                      (-1...1).contains(unit.nextRollBias),
                      unit.effects.count <= 512,
                      unit.permanentDicePenalty.allSatisfy({ penalty in
                          // 영구 패널티 출처는 순간이동
                          // 어빌리티 멤버뿐이다(75회차).
                          unit.members.contains {
                              $0.id == penalty.key
                                  && $0.ability == .teleport
                          } && (0...100).contains(penalty.value)
                      })
                else { return "말 위치가 맵 범위를 벗어났어" }
                // 이동 이력 인접성: 연속 칸은 후계 칸,
                // 같은 좌표, 워프 도착 중 하나여야 한다.
                // [종료 칸, 현재 칸] 이력으로 후퇴해 종료
                // 칸에 닿는 조작을 막는다(54회차).
                // 중간 이력 조작은 검증만으로 실제 경로를
                // 복원할 수 없어 부분 적용이다(90회차).
                // 정상 경로에 없는 연속 중복·목표 칸 경유를
                // 추가로 거부한다.
                // 175-1: 같은 좌표 노드 왕복으로 후퇴를
                // 무효화하지 못하게 같은 좌표 전환 횟수를
                // 제한한다(정상 합류·워프 전환은 소수다).
                var sameCellTransitions = 0
                for (from, to) in zip(unit.history,
                                      unit.history.dropFirst()) {
                    guard from != to,
                          currentGraph.node(from).tile != .goal
                    else {
                        return "말 위치가 맵 범위를 벗어났어"
                    }
                    if currentGraph.sameCell(from, to) {
                        sameCellTransitions += 1
                        guard sameCellTransitions <= 8 else {
                            return "말 위치가 맵 범위를 벗어났어"
                        }
                    }
                    let adjacent: Bool =
                        currentGraph.sameCell(from, to)
                        || currentGraph.successors(of: from)
                            .contains(to)
                        || (currentGraph.node(from).tile.isWarp
                            && currentGraph.node(from).linkType
                                == 10
                            && currentGraph.sameCell(
                                currentGraph.linkTarget(
                                    currentGraph.node(from)), to))
                    guard adjacent else {
                        return "말 위치가 맵 범위를 벗어났어"
                    }
                }
                // 종류별 출처·크기·지속 사양 대조(48회차).
                guard GameEngine.timedEffectCountsAreValid(unit)
                else { return "지속효과 정보가 깨졌어" }
                for effect in unit.effects {
                    guard GameEngine.timedEffectIsValid(
                        effect, unit: unit,
                        graph: currentGraph)
                    else { return "지속효과 정보가 깨졌어" }
                }
                for member in unit.members {
                    guard chessmanIDs.contains(member.id) else {
                        return "지금 dice.pak에 없는 체스맨이 들어 있어"
                    }
                    // 선택 풀 제외 체스맨(프라이오스_
                    // 슈퍼슬라임_ CHR156·고르곤 CHR113)은
                    // 조작 세이브로도 쓸 수 없다(76회차).
                    guard PartyRules.isSelectable(member) else {
                        return "선택할 수 없는 체스맨이 들어 있어"
                    }
                    guard seenChessmen.insert(member.id).inserted else {
                        return "같은 체스맨이 중복돼 있어"
                    }
                    // 이름·OBS·분류·능력치·성공 눈을 원본
                    // CHR 카탈로그와 대조한다(43회차).
                    // 구버전 저장의 성공 눈 없음은 허용한다.
                    if let original = chessmanCatalog.first(
                        where: { $0.id == member.id }) {
                        guard member.name == original.name,
                              member.obsID == original.obsID,
                              member.category == original.category,
                              member.defenseDice
                                == original.defenseDice,
                              member.attribute == original.attribute,
                              member.abilityID == original.abilityID,
                              member.attackDice
                                == original.attackDice,
                              member.moveDice == original.moveDice,
                              member.summonPoint
                                == original.summonPoint,
                              member.intellect == original.intellect,
                              member.successMask == nil
                                || member.successMask
                                    == original.successMask
                        else {
                            return "체스맨 능력치가 깨졌어"
                        }
                    }
                    guard member.name.count <= 50,
                          member.obsID.count <= 20,
                          (0...6).contains(member.attackDice),
                          (0...6).contains(member.defenseDice),
                          (0...4).contains(member.moveDice),
                          (0...1000).contains(member.summonPoint),
                          (0...9).contains(member.intellect),
                          member.ability != nil
                            || member.abilityID == 900,
                          member.successMask.map({
                              (0...63).contains($0)
                          }) ?? true
                    else { return "체스맨 능력치가 깨졌어" }
                }
            }
        }
        guard GameEngine.mapAttributeIsValid(
            engine.mapAttribute, graph: currentGraph)
        else { return "맵 속성 정보가 깨졌어" }
        if let placedKeepers {
            guard GameEngine.placedKeepersAreValid(
                engine.keepers, expected: placedKeepers)
            else { return "배치 몬스터 정보가 깨졌어" }
        } else if engine.keepers.contains(where: {
            $0.owner == -1
        }) {
            // 133회차 8번: 기준 목록 없으면 owner -1 거부.
            return "배치 몬스터 정보가 깨졌어"
        }
        guard engine.keepers.count <= 10_000,
              engine.bombs.count <= 10_000,
              Set(engine.keepers.map(\.id)).count
                == engine.keepers.count,
              Set(engine.bombs.map(\.id)).count == engine.bombs.count,
              // 연출 기록 ID 상한(1,000,000)과 맞춘다.
              // 넘으면 자동 저장이 다시 못 읽는다(72회차).
              // 131회차 8번: ID 상한 1,000,000.
              (0...1_000_000).contains(engine.nextKeeperID),
              (0...1_000_000).contains(engine.nextBombID),
              engine.nextKeeperID
                > (engine.keepers.map(\.id).max() ?? -1),
              engine.nextBombID
                > (engine.bombs.map(\.id).max() ?? -1)
        else { return "키퍼/왕폭탄 정보가 깨졌어" }
        for keeper in engine.keepers {
            // owner -1은 맵에 배치된 몬스터다. 소환 키퍼는
            // 원본 소환 표의 이름/방어/속성과 맞아야 한다.
            let summonOK: Bool = {
                if keeper.owner == -1 {
                    // 181-7: 구버전 nil 허용(배치 목록 대조가
                    // 신원을 확인한다).
                    return true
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
            guard (0...1_000_000).contains(keeper.id), summonOK,
                  keeper.owner == -1
                    || players.indices.contains(keeper.owner),
                  currentGraph.contains(keeper.position),
                  keeper.owner == -1
                    || (currentGraph.node(keeper.position).tile
                            != .start
                        && currentGraph.node(keeper.position).tile
                            != .goal
                        // 워프 칸에 서서 설치할 수 없으므로
                        // 소환 키퍼가 워프 칸에 있을 수 없다
                        // (77회차).
                        && !currentGraph.node(keeper.position)
                            .tile.isWarp
                        && !currentGraph.isDummyConnector(
                            keeper.position)),
                  (0...6).contains(keeper.defenseDice),
                  !keeper.name.isEmpty, keeper.name.count <= 100,
                  keeper.objectID.map({ (0...10000).contains($0) })
                    ?? true,
                  keeper.attributeRaw.map({
                      ChessmanAttribute(rawValue: $0) != nil
                  }) ?? true
            else { return "키퍼 정보가 깨졌어" }
        }
        // 키퍼·왕폭탄은 같은 칸에 겹쳐 있을 수 없다
        // (50회차). 설치 경로가 기존 칸을 막고 원본 배치
        // 몬스터 501개도 같은 칸 중복이 없다.
        var occupiedCells: Set<String> = []
        for keeper in engine.keepers {
            let node = currentGraph.node(keeper.position)
            guard occupiedCells.insert(
                "\(node.x),\(node.y)").inserted
            else { return "키퍼/왕폭탄 정보가 깨졌어" }
        }
        for bomb in engine.bombs {
            guard currentGraph.contains(bomb.position)
            else { return "왕폭탄 정보가 깨졌어" }
            let node = currentGraph.node(bomb.position)
            guard occupiedCells.insert(
                "\(node.x),\(node.y)").inserted
            else { return "키퍼/왕폭탄 정보가 깨졌어" }
        }
        for bomb in engine.bombs {
            // 설치 직후 예외는 소유자 본인의 설치한 말이
            // 폭탄 칸에 서 있을 때만 성립한다.
            let justInstalledOK: Bool = {
                guard let by = bomb.justInstalledBy else {
                    return bomb.justInstalledUnitID == nil
                }
                guard players.indices.contains(by),
                      by == bomb.owner,
                      let unitID = bomb.justInstalledUnitID,
                      let unit = players[by].units.first(
                        where: { $0.id == unitID })
                else { return false }
                return currentGraph.sameCell(
                    unit.position, bomb.position)
            }()
            guard (0...1_000_000).contains(bomb.id),
                  justInstalledOK,
                  players.indices.contains(bomb.owner),
                  currentGraph.contains(bomb.position),
                  currentGraph.node(bomb.position).tile != .start,
                  currentGraph.node(bomb.position).tile != .goal,
                  // 왕폭탄도 워프 칸에 설치할 수 없다
                  // (77회차).
                  !currentGraph.node(bomb.position).tile.isWarp,
                  !currentGraph.isDummyConnector(bomb.position)
            else { return "왕폭탄 정보가 깨졌어" }
        }
        // 합류 거절/조우 건너뛰기 키 형식과 참조 검사.
        for key in engine.declinedJoins {
            // 깨진 조각을 조용히 버리지 않는다(42회차).
            let rawParts = key.split(
                separator: ":", omittingEmptySubsequences: false)
            let parts = rawParts.compactMap { Int($0) }
            guard rawParts.count == 3, parts.count == 3,
                  // 129회차 6번: 선행 0 등 비정규 표기 거부.
                  key == parts.map(String.init)
                      .joined(separator: ":"),
                  parts[1] != parts[2],
                  players.indices.contains(parts[0]),
                  players[parts[0]].units.contains(
                    where: { $0.id == parts[1] }),
                  players[parts[0]].units.contains(
                    where: { $0.id == parts[2] })
            else { return "합류 정보가 깨졌어" }
        }
        // 합류 거절 키는 이동 중에만 살아 있다(81회차).
        // 차례 대기 단계에 남으면 조작 상태다.
        if isRollPhase, !engine.declinedJoins.isEmpty {
            return "합류 정보가 깨졌어"
        }
        // 거절 키는 현재 이동 중인 플레이어의 활성 말과
        // 합류 가능한 후보 쌍이어야 한다. 아직 만나지 않은
        // 미래 쌍을 미리 넣어 합류를 막을 수 없다(84회차).
        if !engine.declinedJoins.isEmpty {
            let movingPlayer: Int? = {
                switch engine.phase {
                case .awaitingBranch(let player, _, _, _),
                     .awaitingJoin(let player, _):
                    return player
                case .awaitingBattle(_, let context):
                    return context.attacker
                case .awaitingRoll, .finished:
                    return nil
                }
            }()
            guard let movingPlayer else {
                return "합류 정보가 깨졌어"
            }
            for key in engine.declinedJoins {
                let parts = key.split(separator: ":")
                    .compactMap { Int($0) }
                // 방어 측 후퇴 중 거절 키는 공격 측 단계에
                // 남아 있을 수 있다(100회차 4번).
                let defenderPlayer: Int? = {
                    if case .awaitingBattle(_, let context)
                        = engine.phase {
                        return context.defenderPlayer
                    }
                    return nil
                }()
                // 134회차 7번: 공격 측 거절 키가 방어 측
                // 후퇴 합류창 단계에 남을 수 있고 반대도
                // 같다. 소유자가 현재 단계 플레이어가
                // 아니어도 그 플레이어의 활성 말 쌍이면
                // 정상이다.
                // 141회차 1번: 거절 뒤 다른 아군과 합류해
                // 파티가 가득 차도 거절 당시 쌍은 정상이라
                // 현재 인원 합으로 거부하지 않는다.
                _ = defenderPlayer
                guard parts.count == 3,
                      players.indices.contains(parts[0]),
                      let active = players[parts[0]].units
                        .first(where: { $0.id == parts[1] }),
                      players[parts[0]].units.contains(
                        where: { $0.id == parts[2] }),
                      active.id
                        == players[parts[0]].activeUnit.id
                else { return "합류 정보가 깨졌어" }
            }
        }
        // 조우 건너뛰기 키는 무효화 직후 같은 칸·같은
        // 공격자 단계에서만 살아 있다(75회차). 차례 대기
        // 단계나 다른 칸·다른 공격자 키는 조작이다.
        if !engine.skipEncounterKeys.isEmpty {
            let skipAttacker: Int? = {
                switch engine.phase {
                case .awaitingBranch(let player, _, _, _),
                     .awaitingJoin(let player, _):
                    return player
                case .awaitingBattle(_, let context):
                    return context.attacker
                case .awaitingRoll, .finished:
                    return nil
                }
            }()
            guard let skipAttacker,
                  players.indices.contains(skipAttacker)
            else { return "조우 정보가 깨졌어" }
            // 방어 측 후퇴 중 무효화 키는 다음 단계에
            // 남아 있을 수 있다(100회차 7번).
            let skipDefender: Int? = {
                if case .awaitingBattle(_, let context)
                    = engine.phase {
                    return context.defenderPlayer
                }
                return nil
            }()
            func skipPositionOK(attacker: Int,
                                target: NodeRef) -> Bool {
                if attacker == skipDefender {
                    return true
                }
                return currentGraph.sameCell(
                    target,
                    players[attacker].activeUnit.position)
            }
            for key in engine.skipEncounterKeys {
                let parts = key.split(separator: ":")
                if parts.count == 3, parts[0] == "keeper",
                   let keeperID = Int(parts[1]),
                   let attacker = Int(parts[2]),
                   key == "keeper:\(keeperID):\(attacker)" {
                    guard attacker == skipAttacker
                            || attacker == skipDefender,
                          let keeper = engine.keepers.first(
                            where: { $0.id == keeperID }),
                          skipPositionOK(
                            attacker: attacker,
                            target: keeper.position)
                    else { return "조우 정보가 깨졌어" }
                } else if parts.count == 4, parts[0] == "unit",
                          let owner = Int(parts[1]),
                          let unitID = Int(parts[2]),
                          let attacker = Int(parts[3]),
                          key == "unit:\(owner):\(unitID):\(attacker)" {
                    guard attacker == skipAttacker
                            || attacker == skipDefender,
                          players.indices.contains(owner),
                          owner != attacker,
                          let target = players[owner].units
                            .first(where: { $0.id == unitID }),
                          skipPositionOK(
                            attacker: attacker,
                            target: target.position)
                    else { return "조우 정보가 깨졌어" }
                } else {
                    return "조우 정보가 깨졌어"
                }
            }
        }
        switch engine.phase {
        case .awaitingRoll(let player):
            guard players.indices.contains(player),
                  engine.expectedRollPlayer == nil
                    || engine.expectedRollPlayer == player
            else {
                return "차례 정보가 깨졌어"
            }
        case .awaitingJoin(let player, let prompt):
            guard players.indices.contains(player),
                  prompt.player == player,
                  prompt.activeUnitID != prompt.candidateUnitID,
                  let active = players[player].units.first(
                    where: { $0.id == prompt.activeUnitID }),
                  let candidate = players[player].units.first(
                    where: { $0.id == prompt.candidateUnitID }),
                  currentGraph.sameCell(active.position,
                                        candidate.position),
                  !currentGraph.sameCell(active.position,
                                         currentGraph.start),
                  players[player].activeUnit.id
                    == prompt.activeUnitID,
                  prompt.activeNames == active.members.map(\.name),
                  prompt.candidateNames
                    == candidate.members.map(\.name),
                  (prompt.resultingNames.map {
                      $0 == GameEngine.joinedMembers(
                        active: active.members,
                        candidate: candidate.members).map(\.name)
                  } ?? true),
                  active.members.count + candidate.members.count
                    <= PartyRules.maxPartySize
            else { return "합류 정보가 깨졌어" }
        case .awaitingBattle(let player, let context):
            let attackerUnit = players.indices
                .contains(context.attacker)
                ? players[context.attacker].units.first(
                    where: { $0.id == context.attackerUnitID })
                : nil
            let defenderOK: Bool = {
                guard let attackerUnit,
                      context.attackerUnitID
                        == players[context.attacker].activeUnit.id
                else { return false }
                if let defender = context.defenderPlayer {
                    guard players.indices.contains(defender),
                          defender != context.attacker,
                          !engine.sameTeam(context.attacker,
                                           defender),
                          !currentGraph.sameCell(
                              attackerUnit.position,
                              currentGraph.start),
                          context.keeperID == nil,
                          let defenderUnit = players[defender]
                            .units.first(where: {
                                $0.id == context.defenderUnitID
                            })
                    else { return false }
                    return currentGraph.sameCell(
                        attackerUnit.position, defenderUnit.position)
                }
                guard let keeper = engine.keepers.first(
                        where: { $0.id == context.keeperID }),
                      keeper.owner != context.attacker,
                      !(keeper.owner >= 0
                          && engine.sameTeam(keeper.owner,
                                             context.attacker)),
                      !currentGraph.sameCell(
                          attackerUnit.position,
                          currentGraph.start)
                else { return false }
                // 181-6: 구버전 nil 필드는 키퍼에서
                // 복원되므로 허용, 값이 있으면 일치해야 한다.
                return (context.keeperObjectID == nil
                        || context.keeperObjectID
                            == keeper.resolvedObjectID)
                    && (context.keeperAttributeRaw == nil
                        || context.keeperAttributeRaw
                            == keeper.attributeRaw)
                    && keeper.defenseDice
                        == context.keeperDefenseDice
                    && (context.keeperName == nil
                        || keeper.name == context.keeperName)
                    && (context.keeperOwner == nil
                        || context.keeperOwner == keeper.owner)
                    // 196-6: 아마게돈 중에는 반감된 실효
                    // 주사위가 기록돼 있어야 한다.
                    && ((context.effectiveKeeperDefenseDice
                            == nil
                         && !engine.armageddonActive)
                        || context.effectiveKeeperDefenseDice
                            == engine.effectiveKeeperDefenseDice(
                                keeper))
                    && currentGraph.sameCell(
                        attackerUnit.position, keeper.position)
            }()
            guard players.indices.contains(player),
                  players.indices.contains(context.attacker),
                  player == context.decisionPlayer,
                  context.decisionPlayer == context.attacker
                    || context.decisionPlayer
                        == context.defenderPlayer,
                  defenderOK,
                  // 정상 전투 주사위는 발키리 포함 최대
                  // 6개다(46회차).
                  context.attackRolls.count <= 6,
                  context.defenseRolls.count <= 6,
                  context.attackRolls.allSatisfy({
                      (1...6).contains($0)
                  }),
                  context.defenseRolls.allSatisfy({
                      (1...6).contains($0)
                  }),
                  (0...100).contains(context.attackTotal),
                  (0...100).contains(context.defenseTotal),
                  (context.attackSupportTotal.map {
                      (0...40).contains($0)
                  } ?? true),
                  (context.defenseSupportTotal.map {
                      (0...40).contains($0)
                  } ?? true),
                  (0...6).contains(context.keeperDefenseDice),
                  context.usedCardPlayers.allSatisfy({
                      $0 == context.attacker
                          || $0 == context.defenderPlayer
                  }),
                  (context.submittedEffects ?? [:]).keys.allSatisfy({
                      $0 == context.attacker
                          || $0 == context.defenderPlayer
                  }),
                  (context.submittedCardIDs ?? [:]).keys.allSatisfy({
                      $0 == context.attacker
                          || $0 == context.defenderPlayer
                  }),
                  (context.appliedBattleCardIDs ?? [:]).keys
                    .allSatisfy({
                        $0 == context.attacker
                            || $0 == context.defenderPlayer
                    }),
                  (context.pendingGaugeCharges ?? [:]).allSatisfy({
                      ($0.key == context.attacker
                          || $0.key == context.defenderPlayer)
                          && (0...60).contains($0.value)
                  }),
                  context.gaugeCharged != true
                    || context.pendingGaugeCharges == nil,
                  context.nullifiedBy == nil
                    || context.selfDestructBy == -2,
                  // 고정 취소 재대결에서는 굴린 쪽 고정
                  // 플래그가 false로 쓰이는 정상 상태를
                  // 거부하지 않는다(89회차).
                  context.fixedDiceCancelled != true
                    || context.attackerFixedDice != nil
                    || context.defenderFixedDice != nil
                    || context.stage == .preRoll,
                  context.selfDestructBy == nil
                    || context.selfDestructBy == -2
                    || context.selfDestructBy == context.attacker
                    || context.selfDestructBy
                        == context.defenderPlayer,
                  context.triggeredEffects.count <= 64,
                  (context.attackerFixedDiceCount ?? 0) >= 0,
                  (context.attackerFixedDiceCount ?? 0) <= 6,
                  (context.defenderFixedDiceCount ?? 0) >= 0,
                  (context.defenderFixedDiceCount ?? 0) <= 6
            else { return "전투 정보가 깨졌어" }
            // 제출/적용 카드 관계와 단계별 총합 관계는 방
            // 스냅샷 검증과 같은 기준이다.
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
            else { return "전투 정보가 깨졌어" }
            // 단계·결정자·제출 순서 대조(52·57·59회차).
            // 새 순서는 공격 preRoll -> 방어 defenderRoll
            // -> response다. 구버전 preRoll 방어 결정 상태
            // (방어 측 미제출)만 예외로 허용한다.
            let stageOK: Bool = {
                switch context.stage {
                case .preRoll:
                    guard context.attackRolls.isEmpty,
                          context.defenseRolls.isEmpty,
                          context.attackTotal == 0,
                          context.defenseTotal == 0,
                          context.gaugeCharged != true,
                          context.pendingGaugeCharges == nil
                              || context.gaugePendingLocked
                                  == true
                    else { return false }
                    if context.decisionPlayer
                        == context.attacker {
                        return context.usedCardPlayers.isEmpty
                            && submittedEffects.isEmpty
                            && appliedCardIDs.isEmpty
                            && context.selfDestructBy == nil
                    }
                    guard let defender = context.defenderPlayer,
                          context.decisionPlayer == defender
                    else { return false }
                    return !context.usedCardPlayers
                            .contains(defender)
                        && submittedEffects[defender] == nil
                        && appliedCardIDs[defender] == nil
                        && (context.selfDestructBy == nil
                            || context.selfDestructBy
                                == context.attacker)
                case .defenderRoll:
                    // 후공 ROLL 대기에 게이지 충전 완료가
                    // 남을 수 없다(104회차 8번).
                    guard context.gaugeCharged != true,
                          let defender = context.defenderPlayer,
                          context.decisionPlayer == defender
                    else { return false }
                    return !context.usedCardPlayers
                            .contains(defender)
                        && submittedEffects[defender] == nil
                        && appliedCardIDs[defender] == nil
                        && (context.selfDestructBy == nil
                            || context.selfDestructBy
                                == context.attacker)
                case .response:
                    // 123회차 8번: 공격 측 결정 뒤 방어 측
                    // 차례인 정상 상태도 허용한다.
                    return context.decisionPlayer
                            == context.attacker
                        || context.decisionPlayer
                            == context.defenderPlayer
                }
            }()
            guard stageOK else { return "전투 정보가 깨졌어" }
            // 137회차 7번: 동점 재대결 잠금 증거 없는
            // preRoll 발동 마커는 무장 어빌리티를 끄는
            // 조작이다.
            if context.stage == .preRoll,
               context.gaugePendingLocked != true,
               !context.triggeredEffects.isEmpty {
                return "전투 정보가 깨졌어"
            }
            // 무효화 표시(-2)는 오리발 제출·무장 발동 증거가
            // 있는 쪽만 허용한다. 표시만으로 오리발 없이
            // 전투를 취소할 수 없다(67회차).
            if context.selfDestructBy == -2 {
                guard let nullifiedBy = context.nullifiedBy,
                      nullifiedBy == context.attacker
                        || nullifiedBy == context.defenderPlayer,
                      submittedEffects[nullifiedBy]
                        == CardKind.Effect.duckFeet.rawValue
                        || context.triggeredEffects.contains(
                            "duckFeet-\(nullifiedBy)")
                else { return "전투 정보가 깨졌어" }
            }
            // 게이지 예정량 잠금은 동점 재대결에서만 생기고
            // 금액은 총합 절반 상한 안이다(54회차).
            if context.gaugePendingLocked == true {
                // 잠긴 예정량 키는 양쪽(키퍼전은 공격
                // 측만)이어야 하고, 총합 62면 31도
                // 정상이다(99회차 8번, 109회차 7번).
                let pending = context.pendingGaugeCharges ?? [:]
                let expectedKeys: Set<Int> =
                    context.defenderPlayer.map {
                        [context.attacker, $0]
                    } ?? [context.attacker]
                guard Set(pending.keys) == expectedKeys,
                      pending.values.allSatisfy({
                          (0...31).contains($0)
                      })
                else { return "전투 정보가 깨졌어" }
            }
            // 전투 시작 플래그 조합 검증(106회차 8번,
            // 부분). 이동 시작 전투는 재개 칸수가 있고,
            // 후퇴 전투는 키퍼전뿐이다.
            if context.movementStartBattle == true {
                // 138회차 7번(부분): 이동 시작 전투는
                // 게이지 충전 재개 이동이 있어야 한다.
                guard (engine.battleResumeMovement ?? 0) > 0,
                      engine.battleResumeChargesGauge == true,
                      context.retreatingBattle != true
                else { return "전투 정보가 깨졌어" }
            }
            if context.retreatingBattle == true {
                // 138회차 7번(부분): 후퇴 전투는 키퍼전이고
                // 재개 이동이 없어야 한다.
                guard context.defenderPlayer == nil,
                      engine.battleResumeMovement == nil
                else { return "전투 정보가 깨졌어" }
            }
            // 손패+제출/적용 카드 합산 상한(61회차).
            for owner in [context.attacker,
                          context.defenderPlayer ?? -1]
            where owner >= 0 {
                let inBattle: Int =
                    (submittedEffects[owner] != nil ? 1 : 0)
                    + (appliedCardIDs[owner] != nil ? 1 : 0)
                guard players[owner].cards.count + inBattle
                        <= GameEngine.maxCards
                else { return "전투 정보가 깨졌어" }
            }
            // 주사위 개수·고정 플래그를 실제 구성과 대조
            // 한다(55·56·59회차).
            if let attackUnit = attackerUnit {
                func baseDice(unit: UnitState,
                              attacking: Bool,
                              owner: Int) -> Int {
                    let raw: Int = (attacking
                        ? unit.attackDiceCount
                        : unit.defenseDiceCount)
                        + unit.effectMagnitude(
                            attacking ? .attackDice
                                : .defenseDice)
                    let capped: Int = max(0, min(6, raw))
                    return engine.armageddonAffects(
                        player: owner)
                        ? (capped + 1) / 2 : capped
                }
                func fixedCount(unit: UnitState,
                                attacking: Bool,
                                current: Int,
                                owner: Int) -> Int? {
                    if context.fixedDiceCancelled == true {
                        return nil
                    }
                    let participant: Chessman =
                        attacking || unit.members.count == 1
                        ? unit.members[0] : unit.members[1]
                    let kind: TimedEffect.Kind = attacking
                        ? .fixedAttack : .fixedDefense
                    let values: [Int] = unit.effects.filter {
                        effect in
                        guard effect.kind == kind else {
                            return false
                        }
                        if effect.magnitude == 0 {
                            return true
                        }
                        return effect.sourceMemberID
                            == participant.id
                    }.map(\.magnitude)
                    guard !values.isEmpty else { return nil }
                    return values.map { value in
                        value <= 0 ? current
                            : (engine.armageddonAffects(
                                player: owner)
                                ? (value + 1) / 2 : value)
                    }.max()
                }
                let attackBase: Int = baseDice(
                    unit: attackUnit, attacking: true,
                    owner: context.attacker)
                let defenderUnit: UnitState? =
                    context.defenderPlayer.flatMap { defender in
                        players[defender].units.first {
                            $0.id == context.defenderUnitID
                        }
                    }
                let defenseBase: Int = defenderUnit.map {
                    baseDice(unit: $0, attacking: false,
                             owner: context.defenderPlayer
                                 ?? context.attacker)
                } ?? (context.effectiveKeeperDefenseDice
                    ?? context.keeperDefenseDice)
                let attackWithValkyrie: Int =
                    context.attackerValkyrie
                    ? min(6, attackBase
                        + max(1, defenseBase / 2))
                    : attackBase
                let attackFixed: Int? = fixedCount(
                    unit: attackUnit, attacking: true,
                    current: attackWithValkyrie,
                    owner: context.attacker)
                let defenseValkyrieApplied: Bool =
                    context.defenderValkyrie
                    && (context.stage == .response
                        || context.defenderValkyrieDiceApplied
                            == true)
                let defenseWithValkyrie: Int =
                    defenseValkyrieApplied
                    ? min(6, defenseBase
                        + max(1, attackBase / 2))
                    : defenseBase
                let defenseFixed: Int? = defenderUnit.flatMap {
                    fixedCount(
                        unit: $0, attacking: false,
                        current: defenseWithValkyrie,
                        owner: context.defenderPlayer
                            ?? context.attacker)
                }
                // 고정 주사위 눈은 전부 6이어야 한다
                // (79회차). 동점 취소 재대결은 제외한다.
                if context.stage != .preRoll,
                   context.fixedDiceCancelled != true {
                    if attackFixed != nil {
                        guard context.attackRolls
                            .allSatisfy({ $0 == 6 })
                        else { return "전투 정보가 깨졌어" }
                    }
                    if defenseFixed != nil {
                        guard context.defenseRolls
                            .allSatisfy({ $0 == 6 })
                        else { return "전투 정보가 깨졌어" }
                    }
                }
                if context.stage != .preRoll {
                    guard context.attackRolls.count
                            == (attackFixed
                                ?? attackWithValkyrie),
                          context.defenseRolls.count
                            == (defenseFixed
                                ?? defenseWithValkyrie)
                    else { return "전투 정보가 깨졌어" }
                }
                // 고정 플래그·개수 대조. 구버전 nil은 허용.
                // 서포트로 밀린 Destroy는 고정으로 세지
                // 않는다(100회차 3번).
                let attackHasFixedEffect: Bool =
                    attackFixed != nil
                    || (context.fixedDiceCancelled == true
                        && attackUnit.effects.contains {
                            $0.kind
                                == TimedEffect.Kind.fixedAttack
                                && ($0.magnitude == 0
                                    || $0.sourceMemberID
                                        == attackUnit
                                            .members[0].id)
                        })
                if let flag = context.attackerFixedDice {
                    guard flag == attackHasFixedEffect
                            || context.fixedDiceCancelled == true
                    else { return "전투 정보가 깨졌어" }
                }
                if context.stage != .preRoll,
                   let count = context.attackerFixedDiceCount {
                    guard count == attackFixed
                    else { return "전투 정보가 깨졌어" }
                }
                if let defenderUnit {
                    let defenseParticipant =
                        defenderUnit.members.count > 1
                        ? defenderUnit.members[1]
                        : defenderUnit.members[0]
                    let defenseHasFixedEffect: Bool =
                        defenseFixed != nil
                        || (context.fixedDiceCancelled == true
                            && defenderUnit.effects.contains {
                                $0.kind
                                    == TimedEffect.Kind
                                        .fixedDefense
                                    && ($0.magnitude == 0
                                        || $0.sourceMemberID
                                            == defenseParticipant
                                                .id)
                            })
                    if let flag = context.defenderFixedDice {
                        guard flag == defenseHasFixedEffect
                                || context.fixedDiceCancelled
                                    == true
                        else { return "전투 정보가 깨졌어" }
                    }
                    if context.stage != .preRoll,
                       let count =
                           context.defenderFixedDiceCount {
                        guard count == defenseFixed
                        else { return "전투 정보가 깨졌어" }
                    }
                } else {
                    guard context.defenderFixedDice != true,
                          context.defenderFixedDiceCount == nil
                    else { return "전투 정보가 깨졌어" }
                }
                // 고정 취소는 양쪽 고정 출처가 있을 때만
                // 켜진다(107회차 8번).
                if context.fixedDiceCancelled == true {
                    // 136회차 3번: 고정 취소는 동점 재대결
                    // 잠금 증거와 함께만 정상이다.
                    guard context.gaugePendingLocked == true,
                          defenderUnit != nil,
                          attackHasFixedEffect,
                          defenderUnit.map({ unit in
                              let participant =
                                  unit.members.count > 1
                                  ? unit.members[1]
                                  : unit.members[0]
                              return unit.effects.contains {
                                  $0.kind
                                      == TimedEffect.Kind
                                          .fixedDefense
                                      && ($0.magnitude == 0
                                          || $0.sourceMemberID
                                              == participant.id)
                              }
                          }) ?? false
                    else { return "전투 정보가 깨졌어" }
                }
                // 방어 발키리 적용 플래그 대조(59회차).
                if context.stage == .response,
                   context.defenderValkyrie {
                    guard context.defenderValkyrieDiceApplied
                            != false
                    else { return "전투 정보가 깨졌어" }
                }
                if context.stage == .defenderRoll,
                   context.defenderValkyrieDiceApplied == true {
                    guard context.defenderValkyrie,
                          let defender = context.defenderPlayer,
                          context.triggeredEffects.contains(
                              "valkyrie-\(defender)")
                    else { return "전투 정보가 깨졌어" }
                }
            }
            for (owner, rawEffect) in submittedEffects {
                guard let effect = CardKind.Effect(
                        rawValue: rawEffect),
                      [.wisdomRing, .duckFeet, .change,
                       .oddCurse, .evenCurse].contains(effect),
                      let cardID = submittedCardIDs[owner],
                      engine.cardPool.first(where: {
                          $0.id == cardID
                      })?.effect == effect
                else { return "전투 정보가 깨졌어" }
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
                else { return "전투 정보가 깨졌어" }
            }
            // 발키리·자폭 플래그는 출처(적용 카드 또는
            // 발동 마커)가 있어야 한다(50회차). 출처 없이
            // 켜진 플래그는 공짜 주사위·자폭이 된다.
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
            // 발동 마커 형식: 종류-플레이어 또는 저주 파괴 마커.
            // 발키리·자폭 마커는 무장 효과나 적용 카드가
            // 출처여야 한다. 마커만으로 공짜 주사위·자폭을
            // 만들 수 없다(89회차).
            for marker in context.triggeredEffects
            where marker.hasPrefix("valkyrie-")
                || marker.hasPrefix("selfDestruct-") {
                let parts = marker.split(separator: "-")
                guard parts.count == 2,
                      let owner = Int(parts[1]),
                      owner == context.attacker
                        || owner == context.defenderPlayer
                else { return "전투 정보가 깨졌어" }
                let kind: TimedEffect.Kind =
                    parts[0] == "valkyrie"
                    ? .valkyrie : .selfDestruct
                let unitID = owner == context.attacker
                    ? context.attackerUnitID
                    : context.defenderUnitID
                let hasArmed = players[owner].units
                    .first(where: { $0.id == unitID })?
                    .hasEffect(kind) ?? false
                let applied = appliedEffect(owner)
                // 동점 재대결에서는 적용 카드 기록이
                // 비워지고 마커만 남는 정상 상태가 있다
                // (109회차 1번).
                // 127회차 8번: 잠금 상태라도 발키리는
                // 카드 마커 출처가 있어야 한다.
                guard hasArmed
                    || (kind == .valkyrie
                        && context.triggeredEffects.contains(
                            "valkyrieCard-\(owner)"))
                    || (kind == .selfDestruct
                        && context.gaugePendingLocked == true)
                    || (kind == .valkyrie
                        && applied == .valkyrie)
                    || (kind == .selfDestruct
                        && applied == .selfDestruct)
                else { return "전투 정보가 깨졌어" }
            }
            for marker in context.triggeredEffects {
                if marker == "curseDestroyed-attack"
                    || marker == "curseDestroyed-defense" {
                    // 저주 파괴 마커는 동점 재대결 때
                    // 지워져 preRoll/defenderRoll에 남을
                    // 수 없다(78회차).
                    guard context.stage == .response else {
                        return "전투 정보가 깨졌어"
                    }
                    continue
                }
                // 지혜의반지 발동 마커도 같은 단계에서는
                // 남을 수 없다(78회차).
                if marker.hasPrefix("wisdomRing-"),
                   context.stage != .response {
                    return "전투 정보가 깨졌어"
                }
                // 176-8: 상대 주사위-6 마커는 판정 중 삽입돼
                // 동점 재대결 잠금 상태에만 남을 수 있다.
                if marker.hasPrefix("opponentMinus-"),
                   context.gaugePendingLocked != true {
                    return "전투 정보가 깨졌어"
                }
                let parts = marker.split(separator: "-")
                guard parts.count == 2,
                      ["valkyrie", "valkyrieCard", "duckFeet",
                       "change", "oddCurse", "evenCurse",
                       "selfDestruct", "reroll", "opponentMinus",
                       "wisdomRing"]
                        .contains(String(parts[0])),
                      let owner = Int(parts[1]),
                      owner == context.attacker
                        || owner == context.defenderPlayer
                else { return "전투 정보가 깨졌어" }
                // 발동 마커 출처 검증(105회차 8번).
                // 동점 재대결 잠금 상태는 예외다
                // (109회차 1번).
                if context.gaugePendingLocked != true {
                    let unitID = owner == context.attacker
                        ? context.attackerUnitID
                        : context.defenderUnitID
                    let unit = players[owner].units.first(
                        where: { $0.id == unitID })
                    let kindName = String(parts[0])
                    let armedKind: TimedEffect.Kind? =
                        switch kindName {
                        case "duckFeet": .duckFeet
                        case "change": .change
                        case "oddCurse": .oddCurse
                        case "evenCurse": .evenCurse
                        case "reroll": .reroll
                        case "opponentMinus": .opponentMinus
                        case "wisdomRing": .wisdomRing
                        default: nil
                        }
                    // 122회차 7번: 재굴림 마커 출처는 참가
                    // 멤버 본인이어야 한다.
                    if kindName == "reroll" {
                        let participantID: Int? = {
                            guard let unit else { return nil }
                            if owner == context.attacker
                                || unit.members.count == 1 {
                                return unit.members.first?.id
                            }
                            return unit.members.count > 1
                                ? unit.members[1].id : nil
                        }()
                        guard let participantID,
                              unit?.effects.contains(where: {
                                  $0.kind == .reroll
                                      && $0.sourceMemberID
                                          == participantID
                              }) == true
                        else { return "전투 정보가 깨졌어" }
                    }
                    if let armedKind {
                        let submittedOK =
                            submittedEffects[owner].flatMap {
                                CardKind.Effect(rawValue: $0)
                            }.map {
                                $0.rawValue == kindName
                                    || (kindName == "oddCurse"
                                        && $0 == .oddCurse)
                                    || (kindName == "evenCurse"
                                        && $0 == .evenCurse)
                            } ?? false
                        guard (unit?.hasEffect(armedKind)
                                ?? false)
                            || submittedOK
                        else { return "전투 정보가 깨졌어" }
                    }
                    if kindName == "valkyrieCard" {
                        guard appliedEffect(owner) == .valkyrie
                            || (owner == context.attacker
                                ? context.attackerValkyrie
                                : context.defenderValkyrie)
                        else { return "전투 정보가 깨졌어" }
                    }
                }
            }
            if context.stage == .preRoll {
                guard context.attackTotal == context.defenseTotal
                else { return "전투 정보가 깨졌어" }
            } else {
                // 지원 합계 재계산(키퍼전 방어 지원은 0).
                if let attackUnit = attackerUnit {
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
                    // 195-6: 굴린 뒤 지원 합계 nil은 조작이다
                    // (동점 재대결 preRoll만 nil 정상).
                    guard context.attackSupportTotal == support
                    else { return "전투 정보가 깨졌어" }
                }
                if let defender = context.defenderPlayer,
                   let defenseUnit = players[defender].units
                    .first(where: {
                        $0.id == context.defenderUnitID
                    }) {
                    var support = defenseUnit.intellectSupport(
                            attacking: false,
                            mapAttribute: engine.mapAttribute)
                        + defenseUnit.wisdomRingBonus(
                            attacking: false)
                    if defenseUnit.members.count == 1 {
                        support = min(
                            support,
                            max(0, 9
                                - defenseUnit.members[0].intellect))
                    }
                    guard context.defenseSupportTotal == support
                    else { return "전투 정보가 깨졌어" }
                } else {
                    guard context.defenseSupportTotal == 0
                    else { return "전투 정보가 깨졌어" }
                }
                // 게이지 예정량은 총합 절반이다(동점 잠금 제외).
                if context.gaugePendingLocked != true,
                   let pending = context.pendingGaugeCharges {
                    guard pending[context.attacker]
                            == max(0, context.attackTotal / 2),
                          context.defenderPlayer.map({
                              pending[$0]
                                == max(0, context.defenseTotal / 2)
                          }) ?? (pending.count == 1)
                    else { return "전투 정보가 깨졌어" }
                }
                guard let attackUnit = attackerUnit
                else { return "전투 정보가 깨졌어" }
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
                   let defenseUnit = players[defender].units
                    .first(where: {
                        $0.id == context.defenderUnitID
                    }) {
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
        case .awaitingBranch(let player, let unit, let options,
                             let remaining):
            // 140회차 3번: 텔레포트 분기는 카드나
            // 어빌리티를 쓴 증거가 있어야 한다.
            // 196-7: branchTeleport를 지워도 게이지
            // 미충전 분기는 카드/어빌리티 증거가 필요하다
            // (4칸 전후진·날개는 카드, 순간이동 계열은
            // 어빌리티 사용 기록이 남는다).
            let teleportLikeBranch =
                engine.branchTeleport == true
                || (engine.branchTeleport == nil
                    && engine.branchChargesGauge == false)
            if teleportLikeBranch,
               players.indices.contains(player),
               !players[player].cardUsedThisTurn,
               players[player].abilityUsedThisTurn != true {
                return "분기 정보가 깨졌어"
            }
            guard players.indices.contains(player),
                  players[player].units.indices.contains(unit),
                  unit == players[player].activeUnitIndex,
                  players[player].units[unit].jailedTurns == 0,
                  options.count >= 2,
                  // 텔레포트 잔여는 순간이동 최대 15,
                  // 일반 이동은 주사위 최대 30이다(58회차).
                  // branchTeleport가 없고 게이지 미충전이면
                  // 4칸 전후진뿐이라 잔여 4 이하만 허용한다.
                  // 구버전 텔레포트성 30칸이 중간 조우를
                  // 건너뛰지 않게 한다(67회차).
                  // 128회차 2번: 잔여는 그 말의 실제 최대
                  // 이동량·어빌리티 상한 안이어야 한다.
                  remaining >= 1
                    && remaining <= {
                        let branchUnit =
                            players[player].units[unit]
                        if engine.branchTeleport == true
                            || (engine.branchTeleport == nil
                                && engine
                                    .branchChargesGauge
                                    == false) {
                            // 135회차 1번: 날개 카드(12칸)로
                            // 들어온 분기는 ExWarp/FreeWarp
                            // 보유와 무관하게 12까지 정상이다.
                            // 순간이동 보유 시에만 15까지.
                            let abilities = branchUnit.members
                                .compactMap(\.ability)
                            if abilities.contains(.teleport) {
                                return 15
                            }
                            return 12
                        }
                        if engine.branchChargesGauge == false {
                            return 4
                        }
                        var dice = branchUnit.moveDiceCount
                            + branchUnit.effectMagnitude(
                                .moveDice)
                            + branchUnit.effectMagnitude(
                                .goddessShoes)
                        dice = max(1, min(4, dice))
                        if engine.armageddonAffects(
                            player: player) {
                            dice = max(1, (dice + 1) / 2)
                        }
                        let sides = branchUnit.nextRollBias < 0
                            ? branchUnit.moveDiceSides / 2
                            : branchUnit.moveDiceSides
                        // 134회차 6번·136회차 1번: 합류로
                        // 이동 주사위·리더 속성 보정이 줄거나
                        // 전진 타일 추가 이동이 붙으면 잔여가
                        // 현재 말 최대 굴림량을 넘을 수 있다.
                        // 이동 프레임 상한 30까지 허용한다.
                        _ = (dice, sides)
                        return 30
                    }(),
                  options.count == currentGraph.successors(
                    of: players[player].units[unit].position).count,
                  Set(options) == Set(currentGraph.successors(
                    of: players[player].units[unit].position))
            else { return "분기 정보가 깨졌어" }
        case .finished(let winner):
            guard players.indices.contains(winner),
                  players[winner].units.contains(where: {
                      currentGraph.node($0.position).tile == .goal
                  })
            else {
                return "승자 정보가 깨졌어"
            }
        }
        return nil
    }
}
