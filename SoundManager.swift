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

    // 효과음 볼륨 하한·유한값 검사(73회차).
    private static func sanitizedEffectVolume(
        _ value: Float
    ) -> Float {
        value.isFinite ? max(0, min(1, value)) : 0
    }

    private func markFailedEffect(_ entry: String) {
        if failedEffectEntries.insert(entry).inserted {
            failedEffectOrder.append(entry)
        }
        while failedEffectOrder.count > 512 {
            failedEffectEntries.remove(
                failedEffectOrder.removeFirst())
        }
    }

    private func storeEffectDuration(
        _ entry: String, _ duration: TimeInterval
    ) {
        if effectDurations[entry] == nil {
            effectDurationOrder.append(entry)
        }
        effectDurations[entry] = duration
        while effectDurationOrder.count > 256 {
            effectDurations.removeValue(
                forKey: effectDurationOrder.removeFirst())
        }
    }

    private var archive: DiceArchive?
    private var effectPlayers: [AVAudioPlayer] = []
    private var effectBaseVolumes: [ObjectIdentifier: Float] = [:]
    private var effectDurations: [String: TimeInterval] = [:]
    private var lastBattleDiceAt: Date?
    private var effectDataCache: [String: Data] = [:]
    private var effectDataCacheOrder: [String] = []
    private var effectDataCacheBytes = 0
    private var failedEffectEntries: Set<String> = []
    private var failedEffectOrder: [String] = []
    private var effectDurationOrder: [String] = []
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
        effectDataCacheBytes = 0
        effectDurations = [:]
        effectDurationOrder = []
        failedEffectEntries = []
        failedEffectOrder = []
        // 아카이브 교체 직후 전투 주사위 쿨다운이 새
        // 소리를 생략하지 않게 한다(73회차).
        lastBattleDiceAt = nil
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
        let volume = Self.sanitizedEffectVolume(volume)
        // SND2/SND3에 중복 복사본이 있는 소리 7종은 첫
        // 복사본이 깨져 있어도 다음 복사본으로 폴백한다
        // (54회차). 존재만 보고 무조건 반환하지 않는다.
        for prefix in ["SND", "SND2", "SND3"] {
            let entry = "\(prefix)/\(soundID).snd"
            if archive?.contains(entry) == true,
               playEntry(entry, volume: volume) {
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
            // Int.min에서도 트랩하지 않는다(74회차).
            playEntry(
                entries[Int(seed.magnitude
                            % UInt(entries.count))],
                volume: 0.85)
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

    // 효과음 데이터 LRU 캐시(개수 128·바이트 32MB 상한,
    // 전체 비움 없음). 현재 SND 96개 합계 약 4.75MB라
    // 상한에 닿지 않는다(72회차).
    private func effectData(_ entry: String) -> Data? {
        // 실패한 항목은 큐 간격 계산 때마다 다시 디코딩하지
        // 않는다(53회차).
        if failedEffectEntries.contains(entry) { return nil }
        if let cached = effectDataCache[entry] {
            effectDataCacheOrder.removeAll { $0 == entry }
            effectDataCacheOrder.append(entry)
            return cached
        }
        guard let archive,
              let raw = try? archive.entryData(entry),
              let wav = WavConverter.playableWav(from: raw)
        else {
            markFailedEffect(entry)
            return nil
        }
        if wav.count <= 32 * 1024 * 1024 {
            effectDataCache[entry] = wav
            effectDataCacheOrder.append(entry)
            effectDataCacheBytes += wav.count
            while (effectDataCache.count > 128
                   || effectDataCacheBytes > 32 * 1024 * 1024),
                  effectDataCacheOrder.count > 1 {
                let victim = effectDataCacheOrder.removeFirst()
                if let removed = effectDataCache.removeValue(
                    forKey: victim) {
                    effectDataCacheBytes -= removed.count
                }
                effectDurations.removeValue(forKey: victim)
                effectDurationOrder.removeAll { $0 == victim }
            }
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
        storeEffectDuration(entry, player.duration)
        return player.duration
    }

    @discardableResult
    private func playEntry(_ entry: String, volume: Float) -> Bool {
        let safeVolume = Self.sanitizedEffectVolume(volume)
        guard soundEnabled,
              !failedEffectEntries.contains(entry),
              let data = effectData(entry) else { return false }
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
            markFailedEffect(entry)
            return false
        }
        storeEffectDuration(entry, player.duration)
        player.volume = safeVolume * Self.effectScale(soundVolume)
        guard player.prepareToPlay(), player.play() else {
            return false
        }
        effectPlayers.append(player)
        effectBaseVolumes[ObjectIdentifier(player)] = safeVolume
        return true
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
            // 무음·실패·누락 큐는 간격을 차지하지 않는다
            // (81회차).
            if let entry = Self.effectEntry(for: cue),
               let duration = effectDuration(entry) {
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
        // 합 오버플로·Int.min에서도 트랩하지 않는다(74회차).
        let count = tracks.count
        let index = abs(((mapID % count) + (category % count))
                        % count)
        playBGM(entry: tracks[index])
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
        if isMP3 {
            bgmMP3Entries.insert(entry)
        } else {
            bgmMP3Entries.remove(entry)
        }
        // 단일 곡이 상한을 넘으면 캐시에 넣지 않는다.
        // 재생은 호출 쪽 데이터로 그대로 된다(73회차).
        // 현재 MP3 7곡 최대 1,524,141바이트라 무영향이다.
        guard data.count <= 64 * 1024 * 1024 else {
            bgmDataCache[entry] = nil
            bgmCacheOrder.removeAll { $0 == entry }
            return
        }
        bgmDataCache[entry] = data
        bgmCacheOrder.removeAll { $0 == entry }
        bgmCacheOrder.append(entry)
        // 개수·바이트 상한. 재생 중 곡은 지우지 않되,
        // 합이 상한을 넘으면 지금 곡을 캐시에서 뺀다.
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
        if bgmDataCache.values.reduce(0, { $0 + $1.count })
            > 64 * 1024 * 1024 {
            bgmDataCache[entry] = nil
            bgmCacheOrder.removeAll { $0 == entry }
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
            // 재생 시작 실패는 일시적일 수 있어 영구 차단하지
            // 않는다(52회차). 없는 항목·렌더링 실패만 래치한다.
            if !startBGM(data: cached, entry: entry) {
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
                // MP3 폴백과 같이 실패한 렌더링본을
                // 캐시에 남기지 않는다(73회차).
                self.bgmDataCache[entry] = nil
                self.bgmCacheOrder.removeAll { $0 == entry }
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
        // 새 플레이어가 실제로 재생을 시작한 뒤에만 옛 곡을
        // 멈춘다. 교체 실패 시 옛 곡과 상태가 그대로 남는다
        // (56회차).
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
        let newLoopStart: TimeInterval?
        if bgmMP3Entries.contains(entry),
           let loopStart = loopStarts[entry],
           player.duration > loopStart {
            newLoopStart = loopStart
            player.numberOfLoops = 0
            player.delegate = self
        } else {
            newLoopStart = nil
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
        guard player.prepareToPlay(), player.play() else {
            player.delegate = nil
            return false
        }
        // 성공 확정 뒤에만 옛 곡·반복 예약·이어재생 상태를
        // 교체한다.
        bgmLoopTask?.cancel()
        bgmLoopTask = nil
        if let oldPlayer = bgmPlayer, oldPlayer !== player {
            oldPlayer.delegate = nil
            oldPlayer.stop()
        }
        bgmResumeEntry = nil
        bgmResumePosition = 0
        bgmLoopStart = newLoopStart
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
    // RIFF/WAVE 서명과 크기, 청크 중복·잘림, 채널·샘플레이트·
    // 비트깊이를 검증하고 깨진 입력은 nil로 거부한다
    // (55·57·60·61·63회차). 원본 SND 92개(SND 59+SND2
    // 20+SND3 13)와 커스텀 SND/309~312를 더한 dice.pak
    // 96개가 전부 통과한다(68회차 정정).
    static func playableWav(from data: Data) -> Data? {
        guard data.count >= 44,
              data[0] == 0x52, data[1] == 0x49,
              data[2] == 0x46, data[3] == 0x46,
              data[8] == 0x57, data[9] == 0x41,
              data[10] == 0x56, data[11] == 0x45
        else { return nil }
        let riffSize = data.u32(at: 4)
        guard riffSize >= 36,
              abs(riffSize + 8 - data.count) <= 1 else { return nil }
        var pos = 12
        var format: (code: Int, channels: Int, rate: Int,
                     byteRate: Int, blockAlign: Int, bits: Int)?
        var coefficients: [(Int, Int)] = [
            (256, 0), (512, -256), (0, 0), (192, 64),
            (240, 0), (460, -208), (392, -232),
        ]
        var samplesPerBlock: Int?
        var factSamples: Int?
        var pcmData: Data?
        while pos + 8 <= data.count {
            let id = String(bytes: data[pos..<(pos + 4)], encoding: .ascii) ?? ""
            let size = data.u32(at: pos + 4)
            let body = pos + 8
            // 유효한 fmt/data 뒤에 깨진 후행 청크가 있어도
            // 전체를 거부한다. 중복 fmt/data는 마지막을
            // 채택하지 않는다(60회차).
            guard size >= 0, body + size <= data.count else {
                return nil
            }
            if id == "fmt " {
                guard format == nil, size >= 16 else { return nil }
                format = (data.u16(at: body), data.u16(at: body + 2),
                          data.u32(at: body + 4), data.u32(at: body + 8),
                          data.u16(at: body + 12), data.u16(at: body + 14))
                // cbSize는 fmt 확장 크기(size-18)와 같아야
                // 한다. PCM fmt 18바이트(cbSize=0)도 표준이라
                // 받는다(67·75회차). 원본 ADPCM 7종은 fmt
                // 50바이트·cbSize 32다.
                if size > 16 {
                    guard size >= 18,
                          data.u16(at: body + 16) == size - 18
                    else { return nil }
                }
                // MS ADPCM 확장: cbSize, samplesPerBlock,
                // numCoef, 계수 쌍들. 확장이 중간에 잘리거나
                // 계수가 7쌍 미만이면 조용히 오디코딩하지
                // 않고 거부한다(61회차).
                if format?.code == 2 {
                    guard size >= 22 else { return nil }
                    samplesPerBlock = data.u16(at: body + 18)
                    let numCoef = data.u16(at: body + 20)
                    guard numCoef >= 7,
                          size >= 22 + numCoef * 4 else {
                        return nil
                    }
                    coefficients = (0..<numCoef).map {
                        (data.i16(at: body + 22 + $0 * 4),
                         data.i16(at: body + 24 + $0 * 4))
                    }
                }
            } else if id == "fact" {
                guard format != nil, factSamples == nil,
                      size >= 4 else {
                    return nil
                }
                factSamples = data.u32(at: body)
            } else if id == "data" {
                // data가 fmt보다 앞선 비표준 순서는 거부한다
                // (68회차). 원본 SND 92개는 전부 fmt 먼저다.
                guard format != nil, pcmData == nil else {
                    return nil
                }
                pcmData = Data(data[body..<(body + size)])
            }
            pos = body + size + (size & 1)
        }
        guard pos == data.count || pos == data.count + 1 else {
            return nil
        }
        guard let format, let pcmData, !pcmData.isEmpty else {
            return nil
        }
        // 샘플레이트 0 같은 값으로 레이트 0 WAV를 만들지
        // 않는다(55회차).
        guard format.channels >= 1, format.channels <= 2,
              format.rate >= 8000, format.rate <= 192000
        else { return nil }
        if format.code == 1 {
            guard [8, 16, 24, 32].contains(format.bits),
                  format.blockAlign
                    == format.channels * format.bits / 8,
                  format.byteRate == format.rate * format.blockAlign,
                  pcmData.count % format.blockAlign == 0
            else { return nil }
            return data
        }
        guard format.code == 2, format.bits == 4,
              format.blockAlign >= format.channels * 7
        else { return nil }
        // samplesPerBlock이 선언됐으면 블록 크기와 맞아야
        // 한다. fact 샘플 수와 함께 패딩 꼬리를 자른다
        // (63회차).
        let expectedPerBlock =
            (format.blockAlign - format.channels * 7) * 8
            / (4 * format.channels) + 2
        if let samplesPerBlock {
            guard samplesPerBlock == expectedPerBlock else {
                return nil
            }
        }
        // ADPCM 해제 출력 상한(82회차). 항목 상한
        // 64,000,000바이트여도 출력 WAV가 수백 MB가 되지
        // 않게 해제 전에 본다. 현재 ADPCM 7종은 전부
        // 163,376바이트 이하 입력이다.
        let blockCount = (pcmData.count
            + format.blockAlign - 1) / format.blockAlign
        let maxFrames = blockCount
            * (samplesPerBlock ?? expectedPerBlock)
        guard maxFrames * format.channels * 2
                <= 64_000_000 else { return nil }
        guard let samples = decodeMsAdpcm(
            pcmData, channels: format.channels,
            blockAlign: format.blockAlign,
            coefficients: coefficients,
            samplesPerBlock: samplesPerBlock ?? expectedPerBlock,
            factSamples: factSamples), !samples.isEmpty
        else { return nil }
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
        coefficients: [(Int, Int)],
        samplesPerBlock: Int, factSamples: Int?
    ) -> [Int16]? {
        var output: [Int16] = []
        var framesOutput = 0
        var framesAvailable = 0
        var blockStart = 0
        while blockStart < data.count {
            // 헤더조차 못 읽는 꼬리 블록은 거부한다.
            guard blockStart + channels * 7 <= data.count else {
                return nil
            }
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
            // predictor 범위 밖·음수 delta는 clamp/보정으로
            // 다른 소리를 만들지 않고 거부한다(58회차).
            // 원본 ADPCM 7종 265블록은 predictor 0~6,
            // delta 16~675로 전부 정상이다.
            for c in 0..<channels {
                guard predictor[c] < coefficients.count,
                      delta[c] > 0 else { return nil }
            }
            // 인터리브를 정확히 맞추려고 채널별 버퍼로 디코딩한다.
            var channelSamples: [[Int]] = (0..<channels).map {
                [sample2[$0], sample1[$0]]
            }
            func step(_ channel: Int, _ nibble: Int) {
                let coef = coefficients[predictor[channel]]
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
            var frames = channelSamples.map(\.count).min() ?? 0
            frames = min(frames, samplesPerBlock)
            framesAvailable += frames
            // fact 총 샘플 수를 넘으면 패딩 꼬리로 보고
            // 자른다(63회차). 단 fact가 실제보다 크거나
            // 한 블록 이상 작으면 불일치로 거부한다
            // (81회차, 현재 ADPCM 7종은 전부 일치).
            if let factSamples,
               factSamples > framesAvailable
                && blockStart >= data.count {
                return nil
            }
            if let factSamples {
                frames = min(frames,
                             max(0, factSamples - framesOutput))
            }
            for frame in 0..<frames {
                for c in 0..<channels {
                    output.append(Int16(clamp16(channelSamples[c][frame])))
                }
            }
            framesOutput += frames
            if let factSamples, framesOutput >= factSamples {
                break
            }
        }
        if let factSamples {
            guard factSamples <= framesAvailable,
                  framesAvailable - factSamples
                    < samplesPerBlock else { return nil }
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
    // 노트 재생 중 볼륨/팬/표현/피치벤드/모듈레이션/코러스/
    // 애프터터치 변경을 반영하기 위한 채널 상태 스냅샷
    // (57~64회차). 현재 pak은 MP3 7곡만이라 이 신스는
    // .mid가 있는 구 pak 폴백에서만 쓰인다.
    private struct ControlPoint {
        var time: Double
        var volume: Double
        var pan: Double
        var bendSemitones: Double
        var modulation: Double
        var chorus: Double
        var pressure: Double
        // CC91 리버브도 변경 시점을 따라간다(78회차).
        // 예전에는 노트 생애 최대값으로 고정됐다.
        var reverb: Double = 0
    }

    private struct Note {
        var start: Double
        var end: Double
        var channel: Int
        var program: Int
        var pitch: Int
        var velocity: Int
        var controls: [ControlPoint]
    }

    static func renderWav(midi: Data) -> Data? {
        guard let notes = parse(midi), !notes.isEmpty else { return nil }
        // 240초 상한 안에 시작하는 노트가 하나도 없으면
        // 무음 WAV를 정상 반환하지 않는다(79회차).
        guard notes.contains(where: { $0.start < 240 })
        else { return nil }
        let sampleRate = 22050
        let duration = min((notes.map(\.end).max() ?? 0) + 0.3, 240)
        let frames = Int(duration * Double(sampleRate))
        guard frames > 0 else { return nil }
        var buffer = [Float](repeating: 0, count: frames * 2)
        // CC91 리버브는 채널마다 다르다. 노트별 전송량으로
        // wet 버퍼에 따로 모아 잔향만 섞고, 리버브 0인
        // 채널까지 잔향이 번지지 않게 한다(68회차).
        var wetBuffer = [Float](repeating: 0, count: frames * 2)
        let table = sineTable()
        for note in notes {
            render(note: note, into: &buffer,
                   wetBuffer: &wetBuffer,
                   sampleRate: sampleRate, table: table)
        }
        if notes.contains(where: {
            $0.controls.contains(where: { $0.reverb > 0 })
        }) {
            applyReverb(to: &wetBuffer, sampleRate: sampleRate,
                        amount: 1)
            for index in buffer.indices {
                buffer[index] += wetBuffer[index]
            }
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

    private static func applyReverb(
        to buffer: inout [Float], sampleRate: Int, amount: Float
    ) {
        let wet = amount * 0.35
        let delays = [1557, 1617, 1491, 1422].map {
            max(1, $0 * sampleRate / 44100)
        }
        let frames = buffer.count / 2
        for channel in 0..<2 {
            var combs = delays.map {
                [Float](repeating: 0, count: $0)
            }
            var indices = [Int](repeating: 0, count: delays.count)
            for frame in 0..<frames {
                let dry = buffer[frame * 2 + channel]
                var tail: Float = 0
                for comb in delays.indices {
                    let index = indices[comb]
                    let delayed = combs[comb][index]
                    tail += delayed
                    combs[comb][index] = dry + delayed * 0.72
                    indices[comb] = (index + 1) % delays[comb]
                }
                // wet 버퍼에는 잔향 꼬리만 남긴다.
                buffer[frame * 2 + channel] =
                    tail / Float(delays.count) * wet
            }
        }
    }

    private static func sineTable() -> [Float] {
        (0..<4096).map { Float(sin(2 * Double.pi * Double($0) / 4096)) }
    }

    private static func render(note: Note, into buffer: inout [Float],
                               wetBuffer: inout [Float],
                               sampleRate: Int, table: [Float]) {
        let isDrum = note.channel == 9
        let release = isDrum ? 0.05 : 0.12
        // 240초 상한 밖 먼 노트에서 Int 변환이 트랩하지
        // 않게 먼저 자른다(74회차).
        let clampedStart = min(max(note.start, 0), 300)
        let clampedEnd = min(max(note.end + release, 0), 300)
        let startFrame = Int(clampedStart * Double(sampleRate))
        let endFrame = Int(clampedEnd * Double(sampleRate))
        let frames = buffer.count / 2
        guard startFrame < frames, endFrame > 0 else { return }
        let first = max(0, startFrame)
        let last = min(frames, endFrame)
        let noteFrames = max(
            1, Int(min(max(note.end - note.start, 0), 300)
                   * Double(sampleRate)))
        let velocity = Double(note.velocity) / 127

        if isDrum {
            renderDrum(note: note, into: &buffer,
                       wetBuffer: &wetBuffer,
                       sampleRate: sampleRate,
                       first: first, last: last, velocity: velocity,
                       table: table)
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
        let attackFrames = max(1, Int(attack * Double(sampleRate)))
        let releaseFrames = max(1, Int(release * Double(sampleRate)))
        // 채널 상태는 노트온 시점에 고정하지 않고 변경
        // 지점마다 따라간다(60회차). 위상은 벤드/비브라토
        // 변화에 맞춰 누적한다.
        var controlIndex = 0
        var control = note.controls.first ?? ControlPoint(
            time: note.start, volume: 100.0 / 127, pan: 0,
            bendSemitones: 0, modulation: 0, chorus: 0,
            pressure: 0)
        var phase = 0.0
        var chorusPhase = 0.0
        for frame in first..<last {
            let local = frame - startFrame
            let time = note.start + Double(local) / Double(sampleRate)
            while controlIndex + 1 < note.controls.count,
                  note.controls[controlIndex + 1].time <= time {
                controlIndex += 1
                control = note.controls[controlIndex]
            }
            let envelope: Float
            if local < min(attackFrames, noteFrames) {
                envelope = Float(local) / Float(attackFrames)
            } else if local < noteFrames {
                let progress = Float(local - attackFrames)
                    / Float(max(1, noteFrames - attackFrames))
                envelope = 1 - (1 - decayTo) * min(1, progress)
            } else {
                // 어택이 노트보다 길면 노트오프 시점 레벨에서
                // 릴리스한다(77회차). 예전에는 릴리스 구간
                // 에서도 1.0까지 부풀다 급락했다.
                let releaseLevel = noteFrames < attackFrames
                    ? Float(noteFrames) / Float(attackFrames)
                    : decayTo
                let progress = Float(local - noteFrames) / Float(releaseFrames)
                envelope = releaseLevel * max(0, 1 - progress)
            }
            // CC1 모듈레이션은 5Hz 비브라토(최대 50센트),
            // 애프터터치는 음량에 반영한다(62·64회차).
            let vibrato = control.modulation * 0.5
                * sin(2 * Double.pi * 5 * Double(local)
                      / Double(sampleRate))
            let frequency = 440 * pow(2, (Double(note.pitch) - 69
                + control.bendSemitones + vibrato) / 12)
            phase += frequency / Double(sampleRate)
            chorusPhase += frequency * pow(2, 0.15 / 12)
                / Double(sampleRate)
            if envelope <= 0 { continue }
            var value: Float = 0
            var chorusValue: Float = 0
            for harmonic in harmonics {
                let index = Int(phase * Double(harmonic.multiple) * 4096) & 4095
                value += table[index] * harmonic.level
                let chorusIndex = Int(
                    chorusPhase * Double(harmonic.multiple) * 4096) & 4095
                chorusValue += table[chorusIndex] * harmonic.level
            }
            // CC93 코러스는 살짝 디튠한 복제음을 섞는다.
            let chorusMix = Float(min(1, max(0, control.chorus))) * 0.3
            value = value * (1 - chorusMix) + chorusValue * chorusMix
            let amp = Float(0.20 * velocity * control.volume
                * (0.7 + 0.3 * control.pressure))
            let pan = max(-1, min(1, control.pan))
            let leftGain = Float(cos((pan + 1) * Double.pi / 4))
            let rightGain = Float(sin((pan + 1) * Double.pi / 4))
            let scaled = value * amp * envelope
            buffer[frame * 2] += scaled * leftGain
            buffer[frame * 2 + 1] += scaled * rightGain
            let wetAmount = Float(
                min(1, max(0, control.reverb)))
            if wetAmount > 0 {
                wetBuffer[frame * 2] +=
                    scaled * leftGain * wetAmount
                wetBuffer[frame * 2 + 1] +=
                    scaled * rightGain * wetAmount
            }
        }
    }

    private static func renderDrum(
        note: Note, into buffer: inout [Float],
        wetBuffer: inout [Float],
        sampleRate: Int,
        first: Int, last: Int, velocity: Double, table: [Float]
    ) {
        var seed = UInt32(truncatingIfNeeded: note.pitch &* 2_654_435_761
            &+ Int(min(max(note.start, 0), 300) * 1000))
        func noise() -> Float {
            seed = seed &* 1664525 &+ 1013904223
            return Float(Int32(bitPattern: seed)) / Float(Int32.max)
        }
        let startFrame = Int(
            min(max(note.start, 0), 300) * Double(sampleRate))
        var previousNoise: Float = 0
        var controlIndex = 0
        var control = note.controls.first ?? ControlPoint(
            time: note.start, volume: 100.0 / 127, pan: 0,
            bendSemitones: 0, modulation: 0, chorus: 0,
            pressure: 0)
        for frame in first..<last {
            let local = frame - startFrame
            let time = note.start + Double(local) / Double(sampleRate)
            while controlIndex + 1 < note.controls.count,
                  note.controls[controlIndex + 1].time <= time {
                controlIndex += 1
                control = note.controls[controlIndex]
            }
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
            let amp = Float(0.20 * velocity * control.volume
                * (0.7 + 0.3 * control.pressure))
            let pan = max(-1, min(1, control.pan))
            let leftGain = Float(cos((pan + 1) * Double.pi / 4))
            let rightGain = Float(sin((pan + 1) * Double.pi / 4))
            let scaled = value * amp * 1.6
            buffer[frame * 2] += scaled * leftGain
            buffer[frame * 2 + 1] += scaled * rightGain
            let wetAmount = Float(
                min(1, max(0, control.reverb)))
            if wetAmount > 0 {
                wetBuffer[frame * 2] +=
                    scaled * leftGain * wetAmount
                wetBuffer[frame * 2 + 1] +=
                    scaled * rightGain * wetAmount
            }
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
        // MThd 헤더 길이를 읽고 그 뒤부터 트랙을 찾는다.
        // format 2(독립 패턴 동시 재생)는 거부하고, 트랙
        // 사이 비MTrk 청크는 건너뛴다(57·63회차).
        let headerLength = u32be(4)
        guard headerLength >= 6, 8 + headerLength <= bytes.count
        else { return nil }
        let format = u16be(8)
        let trackCount = u16be(10)
        let division = u16be(12)
        guard format == 0 || format == 1, trackCount > 0,
              trackCount <= 1024,
              format != 0 || trackCount == 1 else { return nil }
        // SMPTE division도 받는다(64회차). 상위 바이트는
        // 음수 fps, 하위 바이트는 프레임당 틱이다.
        let smpteSecondsPerTick: Double?
        if division & 0x8000 != 0 {
            let fpsCode = 256 - (division >> 8)
            let ticksPerFrame = division & 0xFF
            guard [24, 25, 29, 30].contains(fpsCode),
                  ticksPerFrame > 0 else { return nil }
            let fps = fpsCode == 29 ? 29.97 : Double(fpsCode)
            smpteSecondsPerTick = 1 / (fps * Double(ticksPerFrame))
        } else {
            guard division > 0 else { return nil }
            smpteSecondsPerTick = nil
        }

        struct Snapshot {
            var volume: Double
            var pan: Double
            var bendSemitones: Double
            var modulation: Double
            var chorus: Double
            var pressure: Double
            var reverb: Double
        }
        struct RawNote {
            var startTick: Int
            var endTick: Int
            var startOrder: Int
            var channel: Int
            var program: Int
            var pitch: Int
            var velocity: Int
            var initial: Snapshot
        }
        // format 1은 트랙을 파일 순서대로 끝까지 처리하면
        // 앞 트랙 끝 상태가 뒤 트랙 틱 0 초기 상태가 된다.
        // 전 트랙 이벤트를 모아 틱 시간순으로 재생한다
        // (67회차). 같은 틱은 파일 순서(order)를 지킨다.
        struct MidiEvent {
            var tick: Int
            var order: Int
            var status: UInt8
            var data1: Int
            var data2: Int
            var tempo: Int
        }
        var events: [MidiEvent] = []
        var maxTick = 0
        var pos = 8 + headerLength
        var tracksRead = 0
        while tracksRead < trackCount {
            guard pos + 8 <= bytes.count else { return nil }
            let chunkType = Array(bytes[pos..<(pos + 4)])
            let length = u32be(pos + 4)
            let chunkStart = pos + 8
            guard chunkStart + length <= bytes.count else {
                return nil
            }
            let end = chunkStart + length
            pos = end
            guard chunkType == Array("MTrk".utf8) else {
                continue
            }
            tracksRead += 1
            var cursor = chunkStart
            var tick = 0
            var status: UInt8 = 0
            var failed = false

            // VLQ는 최대 4바이트다. 긴 VLQ wrap을 막는다
            // (58회차).
            func readVLQ() -> Int {
                var value = 0
                for _ in 0..<4 {
                    guard cursor < end else {
                        failed = true
                        return 0
                    }
                    let byte = bytes[cursor]
                    cursor += 1
                    value = (value << 7) | Int(byte & 0x7F)
                    if byte & 0x80 == 0 { return value }
                }
                failed = true
                return 0
            }

            trackLoop: while cursor < end {
                tick += readVLQ()
                if failed { return nil }
                // 델타만 있고 이벤트가 없는 댕글링 트랙 끝은
                // 거부한다(69회차).
                guard cursor < end else { return nil }
                guard tick <= 100_000_000 else { return nil }
                if bytes[cursor] & 0x80 != 0 {
                    status = bytes[cursor]
                    cursor += 1
                } else if status == 0 {
                    return nil
                }
                if status == 0xFF {
                    guard cursor < end else { return nil }
                    let type = bytes[cursor]
                    cursor += 1
                    let size = readVLQ()
                    if failed || cursor + size > end { return nil }
                    if type == 0x2F {
                        // End of Track 뒤 이벤트는 읽지 않는다
                        // (70회차).
                        guard size == 0 else { return nil }
                        maxTick = max(maxTick, tick)
                        break trackLoop
                    }
                    if type == 0x51 {
                        // 템포 메타는 정확히 3바이트다(69회차).
                        guard size == 3 else { return nil }
                        let tempo = (Int(bytes[cursor]) << 16)
                            | (Int(bytes[cursor + 1]) << 8)
                            | Int(bytes[cursor + 2])
                        if tempo > 0 {
                            events.append(MidiEvent(
                                tick: tick, order: events.count,
                                status: 0xFF, data1: 0x51,
                                data2: 0, tempo: tempo))
                        }
                    }
                    cursor += size
                    // 메타 뒤 러닝 스테이터스는 취소된다.
                    status = 0
                } else if status == 0xF0 || status == 0xF7 {
                    let size = readVLQ()
                    if failed || cursor + size > end { return nil }
                    cursor += size
                    status = 0
                } else if status >= 0xF0 {
                    return nil
                } else {
                    let kind = status & 0xF0
                    let count = (kind == 0xC0 || kind == 0xD0) ? 1 : 2
                    guard cursor + count <= end else { return nil }
                    let data1 = Int(bytes[cursor])
                    let data2 = count > 1 ? Int(bytes[cursor + 1]) : 0
                    // 데이터 바이트는 0x80 미만이어야 한다.
                    guard data1 < 0x80, data2 < 0x80 else {
                        return nil
                    }
                    cursor += count
                    events.append(MidiEvent(
                        tick: tick, order: events.count,
                        status: status, data1: data1,
                        data2: data2, tempo: 0))
                }
                // 조작 .mid의 이벤트 폭증을 막는다(65회차).
                guard events.count <= 200_000 else { return nil }
                maxTick = max(maxTick, tick)
            }
        }
        // 선언 트랙 뒤 쓰레기 바이트는 수용하지 않는다
        // (69회차).
        guard pos == bytes.count else { return nil }
        events.sort {
            ($0.tick, $0.order) < ($1.tick, $1.order)
        }

        var rawNotes: [RawNote] = []
        var tempoEvents: [(tick: Int, tempo: Int)] = [(0, 500_000)]
        // 채널 상태는 트랙마다 초기화하지 않는다. format 1에서
        // 같은 채널이 여러 트랙에 나뉘어도 프로그램/CC/활성
        // 노트가 이어진다(62회차).
        var programs = [Int](repeating: 0, count: 16)
        var bankMSB = [Int](repeating: 0, count: 16)
        var bankLSB = [Int](repeating: 0, count: 16)
        var volumes = [Double](repeating: 100.0 / 127, count: 16)
        var expressions = [Double](repeating: 1, count: 16)
        var pans = [Double](repeating: 0, count: 16)
        var bendRaw = [Double](repeating: 0, count: 16)
        var bendRanges = [Double](repeating: 2, count: 16)
        var modulations = [Double](repeating: 0, count: 16)
        var choruses = [Double](repeating: 0, count: 16)
        var reverbs = [Double](repeating: 0, count: 16)
        var pressures = [Double](repeating: 0, count: 16)
        var sustain = [Bool](repeating: false, count: 16)
        var rpnMSB = [Int](repeating: 127, count: 16)
        var rpnLSB = [Int](repeating: 127, count: 16)
        // 0 없음, 1 RPN, 2 NRPN. NRPN 선택 뒤 데이터
        // 엔트리를 피치벤드 범위로 오적용하지 않는다
        // (75회차).
        var parameterSelection = [Int](repeating: 0, count: 16)
        var dataEntryMSB = [Int](repeating: 0, count: 16)
        // CC6 없이 CC38만 오면 벤드 범위를 0.xx로 덮지
        // 않는다(77회차).
        var dataEntryMSBSet = [Bool](repeating: false, count: 16)
        var active: [Int: [Int]] = [:]
        var sustained: Set<Int> = []
        var channelEvents: [[(tick: Int, order: Int,
                               snapshot: Snapshot)]] =
            Array(repeating: [], count: 16)
        var polyEvents: [Int: [(tick: Int, order: Int,
                                 pressure: Double)]] = [:]

        func snapshot(_ channel: Int) -> Snapshot {
            Snapshot(
                volume: volumes[channel] * expressions[channel],
                pan: pans[channel],
                bendSemitones: bendRaw[channel] * bendRanges[channel],
                modulation: modulations[channel],
                chorus: choruses[channel],
                pressure: pressures[channel],
                reverb: reverbs[channel])
        }
        func recordEvent(channel: Int, tick: Int, order: Int) {
            channelEvents[channel].append(
                (tick: tick, order: order,
                 snapshot: snapshot(channel)))
        }
        func endSustained(channel: Int, tick: Int) {
            for index in sustained
            where rawNotes[index].channel == channel {
                rawNotes[index].endTick = tick
            }
            sustained = sustained.filter {
                rawNotes[$0].channel != channel
            }
        }

        for event in events {
            let tick = event.tick
            if event.status == 0xFF {
                tempoEvents.append((tick, event.tempo))
                continue
            }
            let kind = event.status & 0xF0
            let channel = Int(event.status & 0x0F)
            let data1 = event.data1
            let data2 = event.data2
            switch kind {
            case 0x90 where data2 > 0:
                // 노트 상한(65회차). 원본 MIDI 폴백 곡은
                // 이보다 훨씬 적다.
                guard rawNotes.count < 50_000 else { return nil }
                let note = RawNote(
                    startTick: tick, endTick: tick,
                    startOrder: event.order,
                    channel: channel,
                    program: programs[channel],
                    pitch: data1, velocity: data2,
                    initial: snapshot(channel))
                rawNotes.append(note)
                active[(channel << 8) | data1, default: []]
                    .append(rawNotes.count - 1)
            case 0x80, 0x90:
                let key = (channel << 8) | data1
                if var indices = active[key], !indices.isEmpty {
                    let index = indices.removeFirst()
                    active[key] = indices
                    if sustain[channel] {
                        sustained.insert(index)
                    } else {
                        rawNotes[index].endTick = tick
                    }
                }
            case 0xA0:
                // 폴리 애프터터치(64회차).
                polyEvents[(channel << 8) | data1,
                           default: []].append(
                    (tick: tick, order: event.order,
                     pressure: Double(data2) / 127))
            case 0xD0:
                pressures[channel] = Double(data1) / 127
                recordEvent(channel: channel, tick: tick,
                            order: event.order)
            case 0xB0:
                switch data1 {
                case 0:
                    bankMSB[channel] = data2
                case 32:
                    bankLSB[channel] = data2
                case 1:
                    modulations[channel] =
                        Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 6:
                    dataEntryMSB[channel] = data2
                    dataEntryMSBSet[channel] = true
                    if parameterSelection[channel] == 1,
                       rpnMSB[channel] == 0,
                       rpnLSB[channel] == 0 {
                        bendRanges[channel] =
                            min(24, Double(data2))
                        recordEvent(
                            channel: channel, tick: tick,
                            order: event.order)
                    }
                case 38:
                    if dataEntryMSBSet[channel],
                       parameterSelection[channel] == 1,
                       rpnMSB[channel] == 0,
                       rpnLSB[channel] == 0 {
                        bendRanges[channel] = min(
                            24,
                            Double(dataEntryMSB[channel])
                                + Double(data2) / 100)
                        recordEvent(
                            channel: channel, tick: tick,
                            order: event.order)
                    }
                case 7:
                    volumes[channel] = Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 10:
                    pans[channel] = (Double(data2) - 64) / 64
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 11:
                    expressions[channel] =
                        Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 64:
                    sustain[channel] = data2 >= 64
                    if !sustain[channel] {
                        endSustained(channel: channel, tick: tick)
                    }
                case 91:
                    reverbs[channel] = Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 93:
                    choruses[channel] = Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 98, 99:
                    // NRPN 선택. RPN 데이터 엔트리와 섞지
                    // 않는다(75회차).
                    parameterSelection[channel] = 2
                    dataEntryMSBSet[channel] = false
                case 100:
                    rpnLSB[channel] = data2
                    parameterSelection[channel] = 1
                    dataEntryMSBSet[channel] = false
                case 101:
                    rpnMSB[channel] = data2
                    parameterSelection[channel] = 1
                    dataEntryMSBSet[channel] = false
                case 120, 123:
                    for (key, indices) in active
                    where key >> 8 == channel {
                        for index in indices {
                            rawNotes[index].endTick = tick
                        }
                    }
                    active = active.filter {
                        $0.key >> 8 != channel
                    }
                    endSustained(channel: channel, tick: tick)
                case 121:
                    // Reset All Controllers(62회차). 서스테인
                    // 중인 노트도 페달 해제처럼 끝낸다(66회차).
                    volumes[channel] = 100.0 / 127
                    expressions[channel] = 1
                    pans[channel] = 0
                    bendRaw[channel] = 0
                    modulations[channel] = 0
                    choruses[channel] = 0
                    reverbs[channel] = 0
                    pressures[channel] = 0
                    sustain[channel] = false
                    // RPN/NRPN 선택·벤드 범위도 초기화한다
                    // (76회차). 리셋 뒤 CC6가 옛 선택으로
                    // 벤드 범위를 바꾸지 않게.
                    parameterSelection[channel] = 0
                    rpnMSB[channel] = 127
                    rpnLSB[channel] = 127
                    bendRanges[channel] = 2
                    dataEntryMSB[channel] = 0
                    dataEntryMSBSet[channel] = false
                    endSustained(channel: channel, tick: tick)
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                default:
                    break
                }
            case 0xC0:
                // 뱅크 셀렉트(CC0/32)는 상태로 보관한다.
                _ = bankMSB[channel] + bankLSB[channel]
                programs[channel] = data1
            case 0xE0:
                let value = (data2 << 7) | data1
                bendRaw[channel] =
                    Double(value - 8192) / 8192
                recordEvent(channel: channel, tick: tick,
                            order: event.order)
            default:
                break
            }
        }
        // 모든 트랙이 끝난 뒤에야 아직 켜진 노트를 닫는다.
        for indices in active.values {
            for index in indices
            where rawNotes[index].endTick
                <= rawNotes[index].startTick {
                rawNotes[index].endTick = max(
                    maxTick, rawNotes[index].startTick + 1)
            }
        }
        for index in sustained
        where rawNotes[index].endTick <= rawNotes[index].startTick {
            rawNotes[index].endTick = max(
                maxTick, rawNotes[index].startTick + 1)
        }

        // 틱 -> 초 변환. SMPTE면 템포와 무관하다.
        let secondsAt: (Int) -> Double
        if let smpteSecondsPerTick {
            secondsAt = { Double($0) * smpteSecondsPerTick }
        } else {
            let tempos = tempoEvents.sorted { $0.tick < $1.tick }
            var segments: [(tick: Int, seconds: Double, tempo: Int)] = []
            var seconds = 0.0
            var lastTick = 0
            var currentTempo = 500_000
            for event in tempos {
                if event.tick > lastTick {
                    seconds += Double(event.tick - lastTick)
                        / Double(division)
                        * Double(currentTempo) / 1_000_000
                    lastTick = event.tick
                }
                currentTempo = event.tempo
                segments.append((event.tick, seconds, currentTempo))
            }
            secondsAt = { tick in
                // 이진 탐색으로 구간을 찾는다(65회차).
                var low = 0
                var high = segments.count - 1
                while low < high {
                    let mid = (low + high + 1) / 2
                    if segments[mid].tick <= tick {
                        low = mid
                    } else {
                        high = mid - 1
                    }
                }
                let segment = segments[low]
                return segment.seconds
                    + Double(tick - segment.tick)
                    / Double(division)
                    * Double(segment.tempo) / 1_000_000
            }
        }

        return rawNotes.map { raw in
            let start = secondsAt(raw.startTick)
            var end = secondsAt(raw.endTick)
            if end <= start { end = start + 0.05 }
            var points: [ControlPoint] = [ControlPoint(
                time: start, volume: raw.initial.volume,
                pan: raw.initial.pan,
                bendSemitones: raw.initial.bendSemitones,
                modulation: raw.initial.modulation,
                chorus: raw.initial.chorus,
                pressure: raw.initial.pressure,
                reverb: raw.initial.reverb)]
            // 노트마다 채널 이벤트 전수를 훑지 않고 이진
            // 탐색으로 구간만 본다(65회차). 노트 시작과
            // 같은 틱에 노트온 뒤 온 제어 변경도 반영한다
            // (67회차).
            let channelList = channelEvents[raw.channel]
            var low = 0
            var high = channelList.count
            while low < high {
                let mid = (low + high) / 2
                if channelList[mid].tick < raw.startTick {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            var channelIndex = low
            // 노트온보다 먼저 온 같은 틱 이벤트는 초기
            // 상태에 이미 들어 있다.
            while channelIndex < channelList.count,
                  channelList[channelIndex].tick
                    == raw.startTick,
                  channelList[channelIndex].order
                    <= raw.startOrder {
                channelIndex += 1
            }
            let poly = polyEvents[(raw.channel << 8) | raw.pitch]
                ?? []
            var polyLow = 0
            var polyHigh = poly.count
            while polyLow < polyHigh {
                let mid = (polyLow + polyHigh) / 2
                if poly[mid].tick < raw.startTick {
                    polyLow = mid + 1
                } else {
                    polyHigh = mid
                }
            }
            var polyIndex = polyLow
            while polyIndex < poly.count,
                  poly[polyIndex].tick == raw.startTick,
                  poly[polyIndex].order <= raw.startOrder {
                polyIndex += 1
            }
            // 폴리 애프터터치는 그 시점 채널 상태에 압력만
            // 얹는다. 미래 채널 상태를 복사하지 않는다
            // (65회차).
            var current = raw.initial
            func appendChannelPoint(
                _ event: (tick: Int, order: Int,
                          snapshot: Snapshot)
            ) {
                current = event.snapshot
                points.append(ControlPoint(
                    time: secondsAt(event.tick),
                    volume: event.snapshot.volume,
                    pan: event.snapshot.pan,
                    bendSemitones: event.snapshot.bendSemitones,
                    modulation: event.snapshot.modulation,
                    chorus: event.snapshot.chorus,
                    pressure: event.snapshot.pressure,
                    reverb: event.snapshot.reverb))
            }
            while channelIndex < channelList.count
                    || polyIndex < poly.count {
                let channelEvent = channelIndex < channelList.count
                    ? channelList[channelIndex] : nil
                let polyEvent = polyIndex < poly.count
                    ? poly[polyIndex] : nil
                let channelInRange = channelEvent.map {
                    $0.tick <= raw.endTick
                        && $0.order > raw.startOrder
                } ?? false
                let polyInRange = polyEvent.map {
                    $0.tick <= raw.endTick
                        && $0.order > raw.startOrder
                } ?? false
                if !channelInRange && !polyInRange { break }
                if polyInRange,
                   !channelInRange
                    || (polyEvent!.tick, polyEvent!.order)
                        < (channelEvent!.tick,
                           channelEvent!.order) {
                    points.append(ControlPoint(
                        time: secondsAt(polyEvent!.tick),
                        volume: current.volume,
                        pan: current.pan,
                        bendSemitones: current.bendSemitones,
                        modulation: current.modulation,
                        chorus: current.chorus,
                        pressure: polyEvent!.pressure,
                        reverb: current.reverb))
                    polyIndex += 1
                } else if channelInRange {
                    appendChannelPoint(channelEvent!)
                    channelIndex += 1
                } else {
                    break
                }
            }
            // 노트온 전 폴리 애프터터치가 초기 압력에
            // 들어간다(81회차).
            var initialPoly: Double?
            if polyLow > 0 {
                initialPoly = poly[polyLow - 1].pressure
            }
            var sameTick = polyLow
            while sameTick < poly.count,
                  poly[sameTick].tick == raw.startTick,
                  poly[sameTick].order < raw.startOrder {
                initialPoly = poly[sameTick].pressure
                sameTick += 1
            }
            if let initialPoly {
                points[0].pressure = initialPoly
            }
            points.sort { $0.time < $1.time }
            return Note(
                start: start, end: end, channel: raw.channel,
                program: raw.program, pitch: raw.pitch,
                velocity: raw.velocity, controls: points)
        }
    }
}
