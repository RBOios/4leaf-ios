import Foundation

// 주사위의 잔영 규칙 엔진 1단계. UI에 의존하지 않는 순수 Swift 코어다.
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
}

struct RouteNode: Hashable, Codable {
    let x: Int
    let y: Int
    let tile: TileKind
    let linkType: Int
    let linkRoute: Int
    let linkNode: Int
}

struct NodeRef: Hashable, Codable {
    let route: Int
    let index: Int
}

struct RouteGraph: Codable {
    let routes: [[RouteNode]]

    var start: NodeRef { NodeRef(route: 0, index: 0) }

    func node(_ ref: NodeRef) -> RouteNode {
        routes[ref.route][ref.index]
    }

    func contains(_ ref: NodeRef) -> Bool {
        routes.indices.contains(ref.route)
            && routes[ref.route].indices.contains(ref.index)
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
            let merged = NodeRef(route: node.linkRoute, index: node.linkNode)
            return contains(merged) ? [merged] : []
        }
        return []
    }

    // 목표까지 최단 거리. 워프는 착지 시에만 쓸 수 있어 간선에 넣지 않는다.
    func goalDistances() -> [NodeRef: Int] {
        var reverse: [NodeRef: [NodeRef]] = [:]
        for (routeIndex, route) in routes.enumerated() {
            for index in route.indices {
                let ref = NodeRef(route: routeIndex, index: index)
                for next in successors(of: ref) {
                    reverse[next, default: []].append(ref)
                }
            }
        }
        var dist: [NodeRef: Int] = [:]
        var queue: [NodeRef] = []
        for (routeIndex, route) in routes.enumerated() {
            for (index, node) in route.enumerated() where node.tile == .goal {
                let ref = NodeRef(route: routeIndex, index: index)
                dist[ref] = 0
                queue.append(ref)
            }
        }
        var head = 0
        while head < queue.count {
            let current = queue[head]
            head += 1
            for prev in reverse[current] ?? [] where dist[prev] == nil {
                dist[prev] = (dist[current] ?? 0) + 1
                queue.append(prev)
            }
        }
        return dist
    }
}

// 시드 RNG. 같은 시드와 행동 로그면 같은 결과가 재현된다.
struct SeededRNG: Codable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(nextUInt64() % span)
    }

    mutating func die(sides: Int) -> Int {
        int(in: 1...sides)
    }
}

enum GameAction: Codable, Equatable {
    case roll(unit: Int) // 움직일 말(합류한 파티 포함) 인덱스
    case chooseBranch(Int) // successors 중 선택한 인덱스
    case chooseJoin(Bool) // 아군과 만났을 때 합류 여부
    case useGaugeCard(cardID: Int) // 어빌리티 게이지 카드만 1단계 구현
}

// UI가 효과음으로 바꿔 재생하는 의미 단위 큐. 파일 매핑은 앱 쪽에 둔다.
enum SoundCue: String, Codable, Equatable {
    case dice, move, branch, joinPrompt, join, declineJoin
    case battle, card, tile, warp, jail, blessing, curse
    case ability, win, lose
}

// 말 하나. 체스맨 1~3명이 합류한 파티가 한 말로 움직인다.
// members[0]=공격 위치, [1]=방어 위치, [2]=지력 위치.
struct UnitState: Identifiable, Codable {
    let id: Int
    var members: [Chessman]
    var position: NodeRef
    var history: [NodeRef] // 지나온 칸, 후진에 쓴다
    var jailedTurns: Int
    var nextRollBias: Int // 1=높은 눈, -1=낮은 눈, 0=없음

    var leader: Chessman { members[0] }

    // 파티 중 한 명이라도 이동 주사위 수가 다르면 팀 전체가 1이다.
    var moveDiceCount: Int {
        let counts = Set(members.map(\.moveDice))
        return counts.count == 1 ? (counts.first ?? 1) : 1
    }

    var attackDiceCount: Int { members[0].attackDice }
    var defenseDiceCount: Int {
        members.count > 1 ? members[1].defenseDice : members[0].defenseDice
    }

    // 직접 전투에 참가하지 않은 체스맨의 지력 합.
    // 공격 참가자는 members[0], 방어 참가자는 2인 이상일 때 members[1]이다.
    func intellectSupport(attacking: Bool) -> Int {
        let participant = attacking || members.count == 1 ? 0 : 1
        return members.enumerated()
            .filter { $0.offset != participant }
            .reduce(0) { $0 + $1.element.intellect }
    }
}

struct PlayerState: Identifiable, Codable {
    let id: Int
    let kind: PlayerKind
    var units: [UnitState] // 데려온 체스맨이 따로 출발한 말들
    var activeUnitIndex: Int
    var cards: [CardKind]
    var abilityGauge: Int // 0~100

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
    func intellectSupport(attacking: Bool) -> Int {
        activeUnit.intellectSupport(attacking: attacking)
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

    static func isValid(roster: [Chessman], budget: Int) -> Bool {
        !roster.isEmpty
            && roster.count <= maxRoster
            && Set(roster.map(\.id)).count == roster.count
            && totalSummonPoint(roster) <= budget
    }

    // 컴퓨터 파티 구성: 같은 예산 안에서 공격/방어/지력 역할을
    // 골고루 채우는 균형 정책. 시드가 같으면 같은 구성이 나온다.
    static func computerRoster(from chessmen: [Chessman],
                               budget: Int, seed: UInt64) -> [Chessman] {
        var rng = SeededRNG(seed: seed)
        let pool = chessmen.filter { $0.summonPoint >= 50 && $0.summonPoint <= budget }
        guard !pool.isEmpty else {
            return chessmen.min { $0.summonPoint < $1.summonPoint }
                .map { [$0] } ?? []
        }
        var roster: [Chessman] = []
        var remaining = budget
        // 역할 순서대로 한 명씩 고르고, 남은 자리 몫을 남겨 둔다.
        let roles: [(Chessman) -> Int] = [
            { $0.attackDice * 10 + $0.intellect },
            { $0.defenseDice * 10 + $0.intellect },
            { $0.intellect * 10 + $0.attackDice + $0.defenseDice },
            { ($0.attackDice + $0.defenseDice + $0.intellect) * 10 },
        ]
        for (slot, score) in roles.enumerated() {
            let slotsLeft = roles.count - slot - 1
            let reserve = slotsLeft * 60
            var candidates = pool.filter {
                !roster.contains($0) && $0.summonPoint <= remaining - reserve
            }
            if candidates.isEmpty {
                candidates = pool.filter {
                    !roster.contains($0) && $0.summonPoint <= remaining
                }
            }
            let scored = candidates.map {
                (chessman: $0,
                 value: score($0) * 100 - $0.summonPoint + rng.int(in: 0...1500))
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

struct JoinPrompt: Equatable {
    let player: Int
    let activeUnitID: Int
    let candidateUnitID: Int
    let activeNames: [String]
    let candidateNames: [String]
}

enum GamePhase: Equatable {
    case awaitingRoll(player: Int)
    case awaitingBranch(player: Int, unit: Int, options: [NodeRef], remainingSteps: Int)
    case awaitingJoin(player: Int, prompt: JoinPrompt)
    case finished(winner: Int)
}

struct GameEvent: Identifiable, Equatable {
    let id: Int
    let text: String
    let sound: SoundCue?
}

struct GameEngine {
    let graph: RouteGraph
    let cardPool: [CardKind]
    private(set) var players: [PlayerState]
    private(set) var phase: GamePhase
    private(set) var turn: Int
    private(set) var actionLog: [GameAction]
    private(set) var events: [GameEvent]
    private(set) var mapAttribute: ChessmanAttribute
    private var rng: SeededRNG
    private var tileOverrides: [NodeRef: TileKind]
    private let goalDistances: [NodeRef: Int]
    // 합류 선택을 기다리는 동안 멈춰 있는 후속 처리. 스택이라
    // 이동 -> 착지 -> 전투 -> 후진처럼 겹친 흐름도 그대로 재개된다.
    private var pendingContinuation: [Continuation] = []
    // 이번 굴리기(이동 전체)에서 거절한 합류 쌍. 같은 이동에서
    // 같은 상대를 다시 만나도 다시 묻지 않는다.
    private var declinedJoins: Set<String> = []

    private enum Continuation {
        case movement(player: Int, remainingSteps: Int)
        case afterWarp(player: Int)
        case afterLandMerge(player: Int)
        case battleAndEnd(player: Int)
        case retreat(player: Int, remainingSteps: Int)
        case endTurn(player: Int)
    }

    static let maxCards = 5
    static let startCards = 3
    static let gaugePerStep = 5 // 채택 기본값 (RULES.md)

    init(graph: RouteGraph,
         playerKinds: [PlayerKind],
         parties: [[Chessman]],
         cardPool: [CardKind],
         seed: UInt64) {
        self.graph = graph
        self.cardPool = cardPool
        self.rng = SeededRNG(seed: seed)
        self.goalDistances = graph.goalDistances()
        self.turn = 1
        self.actionLog = []
        self.events = []
        self.mapAttribute = .none
        self.tileOverrides = [:]
        self.phase = .awaitingRoll(player: 0)
        var rngCopy = self.rng
        self.players = playerKinds.enumerated().map { index, kind in
            var cards: [CardKind] = []
            if !cardPool.isEmpty {
                for _ in 0..<Self.startCards {
                    cards.append(cardPool[rngCopy.int(in: 0...(cardPool.count - 1))])
                }
            }
            let units = parties[index].enumerated().map { unitIndex, chessman in
                UnitState(
                    id: unitIndex, members: [chessman],
                    position: graph.start, history: [graph.start],
                    jailedTurns: 0, nextRollBias: 0)
            }
            return PlayerState(
                id: index, kind: kind, units: units, activeUnitIndex: 0,
                cards: cards, abilityGauge: 0)
        }
        self.rng = rngCopy
        log("게임 시작")
    }

    var currentPlayer: Int? {
        switch phase {
        case .awaitingRoll(let player), .awaitingBranch(let player, _, _, _),
             .awaitingJoin(let player, _):
            return player
        case .finished:
            return nil
        }
    }

    var winner: Int? {
        if case .finished(let winner) = phase { return winner }
        return nil
    }

    func tile(at ref: NodeRef) -> TileKind {
        tileOverrides[ref] ?? graph.node(ref).tile
    }

    // MARK: 행동 적용 (행동 로그 재현의 진입점)

    mutating func apply(_ action: GameAction) {
        switch action {
        case .roll(let unit):
            guard case .awaitingRoll(let player) = phase,
                  players[player].units.indices.contains(unit) else { return }
            actionLog.append(action)
            declinedJoins = []
            players[player].activeUnitIndex = unit
            roll(player: player)
        case .chooseBranch(let choice):
            guard case .awaitingBranch(let player, let unit, let options, let remaining) = phase,
                  options.indices.contains(choice) else { return }
            players[player].activeUnitIndex = unit
            actionLog.append(action)
            moveStep(player: player, to: options[choice],
                     continuation: [.movement(player: player,
                                              remainingSteps: remaining - 1)])
        case .chooseJoin(let join):
            guard case .awaitingJoin(let player, let prompt) = phase else { return }
            actionLog.append(action)
            resolveJoin(player: player, prompt: prompt, join: join)
        case .useGaugeCard(let cardID):
            guard let player = currentPlayer else { return }
            if useGaugeCard(player: player, cardID: cardID) {
                actionLog.append(action)
            }
        }
    }

    // 컴퓨터 정책: 분기에서 목표에 가까운 쪽을 고른다.
    func computerAction() -> GameAction? {
        switch phase {
        case .awaitingRoll(let player):
            // 목표에 가장 가까운 말을 움직인다. 동률이면 합류한 말을 우선한다.
            let best = players[player].units.indices.min {
                let a = goalDistances[players[player].units[$0].position] ?? Int.max
                let b = goalDistances[players[player].units[$1].position] ?? Int.max
                if a != b { return a < b }
                return players[player].units[$0].members.count
                    > players[player].units[$1].members.count
            }
            return .roll(unit: best ?? 0)
        case .awaitingBranch(_, _, let options, _):
            let best = options.indices.min {
                (goalDistances[options[$0]] ?? Int.max)
                    < (goalDistances[options[$1]] ?? Int.max)
            }
            return .chooseBranch(best ?? 0)
        case .awaitingJoin(let player, let prompt):
            return .chooseJoin(computerShouldJoin(player: player, prompt: prompt))
        case .finished:
            return nil
        }
    }

    // 컴퓨터 합류 정책: 기본은 합류한다. 단, 합류하면 이동 주사위
    // 2개가 1개로 줄어드는 경우(이동 주사위 수가 서로 다름)에는
    // 따로 행동하는 편을 택한다.
    private func computerShouldJoin(player: Int, prompt: JoinPrompt) -> Bool {
        guard let active = players[player].units.first(where: { $0.id == prompt.activeUnitID }),
              let candidate = players[player].units.first(where: { $0.id == prompt.candidateUnitID })
        else { return false }
        let combined = active.members + candidate.members
        let combinedMoveDice = Set(combined.map(\.moveDice)).count == 1
            ? combined[0].moveDice : 1
        if active.moveDiceCount >= 2 && combinedMoveDice < active.moveDiceCount {
            return false
        }
        return true
    }

    // MARK: 턴 진행

    private mutating func roll(player: Int) {
        if players[player].jailedTurns > 0 {
            let a = rng.die(sides: 6)
            let b = rng.die(sides: 6)
            if a == b {
                players[player].jailedTurns = 0
                log("\(name(player)) 감옥 탈출 판정 성공 (\(a), \(b))")
            } else {
                players[player].jailedTurns -= 1
                log("\(name(player)) 감옥에 갇혀 있음 (\(a), \(b)), 남은 \(players[player].jailedTurns)턴", sound: .jail)
                endTurn(after: player)
                return
            }
        }

        let diceCount = max(1, min(4, players[player].moveDiceCount))
        let bias = players[player].nextRollBias
        players[player].nextRollBias = 0
        var rolls: [Int] = []
        if diceCount == 1 {
            rolls = [biasedDie(sides: 6, bias: bias)]
        } else {
            // 이동 주사위 2개는 4면체 2개다. 3개 이상은 채택 기본값으로 6면체.
            let sides = diceCount == 2 ? 4 : 6
            rolls = (0..<diceCount).map { _ in biasedDie(sides: sides, bias: bias) }
        }
        let steps = rolls.reduce(0, +)
        log("\(name(player)) 주사위 \(rolls) = \(steps)칸", sound: .dice)
        continueMovement(player: player, remainingSteps: steps)
    }

    private mutating func biasedDie(sides: Int, bias: Int) -> Int {
        // 클로버/불운: 다음 이동 주사위가 높은/낮은 눈만 나온다.
        if bias > 0 {
            return sides == 6 ? rng.int(in: 4...6) : rng.int(in: 3...4)
        }
        if bias < 0 {
            return sides == 6 ? rng.int(in: 1...3) : rng.int(in: 1...2)
        }
        return rng.die(sides: sides)
    }

    private mutating func continueMovement(player: Int, remainingSteps: Int) {
        if winner != nil { return }
        if tile(at: players[player].position) == .goal {
            finish(winner: player)
            return
        }
        guard remainingSteps > 0 else {
            land(player: player)
            return
        }
        let options = graph.successors(of: players[player].position)
        if options.isEmpty {
            log("\(name(player)) 더 갈 곳이 없음")
            land(player: player)
            return
        }
        if options.count > 1 {
            phase = .awaitingBranch(
                player: player, unit: players[player].activeUnitIndex,
                options: options, remainingSteps: remainingSteps)
            log("\(name(player)) 분기 선택 대기", sound: .branch)
            return
        }
        moveStep(player: player, to: options[0],
                 continuation: [.movement(player: player,
                                          remainingSteps: remainingSteps - 1)])
    }

    // 한 칸 이동하고, 그 칸에서 아군과 만나면 합류 선택을 묻는다.
    // 선택이 끝나면 continuation으로 남은 처리를 이어간다.
    private mutating func moveStep(player: Int, to ref: NodeRef,
                                   continuation: [Continuation]) {
        players[player].position = ref
        players[player].history.append(ref)
        players[player].abilityGauge = min(
            100, players[player].abilityGauge + Self.gaugePerStep)
        attemptJoin(player: player, continuation: continuation)
    }

    // MARK: 합류 선택

    private func joinKey(player: Int, activeID: Int, candidateID: Int) -> String {
        "\(player):\(activeID):\(candidateID)"
    }

    // 현재 칸에서 합류 가능한 아군 말이 있으면 선택을 기다린다.
    // 없으면 곧바로 continuation을 실행한다.
    private mutating func attemptJoin(player: Int, continuation: [Continuation]) {
        let active = players[player].activeUnit
        let candidate = players[player].units.first {
            $0.id != active.id
                && $0.position == active.position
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
            candidateNames: candidate.members.map(\.name))
        pendingContinuation = continuation
        phase = .awaitingJoin(player: player, prompt: prompt)
        log("\(candidateNamesText(prompt))와(과) 만났다. 합류할까?",
            sound: .joinPrompt)
    }

    private func candidateNamesText(_ prompt: JoinPrompt) -> String {
        prompt.candidateNames.joined(separator: ", ")
    }

    private mutating func resolveJoin(player: Int, prompt: JoinPrompt, join: Bool) {
        let continuation = pendingContinuation
        pendingContinuation = []
        if join,
           let activeIndex = players[player].units.firstIndex(
               where: { $0.id == prompt.activeUnitID }),
           let candidateIndex = players[player].units.firstIndex(
               where: { $0.id == prompt.candidateUnitID }),
           players[player].units[activeIndex].members.count
               + players[player].units[candidateIndex].members.count
               <= PartyRules.maxPartySize {
            players[player].activeUnitIndex = activeIndex
            let joined = players[player].units[candidateIndex].members
            players[player].units[activeIndex].members.append(contentsOf: joined)
            players[player].units.remove(at: candidateIndex)
            if candidateIndex < activeIndex {
                players[player].activeUnitIndex = activeIndex - 1
            }
            let names = players[player].party.map(\.name).joined(separator: ", ")
            log("\(name(player)) 파티 합류 (\(names))", sound: .join)
        } else {
            declinedJoins.insert(joinKey(
                player: player, activeID: prompt.activeUnitID,
                candidateID: prompt.candidateUnitID))
            log("\(candidateNamesText(prompt))와(과) 합류하지 않고 따로 행동",
                sound: .declineJoin)
        }
        // 같은 칸에 또 다른 아군 말이 있으면 이어서 묻고,
        // 없으면 멈춰 있던 처리를 재개한다.
        attemptJoin(player: player, continuation: continuation)
    }

    private mutating func execute(_ continuation: [Continuation]) {
        guard let first = continuation.first else { return }
        let rest = Array(continuation.dropFirst())
        switch first {
        case .movement(let player, let remaining):
            // 이동 프레임은 항상 단독으로 쌓인다(rest는 비어 있다).
            continueMovement(player: player, remainingSteps: remaining)
        case .afterWarp(let player):
            if tile(at: players[player].position) == .goal {
                finish(winner: player)
            } else {
                afterLandMerge(player: player)
            }
            execute(rest)
        case .afterLandMerge(let player):
            afterLandMerge(player: player)
            execute(rest)
        case .battleAndEnd(let player):
            battleAndEnd(player: player)
            execute(rest)
        case .retreat(let player, let remaining):
            retreat(player: player, steps: remaining, continuation: rest)
        case .endTurn(let player):
            endTurn(after: player)
            execute(rest)
        }
    }

    private mutating func land(player: Int) {
        if winner != nil { return }
        var tile = tile(at: players[player].position)

        // 랜덤 타일은 먼저 변환한다.
        if tile == .randomOnce || tile == .randomEvery {
            let pool: [TileKind] = [.forward3, .forward4, .box, .ability,
                                    .blessing, .curse, .clover, .misfortune]
            let changed = pool[rng.int(in: 0...(pool.count - 1))]
            if tile == .randomOnce {
                tileOverrides[players[player].position] = changed
            }
            log("\(name(player)) 랜덤 타일이 \(changed.rawValue)(으)로 바뀜",
                sound: .tile)
            tile = changed
        }

        switch tile {
        case .goal:
            finish(winner: player)
            return
        case .warp1, .warp3, .warp4:
            let node = graph.node(players[player].position)
            let target = NodeRef(route: node.linkRoute, index: node.linkNode)
            if graph.contains(target) {
                log("\(name(player)) 워프", sound: .warp)
                players[player].position = target
                players[player].history.append(target)
                attemptJoin(player: player,
                            continuation: [.afterWarp(player: player)])
                return
            }
        case .forward3:
            log("\(name(player)) 3칸 전진", sound: .tile)
            continueMovement(player: player, remainingSteps: 3)
            return
        case .forward4:
            log("\(name(player)) 4칸 전진", sound: .tile)
            continueMovement(player: player, remainingSteps: 4)
            return
        case .jail:
            players[player].jailedTurns = 3
            log("\(name(player)) 감옥에 갇힘 (3턴)", sound: .jail)
        case .box:
            drawCards(player: player, count: 1)
        case .blessing:
            drawCards(player: player, count: Self.maxCards - players[player].cards.count)
            log("\(name(player)) 신의 축복으로 카드 보충", sound: .blessing)
        case .curse:
            players[player].cards = []
            log("\(name(player)) 신의 저주로 카드를 전부 잃음", sound: .curse)
        case .ability:
            players[player].abilityGauge = min(100, players[player].abilityGauge + 25)
            log("\(name(player)) 어빌리티 게이지 +25%", sound: .ability)
        case .soulPool:
            // 채택 기본값: 지력(최대 4)개 주사위 중 하나라도 6이면 100%.
            let count = max(1, min(4, players[player].party.map(\.intellect).max() ?? 1))
            let rolls = (0..<count).map { _ in rng.die(sides: 6) }
            if rolls.contains(6) {
                players[player].abilityGauge = 100
                log("\(name(player)) 소울풀 판정 성공 \(rolls), 게이지 100%",
                    sound: .ability)
            } else {
                log("\(name(player)) 소울풀 판정 실패 \(rolls)", sound: .tile)
            }
        case .clover:
            players[player].nextRollBias = 1
            log("\(name(player)) 다음 주사위는 높은 눈", sound: .blessing)
        case .misfortune:
            players[player].nextRollBias = -1
            log("\(name(player)) 다음 주사위는 낮은 눈", sound: .curse)
        case .cup:
            mapAttribute = .cup
            log("맵 속성이 CUP으로 바뀜", sound: .tile)
        case .sword:
            mapAttribute = .sword
            log("맵 속성이 SWORD로 바뀜", sound: .tile)
        case .wand:
            mapAttribute = .wand
            log("맵 속성이 WAND로 바뀜", sound: .tile)
        case .disk:
            mapAttribute = .disk
            log("맵 속성이 DISK로 바뀜", sound: .tile)
        case .doa:
            let a = rng.die(sides: 6)
            let b = rng.die(sides: 6)
            let diff = a - b
            log("\(name(player)) DOA 판정 (\(a), \(b))", sound: .tile)
            if diff >= 3 {
                returnToStart(player: player,
                              continuation: [.afterLandMerge(player: player)])
                return
            } else if diff == 1 {
                retreat(player: player, steps: 3,
                        continuation: [.afterLandMerge(player: player)])
                return
            } else if diff == 2 {
                retreat(player: player, steps: 6,
                        continuation: [.afterLandMerge(player: player)])
                return
            }
        case .arena:
            log("\(name(player)) 아레나 타일", sound: .battle)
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
        // 같은 칸에 있는 상대 말과 전투한다. 아레나는 키퍼 전투가 붙을 자리다.
        var opponent: (player: Int, unit: Int)?
        for other in players.indices where other != player {
            if let unit = players[other].units.firstIndex(where: {
                $0.position == players[player].position
            }) {
                opponent = (other, unit)
                break
            }
        }
        if let opponent {
            battle(attacker: player, defender: opponent.player,
                   defenderUnit: opponent.unit, continuation: [.endTurn(player: player)])
        } else {
            endTurn(after: player)
        }
    }

    private mutating func battle(attacker: Int, defender: Int, defenderUnit: Int,
                                 continuation: [Continuation]) {
        var attackTotal = 0
        var defenseTotal = 0
        repeat {
            let attackRolls = (0..<max(1, players[attacker].attackDiceCount))
                .map { _ in rng.die(sides: 6) }
            let defenseUnit = players[defender].units[defenderUnit]
            let defenseRolls = (0..<max(1, defenseUnit.defenseDiceCount))
                .map { _ in rng.die(sides: 6) }
            attackTotal = attackRolls.reduce(0, +)
                + players[attacker].intellectSupport(attacking: true)
            defenseTotal = defenseRolls.reduce(0, +)
                + defenseUnit.intellectSupport(attacking: false)
            log("전투 \(name(attacker)) \(attackRolls) 합 \(attackTotal) vs "
                + "\(name(defender, unit: defenderUnit)) \(defenseRolls) 합 \(defenseTotal)",
                sound: .battle)
        } while attackTotal == defenseTotal

        let loser = attackTotal > defenseTotal ? defender : attacker
        if loser == defender {
            players[defender].activeUnitIndex = defenderUnit
        }
        let diff = abs(attackTotal - defenseTotal)
        if diff >= 7 {
            log("\(name(loser)) 차이 \(diff)로 시작 지점으로 돌아감", sound: .lose)
            returnToStart(player: loser, continuation: continuation)
        } else {
            log("\(name(loser)) \(diff)칸 후진", sound: .move)
            retreat(player: loser, steps: diff, continuation: continuation)
        }
    }

    private mutating func retreat(player: Int, steps: Int,
                                  continuation: [Continuation]) {
        // 후진도 한 칸씩 거슬러 가며, 지나가는 칸마다 합류를 묻는다.
        var remaining = steps
        while remaining > 0, players[player].history.count > 1 {
            players[player].history.removeLast()
            remaining -= 1
            players[player].position = players[player].history.last ?? graph.start
            let next: [Continuation] = remaining > 0
                ? [.retreat(player: player, remainingSteps: remaining)] + continuation
                : continuation
            // 후보가 있으면 선택을 기다리고, 없으면 attemptJoin이
            // next(남은 후진 또는 후속 처리)를 이미 실행했다.
            attemptJoin(player: player, continuation: next)
            return
        }
        players[player].position = players[player].history.last ?? graph.start
        attemptJoin(player: player, continuation: continuation)
    }

    private mutating func returnToStart(player: Int,
                                        continuation: [Continuation]) {
        players[player].position = graph.start
        players[player].history = [graph.start]
        attemptJoin(player: player, continuation: continuation)
    }

    private mutating func drawCards(player: Int, count: Int) {
        guard count > 0, !cardPool.isEmpty else { return }
        let room = Self.maxCards - players[player].cards.count
        let drawn = min(count, room)
        for _ in 0..<drawn {
            players[player].cards.append(
                cardPool[rng.int(in: 0...(cardPool.count - 1))])
        }
        if drawn > 0 {
            log("\(name(player)) 카드 \(drawn)장 획득 (소지 \(players[player].cards.count)장)", sound: .card)
        }
    }

    // 게이지 카드만 1단계에서 사용 가능하다. 나머지는 인터페이스만 잡아 둔다.
    private mutating func useGaugeCard(player: Int, cardID: Int) -> Bool {
        guard let index = players[player].cards.firstIndex(where: { $0.id == cardID })
        else { return false }
        let card = players[player].cards[index]
        switch card.name {
        case "어빌리티 25":
            players[player].abilityGauge = min(100, players[player].abilityGauge + 25)
        case "어빌리티 50":
            players[player].abilityGauge = min(100, players[player].abilityGauge + 50)
        case "어빌리티 25 감소":
            for other in players.indices where other != player {
                players[other].abilityGauge = max(0, players[other].abilityGauge - 25)
            }
        case "어빌리티 50 감소":
            for other in players.indices where other != player {
                players[other].abilityGauge = max(0, players[other].abilityGauge - 50)
            }
        default:
            return false
        }
        players[player].cards.remove(at: index)
        log("\(name(player)) 카드 사용: \(card.name)", sound: .card)
        return true
    }

    // 합류 선택 중에는 currentPlayer가 선택 중인 플레이어라,
    // 턴을 마치는 플레이어를 명시해서 넘긴다.
    private mutating func endTurn(after player: Int) {
        if winner != nil { return }
        let next = (player + 1) % players.count
        if next == 0 { turn += 1 }
        phase = .awaitingRoll(player: next)
    }

    private mutating func finish(winner: Int) {
        phase = .finished(winner: winner)
        log("\(name(winner)) GOAL 도달, 승리", sound: .win)
    }

    private func name(_ player: Int) -> String {
        name(player, unit: players[player].activeUnitIndex)
    }

    private func name(_ player: Int, unit: Int) -> String {
        let leader = players[player].units[unit].leader.name
        return players[player].kind == .computer ? "컴퓨터(\(leader))" : leader
    }

    private mutating func log(_ text: String, sound: SoundCue? = nil) {
        events.append(GameEvent(id: events.count, text: text, sound: sound))
    }
}
