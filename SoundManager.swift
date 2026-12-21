import Foundation
import AVFoundation

// 사운드/BGM 재생. 자원은 dice.pak 안에서 읽는다.
//
// 효과음: SND 계열 WAV. 대부분 PCM이지만 일부(0000/0001/0059/1841/
// 1878/2126/2128)는 MS ADPCM이라 앱에서 PCM으로 변환해 재생한다.
// 파일명이 숫자뿐이라 이벤트 매핑은 길이/채널/파형으로 추정한 것이다.
// 근거는 RULES.md 사운드 절 참고.
//
// BGM: 원본 Dice/MIDI 7곡. 현재 dice.pak에는 같은 번호
// MP3 7개만 들어 있어 MP3를 먼저 재생하고, .mid가 있는
// 구 pak에서만 MIDI 파싱 간이 신스 렌더링으로 폴백한다
// (50회차).

@MainActor
final class SoundManager: NSObject, ObservableObject {
    @Published var soundEnabled: Bool {
        didSet {
            UserDefaults.standard.set(soundEnabled, forKey: "soundOn")
            if !soundEnabled { stopAllEffects() }
        }
    }
    @Published var bgmEnabled: Bool {
        didSet {
            UserDefaults.standard.set(bgmEnabled, forKey: "musicOn")
            if bgmEnabled {
                if let currentBGM { playBGM(entry: currentBGM) }
            } else {
                stopBGM(preserveResume: true)
            }
        }
    }
    // 원본 Dice.ini: musicVolume 5, soundVolume 8 (0~10 추정).
    // 설정 화면에서 조절하고 UserDefaults에 남긴다.
    @Published var musicVolume: Double {
        didSet {
            UserDefaults.standard.set(musicVolume, forKey: "musicVolume")
            bgmPlayer?.volume = Self.bgmVolume(musicVolume)
        }
    }
    @Published var soundVolume: Double {
        didSet {
            UserDefaults.standard.set(soundVolume, forKey: "soundVolume")
            // 재생 중인 효과음에도 즉시 반영한다.
            for player in effectPlayers {
                let base = effectBaseVolumes[
                    ObjectIdentifier(player)] ?? 0.85
                player.volume = base * Self.effectScale(soundVolume)
            }
        }
    }

    private static func sanitizedVolume(_ value: Double) -> Double {
        value.isFinite ? max(0, min(10, value)) : 0
    }

    private static func bgmVolume(_ value: Double) -> Float {
        Float(sanitizedVolume(value) / 10 * 0.9)
    }

    private static func effectScale(_ value: Double) -> Float {
        Float(sanitizedVolume(value) / 10)
    }

    private var archive: DiceArchive?
    private var effectPlayers: [AVAudioPlayer] = []
    private var effectBaseVolumes: [ObjectIdentifier: Float] = [:]
    private var effectDurations: [String: TimeInterval] = [:]
    private var lastBattleDiceAt: Date?
    private var effectDataCache: [String: Data] = [:]
    private var effectDataCacheOrder: [String] = []
    private var failedEffectEntries: Set<String> = []
    private var bgmPlayer: AVAudioPlayer?
    private var bgmDataCache: [String: Data] = [:]
    private var bgmCacheOrder: [String] = []
    private var failedBGMEntries: Set<String> = []
    private var bgmResumeEntry: String?
    private var bgmResumePosition: TimeInterval = 0
    private var bgmLoopTask: Task<Void, Never>?
    private var bgmRenderTask: Task<Void, Never>?
    // 캐시된 BGM 중 MP3 렌더링본인 항목. 전투곡 반복 시작점은
    // 04번 MP3 기준이라 MIDI 신스 폴백에는 적용하지 않는다.
    private var bgmMP3Entries: Set<String> = []
    // 반복 시작점(초). nil이면 곡 전체를 반복한다.
    private var bgmLoopStart: TimeInterval?
    private var currentBGM: String?
    private var bgmRenderToken = 0
    private var queuedCueGeneration = 0
    private var sessionConfigured = false

    override init() {
        let defaults = UserDefaults.standard
        soundEnabled = defaults.object(forKey: "soundOn") as? Bool ?? true
        bgmEnabled = defaults.object(forKey: "musicOn") as? Bool ?? true
        musicVolume = Self.sanitizedVolume(
            defaults.object(forKey: "musicVolume") as? Double ?? 5)
        soundVolume = Self.sanitizedVolume(
            defaults.object(forKey: "soundVolume") as? Double ?? 8)
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification, object: nil)
    }

    func setArchive(_ archive: DiceArchive?) {
        self.archive = archive
        stopAllEffects()
        bgmRenderTask?.cancel()
        bgmRenderTask = nil
        effectDataCache = [:]
        effectDataCacheOrder = []
        effectDurations = [:]
        failedEffectEntries = []
        bgmDataCache = [:]
        bgmCacheOrder = []
        failedBGMEntries = []
        bgmMP3Entries = []
        bgmResumeEntry = nil
        bgmResumePosition = 0
        stopBGM()
        currentBGM = nil
    }

    // 무음 스위치에서도 소리가 나도록 .playback 카테고리를 쓴다.
    private func configureSession() {
        guard !sessionConfigured else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            sessionConfigured = true
        } catch {
            // 실패하면 래치하지 않고 다음 재생에서 다시 시도한다.
            sessionConfigured = false
        }
    }

    // MARK: 효과음

    func play(_ cue: SoundCue) {
        guard let entry = Self.effectEntry(for: cue) else { return }
        playEntry(entry, volume: Self.effectVolume(for: cue))
    }

    // 전투 공격 효과음은 원본 OBS 종류 1 소리 이벤트를
    // 그대로 재생한다. 공격 슬롯 12에 직접 붙은 소리
    // (슬라임 2158, 고렘 2159, 나탈리 2186 등)와, 슬롯
    // 12가 스폰하는 효과 OBS 안의 소리(1096->2118,
    // 1098->2120, 1101->2122, 1225->2175, 1228->2181,
    // 1238->2184, 1273->2179 등)가 캐릭터/몬스터별
    // 공격 소리다. 1097(2119)/1251(2195)도 빈 블록
    // 뒤 테이블에서 읽는다. 애니메이션 없는 특수
    // 데이터만 아래 속성 기반 추정으로 폴백한다.
    func playSoundID(_ soundID: Int, volume: Float = 0.85) {
        for prefix in ["SND", "SND2", "SND3"] {
            let entry = "\(prefix)/\(soundID).snd"
            if archive?.contains(entry) == true {
                playEntry(entry, volume: volume)
                return
            }
        }
    }

    // 원본 소리 이벤트가 없는 체스맨의 폴백. 캐릭터
    // 목소리는 없고 전부 효과음이다. 파일과 체스맨의
    // 정확한 대응표가 없어 속성 기반 추정으로 붙인다.
    // 체스맨 ID로 고정해 같은 체스맨은 항상 같은
    // 소리가 난다. 근거와 미확정은 RULES.md 참고.
    func playAttack(attribute: ChessmanAttribute?, seed: Int) {
        // 확정 용도가 있는 소리(2141=OBS 1141, 2135=OBS 1114
        // 상태 효과, 2159=고렘 공격, 2178/2181/2191/2195=
        // 후기 공격 효과)를 다른 체스맨에게 빌려 쓰지 않는다.
        // OBS 소리 이벤트에서 참조되지 않은 2137/2163만
        // 폴백으로 남기고, 나머지는 무음이다.
        let entries: [String]
        switch attribute {
        case .cup:
            entries = ["SND/2137.snd"]
        // 2163은 마장기 공격음이라 디스크 폴백으로 쓰지 않는다.
        case .disk, .sword, .wand, .some(.none), nil:
            entries = []
        }
        if !entries.isEmpty {
            playEntry(entries[abs(seed) % entries.count], volume: 0.85)
        }
    }

    // 전투 주사위 소리. 원본 주사위 OBS 1171/1223
    // 슬롯 12 굴리기 애니메이션의 종류 1 소리 이벤트
    // 2125다. 맵 이동 주사위 소리와 구분한다.
    func playBattleDice() {
        let now = Date()
        if let lastBattleDiceAt,
           now.timeIntervalSince(lastBattleDiceAt) < 0.25 {
            return
        }
        lastBattleDiceAt = now
        playEntry("SND/2125.snd", volume: 1.0)
    }

    // 건너뛰기/끄기: 예약 큐와 재생 중 효과음을 모두 멈춘다.
    func stopAllEffects() {
        queuedCueGeneration += 1
        for player in effectPlayers { player.stop() }
        effectPlayers = []
        effectBaseVolumes = [:]
    }

    // 효과음 데이터 LRU 캐시(상한 128, 전체 비움 없음).
    private func effectData(_ entry: String) -> Data? {
        if let cached = effectDataCache[entry] {
            effectDataCacheOrder.removeAll { $0 == entry }
            effectDataCacheOrder.append(entry)
            return cached
        }
        guard let archive,
              let raw = try? archive.entryData(entry),
              let wav = WavConverter.playableWav(from: raw)
        else {
            failedEffectEntries.insert(entry)
            return nil
        }
        effectDataCache[entry] = wav
        effectDataCacheOrder.append(entry)
        while effectDataCache.count > 128,
              effectDataCacheOrder.count > 1 {
            effectDataCache.removeValue(
                forKey: effectDataCacheOrder.removeFirst())
        }
        return wav
    }

    // 큐 간격 계산용 길이. 처음 쓰는 소리도 미리 읽어
    // 기본값 0.3초로 간격이 어긋나지 않게 한다.
    private func effectDuration(_ entry: String) -> TimeInterval? {
        if let known = effectDurations[entry] { return known }
        guard let data = effectData(entry),
              let player = try? AVAudioPlayer(data: data)
        else { return nil }
        effectDurations[entry] = player.duration
        return player.duration
    }

    private func playEntry(_ entry: String, volume: Float) {
        guard soundEnabled,
              !failedEffectEntries.contains(entry),
              let data = effectData(entry) else { return }
        configureSession()
        effectPlayers.removeAll { !$0.isPlaying }
        effectBaseVolumes = effectBaseVolumes.filter { key, _ in
            effectPlayers.contains { ObjectIdentifier($0) == key }
        }
        // 동시재생 상한. 넘치면 가장 오래된 것부터 멈춘다.
        while effectPlayers.count >= 16 {
            let oldest = effectPlayers.removeFirst()
            oldest.stop()
            effectBaseVolumes[ObjectIdentifier(oldest)] = nil
        }
        guard let player = try? AVAudioPlayer(data: data) else {
            failedEffectEntries.insert(entry)
            return
        }
        effectDurations[entry] = player.duration
        player.volume = min(1, volume * Self.effectScale(soundVolume))
        guard player.prepareToPlay(), player.play() else {
            return
        }
        effectPlayers.append(player)
        effectBaseVolumes[ObjectIdentifier(player)] = volume
    }

    // 한 행동에서 여러 이벤트가 나오면 짧은 간격으로 이어 재생한다.
    func play(cues: [SoundCue]) {
        // 효과음이 꺼져 있으면 큐 간격 계산으로 소리를
        // 디코딩하지 않는다(48회차).
        guard soundEnabled else { return }
        var deduped: [SoundCue] = []
        for cue in cues where deduped.last != cue {
            deduped.append(cue)
        }
        // 전부 재생한다. 건너뛰기 때는 세대를 올려
        // 아직 안 나온 큐를 버린다.
        let generation = queuedCueGeneration
        var delay: TimeInterval = 0
        for (index, cue) in deduped.enumerated() {
            if index == 0 {
                play(cue)
            } else {
                let scheduled = delay
                Task { [weak self] in
                    try? await Task.sleep(
                        nanoseconds: UInt64(scheduled * 1_000_000_000))
                    guard let self,
                          generation == self.queuedCueGeneration
                    else { return }
                    self.play(cue)
                }
            }
            // 간격은 고정값이 아니라 효과음 길이를 따른다.
            // 무음 큐는 간격을 차지하지 않는다.
            if let entry = Self.effectEntry(for: cue) {
                let duration = effectDuration(entry) ?? 0.3
                delay += min(0.5, max(0.12, duration))
            }
        }
    }

    func cancelQueuedCues() {
        queuedCueGeneration += 1
    }

    private static func effectEntry(for cue: SoundCue) -> String? {
        switch cue {
        // 맵 이동 주사위는 통통 튀는 저역 클릭
        // SND/3000이다(0.15초, 중심 주파수 약 710Hz).
        // dice-roll.mp4와 전 SND 92개 파형 상관 대조에서
        // 3000이 0.44로 가장 높았다. 기존 3001은 조용한
        // 고역(중심 약 2598Hz)이라 전기 소리로 들렸고
        // 카드 소리다. 전투 주사위 2125와도 분리한다.
        case .dice: return "SND/3000.snd"
        // .move는 엔진이 더 이상 내지 않는다. 칸 이동마다
        // 주사위 착지와 같은 3000이 반복돼 이동 중 주사위
        // 튀는 소리로 들렸다(빌드 #44 피드백). 케이스는
        // 구버전 저장/이벤트 호환용으로만 남긴다.
        case .move: return "SND/3000.snd"
        case .branch: return "SND/2171.snd"
        case .joinPrompt: return nil // 2160은 효과 OBS 소리라 합류 프롬프트가 아니다
        case .join: return "SND/1878.snd"
        case .declineJoin: return nil // 2164는 리치 공격 소리다
        case .battle: return "SND/1841.snd"
        case .card: return "SND/3001.snd"
        case .tile: return "SND/0059.snd"
        case .warp: return "SND/1878.snd"
        case .jail: return "SND/0059.snd"
        case .blessing: return "SND/0001.snd"
        case .curse: return "SND/0059.snd"
        case .ability: return "SND/2126.snd"
        case .goal: return nil // 2157/2166은 GOAL 오버레이가 OBS 1169 소리 이벤트로 재생한다
        case .win: return nil // 구버전 저장 호환용. 키퍼 격파에 GOAL 소리가 나지 않게 분리했다
        case .lose: return "SND/2124.snd" // OBS 1112 패배 섬광 소리
        }
    }

    private static func effectVolume(for cue: SoundCue) -> Float {
        switch cue {
        case .blessing, .goal, .ability, .lose: return 0.55
        case .battle, .join, .warp: return 0.8
        case .dice: return 1.0
        default: return 0.9
        }
    }

    // MARK: BGM

    func playMenuBGM() {
        playBGM(entry: "MIDI/03.mid") // D1 Field
    }

    func playBoardBGM(mapID: Int, category: Int) {
        // 04번은 전투 전용이라 보드 곡 순환에서 뺀다.
        let tracks = ["MIDI/01.mid", "MIDI/02.mid",
                      "MIDI/05.mid", "MIDI/00.mid", "MIDI/03.mid"]
        playBGM(entry: tracks[abs(mapID + category) % tracks.count])
    }

    // 전투 중 BGM은 04번이다(사용자 확인). 같은 번호 MP3가
    // pak에 있으면 그쪽이 재생되고, 없으면 MIDI 신스로 간다.
    // 04번 MP3는 처음부터 재생하다 끝에 가면 1.608초 지점부터
    // 다시 재생해 그 구간을 반복한다(사용자 확인). 원본 파일
    // 대조: 04.mp3는 78.402초이고 1.608초에 큰 온셋이 시작되며
    // 이후 25.6초 프레이즈가 반복되는 구조라 반복 시작점으로
    // 맞는다. 전투가 끝나면 맵 노래로 돌아가고, 다시 진입하면
    // 04번을 처음부터 틀어 같은 방식으로 반복한다.
    private static let battleBGMLoopStart: TimeInterval = 1.608

    func playBattleBGM() {
        playBGM(entry: "MIDI/04.mid")
    }

    func playLoseBGM() {
        playBGM(entry: "MIDI/06.mid") // D1 Lose Groove
    }

    private func cacheBGM(data: Data, entry: String, isMP3: Bool) {
        bgmDataCache[entry] = data
        if isMP3 {
            bgmMP3Entries.insert(entry)
        } else {
            bgmMP3Entries.remove(entry)
        }
        bgmCacheOrder.removeAll { $0 == entry }
        bgmCacheOrder.append(entry)
        // 개수·바이트 상한. 현재 곡은 지우지 않는다.
        while bgmCacheOrder.count > 4
            || bgmDataCache.values.reduce(0, { $0 + $1.count })
                > 64 * 1024 * 1024 {
            guard let victim = bgmCacheOrder.first(
                where: { $0 != entry && $0 != playingBGMEntry })
            else { break }
            bgmCacheOrder.removeAll { $0 == victim }
            bgmDataCache[victim] = nil
            bgmMP3Entries.remove(victim)
        }
    }

    func playBGM(entry: String) {
        currentBGM = entry
        guard bgmEnabled, let archive else { return }
        if bgmPlayer?.isPlaying == true, playingBGMEntry == entry { return }
        if failedBGMEntries.contains(entry) {
            currentBGM = playingBGMEntry
            return
        }
        configureSession()
        if let cached = bgmDataCache[entry] {
            bgmCacheOrder.removeAll { $0 == entry }
            bgmCacheOrder.append(entry)
            if !startBGM(data: cached, entry: entry) {
                failedBGMEntries.insert(entry)
                currentBGM = playingBGMEntry
            }
            return
        }
        // 같은 번호의 MP3 렌더링본이 pak에 있으면 신스보다 우선한다.
        let mp3Entry = entry.replacingOccurrences(of: ".mid", with: ".mp3")
        if let mp3 = try? archive.entryData(mp3Entry) {
            cacheBGM(data: mp3, entry: entry, isMP3: true)
            if startBGM(data: mp3, entry: entry) { return }
            // MP3가 재생 불가면 MIDI 신스로 폴백한다.
            bgmDataCache[entry] = nil
            bgmCacheOrder.removeAll { $0 == entry }
            bgmMP3Entries.remove(entry)
        }
        guard let midi = try? archive.entryData(entry) else {
            failedBGMEntries.insert(entry)
            currentBGM = playingBGMEntry
            return
        }
        bgmRenderToken += 1
        let token = bgmRenderToken
        bgmRenderTask?.cancel()
        bgmRenderTask = Task { [weak self] in
            let wav = await Task.detached(priority: .userInitiated) {
                MidiSynth.renderWav(midi: midi)
            }.value
            guard let self, self.bgmRenderToken == token,
                  self.currentBGM == entry else { return }
            guard let wav else {
                self.failedBGMEntries.insert(entry)
                self.currentBGM = self.playingBGMEntry
                return
            }
            self.cacheBGM(data: wav, entry: entry, isMP3: false)
            if self.bgmEnabled,
               !self.startBGM(data: wav, entry: entry) {
                self.failedBGMEntries.insert(entry)
                self.currentBGM = self.playingBGMEntry
            }
        }
    }

    private var playingBGMEntry: String?

    @discardableResult
    private func startBGM(data: Data, entry: String) -> Bool {
        guard let player = try? AVAudioPlayer(data: data) else {
            return false
        }
        bgmLoopTask?.cancel()
        bgmLoopTask = nil
        bgmPlayer?.delegate = nil
        bgmPlayer?.stop()
        // BGM은 MP3/MIDI 신스 모두 끝나면 반복 재생한다.
        // 전투 BGM 04번 MP3만 전체 반복이 아니라 끝에 가면
        // 1.608초 지점으로 돌아가 그 구간을 반복한다. 그래서
        // numberOfLoops를 0으로 두고 재생 종료 콜백에서
        // 반복 시작점으로 되감아 다시 재생한다. 다른 곡은
        // 기존대로 곡 전체를 반복한다.
        // MP3 머리 무음/전투 반복 시작점. 03은 0.23초
        // 무음 뒤에 시작한다. 02는 0~0.106초에 첫 음이
        // 있어 0.27초부터 시작하면 첫 음이 잘리므로
        // 처음부터 재생·반복한다(파형 대조).
        let loopStarts: [String: TimeInterval] = [
            "MIDI/04.mid": Self.battleBGMLoopStart,
            "MIDI/03.mid": 0.23,
        ]
        if bgmMP3Entries.contains(entry),
           let loopStart = loopStarts[entry],
           player.duration > loopStart {
            bgmLoopStart = loopStart
            player.numberOfLoops = 0
            player.delegate = self
        } else {
            bgmLoopStart = nil
            player.numberOfLoops = -1
            player.delegate = nil
        }
        player.volume = Self.bgmVolume(musicVolume)
        // BGM을 껐다 켜면 같은 곡은 멈춘 위치에서 잇는다.
        if bgmResumeEntry == entry, bgmResumePosition > 0,
           bgmResumePosition < player.duration {
            player.currentTime = bgmResumePosition
        } else if entry != "MIDI/04.mid",
                  bgmMP3Entries.contains(entry),
                  let loopStart = loopStarts[entry],
                  player.duration > loopStart {
            player.currentTime = loopStart
        }
        bgmResumeEntry = nil
        bgmResumePosition = 0
        guard player.prepareToPlay(), player.play() else {
            return false
        }
        bgmPlayer = player
        playingBGMEntry = entry
        scheduleLoseBGMLoop(player: player, entry: entry)
        return true
    }

    // 패배곡 06 MP3는 65.83초부터 끝까지 무음이라 그
    // 지점에서 처음으로 되돌려 반복한다.
    private func scheduleLoseBGMLoop(
        player: AVAudioPlayer, entry: String
    ) {
        guard entry == "MIDI/06.mid",
              bgmMP3Entries.contains(entry),
              player.duration > 66 else { return }
        let playerID = ObjectIdentifier(player)
        let remaining = max(0.1, 65.83 - player.currentTime)
        bgmLoopTask = Task { [weak self] in
            try? await Task.sleep(
                nanoseconds: UInt64(remaining * 1_000_000_000))
            guard let self, !Task.isCancelled,
                  self.bgmEnabled,
                  let current = self.bgmPlayer,
                  ObjectIdentifier(current) == playerID,
                  self.playingBGMEntry == entry else { return }
            // 중단으로 실제 위치가 무음 구간에 못 닿았으면
            // 처음으로 점프하지 않고 남은 시간만큼 다시 예약.
            if current.currentTime < 65.83 {
                self.scheduleLoseBGMLoop(
                    player: current, entry: entry)
                return
            }
            current.currentTime = 0
            if current.prepareToPlay() {
                _ = current.play()
            }
            self.scheduleLoseBGMLoop(player: current, entry: entry)
        }
    }

    // 반복 시작점이 있는 곡(전투 BGM 04번 MP3)이 끝까지
    // 재생되면 시작점으로 되감아 다시 재생한다. 그 사이 전투가
    // 끝나 맵 노래로 바뀌었거나 BGM을 껐으면 아무것도 하지
    // 않는다(플레이어 동일성/항목/토글 확인).
    private func restartBGMFromLoopStart(playerID: ObjectIdentifier) {
        guard bgmEnabled, let player = bgmPlayer,
              ObjectIdentifier(player) == playerID,
              playingBGMEntry != nil,
              let loopStart = bgmLoopStart,
              player.duration > loopStart else { return }
        player.currentTime = loopStart
        if player.prepareToPlay() {
            _ = player.play()
        }
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            // 중단 중 예약 큐가 발화해 소실되지 않게 취소.
            cancelQueuedCues()
            sessionConfigured = false
            return
        }
        if type == .ended {
            sessionConfigured = false
            configureSession()
            let optionsRaw = notification.userInfo?[
                AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(
                rawValue: optionsRaw)
            if options.contains(.shouldResume),
               bgmEnabled, let currentBGM {
                if let player = bgmPlayer {
                    bgmResumeEntry = playingBGMEntry
                    bgmResumePosition = player.currentTime
                }
                playingBGMEntry = nil
                playBGM(entry: currentBGM)
            }
        }
    }

    private func stopBGM(preserveResume: Bool = false) {
        bgmRenderToken += 1
        bgmRenderTask?.cancel()
        bgmRenderTask = nil
        bgmLoopTask?.cancel()
        bgmLoopTask = nil
        if preserveResume, let player = bgmPlayer {
            bgmResumeEntry = playingBGMEntry
            bgmResumePosition = player.currentTime
        }
        bgmPlayer?.delegate = nil
        bgmPlayer?.stop()
        bgmPlayer = nil
        playingBGMEntry = nil
        bgmLoopStart = nil
    }
}

extension SoundManager: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(
        _ player: AVAudioPlayer, successfully flag: Bool
    ) {
        guard flag else { return }
        let playerID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            self?.restartBGMFromLoopStart(playerID: playerID)
        }
    }
}

// MARK: - WAV 변환 (MS ADPCM -> PCM)

enum WavConverter {
    // PCM WAV는 그대로, MS ADPCM WAV는 PCM WAV로 바꿔 돌려준다.
    static func playableWav(from data: Data) -> Data? {
        guard data.count >= 44,
              data[0] == 0x52, data[1] == 0x49, data[2] == 0x46, data[3] == 0x46
        else { return nil }
        var pos = 12
        var format: (code: Int, channels: Int, rate: Int, blockAlign: Int)?
        var coefficients: [(Int, Int)] = [
            (256, 0), (512, -256), (0, 0), (192, 64),
            (240, 0), (460, -208), (392, -232),
        ]
        var pcmData: Data?
        while pos + 8 <= data.count {
            let id = String(bytes: data[pos..<(pos + 4)], encoding: .ascii) ?? ""
            let size = data.u32(at: pos + 4)
            let body = pos + 8
            guard body + size <= data.count else { return nil }
            if id == "fmt ", size >= 16 {
                format = (data.u16(at: body), data.u16(at: body + 2),
                          data.u32(at: body + 4), data.u16(at: body + 12))
                // MS ADPCM 확장: cbSize, samplesPerBlock, numCoef, 계수 쌍들
                if size >= 22 {
                    let numCoef = data.u16(at: body + 20)
                    if numCoef > 0, size >= 22 + numCoef * 4 {
                        coefficients = (0..<numCoef).map {
                            (data.i16(at: body + 22 + $0 * 4),
                             data.i16(at: body + 24 + $0 * 4))
                        }
                    }
                }
            } else if id == "data" {
                pcmData = Data(data[body..<(body + size)])
            }
            pos = body + size + (size & 1)
        }
        guard let format, let pcmData else { return nil }
        if format.code == 1 { return data }
        guard format.code == 2, format.channels >= 1, format.channels <= 2,
              format.blockAlign >= format.channels * 7 else { return nil }
        let samples = decodeMsAdpcm(
            pcmData, channels: format.channels,
            blockAlign: format.blockAlign, coefficients: coefficients)
        return makeWav(samples: samples, channels: format.channels,
                       sampleRate: format.rate)
    }

    private static let adaptation: [Int] = [
        230, 230, 230, 230, 307, 409, 512, 614,
        768, 614, 512, 409, 307, 230, 230, 230,
    ]

    private static func clamp16(_ value: Int) -> Int {
        max(-32768, min(32767, value))
    }

    private static func decodeMsAdpcm(
        _ data: Data, channels: Int, blockAlign: Int,
        coefficients: [(Int, Int)]
    ) -> [Int16] {
        var output: [Int16] = []
        var blockStart = 0
        while blockStart + channels * 7 <= data.count {
            // 마지막 블록은 잘려 있을 수 있어 있는 만큼만 디코딩한다.
            let blockEnd = min(data.count, blockStart + blockAlign)
            let block = [UInt8](data[blockStart..<blockEnd])
            blockStart = blockEnd
            var pos = 0
            var predictor = [Int](repeating: 0, count: channels)
            var delta = [Int](repeating: 0, count: channels)
            var sample1 = [Int](repeating: 0, count: channels)
            var sample2 = [Int](repeating: 0, count: channels)
            for c in 0..<channels { predictor[c] = Int(block[pos]); pos += 1 }
            for c in 0..<channels {
                delta[c] = Int(Int16(bitPattern: UInt16(block[pos])
                    | (UInt16(block[pos + 1]) << 8)))
                pos += 2
            }
            for c in 0..<channels {
                sample1[c] = Int(Int16(bitPattern: UInt16(block[pos])
                    | (UInt16(block[pos + 1]) << 8)))
                pos += 2
            }
            for c in 0..<channels {
                sample2[c] = Int(Int16(bitPattern: UInt16(block[pos])
                    | (UInt16(block[pos + 1]) << 8)))
                pos += 2
            }
            // 인터리브를 정확히 맞추려고 채널별 버퍼로 디코딩한다.
            var channelSamples: [[Int]] = (0..<channels).map {
                [sample2[$0], sample1[$0]]
            }
            func step(_ channel: Int, _ nibble: Int) {
                let coef = coefficients[min(predictor[channel], coefficients.count - 1)]
                let signed = nibble < 8 ? nibble : nibble - 16
                // 예측항은 산술 시프트가 아니라 0 방향 절단
                // 나눗셈이 ffmpeg 디코딩과 일치한다.
                let value = clamp16(
                    ((sample1[channel] * coef.0
                      + sample2[channel] * coef.1) / 256)
                        + signed * delta[channel])
                channelSamples[channel].append(value)
                sample2[channel] = sample1[channel]
                sample1[channel] = value
                delta[channel] = max(16, (adaptation[nibble] * delta[channel]) >> 8)
            }
            while pos < block.count {
                let byte = block[pos]
                pos += 1
                if channels == 2 {
                    step(0, Int(byte >> 4))
                    step(1, Int(byte & 0x0F))
                } else {
                    step(0, Int(byte >> 4))
                    step(0, Int(byte & 0x0F))
                }
            }
            let frames = channelSamples.map(\.count).min() ?? 0
            for frame in 0..<frames {
                for c in 0..<channels {
                    output.append(Int16(clamp16(channelSamples[c][frame])))
                }
            }
        }
        return output
    }

    static func makeWav(samples: [Int16], channels: Int, sampleRate: Int) -> Data {
        var data = Data()
        let byteCount = samples.count * 2
        func appendString(_ string: String) { data.append(contentsOf: string.utf8) }
        func appendU32(_ value: Int) {
            var v = UInt32(value).littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        func appendU16(_ value: Int) {
            var v = UInt16(value).littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        appendString("RIFF")
        appendU32(36 + byteCount)
        appendString("WAVEfmt ")
        appendU32(16)
        appendU16(1)
        appendU16(channels)
        appendU32(sampleRate)
        appendU32(sampleRate * channels * 2)
        appendU16(channels * 2)
        appendU16(16)
        appendString("data")
        appendU32(byteCount)
        for sample in samples {
            var v = sample.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        return data
    }
}

// MARK: - MIDI 간이 신스

enum MidiSynth {
    private struct Note {
        var start: Double
        var end: Double
        var channel: Int
        var program: Int
        var pitch: Int
        var velocity: Int
        var volume: Double
        var pan: Double
        var bendSemitones: Double
    }

    static func renderWav(midi: Data) -> Data? {
        guard let notes = parse(midi), !notes.isEmpty else { return nil }
        let sampleRate = 22050
        let duration = min((notes.map(\.end).max() ?? 0) + 0.3, 240)
        let frames = Int(duration * Double(sampleRate))
        guard frames > 0 else { return nil }
        var buffer = [Float](repeating: 0, count: frames * 2)
        let table = sineTable()
        for note in notes {
            render(note: note, into: &buffer, sampleRate: sampleRate, table: table)
        }
        // 피크 정규화와 루프 경계 클릭 방지 페이드.
        var peak: Float = 0
        for value in buffer { peak = max(peak, abs(value)) }
        let gain: Float = peak > 0.85 ? 0.85 / peak : 1
        // 반복마다 음량 골이 생기지 않게 클릭 방지 최소치만.
        let fade = min(frames, sampleRate / 500)
        var samples: [Int16] = []
        samples.reserveCapacity(buffer.count)
        for frame in 0..<frames {
            var scale = gain
            if frame < fade { scale *= Float(frame) / Float(fade) }
            if frame >= frames - fade {
                scale *= Float(frames - frame) / Float(fade)
            }
            for channel in 0..<2 {
                let value = buffer[frame * 2 + channel] * scale
                samples.append(Int16(max(-1, min(1, value)) * 32767))
            }
        }
        return WavConverter.makeWav(
            samples: samples, channels: 2, sampleRate: sampleRate)
    }

    private static func sineTable() -> [Float] {
        (0..<4096).map { Float(sin(2 * Double.pi * Double($0) / 4096)) }
    }

    private static func render(note: Note, into buffer: inout [Float],
                               sampleRate: Int, table: [Float]) {
        let isDrum = note.channel == 9
        let release = isDrum ? 0.05 : 0.12
        let startFrame = Int(note.start * Double(sampleRate))
        let endFrame = Int((note.end + release) * Double(sampleRate))
        let frames = buffer.count / 2
        guard startFrame < frames, endFrame > 0 else { return }
        let first = max(0, startFrame)
        let last = min(frames, endFrame)
        let noteFrames = max(1, Int((note.end - note.start) * Double(sampleRate)))
        let velocity = Double(note.velocity) / 127
        let amp = Float(0.20 * velocity * note.volume)
        let pan = max(-1, min(1, note.pan))
        let leftGain = Float(cos((pan + 1) * Double.pi / 4))
        let rightGain = Float(sin((pan + 1) * Double.pi / 4))

        if isDrum {
            renderDrum(note: note, into: &buffer, sampleRate: sampleRate,
                       first: first, last: last, amp: amp,
                       leftGain: leftGain, rightGain: rightGain, table: table)
            return
        }

        let family = note.program / 8
        let harmonics: [(multiple: Int, level: Float)]
        let attack: Double
        let decayTo: Float
        switch family {
        case 0, 3, 13: // 피아노/기타/민속악기: 감쇠
            harmonics = [(1, 1), (2, 0.45), (3, 0.18)]
            attack = 0.004; decayTo = 0.25
        case 1, 14: // 타악성 건반
            harmonics = [(1, 1), (3, 0.3)]
            attack = 0.002; decayTo = 0.08
        case 2: // 오르간
            harmonics = [(1, 1), (2, 0.5), (3, 0.25)]
            attack = 0.01; decayTo = 0.9
        case 4: // 베이스
            harmonics = [(1, 1), (2, 0.35)]
            attack = 0.005; decayTo = 0.7
        case 5, 6, 7, 8, 10, 11: // 현/앙상블/금관/리드/패드
            harmonics = [(1, 1), (2, 0.4), (3, 0.22)]
            attack = family == 11 ? 0.08 : 0.03; decayTo = 0.8
        case 9: // 파이프
            harmonics = [(1, 1), (2, 0.12)]
            attack = 0.02; decayTo = 0.9
        default:
            harmonics = [(1, 1), (2, 0.3)]
            attack = 0.01; decayTo = 0.6
        }
        let frequency = 440 * pow(2, (Double(note.pitch) - 69
            + note.bendSemitones) / 12)
        let phaseStep = frequency / Double(sampleRate)
        let attackFrames = max(1, Int(attack * Double(sampleRate)))
        let releaseFrames = max(1, Int(release * Double(sampleRate)))
        for frame in first..<last {
            let local = frame - startFrame
            let envelope: Float
            if local < attackFrames {
                envelope = Float(local) / Float(attackFrames)
            } else if local < noteFrames {
                let progress = Float(local - attackFrames)
                    / Float(max(1, noteFrames - attackFrames))
                envelope = 1 - (1 - decayTo) * min(1, progress)
            } else {
                let progress = Float(local - noteFrames) / Float(releaseFrames)
                envelope = decayTo * max(0, 1 - progress)
            }
            if envelope <= 0 { continue }
            let phase = Double(local) * phaseStep
            var value: Float = 0
            for harmonic in harmonics {
                let index = Int(phase * Double(harmonic.multiple) * 4096) & 4095
                value += table[index] * harmonic.level
            }
            let scaled = value * amp * envelope
            buffer[frame * 2] += scaled * leftGain
            buffer[frame * 2 + 1] += scaled * rightGain
        }
    }

    private static func renderDrum(
        note: Note, into buffer: inout [Float], sampleRate: Int,
        first: Int, last: Int, amp: Float,
        leftGain: Float, rightGain: Float, table: [Float]
    ) {
        var seed = UInt32(truncatingIfNeeded: note.pitch &* 2_654_435_761
            &+ Int(note.start * 1000))
        func noise() -> Float {
            seed = seed &* 1664525 &+ 1013904223
            return Float(Int32(bitPattern: seed)) / Float(Int32.max)
        }
        let startFrame = Int(note.start * Double(sampleRate))
        var previousNoise: Float = 0
        for frame in first..<last {
            let local = frame - startFrame
            let t = Double(local) / Double(sampleRate)
            let value: Float
            switch note.pitch {
            case 35, 36: // 킥
                let frequency = 120 - 75 * min(1, t / 0.12)
                let index = Int(t * frequency * 4096) & 4095
                value = table[index] * Float(exp(-t * 28))
            case 38, 40: // 스네어
                let index = Int(t * 190 * 4096) & 4095
                value = (noise() * 0.7 + table[index] * 0.4) * Float(exp(-t * 32))
            case 42, 44, 46: // 하이햇
                let current = noise()
                let high = current - previousNoise
                previousNoise = current
                value = high * 0.5 * Float(exp(-t * (note.pitch == 46 ? 28 : 90)))
            case 49, 57: // 크래시
                let current = noise()
                let high = current - previousNoise
                previousNoise = current
                value = high * 0.45 * Float(exp(-t * 7))
            default: // 탐/기타
                let frequency = 90 + Double(note.pitch) * 2
                let index = Int(t * frequency * 4096) & 4095
                value = (table[index] * 0.8 + noise() * 0.15) * Float(exp(-t * 20))
            }
            let scaled = value * amp * 1.6
            buffer[frame * 2] += scaled * leftGain
            buffer[frame * 2 + 1] += scaled * rightGain
        }
    }

    // MARK: MIDI 파싱

    private static func parse(_ data: Data) -> [Note]? {
        let bytes = [UInt8](data)
        guard bytes.count >= 14,
              Array(bytes[0..<4]) == Array("MThd".utf8) else { return nil }
        func u16be(_ offset: Int) -> Int {
            (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
        }
        func u32be(_ offset: Int) -> Int {
            (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16)
                | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
        }
        let trackCount = u16be(10)
        let division = u16be(12)
        guard division > 0, division < 0x8000 else { return nil }

        struct RawNote {
            var startTick: Int
            var endTick: Int
            var channel: Int
            var program: Int
            var pitch: Int
            var velocity: Int
            var volume: Double
            var pan: Double
            var bend: Double
        }
        var rawNotes: [RawNote] = []
        var tempoEvents: [(tick: Int, tempo: Int)] = [(0, 500_000)]
        var pos = 14

        for _ in 0..<trackCount {
            guard pos + 8 <= bytes.count,
                  Array(bytes[pos..<(pos + 4)]) == Array("MTrk".utf8)
            else { return nil }
            let length = u32be(pos + 4)
            pos += 8
            let end = min(bytes.count, pos + length)
            var tick = 0
            var status: UInt8 = 0
            var programs = [Int](repeating: 0, count: 16)
            var volumes = [Double](repeating: 100.0 / 127, count: 16)
            var expressions = [Double](repeating: 1, count: 16)
            var pans = [Double](repeating: 0, count: 16)
            var bends = [Double](repeating: 0, count: 16)
            var sustain = [Bool](repeating: false, count: 16)
            var active: [Int: [Int]] = [:] // (channel<<8|pitch) -> rawNotes 인덱스
            var sustained: Set<Int> = []

            func readVLQ() -> Int {
                var value = 0
                while pos < end {
                    let byte = bytes[pos]
                    pos += 1
                    value = (value << 7) | Int(byte & 0x7F)
                    if byte & 0x80 == 0 { break }
                }
                return value
            }
            func noteOff(channel: Int, pitch: Int) {
                let key = (channel << 8) | pitch
                guard var indices = active[key], !indices.isEmpty else { return }
                let index = indices.removeFirst()
                active[key] = indices
                if sustain[channel] {
                    sustained.insert(index)
                } else {
                    rawNotes[index].endTick = tick
                }
            }

            while pos < end {
                tick += readVLQ()
                guard pos < end else { break }
                if bytes[pos] & 0x80 != 0 {
                    status = bytes[pos]
                    pos += 1
                }
                if status == 0xFF {
                    guard pos < end else { break }
                    let type = bytes[pos]
                    pos += 1
                    let size = readVLQ()
                    if type == 0x51, size == 3, pos + 3 <= end {
                        let tempo = (Int(bytes[pos]) << 16)
                            | (Int(bytes[pos + 1]) << 8) | Int(bytes[pos + 2])
                        tempoEvents.append((tick, tempo))
                    }
                    pos += size
                } else if status == 0xF0 || status == 0xF7 {
                    pos += readVLQ()
                } else {
                    let kind = status & 0xF0
                    let channel = Int(status & 0x0F)
                    let count = (kind == 0xC0 || kind == 0xD0) ? 1 : 2
                    guard pos + count <= end else { break }
                    let data1 = Int(bytes[pos])
                    let data2 = count > 1 ? Int(bytes[pos + 1]) : 0
                    pos += count
                    switch kind {
                    case 0x90 where data2 > 0:
                        let note = RawNote(
                            startTick: tick, endTick: tick, channel: channel,
                            program: programs[channel], pitch: data1,
                            velocity: data2,
                            volume: volumes[channel] * expressions[channel],
                            pan: pans[channel], bend: bends[channel])
                        rawNotes.append(note)
                        active[(channel << 8) | data1, default: []]
                            .append(rawNotes.count - 1)
                    case 0x80, 0x90:
                        noteOff(channel: channel, pitch: data1)
                    case 0xB0:
                        switch data1 {
                        case 7: volumes[channel] = Double(data2) / 127
                        case 10: pans[channel] = (Double(data2) - 64) / 64
                        case 11: expressions[channel] = Double(data2) / 127
                        case 64:
                            sustain[channel] = data2 >= 64
                            if !sustain[channel] {
                                for index in sustained
                                where rawNotes[index].channel == channel {
                                    rawNotes[index].endTick = tick
                                }
                                sustained = sustained.filter {
                                    rawNotes[$0].channel != channel
                                }
                            }
                        case 120, 123:
                            // All Sound/Notes Off는 서스테인
                            // 중 노트도 끝낸다(51회차).
                            for (key, indices) in active where key >> 8 == channel {
                                for index in indices {
                                    rawNotes[index].endTick = tick
                                }
                            }
                            active = active.filter { $0.key >> 8 != channel }
                            for index in sustained
                            where rawNotes[index].channel == channel {
                                rawNotes[index].endTick = tick
                            }
                            sustained = sustained.filter {
                                rawNotes[$0].channel != channel
                            }
                        default:
                            break
                        }
                    case 0xC0:
                        programs[channel] = data1
                    case 0xE0:
                        let value = (data2 << 7) | data1
                        bends[channel] = Double(value - 8192) / 8192 * 2
                    default:
                        break
                    }
                }
            }
            // 트랙 끝에서 아직 켜진 노트는 그 지점에서 끈다.
            for indices in active.values {
                for index in indices where rawNotes[index].endTick <= rawNotes[index].startTick {
                    rawNotes[index].endTick = max(tick, rawNotes[index].startTick + 1)
                }
            }
            for index in sustained
            where rawNotes[index].endTick <= rawNotes[index].startTick {
                rawNotes[index].endTick = max(tick, rawNotes[index].startTick + 1)
            }
            pos = end
        }

        // 틱 -> 초 변환 (템포 구간 적분)
        let tempos = tempoEvents.sorted { $0.tick < $1.tick }
        var segments: [(tick: Int, seconds: Double, tempo: Int)] = []
        var seconds = 0.0
        var lastTick = 0
        var currentTempo = 500_000
        for event in tempos {
            if event.tick > lastTick {
                seconds += Double(event.tick - lastTick) / Double(division)
                    * Double(currentTempo) / 1_000_000
                lastTick = event.tick
            }
            currentTempo = event.tempo
            segments.append((event.tick, seconds, currentTempo))
        }
        func secondsAt(_ tick: Int) -> Double {
            var segment = segments[0]
            for candidate in segments where candidate.tick <= tick {
                segment = candidate
            }
            return segment.seconds + Double(tick - segment.tick)
                / Double(division) * Double(segment.tempo) / 1_000_000
        }

        return rawNotes.compactMap { raw in
            let start = secondsAt(raw.startTick)
            var end = secondsAt(raw.endTick)
            if end <= start { end = start + 0.05 }
            return Note(
                start: start, end: end, channel: raw.channel,
                program: raw.program, pitch: raw.pitch,
                velocity: raw.velocity, volume: raw.volume,
                pan: raw.pan, bendSemitones: raw.bend)
        }
    }
}
