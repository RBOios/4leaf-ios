import Foundation
import AVFoundation

// 사운드/BGM 재생. 자원은 dice.pak 안에서 읽는다.
//
// 효과음: SND 계열 WAV. 대부분 PCM이지만 일부(0000/0001/0059/1841/
// 1878/2126/2128)는 MS ADPCM이라 앱에서 PCM으로 변환해 재생한다.
// 파일명이 숫자뿐이라 이벤트 매핑은 길이/채널/파형으로 추정한 것이다.
// 근거는 RULES.md 사운드 절 참고.
//
// BGM: 원본 Dice/MIDI 7곡(00~06)에 사용자 커스텀
// 2곡(07 타이틀/메뉴, 08 보드 후보)을 더했다. 현재
// dice.pak에는 MP3 9개만 들어 있어 MP3를 먼저 재생하고,
// .mid가 있는 구 pak에서만 MIDI 파싱 간이 신스
// 렌더링으로 폴백한다(50회차).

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
                // 240-1: 헤드폰 분리 래치는 BGM을 껐다
                // 켜도 풀지 않는다. 새 장치가 붙을 때만
                // 풀리고, 그때 켜져 있으면 이어 재생한다.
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
            // 범위 밖·NaN 대입도 정제값만 저장한다
            // (127회차 15번).
            let clean = Self.sanitizedVolume(musicVolume)
            if clean != musicVolume { musicVolume = clean }
            UserDefaults.standard.set(clean, forKey: "musicVolume")
            // 페이드 중 슬라이더 조작이 페이드를 덮지
            // 않게 한다(194-10). 페이드아웃(목표 0)은
            // 그대로 두고, 페이드인은 새 목표로 잇는다.
            if let endsAt = bgmFadeEndsAt, endsAt > Date(),
               let player = bgmPlayer {
                if let target = bgmFadeTarget, target > 0 {
                    let newTarget = Self.bgmVolume(
                        musicVolume, entry: playingBGMEntry)
                    bgmFadeTarget = newTarget
                    player.setVolume(
                        newTarget,
                        fadeDuration: endsAt.timeIntervalSinceNow)
                }
            } else {
                bgmPlayer?.volume = Self.bgmVolume(
                    musicVolume, entry: playingBGMEntry)
            }
        }
    }
    @Published var soundVolume: Double {
        didSet {
            let clean = Self.sanitizedVolume(soundVolume)
            if clean != soundVolume { soundVolume = clean }
            UserDefaults.standard.set(clean, forKey: "soundVolume")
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

    // 곡별 게인(186-9). 수정본 전투곡 04번만 mean
    // -18.7dB로 다른 곡(-15.3~-17.8dB)보다 약 3.3dB
    // 낮아 1.46배(+3.3dB, 피크 -4.3->-1.0dB)로 맞춘다.
    private static func bgmVolume(
        _ value: Double, entry: String?
    ) -> Float {
        guard entry == "MIDI/04.mid" else {
            return bgmVolume(value)
        }
        // 전투곡 게인 1.46배를 그대로 곱하면 볼륨
        // 8~10이 전부 1.0으로 포화된다(189-12).
        // 기본값 5에서 0.657(기존과 동일)을 유지하고
        // 10에서 1.0에 닿는 꺾은선으로 단계마다
        // 음량이 달라지게 한다.
        let ratio = sanitizedVolume(value) / 10
        return Float(ratio <= 0.5
            ? ratio * 1.314
            : 0.657 + (ratio - 0.5) * 0.686)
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
    private var bgmFadeTask: Task<Void, Never>?
    private var bgmFadeTarget: Float?
    private var bgmFadeEndsAt: Date?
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
    // 오디오 중단 상태(86·89·92회차).
    private var isInterrupted = false
    private var bgmWasPlayingBeforeInterruption = false
    // 중단 중 요청된 BGM은 종료 때 시작한다(104·105회차).
    private var pendingBGMEntry: String?
    // 헤드폰 분리 래치(183-14, 240-1). BGM 재생 중이
    // 아니던 순간에 분리해도 켜지며, 새 출력 장치가
    // 붙기 전에는 효과음·BGM 모두 스피커로 다시
    // 시작하지 않는다.
    private var routePausedAudio = false
    // 242-4: 캐시 합계 예산 검사를 ArchiveStore에
    // 알린다. 효과음·BGM 캐시가 늘어난 뒤 호출된다.
    var onCacheGrowth: (@MainActor () -> Void)?
    // 242-4: 합계 예산 회계용 오디오 캐시 바이트.
    var cacheBytes: Int {
        effectDataCacheBytes
            + bgmDataCache.values.reduce(0) { $0 + $1.count }
    }

    // 242-4: 메모리 경고 때 오디오 캐시를 비운다.
    // 재생 중 플레이어는 자기 데이터를 들고 있어
    // BGM·효과음 재생은 끊기지 않고, 다음 재생 때
    // pak에서 다시 읽는다. 실패 래치와 MP3 여부
    // 표시는 작고 동작에 필요해 남긴다.
    func clearCachesForMemoryWarning() {
        effectDataCache = [:]
        effectDataCacheOrder = []
        effectDataCacheBytes = 0
        effectDurations = [:]
        effectDurationOrder = []
        bgmDataCache = [:]
        bgmCacheOrder = []
    }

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
        // 미디어 서비스 리셋 뒤에는 플레이어 참조를 버리고
        // 세션을 다시 잡아 현재 BGM을 복구한다(109회차).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMediaServicesReset(_:)),
            name: AVAudioSession
                .mediaServicesWereResetNotification,
            object: nil)
        // 출력 경로 변경(183-14): 헤드폰이 빠지면
        // 스피커로 이어 재생하지 않고 멈춘다.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: nil)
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
        // pak 교체 뒤에는 이전 pak에서 고른 보드곡을
        // 버리고 새 pak 후보에서 다시 고른다(234회차).
        // 옛 선택이 새 pak에 없으면 폴백 없이 무음이
        // 되던 잔여다.
        boardBGMEntry = nil
        stopBGM()
        currentBGM = nil
    }

    // 무음 스위치에서도 소리가 나도록 .playback 카테고리를 쓴다.
    // 설정 실패를 호출 쪽에 알려 재생을 시도하지 않는다
    // (93회차).
    @discardableResult
    private func configureSession() -> Bool {
        guard !sessionConfigured else { return true }
        let session = AVAudioSession.sharedInstance()
        do {
            // 효과음만으로 다른 앱 음악을 끊지 않는다
            // (130회차 16번).
            try session.setCategory(
                .playback, mode: .default,
                options: [.mixWithOthers])
            try session.setActive(true)
            sessionConfigured = true
            return true
        } catch {
            // 실패하면 래치하지 않고 다음 재생에서 다시 시도한다.
            sessionConfigured = false
            return false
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
        // 재생에 성공했을 때만 쿨다운을 소비한다(106회차).
        if playEntry("SND/2125.snd", volume: 1.0) {
            lastBattleDiceAt = now
        }
    }

    // 건너뛰기/끄기: 예약 큐와 재생 중 효과음을 모두 멈춘다.
    func stopAllEffects() {
        queuedCueGeneration += 1
        for player in effectPlayers { player.stop() }
        effectPlayers = []
        effectBaseVolumes = [:]
    }

    // 효과음 데이터 LRU 캐시(개수 128·바이트 64MB 상한,
    // 전체 비움 없음). 현재 SND 98개 합계 약 4.82MB라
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
              let converted = WavConverter.playableWav(from: raw)
        else {
            markFailedEffect(entry)
            return nil
        }
        // 유독 작은 고정·커스텀 효과음 게인(187-9,
        // 188-13, 190-12, 191-14, 197-9, 198-9·10).
        // 카드 3001은 mean -34.4dB라 3배, 살라딘2(C)
        // 칼 313·314는 2배, 분기 2171(mean -26.8dB)은
        // 1.8배, 타일 0059(mean -23.2dB)는 1.6배,
        // 공격 2185(RMS -29.93dBFS)는 2.5배, 2197은
        // 1.5배, 이펙트 첫 소리 2182는 1.4배로 맞춘다.
        // 플레이어 볼륨 상한 1로는 못 올리는 몫이라
        // PCM 샘플 자체를 키운다(클램프 포함).
        let gains: [String: Float] = [
            "3001.snd": 3.0, "313.snd": 2.0,
            "314.snd": 2.0, "2171.snd": 1.8,
            "0059.snd": 1.6, "2185.snd": 2.5,
            "2197.snd": 1.5, "2182.snd": 1.4,
        ]
        let base = entry.split(separator: "/").last
            .map(String.init) ?? entry
        let gain = gains[base] ?? 1.0
        var wav = gain == 1
            ? converted
            : WavConverter.amplified(converted, gain: gain)
        // 머리·꼬리 무음 트림(197-15, 199-11,
        // 200-13). 칼 넣기 314는 뽑기보다 36ms 늦게,
        // 마장기 2163은 31.7ms 늦게 들리고 GOAL
        // 2157은 꼬리 무음 352ms가 길다.
        let trims: [String: (head: Double, tail: Double)] = [
            "314.snd": (0.036, 0),
            "2163.snd": (0.032, 0),
            "2157.snd": (0, 0.352),
        ]
        if let trim = trims[base] {
            wav = WavConverter.trimmedSilence(
                wav, headSeconds: trim.head,
                tailSeconds: trim.tail)
        }
        // 32MB 넘는 단일 효과음도 캐시해 재생마다
        // 재해제하지 않는다(130회차 11번).
        if wav.count <= 64 * 1024 * 1024 {
            effectDataCache[entry] = wav
            effectDataCacheOrder.append(entry)
            effectDataCacheBytes += wav.count
            while (effectDataCache.count > 128
                   || effectDataCacheBytes > 64 * 1024 * 1024),
                  effectDataCacheOrder.count > 1 {
                let victim = effectDataCacheOrder.removeFirst()
                if let removed = effectDataCache.removeValue(
                    forKey: victim) {
                    effectDataCacheBytes -= removed.count
                }
                effectDurations.removeValue(forKey: victim)
                effectDurationOrder.removeAll { $0 == victim }
            }
            onCacheGrowth?()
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
        // 중단 중에는 멈춘 플레이어를 정리하거나 새 재생을
        // 시작하지 않는다(89회차).
        guard soundEnabled, !isInterrupted,
              !routePausedAudio,
              !failedEffectEntries.contains(entry),
              let data = effectData(entry) else { return false }
        guard configureSession() else { return false }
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
        // 소리 없는 행동(빈 큐·전부 무음 큐)은 이전
        // 행동의 예약 효과음을 취소하지 않는다(182-11).
        guard cues.contains(where: {
            Self.effectEntry(for: $0) != nil
        }) else { return }
        // 새 큐가 옛 예약 큐를 취소해 두 큐가 섞이지
        // 않게 한다(127회차 9번).
        queuedCueGeneration += 1
        // 효과음이 꺼져 있으면 큐 간격 계산으로 소리를
        // 디코딩하지 않는다(48회차).
        // 중단 중에는 큐를 예약하지 않는다. 종료 뒤 stale
        // 큐가 재생되지 않게 한다(107회차).
        guard soundEnabled, !isInterrupted,
              !routePausedAudio else { return }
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
                // 긴 효과음 뒤 간격을 0.5초로 자르면
                // 다음 소리와 크게 겹친다(195-15).
                // 길이의 60%를 최대 1.5초까지 둔다.
                delay += max(
                    min(0.5, max(0.12, duration)),
                    min(1.5, duration * 0.6))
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
        // dice-roll.mp4와 원본 SND 92개 파형 상관 대조에서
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
        case .blessing, .goal: return 0.55
        // 어빌리티·패배는 축복보다 3.5dB 작아
        // 0.55에서 0.82로 올린다(192-14).
        case .ability, .lose: return 0.82
        case .battle, .join, .warp: return 0.8
        case .dice: return 1.0
        default: return 0.9
        }
    }

    // MARK: BGM

    private func archiveHasBGM(_ entry: String) -> Bool {
        guard let archive else { return false }
        let mp3Entry = entry.replacingOccurrences(
            of: ".mid", with: ".mp3")
        return archive.contains(mp3Entry)
            || archive.contains(entry)
    }

    // 곡이 없는 pak에서는 원본 03번으로 폴백해 이전
    // 화면 곡이 계속 흐르지 않게 한다(235회차).
    // 폴백 곡까지 없으면 이전 곡을 멈춰 무음으로
    // 두고, 실패 래치에 넣지 않아 pak 교체 뒤 다시
    // 시도할 수 있게 한다. 아카이브가 아직 없으면
    // 원래 곡을 현재 곡으로 기억해 둔다.
    private func playBGMWithFallback(
        entry: String, fallback: String
    ) {
        guard archive != nil else {
            playBGM(entry: entry)
            return
        }
        if archiveHasBGM(entry) {
            playBGM(entry: entry)
        } else if archiveHasBGM(fallback) {
            playBGM(entry: fallback)
        } else {
            stopBGM()
            currentBGM = nil
        }
    }

    // 커스텀 곡이 없는 구 pak에서는 원본 03번으로
    // 폴백해 무음이 되지 않게 한다.
    private func playCustomBGM(
        entry: String, fallback: String
    ) {
        playBGMWithFallback(entry: entry, fallback: fallback)
    }

    // 앱 실행·타이틀/메뉴는 사용자 커스텀 07번이다.
    func playMenuBGM() {
        playCustomBGM(
            entry: "MIDI/07.mid", fallback: "MIDI/03.mid")
    }

    // 맵 선택 뒤 셋업·체스맨 선택 화면은 원본 00번이다
    // (2026-12-27 사용자 배정).
    func playSetupBGM() {
        playBGMWithFallback(
            entry: "MIDI/00.mid", fallback: "MIDI/03.mid")
    }

    // 보드곡 배정(2026-12-27 사용자 배정, 원본 Dice.dll
    // 규칙과 다름): 커스텀 08번(0046)과 원본 01·02·03번
    // 네 곡 중 게임 시작할 때 랜덤으로 하나를 골라
    // 골인해 게임이 끝날 때까지 유지한다. 전투가 끝나도
    // 같은 곡으로 돌아오고 다시 고르지 않는다.
    // 전투 04·승리 05·패배 06은 그대로다.
    private var boardBGMEntry: String?

    private func playBoardEntry(_ entry: String) {
        // 커스텀 08번 없는 구 pak은 물론, 고른 곡이
        // 없는 pak에서도 원본 03번으로 폴백한다.
        playBGMWithFallback(
            entry: entry, fallback: "MIDI/03.mid")
    }

    private func chooseBoardBGM() -> String {
        var candidates = [
            "MIDI/08.mid", "MIDI/01.mid",
            "MIDI/02.mid", "MIDI/03.mid",
        ]
        if let archive {
            // pak에 없는 곡은 후보에서 빼서 폴백 곡이
            // 두 배 확률로 뽑히지 않게 한다.
            candidates = candidates.filter { entry in
                archive.contains(entry)
                    || archive.contains(entry
                        .replacingOccurrences(
                            of: ".mid", with: ".mp3"))
            }
        }
        return candidates.randomElement() ?? "MIDI/03.mid"
    }

    // 238-1: 이어하기 스냅샷에 남길 현재 보드곡 선택값.
    var currentBoardBGMEntry: String? { boardBGMEntry }

    // 238-1: 스냅샷에 저장된 보드곡을 복원한다. 후보
    // 네 곡 밖의 값은 버려 다음 재생 때 새로 고른다.
    // 재생 자체는 호출 쪽(playBoardBGM 등)이 한다.
    func restoreBoardBGMEntry(_ entry: String?) {
        let candidates = [
            "MIDI/08.mid", "MIDI/01.mid",
            "MIDI/02.mid", "MIDI/03.mid",
        ]
        boardBGMEntry = entry.flatMap {
            candidates.contains($0) ? $0 : nil
        }
    }

    // 새 게임 시작: 보드곡을 새로 랜덤으로 고른다.
    func playBoardBGMForNewGame() {
        boardBGMEntry = chooseBoardBGM()
        playBoardEntry(boardBGMEntry ?? "MIDI/03.mid")
    }

    // 이어하기·방 대전·보드 재진입: 고른 곡이 있으면
    // 그대로 유지하고, 없을 때만 새로 고른다.
    func playBoardBGM() {
        if boardBGMEntry == nil {
            boardBGMEntry = chooseBoardBGM()
        }
        playBoardEntry(boardBGMEntry ?? "MIDI/03.mid")
    }

    // 전투 이탈 뒤에는 시작 때 고른 같은 보드곡으로
    // 돌아온다(다시 랜덤으로 고르지 않는다).
    func playBoardBGMAfterBattle() {
        playBoardBGM()
    }

    // 전투 중 BGM은 04번이다(사용자 확인). 같은 번호 MP3가
    // pak에 있으면 그쪽이 재생되고, 없으면 MIDI 신스로 간다.
    // 04번 MP3는 처음부터 재생하다 끝에 가면 1.608초 지점부터
    // 다시 재생해 그 구간을 반복한다(사용자 확인). 원본 파일
    // 대조: 04.mp3는 78.402초이고 1.608초에 큰 온셋이 시작되며
    // 이후 25.6초 프레이즈가 반복되는 구조라 반복 시작점으로
    // 맞는다. 전투가 끝나면 시작 때 고른 보드곡으로 돌아가고, 다시 진입하면
    // 04번을 처음부터 틀어 같은 방식으로 반복한다.
    private static let battleBGMLoopStart: TimeInterval = 1.608

    func playBattleBGM() {
        playBGMWithFallback(
            entry: "MIDI/04.mid", fallback: "MIDI/03.mid")
    }

    // 결과 창: 승리 05번, 패배 06번(D1 Lose Groove).
    func playWinBGM() {
        playBGMWithFallback(
            entry: "MIDI/05.mid", fallback: "MIDI/03.mid")
    }

    func playLoseBGM() {
        // D1 Lose Groove
        playBGMWithFallback(
            entry: "MIDI/06.mid", fallback: "MIDI/03.mid")
    }

    private func cacheBGM(data: Data, entry: String, isMP3: Bool) {
        if isMP3 {
            bgmMP3Entries.insert(entry)
        } else {
            bgmMP3Entries.remove(entry)
        }
        // 단일 곡이 상한을 넘으면 캐시에 넣지 않는다.
        // 재생은 호출 쪽 데이터로 그대로 된다(73회차).
        // 현재 MP3 9곡 최대 1,883,368바이트라 무영향이다.
        guard data.count <= 64 * 1024 * 1024 else {
            bgmDataCache[entry] = nil
            bgmCacheOrder.removeAll { $0 == entry }
            return
        }
        // 재생 중 곡과 새 곡만으로 상한을 넘으면 기존
        // 캐시를 비우지 않고 새 곡을 넣지 않는다
        // (139회차 14번). 재생 자체는 호출 쪽 데이터로 된다.
        if entry != playingBGMEntry,
           let playing = playingBGMEntry,
           let playingData = bgmDataCache[playing],
           playingData.count + data.count
               > 64 * 1024 * 1024 {
            return
        }
        bgmDataCache[entry] = data
        bgmCacheOrder.removeAll { $0 == entry }
        bgmCacheOrder.append(entry)
        // 개수·바이트 상한. 현재 pak BGM은 00~08번
        // 9곡이라 개수 상한도 9곡으로 맞춰 전 곡을
        // 캐시에 둔다(234회차). 재생 중 곡은 지우지
        // 않되, 합이 상한을 넘으면 지금 곡을 뺀다.
        while bgmCacheOrder.count > 9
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
        onCacheGrowth?()
    }

    func playBGM(entry: String) {
        currentBGM = entry
        guard bgmEnabled, let archive else { return }
        // 헤드폰 분리로 멈춘 뒤에는 새 장치가 붙기
        // 전까지 스피커로 시작하지 않는다(183-14).
        if routePausedAudio { return }
        if bgmPlayer?.isPlaying == true, playingBGMEntry == entry { return }
        // 중단 중 요청은 pending으로 기록해 종료 때
        // 시작한다(89·104회차).
        if isInterrupted {
            pendingBGMEntry = entry
            return
        }
        if failedBGMEntries.contains(entry) {
            currentBGM = playingBGMEntry
            return
        }
        guard configureSession() else { return }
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
        var mp3Existed = false
        if let mp3 = try? archive.entryData(mp3Entry) {
            mp3Existed = true
            cacheBGM(data: mp3, entry: entry, isMP3: true)
            if startBGM(data: mp3, entry: entry) { return }
            // MP3가 재생 불가면 MIDI 신스로 폴백한다.
            bgmDataCache[entry] = nil
            bgmCacheOrder.removeAll { $0 == entry }
            bgmMP3Entries.remove(entry)
        }
        guard let midi = try? archive.entryData(entry) else {
            // MP3가 있었지만 시작에 실패한 경우는 일시적일
            // 수 있어 영구 차단하지 않는다(134회차 9번).
            // 현재 pak은 MP3만 있고 .mid가 없어 이 경로다.
            if !mp3Existed {
                failedBGMEntries.insert(entry)
            }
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
            // 240-1: 렌더링 중 헤드폰이 빠졌으면 캐시만
            // 하고, 새 장치가 붙을 때 currentBGM으로
            // 이어 재생한다.
            if self.routePausedAudio { return }
            // 렌더링 완료가 중단 중이면 캐시만 하고 종료
            // 때 재생한다(105회차).
            if self.isInterrupted {
                self.pendingBGMEntry = entry
                return
            }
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
            // 00번은 큰 음량에서 끝나 조용한 도입부로
            // 급격히 반복돼(187-10) 끝 페이드아웃 뒤
            // 처음부터 페이드인으로 잇는다.
            "MIDI/00.mid": 0,
            // 01·05도 끝 페이드아웃 뒤 처음부터
            // 페이드인으로 잇는다(193-14, 194-15).
            "MIDI/01.mid": 0,
            "MIDI/05.mid": 0,
            // 커스텀 07번은 머리 무음 약 0.64초를
            // 건너뛰고, 08번은 처음부터 페이드인으로
            // 반복을 잇는다.
            "MIDI/07.mid": 0.64,
            "MIDI/08.mid": 0,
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
        player.volume = Self.bgmVolume(
            musicVolume, entry: entry)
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
        scheduleBGMLoopTrim(player: player, entry: entry)
        scheduleBGMFadeOut(player: player, entry: entry)
        return true
    }

    // 끝 무음 구간 앞에서 처음으로 되돌려 반복한다.
    // 패배곡 06은 65.83초부터 끝까지 무음이다. 보드곡
    // 02는 156.0초에 마지막 타격이 다시 나와
    // 156.9초까지 감쇠하므로, 옛 트림 155.887초가
    // 그 타격을 잘라내던 것을 156.95초로 늦춘다
    // (186-14, 196-9).
    private func scheduleBGMLoopTrim(
        player: AVAudioPlayer, entry: String
    ) {
        let trimPoints: [String: TimeInterval] = [
            "MIDI/06.mid": 65.83,
            "MIDI/02.mid": 156.95,
        ]
        guard let trim = trimPoints[entry] else { return }
        // 실제로 재생 중일 때만 반복을 예약한다(104회차).
        guard bgmMP3Entries.contains(entry),
              player.isPlaying,
              player.duration > trim else { return }
        let playerID = ObjectIdentifier(player)
        let remaining = max(0.1, trim - player.currentTime)
        bgmLoopTask = Task { [weak self] in
            try? await Task.sleep(
                nanoseconds: UInt64(remaining * 1_000_000_000))
            guard let self, !Task.isCancelled,
                  self.bgmEnabled, !self.isInterrupted,
                  let current = self.bgmPlayer,
                  current.isPlaying,
                  ObjectIdentifier(current) == playerID,
                  self.playingBGMEntry == entry else { return }
            // 중단으로 실제 위치가 무음 구간에 못 닿았으면
            // 처음으로 점프하지 않고 남은 시간만큼 다시 예약.
            if current.currentTime < trim {
                self.scheduleBGMLoopTrim(
                    player: current, entry: entry)
                return
            }
            current.currentTime = 0
            // 패배곡 06은 트림 경계 음량 점프가 커서
            // 페이드아웃 뒤 페이드인으로 잇는다
            // (195-12). 02는 마지막 타격 감쇠를
            // 그대로 둔다.
            if entry == "MIDI/06.mid" {
                current.volume = 0
            }
            // 재시작 실패 시 제한적으로 다시 시도한다
            // (105회차).
            var started = false
            for _ in 0..<3 where !started {
                started = current.prepareToPlay()
                    && current.play()
            }
            if started {
                if entry == "MIDI/06.mid" {
                    let target = Self.bgmVolume(
                        self.musicVolume, entry: entry)
                    self.bgmFadeTarget = target
                    self.bgmFadeEndsAt =
                        Date().addingTimeInterval(0.8)
                    current.setVolume(
                        target, fadeDuration: 0.8)
                    self.scheduleBGMFadeOut(
                        player: current, entry: entry)
                }
                self.scheduleBGMLoopTrim(
                    player: current, entry: entry)
            }
        }
    }

    // 반복 경계 페이드아웃 예약(187-10, 193-14,
    // 194-9·15, 195-12, 196-10). 00·01·03·04·05는
    // 곡 끝, 패배곡 06은 트림 지점 65.83초 앞에서
    // 0.8초 페이드로 줄이고 재시작 쪽이 페이드인한다.
    // 커스텀 07·08번도 같은 방식으로 잇는다.
    // 02는 마지막 타격 감쇠가 자연스러워 제외한다.
    private func scheduleBGMFadeOut(
        player: AVAudioPlayer, entry: String
    ) {
        let end: TimeInterval
        switch entry {
        case "MIDI/00.mid", "MIDI/01.mid", "MIDI/03.mid",
             "MIDI/04.mid", "MIDI/05.mid", "MIDI/07.mid",
             "MIDI/08.mid":
            end = player.duration
        case "MIDI/06.mid":
            end = 65.83
        default:
            return
        }
        guard bgmMP3Entries.contains(entry),
              player.isPlaying, end > 2
        else { return }
        let fadeStart = end - 0.8
        // 경계 0.8초 안에서 이어재생하면 예약 없이
        // 남은 시간만큼 바로 페이드아웃해 경계에서
        // 볼륨이 갑자기 떨어지지 않게 한다(236회차).
        // 트림 지점을 이미 지난 패배곡은 트림 예약이
        // 0.1초 뒤 처음으로 돌리므로 그만큼만 줄인다.
        if player.currentTime >= fadeStart {
            let remainingToEnd = end - player.currentTime
            let fadeDuration = remainingToEnd > 0
                ? remainingToEnd : 0.1
            bgmFadeTask?.cancel()
            bgmFadeTask = nil
            bgmFadeTarget = 0
            bgmFadeEndsAt =
                Date().addingTimeInterval(fadeDuration)
            player.setVolume(0, fadeDuration: fadeDuration)
            return
        }
        let playerID = ObjectIdentifier(player)
        let remaining = max(0.1, fadeStart - player.currentTime)
        bgmFadeTask?.cancel()
        bgmFadeTask = Task { [weak self] in
            try? await Task.sleep(
                nanoseconds: UInt64(remaining * 1_000_000_000))
            guard let self, !Task.isCancelled,
                  self.bgmEnabled, !self.isInterrupted,
                  let current = self.bgmPlayer,
                  current.isPlaying,
                  ObjectIdentifier(current) == playerID,
                  self.playingBGMEntry == entry else { return }
            if current.currentTime < fadeStart - 0.05 {
                self.scheduleBGMFadeOut(
                    player: current, entry: entry)
                return
            }
            // 예약이 늦게 깨면 남은 시간만큼만 줄여
            // 경계에서 볼륨이 남지 않게 한다(236회차).
            let remainingToEnd = end - current.currentTime
            let fadeDuration = remainingToEnd > 0
                ? min(0.8, remainingToEnd) : 0.1
            self.bgmFadeTarget = 0
            self.bgmFadeEndsAt =
                Date().addingTimeInterval(fadeDuration)
            current.setVolume(0, fadeDuration: fadeDuration)
        }
    }

    // 반복 시작점이 있는 곡(전투 BGM 04번 MP3)이 끝까지
    // 재생되면 시작점으로 되감아 다시 재생한다. 그 사이 전투가
    // 끝나 보드 곡으로 바뀌었거나 BGM을 껐으면 아무것도 하지
    // 않는다(플레이어 동일성/항목/토글 확인).
    private func restartBGMFromLoopStart(
        playerID: ObjectIdentifier, attempt: Int = 0
    ) {
        // 종료 콜백과 중단이 겹치면 중단 종료 때
        // 이어 재생하도록 예약한다(133회차 14번).
        if isInterrupted, bgmEnabled,
           let entry = playingBGMEntry {
            pendingBGMEntry = entry
            return
        }
        guard bgmEnabled, !isInterrupted,
              !routePausedAudio,
              let player = bgmPlayer,
              ObjectIdentifier(player) == playerID,
              playingBGMEntry != nil,
              let loopStart = bgmLoopStart,
              player.duration > loopStart else { return }
        player.currentTime = loopStart
        if let entry = playingBGMEntry,
           ["MIDI/00.mid", "MIDI/01.mid", "MIDI/03.mid",
            "MIDI/04.mid", "MIDI/05.mid", "MIDI/07.mid",
            "MIDI/08.mid"].contains(entry) {
            // 끝 페이드아웃으로 0이 된 볼륨을 도입부에
            // 맞춰 서서히 되돌린다(187-10, 193-14,
            // 194-9·15, 196-10).
            player.volume = 0
            if player.prepareToPlay(), player.play() {
                let target = Self.bgmVolume(
                    musicVolume, entry: entry)
                bgmFadeTarget = target
                bgmFadeEndsAt =
                    Date().addingTimeInterval(0.8)
                player.setVolume(target, fadeDuration: 0.8)
                scheduleBGMFadeOut(
                    player: player, entry: entry)
                return
            }
        } else if player.prepareToPlay(), player.play() {
            return
        }
        // 재시작 실패 시 제한적으로 다시 시도한다(105회차).
        guard attempt < 3 else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            self?.restartBGMFromLoopStart(
                playerID: playerID, attempt: attempt + 1)
        }
    }

    // 출력 경로 변경(183-14). 유선·블루투스 헤드폰이
    // 빠지면(oldDeviceUnavailable) 효과음과 BGM을
    // 멈추고, 새 장치가 붙을 때까지 스피커로 다시
    // 시작하지 않는다. 새 장치가 붙으면 멈춘 위치에서
    // 잇는다.
    @objc private func handleRouteChange(
        _ notification: Notification
    ) {
        guard let raw = notification.userInfo?[
            AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(
                rawValue: raw) else { return }
        switch reason {
        case .oldDeviceUnavailable:
            // 240-1: BGM 재생 중이 아니어도 래치를 켜고,
            // 예약 큐 효과음까지 취소해 분리 뒤 스피커로
            // 울리지 않게 한다. 중단(interruption) 중
            // 분리돼도 래치는 따로 유지되고, 중단 종료
            // 때의 playBGM도 래치에 막혀 새 장치 연결
            // 때 currentBGM으로 이어진다.
            routePausedAudio = true
            cancelQueuedCues()
            stopAllEffects()
            if bgmPlayer != nil {
                stopBGM(preserveResume: true)
            }
        case .newDeviceAvailable:
            if routePausedAudio {
                routePausedAudio = false
                if bgmEnabled, let currentBGM {
                    playBGM(entry: currentBGM)
                }
            }
        default:
            break
        }
    }

    @objc private func handleMediaServicesReset(
        _ notification: Notification
    ) {
        sessionConfigured = false
        isInterrupted = false
        for player in effectPlayers { player.stop() }
        effectPlayers = []
        effectBaseVolumes = [:]
        bgmLoopTask?.cancel()
        bgmLoopTask = nil
        bgmPlayer?.delegate = nil
        bgmPlayer?.stop()
        bgmPlayer = nil
        playingBGMEntry = nil
        bgmLoopStart = nil
        if bgmEnabled, let currentBGM {
            playBGM(entry: currentBGM)
        }
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            // 중단 중 예약 큐가 발화해 소실되지 않게 취소.
            cancelQueuedCues()
            sessionConfigured = false
            isInterrupted = true
            // 곡이 막 끝나 반복 재시작 대기 중이면
            // 재생 중이었던 것으로 본다(133회차 14번).
            bgmWasPlayingBeforeInterruption =
                bgmPlayer?.isPlaying == true
                || (bgmLoopStart != nil
                    && playingBGMEntry != nil
                    && bgmPlayer != nil
                    && bgmPlayer!.currentTime
                        >= bgmPlayer!.duration - 0.5)
            if let player = bgmPlayer {
                bgmResumeEntry = playingBGMEntry
                bgmResumePosition = player.currentTime
            }
            // 패배곡 반복 예약이 중단 중 재예약을 반복하지
            // 않게 끊는다(92회차). 종료 때 다시 예약한다.
            bgmLoopTask?.cancel()
            bgmLoopTask = nil
            return
        }
        if type == .ended {
            sessionConfigured = false
            isInterrupted = false
            let optionsRaw = notification.userInfo?[
                AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(
                rawValue: optionsRaw)
            // shouldResume이 없어도 중단 전 재생 중이었으면
            // 멈춘 위치에서 잇는다(86회차). 무기한 무음으로
            // 남기지 않는다.
            if bgmEnabled, let pending = pendingBGMEntry {
                pendingBGMEntry = nil
                playingBGMEntry = nil
                playBGM(entry: pending)
            } else if bgmEnabled, let currentBGM,
               options.contains(.shouldResume)
                || bgmWasPlayingBeforeInterruption {
                if let player = bgmPlayer,
                   playingBGMEntry == currentBGM {
                    bgmResumeEntry = playingBGMEntry
                    bgmResumePosition = player.currentTime
                }
                playingBGMEntry = nil
                playBGM(entry: currentBGM)
            } else if let player = bgmPlayer,
                      let entry = playingBGMEntry {
                scheduleBGMLoopTrim(player: player, entry: entry)
                scheduleBGMFadeOut(player: player, entry: entry)
            }
            bgmWasPlayingBeforeInterruption = false
        }
    }

    private func stopBGM(preserveResume: Bool = false) {
        pendingBGMEntry = nil
        bgmRenderToken += 1
        bgmRenderTask?.cancel()
        bgmRenderTask = nil
        bgmLoopTask?.cancel()
        bgmLoopTask = nil
        bgmFadeTask?.cancel()
        bgmFadeTask = nil
        bgmFadeTarget = nil
        bgmFadeEndsAt = nil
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
    // 20+SND3 13)와 커스텀 SND/309~314를 더한 dice.pak
    // 98개가 전부 통과한다(68회차 정정).
    // 16비트 PCM WAV 샘플에 게인을 적용한다(187-9,
    // 188-13). PCM이 아니거나 구조를 못 읽으면 원본을
    // 그대로 돌려준다. 클리핑은 Int16 범위로 클램프한다.
    static func amplified(_ wav: Data, gain: Float) -> Data {
        var bytes = [UInt8](wav)
        guard bytes.count >= 44,
              Array(bytes[0..<4]) == Array("RIFF".utf8),
              Array(bytes[8..<12]) == Array("WAVE".utf8)
        else { return wav }
        func u32(_ offset: Int) -> Int {
            Int(bytes[offset])
                | Int(bytes[offset + 1]) << 8
                | Int(bytes[offset + 2]) << 16
                | Int(bytes[offset + 3]) << 24
        }
        var pos = 12
        var isPCM16 = false
        while pos + 8 <= bytes.count {
            let kind = Array(bytes[pos..<(pos + 4)])
            let size = u32(pos + 4)
            let body = pos + 8
            guard size >= 0, body + size <= bytes.count
            else { return wav }
            if kind == Array("fmt ".utf8), size >= 16 {
                let format = Int(bytes[body])
                    | Int(bytes[body + 1]) << 8
                let bits = Int(bytes[body + 14])
                    | Int(bytes[body + 15]) << 8
                isPCM16 = format == 1 && bits == 16
            } else if kind == Array("data".utf8) {
                guard isPCM16 else { return wav }
                var index = body
                while index + 1 < body + size {
                    let raw = Int16(bitPattern:
                        UInt16(bytes[index])
                        | UInt16(bytes[index + 1]) << 8)
                    let scaled = max(
                        -32768,
                        min(32767, Int(Float(raw) * gain)))
                    let value = UInt16(bitPattern: Int16(scaled))
                    bytes[index] = UInt8(value & 0xFF)
                    bytes[index + 1] = UInt8(value >> 8)
                    index += 2
                }
                return Data(bytes)
            }
            pos = body + size + (size & 1)
        }
        return wav
    }

    // PCM16 WAV 머리·꼬리 무음을 잘라낸다(197-15,
    // 199-11, 200-13). 구조를 못 읽으면 원본 그대로.
    static func trimmedSilence(
        _ wav: Data, headSeconds: Double,
        tailSeconds: Double
    ) -> Data {
        var bytes = [UInt8](wav)
        guard bytes.count >= 44,
              Array(bytes[0..<4]) == Array("RIFF".utf8),
              Array(bytes[8..<12]) == Array("WAVE".utf8)
        else { return wav }
        func u32(_ offset: Int) -> Int {
            Int(bytes[offset])
                | Int(bytes[offset + 1]) << 8
                | Int(bytes[offset + 2]) << 16
                | Int(bytes[offset + 3]) << 24
        }
        func putU32(_ offset: Int, _ value: Int) {
            for i in 0..<4 {
                bytes[offset + i] =
                    UInt8((value >> (8 * i)) & 0xFF)
            }
        }
        var pos = 12
        var channels = 0
        var rate = 0
        var isPCM16 = false
        while pos + 8 <= bytes.count {
            let kind = Array(bytes[pos..<(pos + 4)])
            let size = u32(pos + 4)
            let body = pos + 8
            guard body + size <= bytes.count else {
                return wav
            }
            if kind == Array("fmt ".utf8), size >= 16 {
                let format = Int(bytes[body])
                    | Int(bytes[body + 1]) << 8
                channels = Int(bytes[body + 2])
                    | Int(bytes[body + 3]) << 8
                rate = u32(body + 4)
                let bits = Int(bytes[body + 14])
                    | Int(bytes[body + 15]) << 8
                isPCM16 = format == 1 && bits == 16
            } else if kind == Array("data".utf8) {
                guard isPCM16, channels > 0, rate > 0
                else { return wav }
                let frameBytes = channels * 2
                let frames = size / frameBytes
                let head = min(
                    frames,
                    Int(headSeconds * Double(rate)))
                let tail = min(
                    frames - head,
                    Int(tailSeconds * Double(rate)))
                guard head + tail > 0,
                      frames - head - tail > 0
                else { return wav }
                let newSize =
                    (frames - head - tail) * frameBytes
                let kept = Array(bytes[
                    (body + head * frameBytes)
                        ..< (body + head * frameBytes
                            + newSize)])
                bytes.replaceSubrange(
                    body..<(body + size), with: kept)
                putU32(pos + 4, newSize)
                putU32(4, bytes.count - 8)
                return Data(bytes)
            }
            pos = body + size + (size & 1)
        }
        return wav
    }

    static func playableWav(from data: Data) -> Data? {
        // RF64+ds64도 받는다(128회차 12번).
        let isRF64 = data.count >= 44
            && data[0] == 0x52 && data[1] == 0x46
            && data[2] == 0x36 && data[3] == 0x34
        guard data.count >= 44,
              (data[0] == 0x52 && data[1] == 0x49
               && data[2] == 0x46 && data[3] == 0x46)
              || isRF64,
              data[8] == 0x57, data[9] == 0x41,
              data[10] == 0x56, data[11] == 0x45
        else { return nil }
        let riffSize = data.u32(at: 4)
        guard isRF64
              ? riffSize == 0xFFFF_FFFF
              : (riffSize >= 36
                 && abs(riffSize + 8 - data.count) <= 1)
        else { return nil }
        var ds64DataSize: Int?
        var ds64SampleCount: Int?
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
            var size = data.u32(at: pos + 4)
            let body = pos + 8
            // RF64 data 크기는 ds64가 정한다(128회차 12번).
            if isRF64, id == "data",
               size == 0xFFFF_FFFF {
                guard let ds64DataSize else { return nil }
                size = ds64DataSize
            }
            // 유효한 fmt/data 뒤에 깨진 후행 청크가 있어도
            // 전체를 거부한다. 중복 fmt/data는 마지막을
            // 채택하지 않는다(60회차).
            guard size >= 0, body + size <= data.count else {
                return nil
            }
            if id == "ds64" {
                // ds64는 첫 청크여야 하고 chunk table
                // 길이까지 정확해야 한다(137·140회차).
                guard isRF64, ds64DataSize == nil, pos == 12,
                      size >= 28 else { return nil }
                let tableLength = data.u32(at: body + 24)
                guard size == 28 + 12 * tableLength else {
                    return nil
                }
                let declaredRiff = data.u64(at: body)
                guard declaredRiff + 8 == data.count
                        || declaredRiff + 8 == data.count + 1
                else { return nil }
                let declared = data.u64(at: body + 8)
                guard declared >= 0,
                      declared <= 64_000_000 else {
                    return nil
                }
                ds64DataSize = declared
                ds64SampleCount = data.u64(at: body + 16)
            } else if id == "fmt " {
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
                // WAVE_FORMAT_EXTENSIBLE은 SubFormat GUID의
                // 첫 u16이 실제 포맷이다(88회차). 표준 GUID
                // 꼬리가 아니면 거부한다.
                let isExtensible = format?.code == 0xFFFE
                if isExtensible {
                    guard size >= 40 else { return nil }
                    let tail: [UInt8] = [
                        0x00, 0x00, 0x10, 0x00, 0x80, 0x00,
                        0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71,
                    ]
                    guard (0..<tail.count).allSatisfy({
                        data[body + 28 + $0] == tail[$0]
                    }) else { return nil }
                    format?.code = data.u16(at: body + 24)
                }
                if format?.code == 2 {
                    // extensible이면 ADPCM 확장이 GUID 뒤
                    // (@40)에 온다(98·106회차).
                    let extBase = isExtensible ? 40 : 18
                    guard size >= extBase + 4 else {
                        return nil
                    }
                    samplesPerBlock = data.u16(
                        at: body + extBase)
                    let numCoef = data.u16(
                        at: body + extBase + 2)
                    guard numCoef >= 7,
                          size >= extBase + 4 + numCoef * 4
                    else {
                        return nil
                    }
                    coefficients = (0..<numCoef).map {
                        (data.i16(
                            at: body + extBase + 4 + $0 * 4),
                         data.i16(
                            at: body + extBase + 6 + $0 * 4))
                    }
                }
            } else if id == "fact" {
                // fact가 fmt보다 앞선 파일도 받는다(99회차).
                guard factSamples == nil,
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
        // ds64 샘플 수는 실제 프레임 수와 맞아야 한다.
        if let ds64SampleCount {
            guard format.blockAlign > 0 else { return nil }
            let frames: Int
            if format.code == 2, let samplesPerBlock {
                let full = pcmData.count / format.blockAlign
                let rest = pcmData.count % format.blockAlign
                frames = full * samplesPerBlock + (
                    rest >= format.channels * 7
                        ? (rest - format.channels * 7) * 8
                            / (4 * format.channels) + 2
                        : 0)
            } else {
                frames = pcmData.count / format.blockAlign
            }
            guard ds64SampleCount == frames else {
                return nil
            }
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
            // PCM fact 샘플 수도 data 프레임 수와 맞아야
            // 한다(91회차).
            if let factSamples,
               factSamples != pcmData.count / format.blockAlign {
                return nil
            }
            if !isRF64 { return data }
            // RF64 PCM은 일반 RIFF PCM16으로 다시 싼다
            // (128회차 12번).
            let bytes = [UInt8](pcmData)
            let bytesPerSample = format.bits / 8
            var samples: [Int16] = []
            samples.reserveCapacity(
                pcmData.count / bytesPerSample)
            for offset in stride(
                from: 0, to: bytes.count,
                by: bytesPerSample) {
                let value: Int
                switch format.bits {
                case 8:
                    value = (Int(bytes[offset]) - 128) << 8
                case 16:
                    value = Int(Int16(bitPattern:
                        UInt16(bytes[offset])
                        | UInt16(bytes[offset + 1]) << 8))
                case 24:
                    var raw = Int(bytes[offset])
                        | Int(bytes[offset + 1]) << 8
                        | Int(bytes[offset + 2]) << 16
                    if raw >= 0x80_0000 { raw -= 0x100_0000 }
                    value = raw >> 8
                default:
                    var raw = 0
                    for i in 0..<4 {
                        raw |= Int(bytes[offset + i])
                            << (8 * i)
                    }
                    value = Int(Int32(
                        truncatingIfNeeded: raw)) >> 16
                }
                samples.append(Int16(max(
                    -32768, min(32767, value))))
            }
            return makeWav(samples: samples,
                           channels: format.channels,
                           sampleRate: format.rate)
        }
        // IEEE float(3)·a-law(6)·mu-law(7)는 PCM16 WAV로
        // 바꿔 돌려준다(88회차).
        if format.code == 3 || format.code == 6
            || format.code == 7 {
            let expectedBits = format.code == 3 ? [32, 64] : [8]
            guard expectedBits.contains(format.bits),
                  format.blockAlign
                    == format.channels * format.bits / 8,
                  format.byteRate == format.rate * format.blockAlign,
                  pcmData.count % format.blockAlign == 0
            else { return nil }
            let frames = pcmData.count / format.blockAlign
            if let factSamples, factSamples != frames {
                return nil
            }
            guard frames * format.channels * 2
                    <= 64_000_000 else { return nil }
            var samples: [Int16] = []
            samples.reserveCapacity(frames * format.channels)
            let bytes = [UInt8](pcmData)
            for index in 0..<(frames * format.channels) {
                let value: Double
                if format.code == 3, format.bits == 32 {
                    let bits = UInt32(bytes[index * 4])
                        | UInt32(bytes[index * 4 + 1]) << 8
                        | UInt32(bytes[index * 4 + 2]) << 16
                        | UInt32(bytes[index * 4 + 3]) << 24
                    value = Double(Float(bitPattern: bits))
                } else if format.code == 3 {
                    var bits: UInt64 = 0
                    for i in 0..<8 {
                        bits |= UInt64(bytes[index * 8 + i])
                            << (8 * i)
                    }
                    value = Double(bitPattern: bits)
                } else if format.code == 6 {
                    value = Double(decodeALaw(bytes[index]))
                        / 32768
                } else {
                    value = Double(decodeMuLaw(bytes[index]))
                        / 32768
                }
                guard value.isFinite else { return nil }
                // 거대 float를 Int로 바꾸기 전에 클램프한다
                // (102회차).
                let clamped = max(-1, min(1, value))
                samples.append(Int16(max(
                    -32768, min(32767,
                                Int((clamped * 32767)
                                    .rounded())))))
            }
            return makeWav(samples: samples,
                           channels: format.channels,
                           sampleRate: format.rate)
        }
        // ADPCM byteRate는 해제 PCM16 기준이다(90회차).
        // 현재 ADPCM 7종 전부 rate*채널*2와 같다.
        guard format.code == 2, format.bits == 4,
              format.blockAlign >= format.channels * 7,
              format.byteRate == format.rate * format.channels * 2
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

    private static func decodeALaw(_ byte: UInt8) -> Int {
        var value = Int(byte) ^ 0x55
        let sign = value & 0x80
        let exponent = (value >> 4) & 7
        var mantissa = value & 0x0F
        if exponent == 0 {
            mantissa = (mantissa << 4) + 8
        } else {
            mantissa = ((mantissa << 4) + 0x108)
                << (exponent - 1)
        }
        value = mantissa
        return sign != 0 ? value : -value
    }

    private static func decodeMuLaw(_ byte: UInt8) -> Int {
        let value = Int(~byte)
        let sign = value & 0x80
        let exponent = (value >> 4) & 7
        let mantissa = value & 0x0F
        let magnitude = (((mantissa << 3) + 0x84)
                         << exponent) - 0x84
        return sign != 0 ? -magnitude : magnitude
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
                // delta가 무한히 커져 Int 오버플로로 죽지
                // 않게 상한을 둔다(87회차).
                delta[channel] = min(
                    1 << 20,
                    max(16, (adaptation[nibble]
                             * delta[channel]) >> 8))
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
        // 검수 83~96회차 채널 상태 확장. 소프트 페달·
        // 트레몰로·디튠·페이저·사운드 컨트롤러(CC70~79)·
        // 밸런스·브레스/풋·RPN 튜닝을 스냅샷에 싣는다.
        var softPedalFactor: Double = 1
        var tremolo: Double = 0
        var detuneCents: Double = 0
        var phaser: Double = 0
        var brightness: Double = 0.5
        var resonance: Double = 0.5
        var variation: Double = 0
        var vibratoRate: Double = 5
        var vibratoDepth: Double = 0
        var vibratoDelay: Double = 0
        var balance: Double = 0
        var breathFootFactor: Double = 1
        var tuningSemitones: Double = 0
        var attackScale: Double = 1
        var releaseScale: Double = 1
        var decayScale: Double = 1
        // 마스터 볼륨(125회차 16번)·모듈레이션 깊이
        // 범위(128회차 13번).
        var masterVolume: Double = 1
        var modulationDepth: Double = 0.5
        // 이펙트 컨트롤·범용 컨트롤러(138회차 16번).
        var effect1: Double = 0
        var effect2: Double = 0
        var generalPurpose: Double = 0.5
    }

    private struct Note {
        var start: Double
        var end: Double
        var channel: Int
        var program: Int
        var pitch: Int
        // CC88 하위 비트까지 실은 벨로시티(126회차 14번).
        var velocity: Double
        var controls: [ControlPoint]
        var bank: Int = 0
        var releaseVelocity: Int = 64
        var glideFromPitch: Double? = nil
        var glideTime: Double = 0
        var legato: Bool = false
        var order: Int = 0
    }

    static func renderWav(midi: Data) -> Data? {
        guard let notes = parse(midi), !notes.isEmpty else { return nil }
        // 240초 상한 안에 시작하는 노트가 하나도 없으면
        // 무음 WAV를 정상 반환하지 않는다(79회차).
        guard notes.contains(where: { $0.start < 240 })
        else { return nil }
        let sampleRate = 22050
        // 마지막 노트 릴리스와 잔향 꼬리까지 버퍼를
        // 잡는다(99회차). 240초 상한은 유지한다.
        let tail = notes.map { note -> Double in
            let endScale = note.controls.last(
                where: { $0.time <= note.end })?
                .releaseScale ?? 1
            let release = (note.channel % 16 == 9 ? 0.05 : 0.12)
                * endScale
                * (1.4 - Double(note.releaseVelocity)
                   / 127 * 0.8)
            return note.end + release
        }.max() ?? 0
        // effect2(CC13)만 켠 곡도 wet 전송이 생기므로
        // 버퍼 할당·꼬리 판정에 함께 센다(177회차 12번).
        let hasReverb = notes.contains(where: {
            $0.controls.contains(where: {
                $0.reverb > 0 || $0.effect2 > 0
            })
        })
        let duration = min(
            tail + (hasReverb ? 1.0 : 0.3), 240)
        let frames = Int(duration * Double(sampleRate))
        guard frames > 0 else { return nil }
        // 겹친 긴 노트 수×프레임 폭증을 막는다
        // (132회차 14번).
        let noteFramesTotal = notes.reduce(0.0) { sum, note in
            sum + min(max(note.end - note.start, 0), 240)
                * Double(sampleRate)
        }
        guard noteFramesTotal <= 250_000_000 else {
            return nil
        }
        var buffer = [Float](repeating: 0, count: frames * 2)
        // CC91 리버브는 채널마다 다르다. 노트별 전송량으로
        // wet 버퍼에 따로 모아 잔향만 섞고, 리버브 0인
        // 채널까지 잔향이 번지지 않게 한다(68회차).
        // 리버브 0인 곡은 wet 버퍼를 잡지 않는다
        // (130회차 12번).
        var wetBuffer = hasReverb
            ? [Float](repeating: 0, count: frames * 2) : []
        let table = sineTable()
        for note in notes {
            render(note: note, into: &buffer,
                   wetBuffer: &wetBuffer,
                   sampleRate: sampleRate, table: table)
        }
        if hasReverb {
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
        let isDrum = note.channel % 16 == 9
        // CC72는 노트 종료 시점 값을 쓴다(99회차).
        let endReleaseScale = note.controls.last(
            where: { $0.time <= note.end })?.releaseScale ?? 1
        let release = (isDrum ? 0.05 : 0.12)
            * endReleaseScale
            * (1.4 - Double(note.releaseVelocity) / 127 * 0.8)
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
        var decayTo: Float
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
        // CC75 중간 변경은 프레임마다 반영한다
        // (129회차 15번).
        let baseDecayTo = decayTo
        let initialControl = note.controls.first
        let attackScale = (initialControl?.attackScale ?? 1)
            * (note.legato ? 0.25 : 1)
        let attackFrames = max(
            1, Int(attack * attackScale * Double(sampleRate)))
        // release에 배율이 이미 들어 있어 다시 곱하지
        // 않는다(98회차).
        let releaseFrames = max(
            1, Int(release * Double(sampleRate)))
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
        var vibratoPhase = 0.0
        var phaserBuffer = [Float](repeating: 0, count: 128)
        var phaserIndex = 0
        for frame in first..<last {
            let local = frame - startFrame
            let time = note.start + Double(local) / Double(sampleRate)
            while controlIndex + 1 < note.controls.count,
                  note.controls[controlIndex + 1].time <= time {
                controlIndex += 1
                control = note.controls[controlIndex]
            }
            let decayTo = Float(min(0.98, max(
                0.02, Double(baseDecayTo)
                    * control.decayScale)))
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
            let localTime = Double(local) / Double(sampleRate)
            let vibratoRamp = control.vibratoDelay > 0
                ? min(1, localTime / control.vibratoDelay) : 1
            // 비브라토 위상을 누적해 속도 변경 시 위상이
            // 점프하지 않게 한다(108회차).
            vibratoPhase += 2 * Double.pi
                * control.vibratoRate / Double(sampleRate)
            let vibrato = (control.modulation
                * control.modulationDepth
                + control.vibratoDepth * 0.5) * vibratoRamp
                * sin(vibratoPhase)
            var glideOffset = 0.0
            if let glideFrom = note.glideFromPitch,
               note.glideTime > 0 {
                glideOffset = (glideFrom - Double(note.pitch))
                    * exp(-localTime / note.glideTime)
            }
            let frequency = 440 * pow(2, (Double(note.pitch) - 69
                + control.bendSemitones + vibrato + glideOffset
                + control.tuningSemitones
                + control.detuneCents / 100
                + control.variation * 0.05) / 12)
            phase += frequency / Double(sampleRate)
            // 코러스는 고정 디튠이 아니라 LFO로 흔들린다
            // (96회차).
            let chorusDetune = 0.15 + 0.12 * sin(
                2 * Double.pi * 0.8 * localTime)
            chorusPhase += frequency
                * pow(2, chorusDetune / 12)
                / Double(sampleRate)
            if envelope <= 0 { continue }
            var value: Float = 0
            var chorusValue: Float = 0
            for harmonic in harmonics {
                // 나이퀴스트 이상 배음은 앨리어싱 대신
                // 버린다(92회차).
                if frequency * Double(harmonic.multiple)
                    >= Double(sampleRate) / 2 { continue }
                var level = harmonic.level
                if harmonic.multiple > 1 {
                    level *= Float(0.4 + control.brightness)
                    if note.bank > 0 { level *= 1.15 }
                    if harmonic.multiple == 3 {
                        level *= Float(0.6 + control.resonance)
                    }
                }
                let index = Int(phase * Double(harmonic.multiple) * 4096) & 4095
                value += table[index] * level
                let chorusIndex = Int(
                    chorusPhase * Double(harmonic.multiple) * 4096) & 4095
                chorusValue += table[chorusIndex] * level
            }
            // 페이저 버퍼는 꺼진 구간에도 갱신해 잔류
            // 샘플이 섞이지 않게 한다(131회차 16번).
            let phaserDelayed = phaserBuffer[phaserIndex]
            phaserBuffer[phaserIndex] = value
            phaserIndex = (phaserIndex + 1)
                % phaserBuffer.count
            if control.phaser > 0 {
                value = value * (1 - Float(control.phaser) * 0.3)
                    + phaserDelayed
                    * Float(control.phaser) * 0.3
            }
            // CC93 코러스는 살짝 디튠한 복제음을 섞는다.
            let chorusMix = Float(min(1, max(
                0, max(control.chorus,
                       control.effect1 * 0.5)))) * 0.3
            value = value * (1 - chorusMix) + chorusValue * chorusMix
            let tremoloFactor = 1 - control.tremolo * 0.5
                * (0.5 + 0.5 * sin(2 * Double.pi * 6
                                   * localTime))
            let amp = Float(0.20 * velocity * control.volume
                * control.masterVolume
                * (0.7 + 0.3 * control.pressure)
                * control.softPedalFactor
                * control.breathFootFactor * tremoloFactor
                * (0.7 + 0.6 * control.generalPurpose))
            let pan = max(-1, min(1, control.pan
                                      + control.balance * 0.5))
            let leftGain = Float(cos((pan + 1) * Double.pi / 4))
            let rightGain = Float(sin((pan + 1) * Double.pi / 4))
            let scaled = value * amp * envelope
            buffer[frame * 2] += scaled * leftGain
            buffer[frame * 2 + 1] += scaled * rightGain
            let wetAmount = Float(min(1, max(
                0, max(control.reverb,
                       control.effect2 * 0.5))))
            if wetAmount > 0, !wetBuffer.isEmpty {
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
        // 같은 시작·피치 중복 노트도 시드가 겹치지 않게
        // 순서·벨로시티·킷·채널을 섞는다(95회차).
        var seed = UInt32(truncatingIfNeeded:
            note.pitch &* 2_654_435_761
            &+ Int(min(max(note.start, 0), 300) * 1000)
            &+ note.order &* 97_531
            &+ Int(note.velocity) &* 131
            &+ note.program &* 8191
            &+ note.channel &* 4099)
        func noise() -> Float {
            seed = seed &* 1664525 &+ 1013904223
            return Float(Int32(bitPattern: seed)) / Float(Int32.max)
        }
        let startFrame = Int(
            min(max(note.start, 0), 300) * Double(sampleRate))
        let noteEndFrame = Int(
            min(max(note.end, 0), 300) * Double(sampleRate))
        // 드럼 킷(채널 10 프로그램, 91회차): 룸/파워/전자/
        // TR-808/재즈/브러시/오케스트라 계열로 감쇠와
        // 킥 음정을 바꾼다.
        let kitDecay: Double
        let kitAmp: Float
        let kickBase: Double
        switch note.program {
        case 8: kitDecay = 0.8; kitAmp = 1.05; kickBase = 110
        case 16: kitDecay = 0.7; kitAmp = 1.2; kickBase = 100
        case 24: kitDecay = 0.9; kitAmp = 1.0; kickBase = 130
        case 25: kitDecay = 0.45; kitAmp = 1.1; kickBase = 65
        case 32: kitDecay = 1.15; kitAmp = 0.9; kickBase = 125
        case 40: kitDecay = 1.3; kitAmp = 0.8; kickBase = 115
        case 48: kitDecay = 1.0; kitAmp = 1.0; kickBase = 90
        default: kitDecay = 1; kitAmp = 1; kickBase = 120
        }
        var previousNoise: Float = 0
        var previousMixed: Float = 0
        var drumPhaserBuffer = [Float](repeating: 0, count: 128)
        var drumPhaserIndex = 0
        var drumVibratoPhase = 0.0
        // CC75 디케이·CC72 릴리스는 종료 시점 값을
        // 처음부터 소급하지 않고 프레임마다 현재
        // 컨트롤로 반영한다(178회차 10번).
        var tonePhase = 0.0
        var tonePhase2 = 0.0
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
            // 드럼에도 벤드/모듈레이션/튜닝과 CC76~78
            // 비브라토·CC70 variation을 반영한다
            // (87회차, 123회차 9번, 124회차 15번).
            let vibratoRamp = control.vibratoDelay > 0
                ? min(1, t / control.vibratoDelay) : 1
            drumVibratoPhase += 2 * Double.pi
                * control.vibratoRate / Double(sampleRate)
            let vibrato = (control.modulation
                * control.modulationDepth
                + control.vibratoDepth * 0.5)
                * vibratoRamp * sin(drumVibratoPhase)
            let freqScale = pow(2, (control.bendSemitones
                + vibrato + control.tuningSemitones
                + control.detuneCents / 100
                + control.variation * 0.05) / 12)
            func tone(_ frequency: Double,
                      second: Bool = false) -> Float {
                let scaled = frequency * freqScale
                if scaled >= Double(sampleRate) / 2 { return 0 }
                // 카우벨 두 톤은 위상을 따로 누적한다
                // (98회차).
                if second {
                    tonePhase2 += scaled / Double(sampleRate)
                    let index = Int(tonePhase2 * 4096) & 4095
                    return table[index]
                }
                tonePhase += scaled / Double(sampleRate)
                let index = Int(tonePhase * 4096) & 4095
                return table[index]
            }
            func highNoise() -> Float {
                let current = noise()
                let high = current - previousNoise
                previousNoise = current
                return high
            }
            let decay = kitDecay * control.releaseScale
                * control.decayScale
            let value: Float
            switch note.pitch {
            case 35, 36: // 킥. 위상을 누적해 순간 주파수가
                // 뒤집히지 않는다(90회차).
                let frequency = kickBase
                    - (kickBase - 45) * min(1, t / 0.12)
                value = tone(frequency)
                    * Float(exp(-t * 28 / decay))
            case 37: // 사이드 스틱
                value = (tone(800) * 0.5 + noise() * 0.3)
                    * Float(exp(-t * 90 / decay))
            case 38, 40: // 스네어
                value = (noise() * 0.7 + tone(190) * 0.4)
                    * Float(exp(-t * 32 / decay))
            case 39: // 핸드 클랩
                value = noise() * 0.6
                    * Float(exp(-t * 25 / decay))
            case 42, 44: // 클로즈드/페달 하이햇
                value = highNoise() * 0.5
                    * Float(exp(-t * 90 / decay))
            case 46: // 오픈 하이햇
                value = highNoise() * 0.5
                    * Float(exp(-t * 28 / decay))
            case 41, 43, 45, 47, 48, 50: // 탐
                let frequency = 70 + Double(note.pitch - 41) * 18
                value = (tone(frequency) * 0.8 + noise() * 0.1)
                    * Float(exp(-t * 20 / decay))
            case 49, 57: // 크래시
                value = highNoise() * 0.45
                    * Float(exp(-t * 7 / decay))
            case 51, 59: // 라이드
                value = (highNoise() * 0.3 + tone(620) * 0.15)
                    * Float(exp(-t * 12 / decay))
            case 52: // 차이나
                value = highNoise() * 0.5
                    * Float(exp(-t * 10 / decay))
            case 53: // 라이드 벨
                value = (tone(840) * 0.4 + highNoise() * 0.2)
                    * Float(exp(-t * 14 / decay))
            case 54: // 탬버린
                value = highNoise() * 0.4
                    * Float(exp(-t * 40 / decay))
            case 55: // 스플래시
                value = highNoise() * 0.45
                    * Float(exp(-t * 22 / decay))
            case 56: // 카우벨
                value = (tone(560) * 0.4
                    + tone(845, second: true) * 0.25)
                    * Float(exp(-t * 30 / decay))
            case 58: // 비브라슬라프
                value = (noise() * 0.3 + tone(1200) * 0.2)
                    * Float(exp(-t * 18 / decay))
            case 60, 61: // 봉고
                value = tone(note.pitch == 60 ? 320 : 240)
                    * 0.7 * Float(exp(-t * 35 / decay))
            case 62, 63, 64: // 콩가
                value = tone(200 + Double(note.pitch - 62) * 40)
                    * 0.7 * Float(exp(-t * 28 / decay))
            case 65, 66: // 팀발레
                value = (tone(300 + Double(note.pitch - 65) * 80)
                    * 0.6 + noise() * 0.2)
                    * Float(exp(-t * 30 / decay))
            case 67, 68: // 아고고
                value = tone(note.pitch == 67 ? 880 : 660)
                    * 0.5 * Float(exp(-t * 25 / decay))
            case 69, 70: // 카바사/마라카스
                value = highNoise() * 0.35
                    * Float(exp(-t * 45 / decay))
            case 71, 72: // 휘슬
                value = tone(note.pitch == 71 ? 2200 : 1800)
                    * 0.35 * Float(exp(-t * 8 / decay))
            case 73, 74: // 기로
                value = noise() * 0.3
                    * Float(exp(-t * 35 / decay))
            case 75: // 클라베스
                value = tone(1700) * 0.5
                    * Float(exp(-t * 70 / decay))
            case 76, 77: // 우드블록
                value = tone(note.pitch == 76 ? 1000 : 800)
                    * 0.55 * Float(exp(-t * 60 / decay))
            case 78, 79: // 쿠이카
                value = tone(500 + 300 * min(1, t / 0.1))
                    * 0.45 * Float(exp(-t * 15 / decay))
            case 80, 81: // 트라이앵글
                value = tone(5200) * 0.3
                    * Float(exp(-t * (note.pitch == 80
                                      ? 60 : 12) / decay))
            default: // 맵 밖 노트는 탐으로 만들지 않고
                // 짧은 타격음으로만 낸다(91회차).
                value = noise() * 0.25
                    * Float(exp(-t * 60 / decay))
            }
            // 코러스는 직전 mixed 값을 지연 신호로 쓴다.
            // 옛 노이즈를 쓰면 톤 드럼에서 어긋난다
            // (99회차).
            var mixed = value
            // CC74 브라이트니스·CC71 resonance를 고역
            // 성분으로 반영한다(123회차 9번, 124회차 15번).
            mixed *= Float(0.7 + control.brightness * 0.6)
            mixed += (value - previousMixed)
                * Float(control.resonance) * 0.3
            // 멜로디처럼 effect1(CC12)도 코러스에 섞는다
            // (178회차 9번).
            let drumChorus = max(control.chorus,
                                 control.effect1 * 0.5)
            if drumChorus > 0 {
                mixed += previousMixed * 0.2
                    * Float(drumChorus)
            }
            previousMixed = mixed
            // 드럼 페이저 CC95(122회차 15번). 버퍼는
            // 꺼진 구간에도 갱신한다(131회차 16번).
            let drumDelayed = drumPhaserBuffer[drumPhaserIndex]
            drumPhaserBuffer[drumPhaserIndex] = mixed
            drumPhaserIndex = (drumPhaserIndex + 1)
                % drumPhaserBuffer.count
            if control.phaser > 0 {
                mixed = mixed
                    * (1 - Float(control.phaser) * 0.3)
                    + drumDelayed
                    * Float(control.phaser) * 0.3
            }
            // 릴리스 구간에서 0까지 페이드한다(88회차).
            var fade: Float = 1
            if frame >= noteEndFrame {
                let releaseFrames = max(
                    1, last - noteEndFrame)
                fade = Float(max(0, last - frame))
                    / Float(releaseFrames)
            }
            // CC73 어택 램프와 CC92 트레몰로, 마스터
            // 볼륨을 드럼에도 반영한다(122회차 15번,
            // 123회차 9번, 125회차 16번).
            let attackTime = 0.002
                * (note.controls.first?.attackScale ?? 1)
            let attackFactor = attackTime > 0
                ? min(1, t / attackTime) : 1
            let tremoloFactor = 1 - control.tremolo * 0.5
                * (0.5 + 0.5 * sin(2 * Double.pi * 6 * t))
            let amp = Float(0.20 * velocity * control.volume
                * control.masterVolume
                * (0.7 + 0.3 * control.pressure)
                * control.softPedalFactor
                * control.breathFootFactor
                * attackFactor * tremoloFactor
                * (0.7 + 0.6 * control.generalPurpose))
            let pan = max(-1, min(1, control.pan
                                      + control.balance * 0.5))
            let leftGain = Float(cos((pan + 1) * Double.pi / 4))
            let rightGain = Float(sin((pan + 1) * Double.pi / 4))
            let scaled = mixed * amp * 1.6 * kitAmp * fade
            buffer[frame * 2] += scaled * leftGain
            buffer[frame * 2 + 1] += scaled * rightGain
            let wetAmount = Float(min(1, max(
                0, max(control.reverb,
                       control.effect2 * 0.5))))
            if wetAmount > 0, !wetBuffer.isEmpty {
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
            var softPedalFactor: Double = 1
            var tremolo: Double = 0
            var detuneCents: Double = 0
            var phaser: Double = 0
            var brightness: Double = 0.5
            var resonance: Double = 0.5
            var variation: Double = 0
            var vibratoRate: Double = 5
            var vibratoDepth: Double = 0
            var vibratoDelay: Double = 0
            var balance: Double = 0
            var breathFootFactor: Double = 1
            var tuningSemitones: Double = 0
            var attackScale: Double = 1
            var releaseScale: Double = 1
            var decayScale: Double = 1
            var masterVolume: Double = 1
            var modulationDepth: Double = 0.5
            var effect1: Double = 0
            var effect2: Double = 0
            var generalPurpose: Double = 0.5
        }
        struct RawNote {
            var startTick: Int
            var endTick: Int
            var startOrder: Int
            var channel: Int
            var program: Int
            var pitch: Int
            var velocity: Double
            var initial: Snapshot
            var bank: Int = 0
            var releaseVelocity: Int = 64
            var glideFromPitch: Double? = nil
            var glideTime: Double = 0
            var legato: Bool = false
            var noteTuningSemitones: Double = 0
        }
        // 채널 상태 구조(83~96회차 일괄 정리). 14비트 CC,
        // 페달 3종, 포르타멘토/레가토, RPN 튜닝, 사운드
        // 컨트롤러, 모드 메시지를 한곳에 모은다.
        struct ChannelState {
            var program = 0
            var bankMSB = 0
            var bankLSB = 0
            var volumeMSB = 100
            var volumeLSB = 0
            var expressionMSB = 127
            var expressionLSB = 0
            var panMSB = 64
            var panLSB = 0
            var modulationMSB = 0
            var modulationLSB = 0
            var bendRaw = 0.0
            var bendRange = 2.0
            var chorus = 0.0
            var reverb = 0.0
            var pressure = 0.0
            var sustain = false
            var sostenuto = false
            var softPedal = false
            var legato = false
            var portamentoOn = false
            var portamentoTime = 0
            var portamentoSource: Int? = nil
            var lastPitch: Int? = nil
            var rpnMSB = 127
            var rpnLSB = 127
            var parameterSelection = 0
            var dataEntryMSB = 0
            var dataEntryLSB = 0
            var dataEntryMSBSet = false
            var fineTuneCents = 0.0
            var coarseTuneSemitones = 0.0
            var breathMSB = 127
            var breathLSB = 127
            var footMSB = 127
            var footLSB = 127
            var balanceMSB = 64
            var balanceLSB = 0
            var hold2 = false
            var breath: Double {
                Double((breathMSB << 7) | breathLSB) / 16383
            }
            var foot: Double {
                Double((footMSB << 7) | footLSB) / 16383
            }
            var balance: Double {
                max(-1, min(1, Double(
                    ((balanceMSB << 7) | balanceLSB)
                    - 8192) / 8192))
            }
            var tremolo = 0.0
            var detuneCents = 0.0
            var phaser = 0.0
            var variation = 0.0
            var resonance = 0.5
            var releaseScale = 1.0
            var attackScale = 1.0
            var brightness = 0.5
            var decayScale = 1.0
            var vibratoRate = 5.0
            var vibratoDepth = 0.0
            var vibratoDelay = 0.0
            var mono = false
            var omni = true
            var localControl = true
            var nrpnMSB = 127
            var nrpnLSB = 127
            var modulationDepth = 0.5
            var velocityPrefix: Int? = nil
            // 이펙트/범용 컨트롤러 14비트 값
            // (138회차 16번). GP는 설정된 것만 평균낸다.
            var effect1MSB = 0
            var effect1LSB = 0
            var effect2MSB = 0
            var effect2LSB = 0
            var generalPurposeMSB: [Int?] =
                Array(repeating: nil, count: 8)
            var generalPurposeLSB: [Int] =
                Array(repeating: 0, count: 8)
            // RPN 0,3/0,4 튜닝 프로그램·뱅크
            // (142회차 16번).
            var tuningProgram: Int? = nil
            var tuningBank: Int? = nil
            var effect1: Double {
                Double((effect1MSB << 7) | effect1LSB) / 16383
            }
            var effect2: Double {
                Double((effect2MSB << 7) | effect2LSB) / 16383
            }
            var generalPurpose: Double {
                let values = (0..<8).compactMap { index -> Double? in
                    guard let msb = generalPurposeMSB[index]
                    else { return nil }
                    return Double((msb << 7)
                        | generalPurposeLSB[index]) / 16383
                }
                guard !values.isEmpty else { return 0.5 }
                return values.reduce(0, +) / Double(values.count)
            }

            var volume: Double {
                Double((volumeMSB << 7) | volumeLSB) / 16383
            }
            var expression: Double {
                Double((expressionMSB << 7)
                       | expressionLSB) / 16383
            }
            var pan: Double {
                max(-1, min(1, Double(
                    ((panMSB << 7) | panLSB) - 8192) / 8192))
            }
            var modulation: Double {
                Double((modulationMSB << 7)
                       | modulationLSB) / 16383
            }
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
            var isReset: Bool = false
            // 포트 프리픽스(125회차 15번).
            var port: Int = 0
            // 채널 프리픽스 메타 0x20(145회차 15번).
            var channelPrefix: Int = -1
        }
        // Universal SysEx 마스터 볼륨(125회차 16번).
        var events: [MidiEvent] = []
        var masterVolumeState = 1.0
        // 마스터 튜닝·밸런스(142·143회차), 단일 노트
        // 튜닝(144회차 16번). 키는 프로그램<<8|피치.
        var masterFineCents = 0.0
        var masterCoarseSemitones = 0.0
        var masterBalanceState = 0.0
        var singleNoteTuning: [Int: Double] = [:]
        var usedChannels: Set<Int> = []
        // SysEx 판정: 리셋·마스터 볼륨·GS DT1.
        // 분할 SysEx도 합쳐서 여기로 온다(132회차 16번).
        func emitSysEx(payload: [UInt8], tick: Int,
                       port: Int, channelPrefix: Int = -1) {
            guard payload.count >= 4,
                  payload.last == 0xF7 else { return }
            let size = payload.count
            let isGMReset = size == 5
                && payload[0] == 0x7E
                && payload[1] <= 0x7F
                && payload[2] == 0x09
                && (payload[3] == 0x01 || payload[3] == 0x03)
            let gsChecksumOK = size == 10
                && (Int(payload[4]) + Int(payload[5])
                    + Int(payload[6]) + Int(payload[7])
                    + Int(payload[8])) % 128 == 0
            let isGSReset = gsChecksumOK
                && payload[0] == 0x41
                && payload[1] <= 0x1F
                && payload[2] == 0x42
                && payload[3] == 0x12
                && payload[4] == 0x40
                && payload[5] == 0x00
                && payload[6] == 0x7F
                && payload[7] == 0x00
            let isXGReset = size == 8
                && payload[0] == 0x43
                && payload[1] & 0xF0 == 0x10
                && payload[2] == 0x4C
                && payload[3] == 0x00
                && payload[4] == 0x00
                && payload[5] == 0x7E
                && payload[6] == 0x00
            if isGMReset || isGSReset || isXGReset {
                events.append(MidiEvent(
                    tick: tick, order: events.count,
                    status: 0xF0, data1: 0, data2: 0,
                    tempo: 0, isReset: true, port: port))
                return
            }
            // 마스터 볼륨 F0 7F dev 04 01 LSB MSB F7.
            if size == 8, payload[0] == 0x7F,
               payload[2] == 0x04, payload[3] == 0x01,
               payload[4] < 0x80, payload[5] < 0x80 {
                events.append(MidiEvent(
                    tick: tick, order: events.count,
                    status: 0xF1, data1: 0, data2: 0,
                    tempo: (Int(payload[5]) << 7)
                        | Int(payload[4]),
                    port: port))
                return
            }
            // Universal 마스터 밸런스·미세/거친 튜닝
            // 7F dev 04 02/03/04 LSB MSB F7
            // (142·143회차).
            if size == 8, payload[0] == 0x7F,
               payload[2] == 0x04,
               (0x02...0x04).contains(payload[3]),
               payload[4] < 0x80, payload[5] < 0x80 {
                events.append(MidiEvent(
                    tick: tick, order: events.count,
                    status: 0xF3, data1: Int(payload[3]),
                    data2: 0,
                    tempo: (Int(payload[5]) << 7)
                        | Int(payload[4]),
                    port: port))
                return
            }
            // 단일 노트 튜닝 변경 7F dev 08 02 program
            // count (key, 주파수 3바이트)… F7
            // (144회차 16번).
            if size >= 8, payload[0] == 0x7F,
               payload[2] == 0x08, payload[3] == 0x02 {
                let program = Int(payload[4])
                let count = Int(payload[5])
                guard program < 0x80, count > 0,
                      size == 7 + count * 4 else { return }
                for index in 0..<count {
                    let base = 6 + index * 4
                    let key = Int(payload[base])
                    let semitone = Int(payload[base + 1])
                    let fraction = (Int(payload[base + 2]) << 7)
                        | Int(payload[base + 3])
                    guard key < 0x80, semitone < 0x80,
                          payload[base + 2] < 0x80,
                          payload[base + 3] < 0x80
                    else { return }
                    let deviation = Double(semitone)
                        + Double(fraction) / 16384
                        - Double(key)
                    events.append(MidiEvent(
                        tick: tick, order: events.count,
                        status: 0xF6, data1: program,
                        data2: key,
                        tempo: Int((deviation * 1000)
                            .rounded()),
                        port: port))
                }
                return
            }
            // XG 파라미터 변경 43 1n 4C addr(3) data F7.
            // 멀티 파트 08 part 0B 볼륨·0C 팬·0E 코러스·
            // 0F 리버브(144회차 15번).
            if size == 9, payload[0] == 0x43,
               payload[1] & 0xF0 == 0x10,
               payload[2] == 0x4C, payload[3] == 0x08,
               payload[4] < 0x20, payload[6] < 0x80 {
                events.append(MidiEvent(
                    tick: tick, order: events.count,
                    status: 0xF7, data1: Int(payload[4]),
                    data2: Int(payload[5]),
                    tempo: Int(payload[6]), port: port,
                    channelPrefix: channelPrefix))
                return
            }
            // GS DT1: 41 dev 42 12 addr(3) data.. 체크섬 F7.
            // 파트 파라미터 40 1x 15 볼륨·16 팬·21 코러스
            // 센드·22 리버브 센드(126회차 16번).
            if size >= 10, payload[0] == 0x41,
               payload[1] <= 0x1F, payload[2] == 0x42,
               payload[3] == 0x12, payload[4] == 0x40,
               (0x10...0x1F).contains(payload[5]) {
                let dataBytes = payload[7..<(size - 2)]
                let checksum = (Int(payload[4])
                    + Int(payload[5]) + Int(payload[6])
                    + dataBytes.reduce(0) { $0 + Int($1) }
                    + Int(payload[size - 2])) % 128
                guard checksum == 0,
                      let value = dataBytes.first,
                      value < 0x80 else { return }
                events.append(MidiEvent(
                    tick: tick, order: events.count,
                    status: 0xF2,
                    data1: Int(payload[5]) & 0x0F,
                    data2: Int(payload[6]),
                    tempo: Int(value), port: port,
                    channelPrefix: channelPrefix))
            }
        }
        var smpteOffsetSeconds = 0.0
        var smpteOffsetSeen = false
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
            // 포트 프리픽스·분할 SysEx 상태
            // (125회차 15번, 132회차 16번).
            var trackPort = 0
            var trackChannelPrefix: Int? = nil
            var pendingSysEx: [UInt8] = []
            var pendingSysExTick = 0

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
                    // 메타 타입은 0x80 미만이어야 한다
                    // (109회차).
                    guard type < 0x80 else { return nil }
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
                    if type == 0x21 {
                        // 포트 프리픽스: 16 이상도 다른
                        // 포트로 구분한다(145회차 14번).
                        guard size == 1 else { return nil }
                        trackPort = Int(bytes[cursor])
                    }
                    if type == 0x20 {
                        // 채널 프리픽스: 뒤 SysEx/메타가
                        // 속한 채널(145회차 15번).
                        guard size == 1,
                              bytes[cursor] < 16
                        else { return nil }
                        trackChannelPrefix =
                            Int(bytes[cursor])
                    }
                    if type == 0x51 {
                        // 템포 메타는 정확히 3바이트다(69회차).
                        // 템포 0은 조용히 무시하지 않고
                        // 거부한다(93회차).
                        guard size == 3 else { return nil }
                        let tempo = (Int(bytes[cursor]) << 16)
                            | (Int(bytes[cursor + 1]) << 8)
                            | Int(bytes[cursor + 2])
                        guard tempo > 0 else { return nil }
                        events.append(MidiEvent(
                            tick: tick, order: events.count,
                            status: 0xFF, data1: 0x51,
                            data2: 0, tempo: tempo))
                    }
                    if type == 0x54 {
                        // SMPTE 오프셋 메타(95회차). 5바이트:
                        // 시(프레임레이트 비트 포함)·분·초·
                        // 프레임·서브프레임.
                        guard size == 5 else { return nil }
                        // 틱 0의 첫 오프셋만 채택하고 범위도
                        // 검증한다. 오프셋 0도 본 것으로
                        // 기록한다(102회차).
                        if tick == 0, !smpteOffsetSeen {
                            smpteOffsetSeen = true
                            let hourByte = Int(bytes[cursor])
                            let rateCode = (hourByte >> 5) & 3
                            let fps = [24.0, 25.0, 29.97,
                                       30.0][rateCode]
                            let hour = hourByte & 0x1F
                            let minute = Int(bytes[cursor + 1])
                            let second = Int(bytes[cursor + 2])
                            let frame = Int(bytes[cursor + 3])
                            let subframe = Int(bytes[cursor + 4])
                            guard hour < 24, minute < 60,
                                  second < 60,
                                  Double(frame) < fps,
                                  subframe < 100
                            else { return nil }
                            smpteOffsetSeconds = Double(
                                (hour * 60 + minute) * 60
                                + second)
                                + Double(frame) / fps
                                + Double(subframe) / (fps * 100)
                        }
                    }
                    cursor += size
                    // 메타 뒤 러닝 스테이터스는 취소된다.
                    status = 0
                } else if status == 0xF0 || status == 0xF7 {
                    let size = readVLQ()
                    if failed || cursor + size > end { return nil }
                    let payload = Array(
                        bytes[cursor..<(cursor + size)])
                    if status == 0xF0 {
                        if payload.last == 0xF7 {
                            pendingSysEx = []
                            emitSysEx(
                                payload: payload, tick: tick,
                                port: trackPort,
                                channelPrefix:
                                    trackChannelPrefix ?? -1)
                            trackChannelPrefix = nil
                        } else {
                            // F7 종료 없는 F0은 분할 시작
                            // (132회차 16번).
                            pendingSysEx = payload
                            pendingSysExTick = tick
                        }
                    } else if !pendingSysEx.isEmpty {
                        pendingSysEx += payload
                        if payload.last == 0xF7 {
                            emitSysEx(
                                payload: pendingSysEx,
                                tick: pendingSysExTick,
                                port: trackPort,
                                channelPrefix:
                                    trackChannelPrefix ?? -1)
                            trackChannelPrefix = nil
                            pendingSysEx = []
                        }
                        guard pendingSysEx.count <= 4096
                        else { return nil }
                    }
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
                        data2: data2, tempo: 0,
                        port: trackPort))
                    trackChannelPrefix = nil
                }
                // 조작 .mid의 이벤트 폭증을 막는다(65회차).
                guard events.count <= 200_000 else { return nil }
                maxTick = max(maxTick, tick)
            }
        }
        // 선언 트랙 뒤 미지 청크는 건너뛰되(93회차),
        // 선언보다 많은 MTrk와 잘린 청크는 거부한다.
        while pos < bytes.count {
            guard pos + 8 <= bytes.count else { return nil }
            let chunkType = Array(bytes[pos..<(pos + 4)])
            let length = u32be(pos + 4)
            guard chunkType != Array("MTrk".utf8),
                  pos + 8 + length <= bytes.count
            else { return nil }
            pos += 8 + length
        }
        events.sort {
            ($0.tick, $0.order) < ($1.tick, $1.order)
        }

        var rawNotes: [RawNote] = []
        var tempoEvents: [(tick: Int, tempo: Int)] = [(0, 500_000)]
        // 채널 상태는 트랙마다 초기화하지 않는다. format 1에서
        // 같은 채널이 여러 트랙에 나뉘어도 프로그램/CC/활성
        // 노트가 이어진다(62회차).
        // 포트 256개×채널 16개(145회차 14번).
        var channels = [ChannelState](
            repeating: ChannelState(), count: 4096)
        var active: [Int: [Int]] = [:]
        // 노트오프 뒤 페달로 붙잡힌 노트와 그 사유(84·90회차).
        var held: Set<Int> = []
        var holdSustain: Set<Int> = []
        var holdSostenuto: Set<Int> = []
        var holdHold2: Set<Int> = []
        var sostenutoCaptured: Set<Int> = []
        var channelEvents: [[(tick: Int, order: Int,
                               snapshot: Snapshot)]] =
            Array(repeating: [], count: 4096)
        var polyEvents: [Int: [(tick: Int, order: Int,
                                 pressure: Double)]] = [:]
        // 폴리 애프터터치 리셋 지점(92회차). pitch -1은
        // 채널 전체 리셋이다.
        var polyResets: [(tick: Int, order: Int,
                           channel: Int, pitch: Int)] = []

        func snapshot(_ channel: Int) -> Snapshot {
            let state = channels[channel]
            return Snapshot(
                volume: state.volume * state.expression,
                pan: state.pan,
                bendSemitones: state.bendRaw * state.bendRange,
                modulation: state.modulation,
                chorus: state.chorus,
                pressure: state.pressure,
                reverb: state.reverb,
                softPedalFactor: state.softPedal ? 0.6 : 1,
                tremolo: state.tremolo,
                detuneCents: state.detuneCents,
                phaser: state.phaser,
                brightness: state.brightness,
                resonance: state.resonance,
                variation: state.variation,
                vibratoRate: state.vibratoRate,
                vibratoDepth: state.vibratoDepth,
                vibratoDelay: state.vibratoDelay,
                balance: max(-1, min(1, state.balance
                    + masterBalanceState)),
                breathFootFactor: state.breath * state.foot,
                tuningSemitones: state.coarseTuneSemitones
                    + state.fineTuneCents / 100
                    + masterCoarseSemitones
                    + masterFineCents / 100,
                attackScale: state.attackScale,
                releaseScale: state.releaseScale,
                decayScale: state.decayScale,
                masterVolume: masterVolumeState,
                modulationDepth: state.modulationDepth,
                effect1: state.effect1,
                effect2: state.effect2,
                generalPurpose: state.generalPurpose)
        }
        func recordEvent(channel: Int, tick: Int, order: Int) {
            usedChannels.insert(channel)
            channelEvents[channel].append(
                (tick: tick, order: order,
                 snapshot: snapshot(channel)))
        }
        func endHeld(channel: Int, tick: Int,
                     sustainReason: Bool) {
            let reasonSet = sustainReason
                ? holdSustain : holdSostenuto
            for index in reasonSet
            where rawNotes[index].channel == channel {
                if sustainReason {
                    holdSustain.remove(index)
                } else {
                    holdSostenuto.remove(index)
                }
                if !holdSustain.contains(index),
                   !holdSostenuto.contains(index) {
                    rawNotes[index].endTick = tick
                    held.remove(index)
                }
            }
        }
        func endAllHeld(channel: Int, tick: Int) {
            for index in held
            where rawNotes[index].channel == channel {
                rawNotes[index].endTick = tick
            }
            held = held.filter {
                rawNotes[$0].channel != channel
            }
            holdSustain = holdSustain.filter {
                rawNotes[$0].channel != channel
            }
            holdSostenuto = holdSostenuto.filter {
                rawNotes[$0].channel != channel
            }
            holdHold2 = holdHold2.filter {
                rawNotes[$0].channel != channel
            }
            sostenutoCaptured = sostenutoCaptured.filter {
                rawNotes[$0].channel != channel
            }
        }
        // RPN 파라미터 적용(85회차): 0,0 벤드 범위,
        // 0,1 미세 튜닝, 0,2 거친 튜닝.
        func applyParameter(channel: Int, tick: Int, order: Int) {
            guard channels[channel].dataEntryMSBSet
            else { return }
            let msb = channels[channel].dataEntryMSB
            let lsb = channels[channel].dataEntryLSB
            // GS NRPN 1,8~1,10 비브라토(126회차 15번).
            if channels[channel].parameterSelection == 2 {
                guard channels[channel].nrpnMSB == 1
                else { return }
                switch channels[channel].nrpnLSB {
                case 8:
                    channels[channel].vibratoRate = 5 * pow(
                        2, (Double(msb) - 64) / 64)
                case 9:
                    channels[channel].vibratoDepth = max(
                        0, (Double(msb) - 64) / 64)
                case 10:
                    channels[channel].vibratoDelay = max(
                        0, (Double(msb) - 64) / 64) * 0.5
                default:
                    return
                }
                recordEvent(channel: channel, tick: tick,
                            order: order)
                return
            }
            guard channels[channel].parameterSelection == 1,
                  channels[channel].rpnMSB == 0
            else { return }
            switch channels[channel].rpnLSB {
            case 0:
                channels[channel].bendRange = min(
                    24, Double(msb) + Double(lsb) / 100)
            case 1:
                let value = (msb << 7) | lsb
                channels[channel].fineTuneCents =
                    Double(value - 8192) / 8192 * 100
            case 2:
                channels[channel].coarseTuneSemitones =
                    Double(msb - 64)
            case 3:
                // 튜닝 프로그램 선택(142회차 16번).
                channels[channel].tuningProgram = msb
            case 4:
                channels[channel].tuningBank = msb
            case 5:
                // 모듈레이션 깊이 범위(128회차 13번).
                channels[channel].modulationDepth = min(
                    12, Double(msb) + Double(lsb) / 100)
            default:
                return
            }
            recordEvent(channel: channel, tick: tick, order: order)
        }

        // All Notes Off(105·108회차). 모드 변경도 같은
        // 부작용을 낸다. 페달이 붙잡은 노트는 남긴다.
        func allNotesOff(channel: Int, tick: Int,
                         order: Int) {
            for (key, indices) in active
            where key >> 8 == channel {
                for index in indices {
                    var isHeld = false
                    if channels[channel].sustain {
                        held.insert(index)
                        holdSustain.insert(index)
                        isHeld = true
                    }
                    if sostenutoCaptured.contains(index) {
                        held.insert(index)
                        holdSostenuto.insert(index)
                        isHeld = true
                    }
                    if channels[channel].hold2 {
                        held.insert(index)
                        holdHold2.insert(index)
                        isHeld = true
                    }
                    if !isHeld {
                        rawNotes[index].endTick = tick
                    }
                }
            }
            active = active.filter { $0.key >> 8 != channel }
            polyResets.append(
                (tick: tick, order: order,
                 channel: channel, pitch: -1))
        }

        for event in events {
            let tick = event.tick
            if event.status == 0xFF {
                tempoEvents.append((tick, event.tempo))
                continue
            }
            if event.isReset {
                // GM/GS/XG 리셋(83회차): 전 채널 초기화,
                // 활성·페달 노트 종료, 폴리 압력 리셋.
                for (key, indices) in active {
                    _ = key
                    for index in indices {
                        rawNotes[index].endTick = tick
                    }
                }
                active = [:]
                for index in held {
                    rawNotes[index].endTick = tick
                }
                held = []
                holdSustain = []
                holdSostenuto = []
                holdHold2 = []
                sostenutoCaptured = []
                channels = [ChannelState](
                    repeating: ChannelState(), count: 4096)
                masterVolumeState = 1
                masterFineCents = 0
                masterCoarseSemitones = 0
                masterBalanceState = 0
                singleNoteTuning = [:]
                for channel in usedChannels.sorted() {
                    polyResets.append(
                        (tick: tick, order: event.order,
                         channel: channel, pitch: -1))
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                }
                continue
            }
            if event.status == 0xF1 {
                // 마스터 볼륨(125회차 16번).
                masterVolumeState =
                    Double(event.tempo) / 16383
                for channel in usedChannels.sorted() {
                    recordEvent(channel: channel,
                                tick: tick,
                                order: event.order)
                }
                continue
            }
            if event.status == 0xF3 {
                // 마스터 밸런스·튜닝(142·143회차).
                switch event.data1 {
                case 0x02:
                    masterBalanceState = max(-1, min(1,
                        Double(event.tempo - 8192) / 8192))
                case 0x03:
                    masterFineCents =
                        Double(event.tempo - 8192) / 8192 * 100
                case 0x04:
                    // 거친 튜닝은 MSB가 반음 단위다.
                    masterCoarseSemitones =
                        Double((event.tempo >> 7) - 64)
                default:
                    break
                }
                for channel in usedChannels.sorted() {
                    recordEvent(channel: channel,
                                tick: tick,
                                order: event.order)
                }
                continue
            }
            if event.status == 0xF6 {
                // 단일 노트 튜닝(144회차 16번).
                singleNoteTuning[
                    (event.data1 << 8) | event.data2] =
                    Double(event.tempo) / 1000
                continue
            }
            if event.status == 0xF7 {
                // XG 멀티 파트(144회차 15번). 채널
                // 프리픽스가 있으면 그 채널이 우선한다.
                let part = event.channelPrefix >= 0
                    ? event.channelPrefix
                    : event.data1 % 16
                let channel = event.port * 16 + part
                switch event.data2 {
                case 0x0B:
                    channels[channel].volumeMSB = event.tempo
                    channels[channel].volumeLSB = 0
                case 0x0C:
                    channels[channel].panMSB = event.tempo
                    channels[channel].panLSB = 0
                case 0x0E:
                    channels[channel].chorus =
                        Double(event.tempo) / 127
                case 0x0F:
                    channels[channel].reverb =
                        Double(event.tempo) / 127
                default:
                    continue
                }
                recordEvent(channel: channel, tick: tick,
                            order: event.order)
                continue
            }
            if event.status == 0xF2 {
                // GS DT1 파트 파라미터(126회차 16번).
                let channel = event.port * 16
                    + (event.channelPrefix >= 0
                       ? event.channelPrefix : event.data1)
                switch event.data2 {
                case 0x15:
                    channels[channel].volumeMSB = event.tempo
                    channels[channel].volumeLSB = 0
                case 0x16:
                    channels[channel].panMSB = event.tempo
                    channels[channel].panLSB = 0
                case 0x21:
                    channels[channel].chorus =
                        Double(event.tempo) / 127
                case 0x22:
                    channels[channel].reverb =
                        Double(event.tempo) / 127
                default:
                    continue
                }
                recordEvent(channel: channel, tick: tick,
                            order: event.order)
                continue
            }
            let kind = event.status & 0xF0
            // 포트×채널 합성 키(125회차 15번).
            let channel = event.port * 16
                + Int(event.status & 0x0F)
            let data1 = event.data1
            let data2 = event.data2
            switch kind {
            case 0x90 where data2 > 0:
                // 노트 상한(65회차). 원본 MIDI 폴백 곡은
                // 이보다 훨씬 적다.
                guard rawNotes.count < 50_000 else { return nil }
                // 모노 모드(CC126)에서는 앞 노트를 끊는다
                // (95회차).
                if channels[channel].mono {
                    for (key, indices) in active
                    where key >> 8 == channel {
                        for index in indices {
                            rawNotes[index].endTick = tick
                        }
                    }
                    active = active.filter {
                        $0.key >> 8 != channel
                    }
                }
                var glideFrom: Double? = nil
                var glideTime = 0.0
                if channels[channel].portamentoOn {
                    let source = channels[channel]
                        .portamentoSource
                        ?? channels[channel].lastPitch
                    if let source, source != data1 {
                        glideFrom = Double(source)
                        glideTime = 0.05
                            + Double(channels[channel]
                                .portamentoTime) / 127 * 0.95
                    }
                }
                channels[channel].portamentoSource = nil
                channels[channel].lastPitch = data1
                usedChannels.insert(channel)
                // CC88 하위 비트(126회차 14번).
                let velocity = min(127, Double(data2)
                    + Double(channels[channel]
                        .velocityPrefix ?? 0) / 128)
                channels[channel].velocityPrefix = nil
                let note = RawNote(
                    startTick: tick, endTick: tick,
                    startOrder: event.order,
                    channel: channel,
                    program: channels[channel].program,
                    pitch: data1, velocity: velocity,
                    initial: snapshot(channel),
                    bank: (channels[channel].bankMSB << 7)
                        | channels[channel].bankLSB,
                    glideFromPitch: glideFrom,
                    glideTime: glideTime,
                    legato: channels[channel].legato,
                    noteTuningSemitones: singleNoteTuning[
                        ((channels[channel].tuningProgram
                          ?? channels[channel].program) << 8)
                        | data1] ?? 0)
                rawNotes.append(note)
                active[(channel << 8) | data1, default: []]
                    .append(rawNotes.count - 1)
            case 0x80, 0x90:
                let key = (channel << 8) | data1
                polyResets.append(
                    (tick: tick, order: event.order,
                     channel: channel, pitch: data1))
                if var indices = active[key], !indices.isEmpty {
                    let index = indices.removeFirst()
                    active[key] = indices
                    rawNotes[index].releaseVelocity =
                        kind == 0x80 ? data2 : 64
                    var isHeld = false
                    if channels[channel].sustain {
                        held.insert(index)
                        holdSustain.insert(index)
                        isHeld = true
                    }
                    if sostenutoCaptured.contains(index) {
                        held.insert(index)
                        holdSostenuto.insert(index)
                        isHeld = true
                    }
                    // Hold 2(CC69)도 별도 사유로 붙잡는다
                    // (108회차).
                    if channels[channel].hold2 {
                        held.insert(index)
                        holdHold2.insert(index)
                        isHeld = true
                    }
                    if !isHeld {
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
                channels[channel].pressure = Double(data1) / 127
                recordEvent(channel: channel, tick: tick,
                            order: event.order)
            case 0xB0:
                switch data1 {
                case 0:
                    channels[channel].bankMSB = data2
                case 32:
                    channels[channel].bankLSB = data2
                case 1:
                    channels[channel].modulationMSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 33:
                    channels[channel].modulationLSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 2:
                    channels[channel].breathMSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 34:
                    // 브레스 LSB(105회차).
                    channels[channel].breathLSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 4:
                    channels[channel].footMSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 36:
                    channels[channel].footLSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 5:
                    channels[channel].portamentoTime = data2
                case 6:
                    channels[channel].dataEntryMSB = data2
                    channels[channel].dataEntryMSBSet = true
                    applyParameter(channel: channel, tick: tick,
                                   order: event.order)
                case 38:
                    channels[channel].dataEntryLSB = data2
                    applyParameter(channel: channel, tick: tick,
                                   order: event.order)
                case 96, 97:
                    // 데이터 증감(84회차).
                    if channels[channel].dataEntryMSBSet {
                        let delta = data1 == 96 ? 1 : -1
                        channels[channel].dataEntryMSB = max(
                            0, min(127, channels[channel]
                                .dataEntryMSB + delta))
                        applyParameter(
                            channel: channel, tick: tick,
                            order: event.order)
                    }
                case 7:
                    channels[channel].volumeMSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 39:
                    channels[channel].volumeLSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 8:
                    channels[channel].balanceMSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 40:
                    channels[channel].balanceLSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 10:
                    channels[channel].panMSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 42:
                    channels[channel].panLSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 11:
                    channels[channel].expressionMSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 43:
                    channels[channel].expressionLSB = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 12, 13, 44, 45:
                    // 이펙트 컨트롤 1/2와 LSB
                    // (138회차 16번).
                    switch data1 {
                    case 12:
                        channels[channel].effect1MSB = data2
                    case 44:
                        channels[channel].effect1LSB = data2
                    case 13:
                        channels[channel].effect2MSB = data2
                    default:
                        channels[channel].effect2LSB = data2
                    }
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 16, 17, 18, 19, 48, 49, 50, 51:
                    // 범용 컨트롤러 1~4와 LSB.
                    if data1 < 32 {
                        channels[channel]
                            .generalPurposeMSB[data1 - 16] = data2
                    } else {
                        channels[channel]
                            .generalPurposeLSB[data1 - 48] = data2
                        if channels[channel]
                            .generalPurposeMSB[data1 - 48]
                            == nil {
                            channels[channel]
                                .generalPurposeMSB[data1 - 48]
                                = 64
                        }
                    }
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 80, 81, 82, 83:
                    // 범용 컨트롤러 5~8(스위치).
                    channels[channel]
                        .generalPurposeMSB[data1 - 76] = data2
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 64:
                    channels[channel].sustain = data2 >= 64
                    if !channels[channel].sustain {
                        endHeld(channel: channel, tick: tick,
                                sustainReason: true)
                    }
                case 65:
                    channels[channel].portamentoOn = data2 >= 64
                case 66:
                    // 소스테누토(84회차): 눌린 시점에 울리는
                    // 노트만 붙잡는다.
                    // 켜진 채 값만 바뀌면 그 사이 시작한
                    // 노트까지 캡처하지 않는다. 꺼짐→켜짐
                    // 전이에서만 캡처한다(177회차 13번).
                    let wasSostenuto =
                        channels[channel].sostenuto
                    channels[channel].sostenuto = data2 >= 64
                    if channels[channel].sostenuto,
                       !wasSostenuto {
                        for (key, indices) in active
                        where key >> 8 == channel {
                            for index in indices {
                                sostenutoCaptured.insert(index)
                            }
                        }
                    } else if !channels[channel].sostenuto {
                        sostenutoCaptured =
                            sostenutoCaptured.filter {
                                rawNotes[$0].channel != channel
                            }
                        endHeld(channel: channel, tick: tick,
                                sustainReason: false)
                    }
                case 67:
                    channels[channel].softPedal = data2 >= 64
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 68:
                    channels[channel].legato = data2 >= 64
                case 69:
                    // Hold 2 페달(108회차).
                    channels[channel].hold2 = data2 >= 64
                    if !channels[channel].hold2 {
                        for index in holdHold2
                        where rawNotes[index].channel
                            == channel {
                            holdHold2.remove(index)
                            if !holdSustain.contains(index),
                               !holdSostenuto.contains(index) {
                                rawNotes[index].endTick = tick
                                held.remove(index)
                            }
                        }
                    }
                case 70:
                    channels[channel].variation =
                        (Double(data2) - 64) / 64
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 71:
                    channels[channel].resonance =
                        Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 72:
                    channels[channel].releaseScale = pow(
                        2, (Double(data2) - 64) / 32)
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 73:
                    channels[channel].attackScale = pow(
                        2, (Double(data2) - 64) / 32)
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 74:
                    channels[channel].brightness =
                        Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 75:
                    channels[channel].decayScale = pow(
                        2, (Double(data2) - 64) / 32)
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 76:
                    channels[channel].vibratoRate = 5 * pow(
                        2, (Double(data2) - 64) / 64)
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 77:
                    channels[channel].vibratoDepth = max(
                        0, (Double(data2) - 64) / 64)
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 78:
                    channels[channel].vibratoDelay = max(
                        0, (Double(data2) - 64) / 64) * 0.5
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 79:
                    channels[channel].variation =
                        (Double(data2) - 64) / 64
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 84:
                    channels[channel].portamentoSource = data2
                case 88:
                    // 고해상도 벨로시티 프리픽스
                    // (126회차 14번).
                    channels[channel].velocityPrefix = data2
                case 91:
                    channels[channel].reverb = Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 92:
                    channels[channel].tremolo =
                        Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 93:
                    channels[channel].chorus = Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 94:
                    channels[channel].detuneCents =
                        Double(data2) - 64
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 95:
                    channels[channel].phaser =
                        Double(data2) / 127
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 98, 99:
                    // NRPN 선택. RPN 데이터 엔트리와 섞지
                    // 않는다(75회차, 126회차 15번).
                    if data1 == 99 {
                        channels[channel].nrpnMSB = data2
                    } else {
                        channels[channel].nrpnLSB = data2
                    }
                    channels[channel].parameterSelection = 2
                    channels[channel].dataEntryMSBSet = false
                    channels[channel].dataEntryLSB = 0
                case 100:
                    channels[channel].rpnLSB = data2
                    channels[channel].parameterSelection = 1
                    channels[channel].dataEntryMSBSet = false
                    // 선택 변경 시 LSB 잔류를 지운다
                    // (101회차).
                    channels[channel].dataEntryLSB = 0
                case 101:
                    channels[channel].rpnMSB = data2
                    channels[channel].parameterSelection = 1
                    channels[channel].dataEntryMSBSet = false
                    // 선택 변경 시 LSB 잔류를 지운다
                    // (101회차).
                    channels[channel].dataEntryLSB = 0
                case 120:
                    // 값 0일 때만 실행한다(103회차).
                    guard data2 == 0 else { break }
                    // All Sound Off(90회차): 페달 노트까지
                    // 즉시 끊는다.
                    for (key, indices) in active
                    where key >> 8 == channel {
                        for index in indices {
                            rawNotes[index].endTick = tick
                        }
                    }
                    active = active.filter {
                        $0.key >> 8 != channel
                    }
                    endAllHeld(channel: channel, tick: tick)
                    polyResets.append(
                        (tick: tick, order: event.order,
                         channel: channel, pitch: -1))
                case 123:
                    guard data2 == 0 else { break }
                    allNotesOff(channel: channel, tick: tick,
                                order: event.order)
                case 121:
                    // Reset All Controllers(62회차). 서스테인
                    // 중인 노트도 페달 해제처럼 끝낸다(66회차).
                    var fresh = ChannelState()
                    fresh.program = channels[channel].program
                    fresh.bankMSB = channels[channel].bankMSB
                    fresh.bankLSB = channels[channel].bankLSB
                    fresh.mono = channels[channel].mono
                    fresh.omni = channels[channel].omni
                    fresh.localControl =
                        channels[channel].localControl
                    // 볼륨·팬·밸런스·코러스·리버브는 CC121로
                    // 초기화하지 않는다(103회차).
                    fresh.volumeMSB = channels[channel].volumeMSB
                    fresh.volumeLSB = channels[channel].volumeLSB
                    fresh.expressionMSB =
                        channels[channel].expressionMSB
                    fresh.expressionLSB =
                        channels[channel].expressionLSB
                    fresh.panMSB = channels[channel].panMSB
                    fresh.panLSB = channels[channel].panLSB
                    fresh.balanceMSB =
                        channels[channel].balanceMSB
                    fresh.balanceLSB =
                        channels[channel].balanceLSB
                    fresh.chorus = channels[channel].chorus
                    fresh.reverb = channels[channel].reverb
                    channels[channel] = fresh
                    endAllHeld(channel: channel, tick: tick)
                    polyResets.append(
                        (tick: tick, order: event.order,
                         channel: channel, pitch: -1))
                    recordEvent(channel: channel, tick: tick,
                                order: event.order)
                case 122:
                    channels[channel].localControl = data2 >= 64
                case 124:
                    // 모드 메시지는 값 0, 모노는 채널 수로
                    // 해석하고 All Notes Off 부작용을 낸다
                    // (103·105회차).
                    guard data2 == 0 else { break }
                    channels[channel].omni = false
                    allNotesOff(channel: channel, tick: tick,
                                order: event.order)
                case 125:
                    guard data2 == 0 else { break }
                    channels[channel].omni = true
                    allNotesOff(channel: channel, tick: tick,
                                order: event.order)
                case 126:
                    guard data2 <= 16 else { break }
                    channels[channel].mono = true
                    allNotesOff(channel: channel, tick: tick,
                                order: event.order)
                case 127:
                    guard data2 == 0 else { break }
                    channels[channel].mono = false
                    allNotesOff(channel: channel, tick: tick,
                                order: event.order)
                default:
                    break
                }
            case 0xC0:
                channels[channel].program = data1
            case 0xE0:
                let value = (data2 << 7) | data1
                channels[channel].bendRaw =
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
        for index in held
        where rawNotes[index].endTick <= rawNotes[index].startTick {
            rawNotes[index].endTick = max(
                maxTick, rawNotes[index].startTick + 1)
        }
        // 오픈 하이햇은 다음 클로즈드/페달 하이햇에서
        // 끊긴다(83회차).
        // 같은 포트·채널의 하이햇만 서로 끊는다
        // (140회차 15번).
        // 같은 틱이라도 오픈 하이햇 뒤 순서로 온
        // 클로즈드/페달 하이햇은 초크한다. 틱만으로
        // 거르면 같은 틱 클로저가 빠진다(177회차 14번).
        var hatClosersByChannel:
            [Int: [(tick: Int, order: Int)]] = [:]
        for note in rawNotes
        where note.channel % 16 == 9
            && (note.pitch == 42 || note.pitch == 44) {
            hatClosersByChannel[note.channel, default: []]
                .append((tick: note.startTick,
                         order: note.startOrder))
        }
        for index in rawNotes.indices
        where rawNotes[index].channel % 16 == 9
            && rawNotes[index].pitch == 46 {
            let closers = (hatClosersByChannel[
                rawNotes[index].channel] ?? []).sorted {
                ($0.tick, $0.order) < ($1.tick, $1.order)
            }
            if let closer = closers.first(where: {
                $0.tick > rawNotes[index].startTick
                    || ($0.tick == rawNotes[index].startTick
                        && $0.order
                            > rawNotes[index].startOrder)
            }), closer.tick < rawNotes[index].endTick {
                rawNotes[index].endTick = closer.tick
            }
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

        func point(time: Double, _ snap: Snapshot)
            -> ControlPoint {
            ControlPoint(
                time: time, volume: snap.volume, pan: snap.pan,
                bendSemitones: snap.bendSemitones,
                modulation: snap.modulation, chorus: snap.chorus,
                pressure: snap.pressure, reverb: snap.reverb,
                softPedalFactor: snap.softPedalFactor,
                tremolo: snap.tremolo,
                detuneCents: snap.detuneCents,
                phaser: snap.phaser, brightness: snap.brightness,
                resonance: snap.resonance,
                variation: snap.variation,
                vibratoRate: snap.vibratoRate,
                vibratoDepth: snap.vibratoDepth,
                vibratoDelay: snap.vibratoDelay,
                balance: snap.balance,
                breathFootFactor: snap.breathFootFactor,
                tuningSemitones: snap.tuningSemitones,
                attackScale: snap.attackScale,
                releaseScale: snap.releaseScale,
                decayScale: snap.decayScale,
                masterVolume: snap.masterVolume,
                modulationDepth: snap.modulationDepth,
                effect1: snap.effect1, effect2: snap.effect2,
                generalPurpose: snap.generalPurpose)
        }
        // polyResets를 채널·피치별로 묶어 노트마다
        // 전수 filter하지 않는다(132회차 13번).
        var polyResetOrders: [Int: [Int]] = [:]
        for reset in polyResets {
            polyResetOrders[
                (reset.channel << 9) | (reset.pitch + 1),
                default: []].append(reset.order)
        }
        for key in polyResetOrders.keys {
            polyResetOrders[key]?.sort()
        }
        func lastResetOrder(channel: Int, pitch: Int,
                            before order: Int) -> Int {
            var best = -1
            for key in [(channel << 9) | 0,
                        (channel << 9) | (pitch + 1)] {
                guard let orders = polyResetOrders[key]
                else { continue }
                var low = 0
                var high = orders.count
                while low < high {
                    let mid = (low + high) / 2
                    if orders[mid] < order {
                        low = mid + 1
                    } else {
                        high = mid
                    }
                }
                if low > 0 { best = max(best, orders[low - 1]) }
            }
            return best
        }
        var notes: [Note] = []
        var totalControlPoints = 0
        for raw in rawNotes {
            // SMPTE 오프셋만큼 전체를 민다(95회차).
            let start = secondsAt(raw.startTick)
                + smpteOffsetSeconds
            var end = secondsAt(raw.endTick)
                + smpteOffsetSeconds
            if end <= start { end = start + 0.05 }
            var points: [ControlPoint] = [
                point(time: start, raw.initial)]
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
                points.append(point(
                    time: secondsAt(event.tick)
                        + smpteOffsetSeconds,
                    event.snapshot))
            }
            while channelIndex < channelList.count
                    || polyIndex < poly.count {
                let channelEvent = channelIndex < channelList.count
                    ? channelList[channelIndex] : nil
                let polyEvent = polyIndex < poly.count
                    ? poly[polyIndex] : nil
                // 릴리스 구간 제어 변경도 반영한다
                // (101회차). 종료 뒤 두 박자까지 본다.
                let releaseEndTick = raw.endTick
                    + (division & 0x8000 == 0
                       ? division * 2 : 960)
                let channelInRange = channelEvent.map {
                    $0.tick <= releaseEndTick
                        && $0.order > raw.startOrder
                } ?? false
                let polyInRange = polyEvent.map {
                    $0.tick <= releaseEndTick
                        && $0.order > raw.startOrder
                } ?? false
                if !channelInRange && !polyInRange { break }
                if polyInRange,
                   !channelInRange
                    || (polyEvent!.tick, polyEvent!.order)
                        < (channelEvent!.tick,
                           channelEvent!.order) {
                    var polySnapshot = current
                    polySnapshot.pressure = polyEvent!.pressure
                    points.append(point(
                        time: secondsAt(polyEvent!.tick)
                            + smpteOffsetSeconds,
                        polySnapshot))
                    polyIndex += 1
                } else if channelInRange {
                    appendChannelPoint(channelEvent!)
                    channelIndex += 1
                } else {
                    break
                }
            }
            // 노트온 전 폴리 애프터터치가 초기 압력에
            // 들어간다(81회차). 단 노트오프/CC121/리셋
            // 뒤의 옛 압력은 버린다(92회차).
            var initialPoly: Double?
            var initialPolyOrder = -1
            if polyLow > 0 {
                initialPoly = poly[polyLow - 1].pressure
                initialPolyOrder = poly[polyLow - 1].order
            }
            var sameTick = polyLow
            while sameTick < poly.count,
                  poly[sameTick].tick == raw.startTick,
                  poly[sameTick].order < raw.startOrder {
                initialPoly = poly[sameTick].pressure
                initialPolyOrder = poly[sameTick].order
                sameTick += 1
            }
            let lastResetOrder = lastResetOrder(
                channel: raw.channel, pitch: raw.pitch,
                before: raw.startOrder)
            if let initialPoly,
               initialPolyOrder > lastResetOrder {
                points[0].pressure = initialPoly
            }
            // 단일 노트 튜닝을 전 컨트롤 포인트에 얹는다.
            if raw.noteTuningSemitones != 0 {
                for index in points.indices {
                    points[index].tuningSemitones +=
                        raw.noteTuningSemitones
                }
            }
            points.sort { $0.time < $1.time }
            // 컨트롤 포인트 총량 상한(129회차 16번).
            totalControlPoints += points.count
            guard totalControlPoints <= 2_000_000
            else { return nil }
            notes.append(Note(
                start: start, end: end, channel: raw.channel,
                program: raw.program, pitch: raw.pitch,
                velocity: raw.velocity, controls: points,
                bank: raw.bank,
                releaseVelocity: raw.releaseVelocity,
                glideFromPitch: raw.glideFromPitch,
                glideTime: raw.glideTime,
                legato: raw.legato,
                order: raw.startOrder))
        }
        return notes
    }
}
