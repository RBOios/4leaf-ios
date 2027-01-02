import Combine
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Compression

// 4LEAF iOS 오프라인 네이티브 재구현 - 앱 뼈대
// 빌드 #76 오류 수정본 표식: chroma 호출은 .green/.purple만 쓴다.
// dice.pak(4LPK) 불러오기, 맵 목록, 보드 렌더링, 규칙 엔진 1단계 연결.
// 게임 로직은 GameEngine.swift에 UI와 분리되어 있고, 플레이어는
// 사람/컴퓨터/원격으로 교체할 수 있다.

@main
struct FourLeafApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = ArchiveStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .environment(\.layoutDirection, .leftToRight)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .onChange(of: scenePhase) { phase in
                    GameLogStore.record(
                        "앱 상태: \(String(describing: phase))")
                    // 자동 잠금 해제는 보드 화면에서만 켠다.
                    // 맵 목록·파티 선택에서 방치하면 화면이
                    // 꺼지는 편이 맞다.
                    if phase != .active {
                        UIApplication.shared
                            .isIdleTimerDisabled = false
                    }
                }
        }
    }
}

// MARK: - 데이터 모델 (UI와 분리)

struct MapInfo: Identifiable, Hashable {
    let id: Int
    let category: Int
    let name: String
    let descriptions: [String]
}

struct TileType: Hashable {
    let file: String
    let name: String
}

struct MapObject: Hashable {
    let x: Int
    let y: Int
    let objectID: Int
    let value: Int
}

struct MapData {
    let width: Int
    let height: Int
    let tiles: [TileType]
    let cells: [String] // width*height, 빈 셀은 ""
    let objects: [MapObject]

    func tileFile(forName name: String) -> String? {
        tiles.first(where: { $0.name == name })?.file
    }

    // 보드 배치: 육각 타일(145x97) 중심 간격.
    // 스프라이트 전체 실루엣(옆면 포함)이 아니라
    // 윗면 육각형이 맞물리는 기준이다. 윗면 꼭짓점은
    // (40,0)-(104,0)-(144,40.5)-(104,81)-(40,81)-
    // (0,40.5)이고, 아래 16px은 옆면이다. 대각 이웃과
    // 빗변을 정확히 공유하는 중심 간격은 (104,40.5),
    // 위/아래 이웃은 (0,81)이다. 사용자가 타일
    // 스프라이트를 직접 맞춰 보여준 샘플(sample01~03)
    // 실측도 대각 (104,40~41)·위/아래 (0,80~81)로
    // 이 값과 일치한다(2026-12-25). 실루엣 높이
    // 97의 절반인 48로 잡으면 윗면 사이에 옆면과
    // 배경이 벌어져 타일이 떠 보인다.
    // 중심 = ((x-y)*104, (x+y)*40.5), 스프라이트는
    // 중심+앵커(-72,-48) 위치에 그린다.
    static func center(x: Int, y: Int) -> CGPoint {
        CGPoint(x: CGFloat(x - y) * 104,
                y: CGFloat(x + y) * 40.5)
    }
}

enum ArchiveError: Error, LocalizedError {
    case badMagic
    case unsupportedVersion(Int)
    case truncated
    case entryNotFound(String)
    case inflateFailed(String)
    case crcMismatch(String)
    case parseFailed(String)

    var errorDescription: String? {
        switch self {
        case .badMagic: return "dice.pak 형식이 아니야 (4LPK 매직 없음)"
        case .unsupportedVersion(let v): return "지원하지 않는 PAK 버전이야: \(v)"
        case .truncated: return "파일이 잘려 있어"
        case .entryNotFound(let n): return "항목을 찾을 수 없어: \(n)"
        case .inflateFailed(let n): return "압축 해제에 실패했어: \(n)"
        case .crcMismatch(let n): return "CRC가 맞지 않아: \(n)"
        case .parseFailed(let m): return "데이터 해석에 실패했어: \(m)"
        }
    }
}

// MARK: - 바이트 읽기 도우미

extension Data {
    func u16(at offset: Int) -> Int {
        Int(self[offset]) | (Int(self[offset + 1]) << 8)
    }
    func i16(at offset: Int) -> Int {
        let v = u16(at: offset)
        return v >= 0x8000 ? v - 0x10000 : v
    }
    func u32(at offset: Int) -> Int {
        Int(self[offset]) | (Int(self[offset + 1]) << 8)
            | (Int(self[offset + 2]) << 16) | (Int(self[offset + 3]) << 24)
    }
    func i32(at offset: Int) -> Int {
        let v = u32(at: offset)
        return v >= 0x8000_0000 ? v - 0x1_0000_0000 : v
    }
    func u64(at offset: Int) -> Int {
        // 상위 워드가 크면 Int 오버플로 트랩이 나므로
        // 범위 검사가 거부할 큰 값으로 포화시킨다.
        let high = u32(at: offset + 4)
        if high > 0x7FFF_FFFF { return Int.max }
        return u32(at: offset) | (high << 32)
    }
}

// CP949는 CFStringEncodings.dosKorean으로 CFString을 직접 만든다.
// String.Encoding 변환 경유는 외부 인코딩에서 동작이 보장되지 않는다.
func cString(_ data: Data, at offset: Int, length: Int) -> String {
    guard offset >= 0, offset < data.count, length > 0
    else { return "" }
    let endBound = min(data.count, offset + length)
    let slice = data[offset..<endBound]
    let end = slice.firstIndex(of: 0) ?? slice.endIndex
    let bytes = [UInt8](slice[..<end])
    guard !bytes.isEmpty else { return "" }
    let cfString = CFStringCreateWithBytes(
        nil, bytes, bytes.count,
        CFStringEncoding(CFStringEncodings.dosKorean.rawValue), false)
    return (cfString as String?) ?? ""
}

// MARK: - 4LPK 아카이브

struct ArchiveEntry {
    let offset: Int
    let compressedSize: Int
    let size: Int
    let crc: UInt32
}

final class DiceArchive {
    let fileName: String
    // 항목 이름/크기/CRC로 만든 지문. 이어하기 저장이 지금 pak과
    // 같은 데이터에서 만들어졌는지 확인하는 데 쓴다.
    let fingerprint: String
    // 248-3: 런처에서 대조할 수 있게 파일 크기도 남긴다.
    let byteCount: Int
    private let data: Data
    private let entries: [String: ArchiveEntry]
    var entryCount: Int { entries.count }
    var entryNames: [String] { entries.keys.sorted() }

    init(data: Data, fileName: String) throws {
        guard data.count >= 12 else { throw ArchiveError.truncated }
        guard data[0] == 0x34, data[1] == 0x4C, data[2] == 0x50, data[3] == 0x4B else {
            throw ArchiveError.badMagic // "4LPK"
        }
        let version = data.u32(at: 4)
        guard version == 1 else { throw ArchiveError.unsupportedVersion(version) }
        let count = data.u32(at: 8)
        guard count >= 1, count <= 10000, data.count <= 200_000_000 else {
            throw ArchiveError.truncated
        }
        var pos = 12
        var entries: [String: ArchiveEntry] = [:]
        var foldedNames: Set<String> = []
        var totalSize = 0
        for _ in 0..<count {
            guard pos + 2 <= data.count else { throw ArchiveError.truncated }
            let nameLength = data.u16(at: pos)
            pos += 2
            guard pos + nameLength + 28 <= data.count else { throw ArchiveError.truncated }
            guard nameLength > 0, nameLength <= 256,
                  let name = String(bytes: data[pos..<(pos + nameLength)], encoding: .utf8),
                  !name.isEmpty, entries[name] == nil,
                  Self.isValidEntryPath(name),
                  !foldedNames.contains(Self.foldedName(name)) else {
                throw ArchiveError.truncated
            }
            foldedNames.insert(Self.foldedName(name))
            pos += nameLength
            let entry = ArchiveEntry(
                offset: data.u64(at: pos),
                compressedSize: data.u64(at: pos + 8),
                size: data.u64(at: pos + 16),
                crc: UInt32(data.u32(at: pos + 24)))
            pos += 28
            // 조작된 pak의 거대 할당/범위 밖 오프셋 방지.
            // 압축크기 0 항목과 해제 총량 상한을 Python
            // read_4lpk와 같이 본다(88·89회차). 현재 pak
            // 해제 총량은 재포장 때마다 달라진다(104회차).
            // 0바이트 항목은 거부한다(123회차 13번 앱 쪽).
            guard entry.offset >= 0, entry.compressedSize > 0,
                  entry.size > 0, entry.size <= 64_000_000,
                  entry.offset <= data.count,
                  entry.compressedSize <= data.count - entry.offset else {
                throw ArchiveError.truncated
            }
            totalSize += entry.size
            guard totalSize <= 256_000_000 else {
                throw ArchiveError.truncated
            }
            entries[name] = entry
        }
        // Python read_4lpk와 같은 배치 검증(65회차): 데이터
        // 구간은 인덱스 뒤부터 파일 끝까지 겹침·간격·말미
        // 쓰레기 없이 이어져야 한다. 같은 바이트 공유나
        // 인덱스를 가리키는 항목도 여기서 걸린다.
        var cursor = pos
        for entry in entries.values.sorted(
            by: { $0.offset < $1.offset }) {
            guard entry.offset == cursor,
                  entry.offset + entry.compressedSize
                    <= data.count else {
                throw ArchiveError.truncated
            }
            cursor = entry.offset + entry.compressedSize
        }
        guard cursor == data.count else {
            throw ArchiveError.truncated
        }
        self.data = data
        self.byteCount = data.count
        self.entries = entries
        self.fileName = fileName
        let summary = entries.keys.sorted().map { name in
            let entry = entries[name]!
            return "\(name):\(entry.size):\(entry.crc)"
        }.joined(separator: "|")
        self.fingerprint = String(format: "%08x", crc32(Data(summary.utf8)))
    }

    // Python casefold와 같은 접기(83회차). lowercased만으로는
    // ß/ss 쌍을 구분해 pack이 거부한 pak을 앱만 받았다.
    private static func foldedName(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "ß", with: "ss")
            .replacingOccurrences(of: "ﬀ", with: "ff")
            .replacingOccurrences(of: "ﬁ", with: "fi")
            .replacingOccurrences(of: "ﬂ", with: "fl")
            .replacingOccurrences(of: "ﬃ", with: "ffi")
            .replacingOccurrences(of: "ﬄ", with: "ffl")
            // ſ/s, ﬅ·ﬆ/st, ς/σ도 Python casefold와
            // 같게 접는다(99·109회차).
            .replacingOccurrences(of: "ſ", with: "s")
            .replacingOccurrences(of: "ﬅ", with: "st")
            .replacingOccurrences(of: "ﬆ", with: "st")
            .replacingOccurrences(of: "ς", with: "σ")
            // 아르메니아 리거처(123회차 10번).
            .replacingOccurrences(of: "ﬓ", with: "մն")
            .replacingOccurrences(of: "ﬔ", with: "մե")
            .replacingOccurrences(of: "ﬕ", with: "մի")
            .replacingOccurrences(of: "ﬖ", with: "վն")
            .replacingOccurrences(of: "ﬗ", with: "մխ")
    }

    // 항목 경로 검증. pack_dice._validate_item_path와 같은
    // 규칙이다: ../·//·역슬래시·NUL·숨김·끝 공백 거부.
    private static func isValidEntryPath(_ name: String) -> Bool {
        if name.isEmpty || name.contains("\\") { return false }
        // NFC가 아닌 이름은 Python pack 쪽과 같은 규칙으로
        // 거부한다(77회차).
        if name != name.precomposedStringWithCanonicalMapping {
            return false
        }
        let parts = name.split(separator: "/",
                               omittingEmptySubsequences: false)
        if parts.contains(where: { $0.isEmpty }) { return false }
        for part in parts {
            let text = String(part)
            if text == "." || text == ".."
                || text.hasPrefix(".")
                || text.hasSuffix(".")
                || text != text.trimmingCharacters(
                    in: .whitespaces) {
                return false
            }
            // Windows 예약명·금지 문자를 Python과 같이
            // 거부한다(139회차 12번).
            if text.contains(where: {
                "<>\"?*".contains($0)
            }) {
                return false
            }
            let stem = text.split(
                separator: ".", maxSplits: 1,
                omittingEmptySubsequences: false
            ).first.map(String.init) ?? text
            let upperStem = stem.uppercased()
            let reserved: Set<String> = [
                "CON", "PRN", "AUX", "NUL",
                "CONIN$", "CONOUT$",
            ]
            if reserved.contains(upperStem) {
                return false
            }
            if upperStem.count == 4,
               upperStem.hasPrefix("COM")
                   || upperStem.hasPrefix("LPT"),
               let last = upperStem.last,
               "123456789\u{00B9}\u{00B2}\u{00B3}"
                   .contains(last) {
                return false
            }
            if text.unicodeScalars.contains(where: {
                $0.value < 32 || $0.value == 127
                    // 양방향 제어·제로폭 문자와 지문
                    // 구분자(:|) 거부(87·89회차).
                    || (0x200B...0x200F).contains($0.value)
                    || (0x202A...0x202E).contains($0.value)
                    || (0x2060...0x2064).contains($0.value)
                    || (0x2066...0x206F).contains($0.value)
                    || $0.value == 0xFEFF || $0.value == 0x00AD
                    // 결합 그래핌 조이너·몽골 모음 구분자·
                    // 줄/단락 구분자·다음 줄·주석 문자·
                    // 변이 선택자도 거부한다(105·109회차).
                    // 경로 끝 U+2028/U+2029/U+0085도
                    // trimmingCharacters가 못 잡는다.
                    || $0.value == 0x034F || $0.value == 0x180E
                    || $0.value == 0x2028 || $0.value == 0x2029
                    || $0.value == 0x0085
                    || (0xFFF9...0xFFFB).contains($0.value)
                    || (0xFE00...0xFE0F).contains($0.value)
                    || (0xE0100...0xE01EF).contains($0.value)
                    || $0.value == 0x3A || $0.value == 0x7C
            }) {
                return false
            }
        }
        // 대문자 자원 확장자는 앱이 소문자 키로 못 찾아
        // 거부한다(90회차, Python과 같은 목록).
        if let last = parts.last,
           let dot = last.lastIndex(of: ".") {
            let ext = String(last[last.index(after: dot)...])
            let lower = ext.lowercased()
            if ext != lower,
               ["obs", "snd", "chr", "abl", "crd", "tis",
                "spr", "mve", "dmo", "dmp"].contains(lower) {
                return false
            }
        }
        return true
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    func entryData(_ name: String) throws -> Data {
        guard let entry = entries[name] else { throw ArchiveError.entryNotFound(name) }
        guard entry.offset >= 0, entry.compressedSize >= 0,
              entry.size >= 0, entry.size <= 64_000_000,
              entry.offset <= data.count,
              entry.compressedSize <= data.count - entry.offset else {
            throw ArchiveError.truncated
        }
        let compressed = [UInt8](data[entry.offset..<(entry.offset + entry.compressedSize)])
        guard !compressed.isEmpty else {
            throw ArchiveError.inflateFailed(name)
        }
        var output = [UInt8](
            repeating: 0, count: max(1, entry.size))
        // COMPRESSION_ZLIB는 zlib 래퍼가 아닌 raw deflate
        // (RFC 1951)다. compression_decode_buffer는 소비한
        // 입력 길이를 알려주지 않아 스트림 뒤 쓰레기를
        // 통과시키므로 stream API로 끝까지 소비했는지
        // 본다(78회차, Python read_4lpk와 같은 규칙).
        // dst_ptr/src_ptr는 non-optional 포인터라 nil로
        // 초기화할 수 없다(빌드 #110). 또 compression_
        // stream_init은 구조체를 초기화하므로, 입출력
        // 포인터와 크기는 init 성공 뒤에 넣어야 한다.
        // 생성자에서만 넣으면 init이 지워 MapList.d1부터
        // 압축 해제에 실패한다(빌드 #111 실기기).
        var status = COMPRESSION_STATUS_ERROR
        var produced = 0
        var remaining = compressed.count
        compressed.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                guard let srcBase = src.baseAddress,
                      let dstBase = dst.baseAddress else { return }
                var stream = compression_stream(
                    dst_ptr: dstBase, dst_size: 0,
                    src_ptr: srcBase, src_size: 0,
                    state: nil)
                guard compression_stream_init(
                    &stream, COMPRESSION_STREAM_DECODE,
                    COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
                    return
                }
                defer { compression_stream_destroy(&stream) }
                stream.dst_ptr = dstBase
                stream.dst_size = entry.size
                stream.src_ptr = srcBase
                stream.src_size = src.count
                repeat {
                    let beforeSrc = stream.src_size
                    let beforeDst = stream.dst_size
                    status = compression_stream_process(
                        &stream,
                        Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    if status == COMPRESSION_STATUS_OK,
                       stream.src_size == beforeSrc,
                       stream.dst_size == beforeDst {
                        break
                    }
                } while status == COMPRESSION_STATUS_OK
                produced = entry.size - stream.dst_size
                remaining = stream.src_size
            }
        }
        guard status == COMPRESSION_STATUS_END,
              produced == entry.size, remaining == 0 else {
            throw ArchiveError.inflateFailed(name)
        }
        let result = Data(output.prefix(entry.size))
        guard crc32(result) == entry.crc else { throw ArchiveError.crcMismatch(name) }
        return result
    }
}

private let crc32Table: [UInt32] = (0..<256).map { i in
    var c = UInt32(i)
    for _ in 0..<8 {
        c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
    }
    return c
}

func crc32(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in data {
        crc = crc32Table[Int((crc ^ UInt32(byte)) & 0xFF)]
            ^ (crc >> 8)
    }
    return crc ^ 0xFFFF_FFFF
}

// MARK: - Dice 데이터 파서

enum DiceParser {
    static func parseMapList(_ data: Data) throws -> [MapInfo] {
        guard data.count >= 4 else { throw ArchiveError.truncated }
        let count = data.u32(at: data.count - 4)
        // 맵 0개·중복 ID·분류 99는 Python parse_maplist와
        // 같은 규칙으로 거부한다(79회차). 원본 25맵 ID
        // 유일, 분류 0/1/2뿐이다.
        guard count >= 1, count <= 1000,
              data.count == count * 1048 + 4 else {
            throw ArchiveError.parseFailed("MapList 크기 불일치")
        }
        var seenIDs: Set<Int> = []
        var seenNames: Set<String> = []
        var maps: [MapInfo] = []
        for i in 0..<count {
            let base = i * 1048
            let id = data.u32(at: base)
            let category = data.u32(at: base + 4)
            let name = cString(data, at: base + 8, length: 16)
            let descriptions = (0..<4).map {
                cString(data, at: base + 24 + $0 * 256, length: 256)
            }
            // 빈 이름·중복 이름·ID 0/거대값·빈 설명 거부
            // (85·95회차, Python parse_maplist와 같음).
            guard (1...9999).contains(id),
                  !seenIDs.contains(id),
                  (0...2).contains(category),
                  !name.isEmpty, !seenNames.contains(name),
                  descriptions.allSatisfy({ !$0.isEmpty }) else {
                throw ArchiveError.parseFailed(
                    "MapList 중복 ID/분류 범위 초과")
            }
            seenIDs.insert(id)
            seenNames.insert(name)
            maps.append(MapInfo(
                id: id,
                category: category,
                name: name,
                descriptions: descriptions))
        }
        return maps
    }

    static func parseMap(dmp: Data, dmo: Data) throws -> MapData {
        guard dmp.count >= 276 else { throw ArchiveError.truncated }
        let width = dmp.u32(at: 0)
        let height = dmp.u32(at: 4)
        let tileCount = dmp.u32(at: 272)
        // 타일표 0개는 정상 맵이 아니다(82회차). 원본
        // 25맵 타일 17~24종이다.
        guard width > 0, width <= 512, height > 0, height <= 512,
              tileCount >= 1, tileCount <= 4096 else {
            throw ArchiveError.parseFailed("DMP 범위 초과")
        }
        var tiles: [TileType] = []
        for i in 0..<tileCount {
            let base = 272 + i * 128
            guard base + 84 <= dmp.count else { throw ArchiveError.truncated }
            tiles.append(TileType(
                file: cString(dmp, at: base + 4, length: 16),
                name: cString(dmp, at: base + 68, length: 16)))
        }
        let gridOffset = 272 + tileCount * 128 + 4
        guard dmp.count == gridOffset + width * height * 16 else {
            throw ArchiveError.parseFailed("DMP 크기 불일치")
        }
        let cells = (0..<(width * height)).map {
            cString(dmp, at: gridOffset + $0 * 16, length: 16)
        }
        // 타일표에 없는 셀 이름은 거부한다(82회차).
        // 중복 타일 이름/파일·빈 파일명도 거부한다
        // (85회차, Python parse_dmp와 같음).
        let tileNames = Set(tiles.map(\.name))
        let tileFiles = tiles.map(\.file)
        guard !tileNames.contains(""),
              tileNames.count == tiles.count,
              Set(tileFiles).count == tileFiles.count,
              // 타일 파일명은 NNNN.tis 정규형만
              // (125회차 13번).
              tileFiles.allSatisfy({
                  $0.count == 8 && $0.hasSuffix(".tis")
                      && $0.prefix(4).allSatisfy({
                          $0.isASCII && $0.isNumber
                      })
              }),
              cells.allSatisfy({
                  $0.isEmpty || tileNames.contains($0)
              }) else {
            throw ArchiveError.parseFailed("DMP 미등록 셀 이름")
        }
        guard dmo.count >= 4 else { throw ArchiveError.truncated }
        let objectCount = dmo.u32(at: 0)
        guard objectCount >= 1, objectCount <= 100000,
              dmo.count == 4 + objectCount * 16 else {
            throw ArchiveError.parseFailed("DMO 크기 불일치")
        }
        let objects = (0..<objectCount).map { i in
            let base = 4 + i * 16
            return MapObject(
                x: dmo.i32(at: base), y: dmo.i32(at: base + 4),
                objectID: dmo.i32(at: base + 8), value: dmo.i32(at: base + 12))
        }
        // 지도 밖 DMO 배치는 거부한다(82회차). 원본
        // 25맵 배치는 전부 지도 안이다.
        guard objects.allSatisfy({
            (0..<width).contains($0.x)
                && (0..<height).contains($0.y)
                && (1...10000).contains($0.objectID)
                && (0...10000).contains($0.value)
        }) else {
            throw ArchiveError.parseFailed("DMO 배치 범위 초과")
        }
        return MapData(width: width, height: height, tiles: tiles,
                       cells: cells, objects: objects)
    }

    // 노드 방향값과 좌표 델타 일치(131회차 9번).
    // 원본 25맵 전수: 1=(0,-1), 4=(0,1),
    // 0=(-1,0/-1), 2=(1,0/-1), 3=(1,1/0), 5=(-1,1/0),
    // 12=점프형이라 델타 자유, 13=본경로 첫 노드뿐.
    static func directionMatches(
        _ direction: Int, dx: Int, dy: Int
    ) -> Bool {
        switch direction {
        case 0: return dx == -1 && (dy == 0 || dy == -1)
        case 1: return dx == 0 && dy == -1
        case 2: return dx == 1 && (dy == 0 || dy == -1)
        case 3: return dx == 1 && (dy == 1 || dy == 0)
        case 4: return dx == 0 && dy == 1
        case 5: return dx == -1 && (dy == 1 || dy == 0)
        case 12: return true
        default: return false
        }
    }

    // MVE 이동 경로 그래프. 분기 헤더 8개 u32 뒤에 (총수-1)개 노드가 온다.
    static func parseRoutes(mve: Data, map: MapData) throws -> RouteGraph {
        guard mve.count >= 12, mve.count % 4 == 0 else {
            throw ArchiveError.parseFailed("MVE 크기 불일치")
        }
        let routeCount = mve.u32(at: 0)
        // 본경로 0노드·분기 총수 1·깨진 연결은 Python
        // parse_mve와 같은 규칙으로 거부한다(79회차).
        // 빈 본경로면 RouteGraph.start가 크래시한다.
        guard routeCount > 0, routeCount <= 1024,
              mve.u32(at: 4) == 0, mve.u32(at: 8) >= 1 else {
            throw ArchiveError.parseFailed("MVE 경로 수 범위 초과")
        }
        var pos = 12
        var routeDirections: [[Int]] = []
        func takeNodes(
            _ count: Int,
            previous: (x: Int, y: Int)? = nil
        ) throws -> [RouteNode] {
            var nodes: [RouteNode] = []
            var directions: [Int] = []
            var prev = previous
            for _ in 0..<count {
                guard pos + 24 <= mve.count else {
                    throw ArchiveError.parseFailed("MVE 노드 부족")
                }
                let direction = mve.u32(at: pos)
                let x = mve.u32(at: pos + 4)
                let y = mve.u32(at: pos + 8)
                let linkType = mve.u32(at: pos + 12)
                // 연결 없음(0)·더미(12)는 연결경로·노드가
                // 전부 0이다(85회차, 원본 전수).
                guard [0, 1, 2, 3, 4, 5, 12, 13]
                        .contains(direction),
                      // 방향값·델타 일치(131회차 9번).
                      // 13은 이전 노드 없는 첫 노드뿐이다.
                      prev.map({
                          directionMatches(
                              direction,
                              dx: x - $0.x, dy: y - $0.y)
                      }) ?? (direction == 13),
                      [0, 10, 11, 12, 14].contains(linkType),
                      x < map.width, y < map.height,
                      ![0, 12].contains(linkType)
                        || (mve.u32(at: pos + 16) == 0
                            && mve.u32(at: pos + 20) == 0) else {
                    throw ArchiveError.parseFailed("MVE 좌표 범위 초과")
                }
                // 연결노드는 원본 값 그대로 둔다. 분기
                // 워프/합류의 전체 번호 -> 저장 인덱스
                // 변환은 RouteGraph.linkTarget에서만 한다.
                // 그래프를 정규화해 버리면 구버전 저장의
                // 그래프와 달라져 이어하기가 거부된다.
                directions.append(direction)
                prev = (x, y)
                nodes.append(RouteNode(
                    x: x, y: y,
                    tile: TileKind(tileName: map.cells[y * map.width + x]),
                    linkType: linkType,
                    linkRoute: mve.u32(at: pos + 16),
                    linkNode: mve.u32(at: pos + 20)))
                pos += 24
            }
            routeDirections.append(directions)
            return nodes
        }
        let mainCount = mve.u32(at: 8)
        var routes: [[RouteNode]] = [try takeNodes(mainCount)]
        // 분기 헤더의 부모 역참조(부모 경로, 부모 저장
        // 인덱스, 시작 좌표). 연결11 검증에 쓴다.
        var branchParents: [Int: (route: Int, index: Int,
                                  x: Int, y: Int)] = [:]
        // 본경로 첫 노드 방향은 원본 전부 13(시작)이다
        // (85회차).
        guard routes[0].first != nil,
              mve.u32(at: 12) == 13 else {
            throw ArchiveError.parseFailed("MVE 시작 방향 오류")
        }
        for routeIndex in 1..<max(1, routeCount) {
            guard pos + 32 <= mve.count else {
                throw ArchiveError.parseFailed("MVE 분기 헤더 부족")
            }
            let headerID = mve.u32(at: pos)
            let total = mve.u32(at: pos + 4)
            let startX = mve.u32(at: pos + 12)
            let startY = mve.u32(at: pos + 16)
            let parentRoute = mve.u32(at: pos + 24)
            let parentNode = mve.u32(at: pos + 28)
            // 분기 헤더: [5]=15, [6]=부모 경로, [7]=부모
            // 노드 번호다. 부모가 본경로면 번호가 저장
            // 인덱스와 같고, 부모가 분기면 공유 시작 포함
            // 번호라 저장 인덱스는 번호-1이다. 부모 노드
            // 좌표는 시작 좌표와 같다(98·101회차 실측,
            // Python parse_mve와 같은 규칙).
            let parentIndex = parentRoute == 0
                ? parentNode : parentNode - 1
            guard headerID == routeIndex, total >= 3,
                  mve.u32(at: pos + 20) == 15,
                  parentRoute < routeIndex,
                  routes.indices.contains(parentRoute),
                  routes[parentRoute].indices
                    .contains(parentIndex),
                  routes[parentRoute][parentIndex].x == startX,
                  routes[parentRoute][parentIndex].y == startY,
                  // 분기 헤더[2]=부모 노드 방향
                  // (122회차 10번 앱 쪽).
                  mve.u32(at: pos + 8)
                    == routeDirections[parentRoute][parentIndex]
            else {
                throw ArchiveError.parseFailed("MVE 분기 헤더 오류")
            }
            branchParents[routeIndex] = (
                parentRoute, parentIndex, startX, startY)
            pos += 32
            routes.append(try takeNodes(
                total - 1, previous: (startX, startY)))
        }
        guard pos == mve.count else {
            throw ArchiveError.parseFailed("MVE 말미 불일치")
        }
        // 연결 대상이 실제 경로/노드인지 본다(79회차).
        for (routeIndex, route) in routes.enumerated() {
            for (nodeIndex, node) in route.enumerated()
            where [10, 11, 14].contains(node.linkType) {
                guard routes.indices.contains(node.linkRoute)
                else {
                    throw ArchiveError.parseFailed(
                        "MVE 연결 경로 범위 초과")
                }
                if node.linkType == 11 {
                    // 대상 분기의 부모 역참조가 이 노드와
                    // 일치해야 한다(101회차).
                    let parent = branchParents[node.linkRoute]
                    guard node.linkRoute > 0,
                          !routes[node.linkRoute].isEmpty,
                          parent?.route == routeIndex,
                          parent?.index == nodeIndex,
                          parent?.x == node.x,
                          parent?.y == node.y else {
                        throw ArchiveError.parseFailed(
                            "MVE 분기 연결 오류")
                    }
                } else {
                    let index = node.linkRoute > 0
                        && node.linkNode > 0
                        ? node.linkNode - 1 : node.linkNode
                    guard routes[node.linkRoute].indices
                            .contains(index) else {
                        throw ArchiveError.parseFailed(
                            "MVE 연결 노드 범위 초과")
                    }
                }
            }
        }
        return RouteGraph(routes: routes)
    }

    // MVE 노드 방향값(0~5, 12/13은 더미/시작). 도착 노드의
    // 방향값이 그 칸으로 들어오는 이동 방향과 전수 일치한다
    // (25개 맵 검증, SPRITE_DATA.md). 표시 전용이라 엔진/저장
    // 형식에는 넣지 않고 보드 화면이 따로 들고 있는다.
    static func parseNodeDirections(mve: Data) -> [[Int]] {
        guard mve.count >= 12, mve.count % 4 == 0 else { return [] }
        let routeCount = mve.u32(at: 0)
        // 방향값·분기 총수·본경로 0을 parseRoutes와 같은
        // 규칙으로 본다(81회차). 원본 dir {0-5,12,13}.
        guard routeCount > 0, routeCount <= 1024,
              mve.u32(at: 4) == 0, mve.u32(at: 8) >= 1
        else { return [] }
        var pos = 12
        // 방향만이 아니라 좌표·연결도 모아 parseRoutes와
        // 같은 분기 헤더·연결11 검증을 한다(98·101회차).
        var nodeCoords: [[(x: Int, y: Int)]] = []
        var nodeLinks: [[(type: Int, route: Int)]] = []
        func takeDirections(_ count: Int) -> [Int]? {
            var out: [Int] = []
            var coords: [(x: Int, y: Int)] = []
            var links: [(type: Int, route: Int)] = []
            for _ in 0..<count {
                guard pos + 24 <= mve.count else { return nil }
                let direction = mve.u32(at: pos)
                guard [0, 1, 2, 3, 4, 5, 12, 13]
                        .contains(direction) else { return nil }
                out.append(direction)
                coords.append((mve.u32(at: pos + 4),
                               mve.u32(at: pos + 8)))
                links.append((mve.u32(at: pos + 12),
                              mve.u32(at: pos + 16)))
                pos += 24
            }
            nodeCoords.append(coords)
            nodeLinks.append(links)
            return out
        }
        let mainCount = mve.u32(at: 8)
        guard let main = takeDirections(mainCount),
              main.first == 13 else {
            return []
        }
        var routes = [main]
        var branchParents: [Int: (route: Int, index: Int,
                                  x: Int, y: Int)] = [:]
        for routeIndex in 1..<max(1, routeCount) {
            guard pos + 32 <= mve.count else { return [] }
            let headerID = mve.u32(at: pos)
            let total = mve.u32(at: pos + 4)
            let startX = mve.u32(at: pos + 12)
            let startY = mve.u32(at: pos + 16)
            let parentRoute = mve.u32(at: pos + 24)
            let parentNode = mve.u32(at: pos + 28)
            let parentIndex = parentRoute == 0
                ? parentNode : parentNode - 1
            guard headerID == routeIndex, total >= 3,
                  mve.u32(at: pos + 20) == 15,
                  parentRoute < routeIndex,
                  nodeCoords.indices.contains(parentRoute),
                  nodeCoords[parentRoute].indices
                    .contains(parentIndex),
                  nodeCoords[parentRoute][parentIndex].x
                    == startX,
                  nodeCoords[parentRoute][parentIndex].y
                    == startY,
                  // 헤더[2]=부모 방향(122회차 10번 앱 쪽).
                  routes.indices.contains(parentRoute),
                  routes[parentRoute].indices
                    .contains(parentIndex),
                  mve.u32(at: pos + 8)
                    == routes[parentRoute][parentIndex]
            else { return [] }
            branchParents[routeIndex] = (
                parentRoute, parentIndex, startX, startY)
            pos += 32
            guard let branch = takeDirections(total - 1)
            else { return [] }
            routes.append(branch)
        }
        guard pos == mve.count else { return [] }
        // 방향값·델타 일치(131회차 9번).
        for (routeIndex, coords) in nodeCoords.enumerated() {
            var prev: (x: Int, y: Int)?
            if routeIndex > 0,
               let parent = branchParents[routeIndex] {
                prev = (parent.x, parent.y)
            }
            for (nodeIndex, coord) in coords.enumerated() {
                let direction = routes[routeIndex][nodeIndex]
                if let prev {
                    guard directionMatches(
                        direction, dx: coord.x - prev.x,
                        dy: coord.y - prev.y)
                    else { return [] }
                } else {
                    guard direction == 13 else { return [] }
                }
                prev = coord
            }
        }
        for (routeIndex, links) in nodeLinks.enumerated() {
            for (nodeIndex, link) in links.enumerated()
            where link.type == 11 {
                let parent = branchParents[link.route]
                guard parent?.route == routeIndex,
                      parent?.index == nodeIndex,
                      parent?.x
                        == nodeCoords[routeIndex][nodeIndex].x,
                      parent?.y
                        == nodeCoords[routeIndex][nodeIndex].y
                else { return [] }
            }
        }
        return routes
    }

    // CHR 체스맨. 능력치 배정은 RULES.md 참고.
    static func parseChessman(_ data: Data, id: Int) throws -> Chessman {
        guard data.count == 472 else {
            throw ArchiveError.parseFailed("CHR 크기 불일치")
        }
        func stat(_ index: Int) -> Int { data.u16(at: 448 + index * 2) }
        // 능력치 범위를 본다(81회차). 원본 방어·공격
        // 0~6·이동 0~2·지력 0~5·소환 0~221, 커스텀
        // 나야트레이 이동 3·어빌리티 900/901/902까지 허용한다.
        let obsID = cString(data, at: 260, length: 64)
        // stat0/1/11은 원본 전부 0, stat5 0~5, stat10 0~2,
        // obsID는 숫자 문자열이다(85회차).
        guard stat(0) == 0, stat(1) == 0, stat(11) == 0,
              (0...6).contains(stat(2)),
              (0...4).contains(stat(3)),
              stat(4) <= 1000,
              (0...5).contains(stat(5)),
              (0...6).contains(stat(6)),
              (0...3).contains(stat(7)),
              (0...221).contains(stat(8)),
              (0...5).contains(stat(9)),
              (0...2).contains(stat(10)),
              (0...4).contains(data.u32(at: 388)),
              // OBS ID는 선행 0 없는 1~4자리 양의 정수,
              // field416은 NULL, 성공 눈 플래그는 0/1만
              // 허용한다(107·109회차, Python parse_chr와
              // 같은 규칙).
              (1...4).contains(obsID.count),
              obsID.first != "0",
              obsID.allSatisfy({ $0.isASCII && $0.isNumber }),
              cString(data, at: 416, length: 32) == "NULL",
              (0..<6).allSatisfy({
                  [0, 1].contains(data.u32(at: 392 + $0 * 4))
              }),
              !cString(data, at: 196, length: 64).isEmpty else {
            throw ArchiveError.parseFailed("CHR 능력치 범위 초과")
        }
        return Chessman(
            id: id,
            name: cString(data, at: 196, length: 64),
            obsID: obsID,
            category: data.u32(at: 388),
            defenseDice: stat(2),
            attribute: ChessmanAttribute(rawValue: stat(3)) ?? .none,
            abilityID: stat(4),
            attackDice: stat(6),
            moveDice: stat(7),
            summonPoint: stat(8),
            intellect: stat(9),
            // 어빌리티 타일 성공 눈 마스크(CHR +392 u32 플래그 6개)
            successMask: (0..<6).reduce(0) { mask, eye in
                data.u32(at: 392 + eye * 4) != 0
                    ? mask | (1 << eye) : mask
            })
    }

    static func parseCard(_ data: Data, id: Int) -> CardKind {
        // CRD 헤더 +324 분류, +328 효과 ID, +332 뽑기 가중치.
        // 원본 크기는 12,050/12,056뿐이고 분류 {1,4,8,9,11},
        // 효과 1~24, 가중치 1~4다(83·84회차, Python
        // parse_crd와 같음). 어긋나면 빈 이름으로 돌려
        // cardPool에서 제외한다.
        let name = cString(data, at: 0, length: 64)
        // 스프라이트 파일명은 .spr로 끝나야 한다
        // (109회차, Python parse_crd와 같은 규칙).
        let sprite = cString(data, at: 64, length: 64)
        guard data.count == 12050 || data.count == 12056,
              !name.isEmpty,
              sprite.count > 4, sprite.hasSuffix(".spr"),
              [1, 4, 8, 9, 11].contains(data.u32(at: 324)),
              (1...24).contains(data.u32(at: 328)),
              (1...4).contains(data.u32(at: 332)) else {
            return CardKind(id: id, name: "")
        }
        return CardKind(id: id,
                        name: name,
                        category: data.u32(at: 324),
                        effectID: data.u32(at: 328),
                        weight: data.u32(at: 332))
    }

    // CardList.ini: u32 개수 + 16바이트 파일명들 + u32 개수.
    static func parseCardList(_ data: Data) -> [String] {
        // 말미 개수·뒤 쓰레기·중복 파일명을 본다(78회차).
        // 원본 344바이트, 머리/말미 21, 파일명 21종 유일,
        // 전부 NNNN.crd 형식이다.
        guard data.count >= 8 else { return [] }
        let count = data.u32(at: 0)
        guard count >= 1, count <= 10000,
              data.count == 4 + count * 16 + 4,
              data.u32(at: data.count - 4) == count
        else { return [] }
        let names = (0..<count).map {
            cString(data, at: 4 + $0 * 16, length: 16)
        }
        guard Set(names).count == names.count,
              names.allSatisfy({ name in
                  name.count == 8 && name.hasSuffix(".crd")
                      && name.prefix(4).allSatisfy({
                          $0.isASCII && $0.isNumber
                      })
              }) else { return [] }
        return names
    }
}

// MARK: - 스프라이트 디코더

struct SpriteFrame {
    let width: Int
    let height: Int
    let anchorX: Int
    let anchorY: Int
    let image: UIImage
    // 표시 크기(width/height) 대비 실제 디코딩 픽셀 배율.
    // 2x PNG는 표시 크기의 2배 픽셀이라 캐시 바이트가
    // 4배다(46회차).
    var decodedPixelScale: Int = 1
    var cacheBytes: Int {
        width * height * 4
            * decodedPixelScale * decodedPixelScale
    }
}

// OBS 꼬리 애니메이션 테이블의 한 슬롯. 프레임(type 0),
// 소리(type 1), 효과 OBS 스폰(type 2) 레코드를 추려 들고
// 있고, 종류 3/4/7 등은 rawSteps에 남긴다. 소리/효과는
// 재생 경로에서 함께 쓴다.
// 구조 근거는 SPRITE_DATA.md 참고.
struct SpriteAnimation {
    struct FrameStep {
        let start: Int
        let duration: Int
        let frame: Int
        // 종류 0 레코드의 매개변수. OBS 안 스프라이트 번호다.
        // 주사위 OBS 1171/1223처럼 스프라이트가 여러 개인
        // 파일은 이 값을 버리면 굴러가는 프레임을 못 읽는다.
        var sprite: Int = 0
    }
    // 종류 2: 효과 OBS 스폰 추정. 매개변수=효과 OBS ID,
    // 다음 필드=변이(효과 쪽 슬롯 추정), dx/dy=오프셋 추정.
    // 공격 슬롯 12에서는 114개 중 101개에 붙어 있고 시작 틱은
    // 대부분 12틱(총 27틱의 약 44%)이다. 전투에서는 ROLL 뒤
    // 캐릭터 앞에 빛이 나고 공격 연출을 취한다는 사용자 설명에
    // 맞춰 이 효과를 공격 직전 빛으로 먼저 보여준다.
    struct EffectStep {
        let start: Int
        let duration: Int
        let effectID: Int
        let variant: Int
        let dx: Int
        let dy: Int
    }
    // 종류 1: 소리 이벤트. 매개변수=소리 ID(SND 파일
    // 번호)다. 주사위 OBS 슬롯 12의 2125, 효과 OBS
    // 안의 2118/2120/2122 등이 이 형태로 들어 있다.
    struct SoundStep {
        let start: Int
        let duration: Int
        let soundID: Int
    }
    // 종류 3(블렌드 추정)/7(레이어 추정) 레코드. 의미가
    // 확정되지 않아 표시에는 쓰지 않지만, 버리지 않고
    // 들고 있는다.
    struct RawStep {
        let start: Int
        let duration: Int
        let kind: Int
        let parameter: Int
        let frame: Int
        let dx: Int
        let dy: Int
    }
    let totalTicks: Int
    let steps: [FrameStep]
    var effects: [EffectStep] = []
    var sounds: [SoundStep] = []
    var rawSteps: [RawStep] = []

    var isUsable: Bool { totalTicks > 0 && !steps.isEmpty }

    // 틱 위치에서 보여줄 프레임 번호. loop면 totalTicks로 감고,
    // 아니면 마지막 프레임에서 멈춘다.
    func step(atTick tick: Int, loop: Bool) -> FrameStep? {
        guard isUsable else { return nil }
        var t = tick
        if loop {
            t = ((tick % totalTicks) + totalTicks) % totalTicks
        } else {
            t = min(max(tick, 0), totalTicks - 1)
        }
        for step in steps where t >= step.start
            && t < step.start + step.duration {
            return step
        }
        // 구간이 비는 틱에서는 마지막 프레임이 끼어들지
        // 않도록 직전 프레임을 유지한다. 첫 구간 전이면
        // 보여줄 프레임이 없다.
        // 비정렬 레코드에서는 시작 틱이 가장 큰 직전
        // 프레임을 고른다(106회차).
        return steps.filter { $0.start <= t }
            .max(by: { $0.start < $1.start })
    }

    func frameIndex(atTick tick: Int, loop: Bool) -> Int? {
        step(atTick: tick, loop: loop)?.frame
    }
}

enum SpriteDecoder {
    private static let signature: [UInt8] = Array("FAST.PAL.COLORKEY".utf8)

    // 파일에서 첫 스프라이트의 첫 프레임을 디코딩한다.
    // SPR/TIS/CRD는 FAST 서명 위치, OBS는 오프셋 4부터 스프라이트가 이어진다.
    static func firstFrame(in data: Data) -> SpriteFrame? {
        frame(in: data, index: 0)
    }

    // UI 스프라이트(avatar/roll/winBattle 등)는 프레임마다 그림이 달라
    // 번호로 골라 디코딩한다. 범위를 벗어나면 nil이다.
    static func frame(in data: Data, index: Int) -> SpriteFrame? {
        frame(in: data, sprite: 0, index: index)
    }

    // OBS 안 스프라이트가 여러 개면(주사위 1171은 4개,
    // 1223은 3개) 차례로 이어 붙어 있고 애니메이션 꼬리는
    // 마지막 스프라이트 뒤에 있다. sprite 번호로 골라
    // 디코딩한다. SPR/TIS/CRD는 스프라이트가 하나뿐이다.
    static func frame(in data: Data, sprite: Int,
                      index: Int) -> SpriteFrame? {
        let layouts = spriteLayouts(in: data)
        guard sprite >= 0, sprite < layouts.count else {
            return nil
        }
        return decodeSprite(in: data, at: layouts[sprite].base,
                            frameIndex: index)
    }

    static func spriteLayouts(
        in data: Data
    ) -> [(base: Int, frameCount: Int, endOffset: Int)] {
        spriteLayoutsDetail(in: data).layouts
    }

    // 빈 블록 수까지 돌려준다. OBS 첫 u32(빈 블록 포함
    // 스프라이트 수) 대조에 쓴다(90·94회차).
    static func spriteLayoutsDetail(
        in data: Data
    ) -> (layouts: [(base: Int, frameCount: Int,
                      endOffset: Int)],
          emptyBlocks: Int, isOBSContainer: Bool) {
        var layouts: [(base: Int, frameCount: Int,
                       endOffset: Int)] = []
        var emptyBlocks = 0
        // OBS 컨테이너(오프셋 4, 0 채움 헤더)가 먼저다.
        // OBS 데이터 안에 FAST 서명 구간이 있어도 단일
        // SPR로 오인하지 않는다(73회차). 그 밖에는 가짜
        // 서명이 앞에 있어도 진짜 스프라이트를 찾는다.
        var base = 4
        let isOBSContainer = data.count > 4 + signature.count
            && (0..<signature.count).allSatisfy {
                data[4 + $0] == 0
            }
            && spriteLayout(in: data, at: 4) != nil
        if !isOBSContainer {
            // 비 OBS 컨테이너는 파일 끝에서 끝나는 단일
            // 스프라이트만 인정한다. 연속 FAST의 뒤쪽만
            // 채택하지 않는다(99회차, Python과 같은 규칙).
            var firstValidEnd: Int?
            for candidate in signaturePositions(in: data) {
                guard let layout = spriteLayout(
                    in: data, at: candidate) else { continue }
                if let firstValidEnd,
                   candidate == firstValidEnd {
                    return ([], 0, false)
                }
                if layout.endOffset == data.count {
                    return ([layout], 0, false)
                }
                if firstValidEnd == nil {
                    firstValidEnd = layout.endOffset
                }
            }
            return ([], 0, false)
        }
        // 16개 상한을 두지 않는다(83회차). 17번째 뒤
        // 애니메이션 표를 놓치지 않게 끝까지 수집하되,
        // 조작 데이터의 폭증을 막는 안전 상한만 둔다.
        while layouts.count < 10000 {
            guard let layout = spriteLayout(in: data, at: base)
            else { break }
            layouts.append(layout)
            base = layout.endOffset
            // 896바이트 빈 스프라이트 블록이 끼면 건너뛰어
            // 다음을 찾는다. 블록 내용도 본다(80회차).
            if spriteLayout(in: data, at: base) == nil,
               isEmptySpriteBlock(in: data, at: base),
               spriteLayout(in: data, at: base + 896) != nil {
                base += 896
                emptyBlocks += 1
            }
        }
        return (layouts, emptyBlocks, isOBSContainer)
    }

    // 첫 스프라이트의 프레임 수. 실패하면 0이다.
    // spriteLayouts와 같은 컨테이너 우선 규칙을 쓴다
    // (80회차). 예전에는 서명 위치를 먼저 봐 프레임
    // 데이터 안 FAST 구간을 스프라이트로 오인했다.
    static func frameCount(in data: Data) -> Int {
        spriteLayouts(in: data).first?.frameCount ?? 0
    }

    // 896바이트 빈 스프라이트 블록(헤더 128+팔레트 768).
    // 헤더는 컬러키(@17) 외 전부 0이다(80회차).
    private static func isEmptySpriteBlock(
        in data: Data, at base: Int
    ) -> Bool {
        guard base >= 0, base + 896 <= data.count else {
            return false
        }
        for i in 0..<128 where i != 17 {
            if data[base + i] != 0 { return false }
        }
        return true
    }

    // OBS 꼬리 애니메이션 테이블을 슬롯 순서대로 파싱한다.
    // 구조: u32 슬롯 수, 슬롯마다 i32 총 틱(-1이면 빈 슬롯),
    // u32 레코드 수, 레코드 18바이트(i16 9개:
    // 시작틱, 길이, 종류, 매개변수, 프레임/변이, dx, dy, ?, ?).
    // 종류 0은 프레임, 1은 소리, 2는 효과, 3/4/7 등은
    // rawSteps로 파싱한다. 1221/1256/1097/1251처럼
    // 스프라이트 뒤에 896바이트(헤더 128+팔레트 768)
    // 빈 블록이 끼는 파일은 그 뒤에서 다시 시도한다.
    // 검증에 실패하면 빈 배열이다.
    static func animations(in data: Data) -> [SpriteAnimation] {
        let detail = spriteLayoutsDetail(in: data)
        let layouts = detail.layouts
        guard let last = layouts.last else { return [] }
        // 프레임 번호는 스프라이트별로 검증한다(67회차).
        // 1223 슬롯 21~26처럼 없는 스프라이트를 가리키는
        // 템플릿 잔재 18건은 단계에서 제외하고, 있는
        // 스프라이트의 프레임 범위 초과는 표를 버린다.
        let frameCounts = layouts.map(\.frameCount)
        // 1097/1251은 빈 스프라이트 블록(896바이트)이
        // 다섯 개 이어진 뒤에 테이블이 온다. 한 개만
        // 건너뛰면 공격 효과/소리(2119/2195)를 잃는다.
        for blockCount in 0...8 {
            // 건너뛰는 블록이 빈 스프라이트 형태인지 본다
            // (80회차).
            let blocksOK = (0..<blockCount).allSatisfy {
                isEmptySpriteBlock(
                    in: data,
                    at: last.endOffset + $0 * 896)
            }
            if !blocksOK { break }
            if let parsed = parseAnimationTable(
                in: data,
                at: last.endOffset + blockCount * 896,
                frameCounts: frameCounts) {
                // OBS 첫 u32는 빈 블록 포함 스프라이트
                // 수다(90·94회차). 어긋나면 표를 버린다.
                if detail.isOBSContainer {
                    guard data.count >= 4,
                          data.u32(at: 0) == layouts.count
                            + detail.emptyBlocks + blockCount
                    else { return [] }
                }
                return parsed
            }
        }
        return []
    }

    private static func spriteLayout(
        in data: Data, at base: Int
    ) -> (base: Int, frameCount: Int, endOffset: Int)? {
        let headerSize = 128
        let paletteSize = 768
        guard base >= 0, base + headerSize <= data.count
        else { return nil }
        // 서명 자리는 FAST.PAL.COLORKEY이거나 OBS의 0
        // 채움뿐이다(72회차).
        let signatureOK = (0..<signature.count).allSatisfy {
            data[base + $0] == signature[$0]
        } || (0..<signature.count).allSatisfy {
            data[base + $0] == 0
        }
        guard signatureOK else { return nil }
        for i in 0..<headerSize where i >= 18 && i != 66 && i != 67 {
            if data[base + i] != 0 { return nil }
        }
        let frameCount = data.u16(at: base + 66)
        guard frameCount > 0, frameCount <= 5000 else { return nil }
        var pos = base + headerSize
        for _ in 0..<frameCount {
            guard pos + 12 <= data.count else { return nil }
            let size = data.u32(at: pos)
            let width = data.i16(at: pos + 4)
            let height = data.i16(at: pos + 6)
            let anchorX = data.i16(at: pos + 8)
            let anchorY = data.i16(at: pos + 10)
            // 앵커 극단값은 스프라이트를 화면 밖으로
            // 밀어낸다. Python sprite_decode와 같은
            // -640...640 범위다(182회차 10번). 현재
            // pak 앵커는 x -320~152·y -240~168이다.
            guard size >= 0, size <= 4_000_000,
                  width > 0, height > 0,
                  (-640...640).contains(anchorX),
                  (-640...640).contains(anchorY),
                  pos + 12 + size <= data.count
            else { return nil }
            pos += 12 + size
        }
        guard pos + paletteSize <= data.count else { return nil }
        return (base, frameCount, pos + paletteSize)
    }

    // 애니메이션 레코드 검증. 종류 6/8은 원본에 없고
    // (87회차), 종류 1/2 음수 길이·ID·변이는 거부한다
    // (84회차). Python sprite_decode와 같은 기준이다.
    private static func isValidRecord(
        startTick: Int, duration: Int, kind: Int,
        parameter: Int, frame: Int, frameCounts: [Int]
    ) -> Bool {
        guard [0, 1, 2, 3, 4, 5, 7, 9].contains(kind),
              startTick >= 0 else { return false }
        switch kind {
        case 0:
            guard duration > 0, frame >= 0 else { return false }
            if parameter >= 0, parameter < frameCounts.count {
                return frame < frameCounts[parameter]
            }
            return true
        case 1:
            return duration >= 0 && parameter >= 0
        case 2:
            return duration > 0 && parameter > 0 && frame >= 0
        default:
            return true
        }
    }

    private static func parseAnimationTable(
        in data: Data, at start: Int, frameCounts: [Int]
    ) -> [SpriteAnimation]? {
        guard start >= 0, start + 4 <= data.count else { return nil }
        let slotCount = data.u32(at: start)
        guard slotCount > 0, slotCount <= 512 else { return nil }
        var pos = start + 4
        var result: [SpriteAnimation] = []
        for _ in 0..<slotCount {
            guard pos + 8 <= data.count else { return nil }
            let totalTicks = data.i32(at: pos)
            let recordCount = data.u32(at: pos + 4)
            pos += 8
            guard recordCount >= 0, recordCount <= 1000,
                  pos + recordCount * 18 <= data.count
            else { return nil }
            // 빈 슬롯은 -1이 원칙이지만 마장기 1092 등
            // 몬스터 8종은 0틱으로 적혀 있다. 0을 오류로
            // 보면 애니메이션 표 전체가 버려져 공격 모션/
            // 효과/소리가 통째로 사라진다(원본 OBS 대조).
            if totalTicks == -1 {
                // -1은 빈 슬롯 규격이라 레코드가 있으면
                // 테이블 전체를 거부한다(80회차, Python과
                // 같은 규칙). 현재 pak 음수 슬롯 439개는
                // 전부 레코드 0이다.
                guard recordCount == 0 else { return nil }
                result.append(SpriteAnimation(totalTicks: -1, steps: []))
                continue
            }
            if totalTicks == 0 {
                // 총 틱 0 슬롯도 레코드를 검증한다(86회차,
                // Python과 같음). 슬롯 자체는 빈 슬롯으로
                // 취급한다.
                for i in 0..<recordCount {
                    let r = pos + i * 18
                    let startTick = data.i16(at: r)
                    let duration = data.i16(at: r + 2)
                    let kind = data.i16(at: r + 4)
                    let parameter = data.i16(at: r + 6)
                    let frame = data.i16(at: r + 8)
                    guard Self.isValidRecord(
                        startTick: startTick, duration: duration,
                        kind: kind, parameter: parameter,
                        frame: frame, frameCounts: frameCounts)
                    else { return nil }
                }
                pos += recordCount * 18
                result.append(SpriteAnimation(totalTicks: -1, steps: []))
                continue
            }
            guard totalTicks > 0, totalTicks <= 100000
            else { return nil }
            var steps: [SpriteAnimation.FrameStep] = []
            var effects: [SpriteAnimation.EffectStep] = []
            var sounds: [SpriteAnimation.SoundStep] = []
            var rawSteps: [SpriteAnimation.RawStep] = []
            for i in 0..<recordCount {
                let r = pos + i * 18
                let startTick = data.i16(at: r)
                let duration = data.i16(at: r + 2)
                let kind = data.i16(at: r + 4)
                let parameter = data.i16(at: r + 6)
                let frame = data.i16(at: r + 8)
                guard Self.isValidRecord(
                        startTick: startTick, duration: duration,
                        kind: kind, parameter: parameter,
                        frame: frame, frameCounts: frameCounts),
                      startTick < totalTicks,
                      // 프레임 구간이 총 틱을 넘으면 거부한다
                      // (108회차). 소리·효과는 원본에도 초과가
                      // 있어 제외한다.
                      kind != 0
                        || startTick + duration <= totalTicks
                else { return nil }
                if kind == 0 {
                    if parameter >= 0,
                       parameter < frameCounts.count {
                        guard frame < frameCounts[parameter]
                        else { return nil }
                        steps.append(.init(start: startTick,
                                           duration: duration,
                                           frame: frame,
                                           sprite: parameter))
                    }
                    // 없는 스프라이트 레코드는 단계에서
                    // 제외한다(원본 템플릿 잔재 18건).
                } else if kind == 2 {
                    effects.append(.init(
                        start: startTick, duration: duration,
                        effectID: parameter, variant: frame,
                        dx: data.i16(at: r + 10),
                        dy: data.i16(at: r + 12)))
                } else if kind == 1 {
                    sounds.append(.init(
                        start: startTick, duration: duration,
                        soundID: parameter))
                } else {  // 종류 3/4/7 등: 의미 미확정이라 버리지 않는다
                    rawSteps.append(.init(
                        start: startTick, duration: duration,
                        kind: kind, parameter: parameter,
                        frame: frame,
                        dx: data.i16(at: r + 10),
                        dy: data.i16(at: r + 12)))
                }
            }
            pos += recordCount * 18
            result.append(SpriteAnimation(totalTicks: totalTicks,
                                          steps: steps,
                                          effects: effects, sounds: sounds,
                                          rawSteps: rawSteps))
        }
        // 테이블 뒤 쓰레기를 수용하지 않는다(70회차).
        // 원본 꼬리는 0바이트, 34바이트 0 패딩, 또는
        // 162바이트(1087/1089/1191, +32에 8)뿐이다.
        let tail = [UInt8](data[pos...])
        if !tail.isEmpty {
            let zeroPadding = tail.count == 34
                && tail.allSatisfy { $0 == 0 }
            let longPadding = tail.count == 162
                && tail[32] == 8
                && tail[..<32].allSatisfy { $0 == 0 }
                && tail[33...].allSatisfy { $0 == 0 }
            guard zeroPadding || longPadding else { return nil }
        }
        // 프레임 레코드가 하나도 없으면 테이블이 아니다.
        guard result.contains(where: { $0.isUsable }) else { return nil }
        return result
    }

    private static func signaturePositions(
        in data: Data
    ) -> [Int] {
        guard data.count >= signature.count else { return [] }
        var positions: [Int] = []
        for start in 0...(data.count - signature.count) {
            var matched = true
            for j in 0..<signature.count
            where data[start + j] != signature[j] {
                matched = false
                break
            }
            // 가짜 서명 16개 뒤 진짜 스프라이트를 놓치지
            // 않게 상한을 두지 않는다(79회차).
            if matched { positions.append(start) }
        }
        return positions
    }

    private static func decodeSprite(in data: Data, at base: Int,
                                     frameIndex: Int = 0) -> SpriteFrame? {
        let headerSize = 128
        let paletteSize = 768
        guard base >= 0, base + headerSize <= data.count
        else { return nil }
        // 서명 자리는 FAST.PAL.COLORKEY이거나 OBS의 0
        // 채움뿐이다(72회차).
        let signatureOK = (0..<signature.count).allSatisfy {
            data[base + $0] == signature[$0]
        } || (0..<signature.count).allSatisfy {
            data[base + $0] == 0
        }
        guard signatureOK else { return nil }
        // 헤더는 서명 자리(17바이트)와 @17, @66..67 외에는 전부 0이다.
        for i in 0..<headerSize where i >= 18 && i != 66 && i != 67 {
            if data[base + i] != 0 { return nil }
        }
        let colorKeyIndex = Int(data[base + 17])
        let frameCount = data.u16(at: base + 66)
        guard frameCount > 0, frameCount <= 5000 else { return nil }

        var pos = base + headerSize
        var frames: [(size: Int, width: Int, height: Int, anchorX: Int, anchorY: Int, dataOffset: Int)] = []
        for _ in 0..<frameCount {
            guard pos + 12 <= data.count else { return nil }
            let size = data.u32(at: pos)
            let width = data.i16(at: pos + 4)
            let height = data.i16(at: pos + 6)
            let anchorX = data.i16(at: pos + 8)
            let anchorY = data.i16(at: pos + 10)
            guard width > 0, width <= 1024,
                  height > 0, height <= 1024,
                  width * height <= 1_000_000,
                  // 앵커 범위(182회차 10번, Python과 같음).
                  (-640...640).contains(anchorX),
                  (-640...640).contains(anchorY),
                  size >= 0, size <= 4_000_000,
                  pos + 12 + size <= data.count else { return nil }
            frames.append((size, width, height, anchorX, anchorY, pos + 12))
            pos += 12 + size
        }
        guard pos + paletteSize <= data.count,
              frames.indices.contains(frameIndex) else { return nil }
        let frame = frames[frameIndex]
        let palette = data[pos..<(pos + paletteSize)]
        // 컬러키는 인덱스가 아니라 팔레트[컬러키] 색상과 같은 픽셀이 투명하다.
        let keyR = palette[palette.startIndex + colorKeyIndex * 3]
        let keyG = palette[palette.startIndex + colorKeyIndex * 3 + 1]
        let keyB = palette[palette.startIndex + colorKeyIndex * 3 + 2]

        guard frame.width > 0, frame.height > 0 else { return nil }
        var rgba = [UInt8](repeating: 0, count: frame.width * frame.height * 4)
        let frameData = data[frame.dataOffset..<(frame.dataOffset + frame.size)]
        if frameData.count < 4 {
            // 빈 프레임(2바이트)은 00 00 형태만 허용한다.
            guard frameData.count == 0
                    || (frameData.count == 2
                        && frameData[frameData.startIndex] == 0
                        && frameData[frameData.startIndex + 1] == 0)
            else { return nil }
        } else {
            let pitch = 640
            let declared = frameData.u16(
                at: frameData.startIndex)
            var cursor = frameData.u16(at: frameData.startIndex + 2)
            var p = frameData.startIndex + 4
            var actual = 0
            var terminated = false
            while p < frameData.endIndex {
                guard p + 2 <= frameData.endIndex
                else { return nil }
                let a = Int(frameData[p])
                let b = Int(frameData[p + 1])
                p += 2
                if a == 0 && b == 0 {
                    terminated = true
                    break // 종료 구간
                }
                // 구간 헤더 둘째 바이트는 count&3이라
                // 0~3만 허용한다(66회차).
                guard b <= 3 else { return nil }
                let count = a * 4 + b
                actual += 1
                guard p + count <= frameData.endIndex else { return nil }
                for j in 0..<count {
                    let y = (cursor + j) / pitch
                    let x = (cursor + j) % pitch
                    // 프레임 밖 픽셀은 조용히 버리지 않는다
                    // (75회차). 현재 pak 전 프레임 0건이다.
                    guard x < frame.width, y >= 0,
                          y < frame.height else { return nil }
                    let index = Int(frameData[p + j])
                    let r = palette[palette.startIndex + index * 3]
                    let g = palette[palette.startIndex + index * 3 + 1]
                    let bl = palette[palette.startIndex + index * 3 + 2]
                    if r == keyR && g == keyG && bl == keyB { continue }
                    let o = (y * frame.width + x) * 4
                    rgba[o] = r
                    rgba[o + 1] = g
                    rgba[o + 2] = bl
                    rgba[o + 3] = 255
                }
                p += count
                cursor += count
                if p >= frameData.endIndex { break }
                guard p + 2 <= frameData.endIndex else { return nil }
                cursor += frameData.u16(at: p)
                p += 2
            }
            guard p == frameData.endIndex else { return nil }
            // 선언 구간 수는 실제와 같거나 종료 구간 포함
            // +1이다(69회차, 현재 pak 전수 분포).
            // 구간 없는 프레임의 초기 커서는 0이어야 한다
            // (107회차).
            guard actual > 0
                    || frameData.u16(
                        at: frameData.startIndex + 2) == 0,
                  declared == actual
                    || declared == actual + 1,
                  !terminated || declared == actual + 1
            else { return nil }
        }

        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(
                width: frame.width, height: frame.height,
                bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: frame.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue:
                    CGImageAlphaInfo.premultipliedLast.rawValue
                    | CGBitmapInfo.byteOrder32Big.rawValue),
                provider: provider, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }

        return SpriteFrame(width: frame.width, height: frame.height,
                           anchorX: frame.anchorX, anchorY: frame.anchorY,
                           image: UIImage(cgImage: image))
    }
}

// MARK: - 아카이브 저장소 (파일 피커 + 북마크 자동 불러오기)

@MainActor
final class ArchiveStore: ObservableObject {
    let audio = SoundManager()
    @Published var archive: DiceArchive?
    @Published var maps: [MapInfo] = []
    @Published var errorMessage: String?
    // 북마크 저장 실패는 불러오기 성공 화면의 오류로
    // 남기지 않고 따로 알린다(104회차).
    @Published var bookmarkWarning: String?
    // 241-3: 앱 안 복사 실패 안내. 불러오기 자체는
    // 성공했으므로 오류와 따로 보여준다.
    @Published var pakCopyWarning: String?
    // 241-4: 북마크 실패로 앱 안 복사본을 열었다는 안내.
    // 원래 파일로 여는 데 성공하면 지운다.
    @Published var cachedCopyNotice: String?
    // 248-2: 불러오는 동안 진행 표시와 진입 차단을 건다.
    @Published var isLoadingArchive = false
    private var loadGeneration = 0
    private var cardPoolCache: [CardKind]?

    private var imageCache: [String: SpriteFrame] = [:]
    private var imageCacheOrder: [String] = []
    private var imageCacheBytes = 0
    private var uiImageCache: [String: UIImage] = [:]
    private var uiImageCacheOrder: [String] = []
    private var uiImageCacheBytes = 0
    private var failedUIImageEntries: Set<String> = []
    private var failedUIImageOrder: [String] = []
    private var failedSpriteKeys: Set<String> = []
    private var failedSpriteOrder: [String] = []
    private var objectDataCache: [Int: Data] = [:]
    private var objectDataCacheOrder: [Int] = []
    private var objectDataCacheBytes = 0
    private var animationCache: [Int: [SpriteAnimation]] = [:]
    private var animationCacheOrder: [Int] = []
    private var frameCountCache: [Int: Int] = [:]
    private var memoryWarningObserver: NSObjectProtocol?

    // 242-4: 캐시 합계 예산. 개별 상한(스프라이트
    // 64MB·UI 64MB+배경 2장·오브젝트 32MB·2배
    // 32MB·효과음 64MB·BGM 64MB)을 다 합치면
    // 300MB를 넘으므로, 합계가 예산을 넘으면 가장
    // 큰 캐시부터 오래된 항목을 축출한다. 2배
    // NSCache는 현재 사용량을 읽을 수 없어 상한을
    // 예약 회계로 센다. 현재 pak 실측 자원량은
    // 예산 아래라 평소 동작은 바뀌지 않는다.
    private static let cacheBudgetBytes = 192_000_000

    private var backgroundCacheBytes: Int {
        uiImageCache.reduce(0) { sum, pair in
            pair.key.hasPrefix("BG/")
                ? sum + uiImageBytes(pair.value) : sum
        }
    }

    private var totalCacheBytes: Int {
        imageCacheBytes + uiImageCacheBytes
            + backgroundCacheBytes + objectDataCacheBytes
            + audio.cacheBytes
            + UIImage.upscaled2xCacheCostLimit
    }

    private func evictOldestImageCache() -> Bool {
        guard imageCacheOrder.count > 1 else { return false }
        let victim = imageCacheOrder.removeFirst()
        if let removed = imageCache.removeValue(
            forKey: victim) {
            imageCacheBytes -= removed.cacheBytes
        }
        return true
    }

    private func evictOldestUIImageCache() -> Bool {
        guard uiImageCacheOrder.count > 1 else { return false }
        let victim = uiImageCacheOrder.first(
            where: { !$0.hasPrefix("BG/") })
            ?? uiImageCacheOrder[0]
        uiImageCacheOrder.removeAll { $0 == victim }
        if let removed = uiImageCache.removeValue(
            forKey: victim),
           !victim.hasPrefix("BG/") {
            uiImageCacheBytes -= uiImageBytes(removed)
        }
        return true
    }

    private func evictOldestObjectCache() -> Bool {
        guard objectDataCacheOrder.count > 1 else {
            return false
        }
        let victim = objectDataCacheOrder.removeFirst()
        if let removed = objectDataCache.removeValue(
            forKey: victim) {
            objectDataCacheBytes -= removed.count
        }
        return true
    }

    private func enforceCacheBudget() {
        while totalCacheBytes > Self.cacheBudgetBytes {
            let sizes = [
                (imageCacheBytes, 0),
                (uiImageCacheBytes + backgroundCacheBytes, 1),
                (objectDataCacheBytes, 2),
            ].sorted { $0.0 > $1.0 }
            var evicted = false
            for (_, kind) in sizes {
                let didEvict = kind == 0
                    ? evictOldestImageCache()
                    : kind == 1
                        ? evictOldestUIImageCache()
                        : evictOldestObjectCache()
                if didEvict {
                    evicted = true
                    break
                }
            }
            if !evicted { break }
        }
    }

    // 242-4: 메모리 경고 때 자원 캐시를 비운다.
    // 화면에 이미 그려진 이미지는 뷰가 참조를 들고
    // 있어 깨지지 않고 다음 그리기 때 pak에서 다시
    // 디코딩하며, 재생 중 BGM·효과음은 플레이어가
    // 데이터를 들고 있어 끊기지 않는다. 실패 키
    // 집합은 재디코딩 반복을 막으므로 남긴다.
    private func handleMemoryWarning() {
        imageCache = [:]
        imageCacheOrder = []
        imageCacheBytes = 0
        uiImageCache = [:]
        uiImageCacheOrder = []
        uiImageCacheBytes = 0
        objectDataCache = [:]
        objectDataCacheOrder = []
        objectDataCacheBytes = 0
        animationCache = [:]
        animationCacheOrder = []
        frameCountCache = [:]
        cardPoolCache = nil
        chessmenCache = nil
        chessmanByIDCache = [:]
        chessmanByNameCache = [:]
        abilityNameCache = nil
        UIImage.clearUpscaled2xCache()
        audio.clearCachesForMemoryWarning()
    }

    // 실패 키 집합 상한(96회차). pak 교체 때만 비우면
    // 조작 pak에서 항목 수만큼 늘어날 수 있다.
    private func markFailedSprite(_ key: String) {
        if failedSpriteKeys.insert(key).inserted {
            failedSpriteOrder.append(key)
        }
        while failedSpriteOrder.count > 512 {
            failedSpriteKeys.remove(
                failedSpriteOrder.removeFirst())
        }
    }

    private func markFailedUIImage(_ key: String) {
        if failedUIImageEntries.insert(key).inserted {
            failedUIImageOrder.append(key)
        }
        while failedUIImageOrder.count > 512 {
            failedUIImageEntries.remove(
                failedUIImageOrder.removeFirst())
        }
    }

    // 애니메이션 캐시 개수 상한(87회차).
    private func storeAnimationCache(
        _ objectID: Int, _ result: [SpriteAnimation]
    ) {
        if animationCache[objectID] == nil {
            animationCacheOrder.append(objectID)
        }
        animationCache[objectID] = result
        while animationCacheOrder.count > 256 {
            let victim = animationCacheOrder.removeFirst()
            animationCache[victim] = nil
            frameCountCache[victim] = nil
        }
    }
    private let bookmarkKey = "dicePakBookmark"

    init() {
        // 게임을 켜면 설정에서 누르지 않아도 로그 파일이
        // 먼저 생기고, 이후 기록이 같은 파일에 쌓인다.
        GameLogStore.startSession()
        // 241-1: 지난 실행이 임시 복사 단계에서 죽어 남은
        // 고아 staging 파일을 시작 때 정리한다.
        Self.removeOrphanStagingCopies()
        // 241-2: 옛 버전이 남긴 앱 안 복사본도 백업에서 뺀다.
        if let cached = Self.cachedPakURL(),
           FileManager.default.fileExists(atPath: cached.path) {
            Self.excludeFromBackup(cached)
        }
        // 242-4: 오디오 캐시가 늘면 합계 예산을 검사하고,
        // 메모리 경고 때 전 캐시를 비운다.
        audio.onCacheGrowth = { [weak self] in
            self?.enforceCacheBudget()
        }
        memoryWarningObserver = NotificationCenter.default
            .addObserver(
                forName: UIApplication
                    .didReceiveMemoryWarningNotification,
                object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.handleMemoryWarning()
                }
            }
        restoreBookmark()
    }

    // 241-1: Application Support 안 dice.pak.staging-*
    // 임시 복사본을 전부 지운다. 본 복사본(dice.pak)은
    // 건드리지 않는다.
    private nonisolated static func removeOrphanStagingCopies() {
        guard let cached = cachedPakURL() else { return }
        let directory = cached.deletingLastPathComponent()
        guard let files = try? FileManager.default
            .contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])
        else { return }
        for file in files
        where file.lastPathComponent
            .hasPrefix("dice.pak.staging-") {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // 241-2: 다시 만들 수 있는 파일은 iCloud 백업에서
    // 뺀다. 세이브에는 쓰지 않는다.
    nonisolated static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableURL = url
        try? mutableURL.setResourceValues(values)
    }

    func load(url: URL, fallbackToCachedCopy: Bool = false,
              fromCachedCopyFallback: Bool = false) {
        // 무거운 읽기·압축 해제·CRC 검증은 메인 액터
        // 밖에서 하고 결과 적용만 메인에서 한다(100회차).
        // 세대 카운터로 오래된 불러오기 결과를 버린다.
        // 248-2: 세대 검사를 통과한 결과에서만 진행
        // 표시를 내린다. 오래된 결과는 최신 불러오기가
        // 아직 도는 중이라 표시를 건드리지 않는다.
        isLoadingArchive = true
        loadGeneration += 1
        let generation = loadGeneration
        Task.detached(priority: .userInitiated) {
            let result = Result {
                try Self.loadArchive(url: url)
            }
            await MainActor.run {
                guard generation == self.loadGeneration
                else {
                    // 오래된 불러오기의 임시 복사본은
                    // 버린다. 앱 안 복사본을 덮지 않는다
                    // (182회차 9번).
                    if case .success(let loaded) = result,
                       let staged = loaded.stagedCopyURL {
                        try? FileManager.default
                            .removeItem(at: staged)
                    }
                    return
                }
                switch result {
                case .success(let loaded):
                    self.isLoadingArchive = false
                    // 241-3: 임시 복사 단계 실패는 화면에도
                    // 알린다. 교체까지 성공하면 지운다.
                    var copyWarning = loaded.copyWarning
                    // 세대 검사를 통과한 뒤에만 임시
                    // 복사본을 앱 안 복사본으로 바꾼다.
                    if let staged = loaded.stagedCopyURL,
                       let cached = Self.cachedPakURL() {
                        do {
                            if FileManager.default
                                .fileExists(atPath: cached.path) {
                                _ = try FileManager.default
                                    .replaceItemAt(cached,
                                                   withItemAt: staged)
                            } else {
                                try FileManager.default
                                    .moveItem(at: staged,
                                              to: cached)
                            }
                            // 241-2: 앱 안 복사본은 백업 제외.
                            Self.excludeFromBackup(cached)
                            copyWarning = nil
                        } catch {
                            try? FileManager.default
                                .removeItem(at: staged)
                            copyWarning =
                                "dice.pak을 앱 안에 복사하지 못했어. "
                                + "지금 게임은 되지만, 원래 파일이 "
                                + "사라지면 다음 실행 때 다시 "
                                + "불러와야 해."
                            GameLogStore.record(
                                "dice.pak 앱 안 복사 실패: "
                                    + error.localizedDescription)
                        }
                    }
                    self.pakCopyWarning = copyWarning
                    self.applyLoadedArchive(
                        loaded.archive, maps: loaded.maps,
                        url: url, bookmark: loaded.bookmark,
                        fromCachedCopyFallback:
                            fromCachedCopyFallback)
                case .failure(let error):
                    // 북마크 복원이 실패하면 앱 안에 남긴
                    // 복사본으로 자동 불러오기를 이어간다.
                    if fallbackToCachedCopy,
                       let cached = Self.cachedPakURL(),
                       cached != url,
                       FileManager.default.fileExists(
                           atPath: cached.path) {
                        GameLogStore.record(
                            "dice.pak 북마크 파일 불러오기 실패, "
                                + "앱 안 복사본으로 복원")
                        // 241-4/248-2: 복사본 불러오기가
                        // 이어지므로 진행 표시는 유지하고,
                        // 성공하면 복사본으로 열었다고 알린다.
                        self.load(url: cached,
                                  fromCachedCopyFallback: true)
                        return
                    }
                    self.isLoadingArchive = false
                    self.errorMessage =
                        (error as? LocalizedError)?
                            .errorDescription
                        ?? error.localizedDescription
                    GameLogStore.record(
                        "dice.pak 불러오기 실패: "
                            + "\(url.lastPathComponent) "
                            + "\(self.errorMessage ?? error.localizedDescription)")
                }
            }
        }
    }

    // 검증 통과한 dice.pak을 앱 안에 남겨 두는 자리.
    // 북마크가 깨져도 재실행 때 이 복사본으로 연다.
    private nonisolated static func cachedPakURL() -> URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("dice.pak")
    }

    private nonisolated static func loadArchive(
        url: URL
    ) throws -> (archive: DiceArchive, maps: [MapInfo],
                 bookmark: Data?, stagedCopyURL: URL?,
                 copyWarning: String?) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        // 크기 조회 실패만으로 거부하지 않는다(106회차).
        // 알려진 크기가 상한을 넘으면 먼저 거부하고,
        // 읽기는 상한을 넘지 않게 제한한다.
        let fileSize = (try? url.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize
        if let fileSize, fileSize > 200_000_000 {
            throw ArchiveError.parseFailed(
                "파일 크기가 올바르지 않아")
        }
        let data = try readCapped(url: url,
                                  cap: 200_000_000)
        guard !data.isEmpty else {
            throw ArchiveError.parseFailed(
                "파일 크기가 올바르지 않아")
        }
        let archive = try DiceArchive(
            data: data, fileName: url.lastPathComponent)
        let maps = try DiceParser.parseMapList(
            archive.entryData("MapList.d1"))
        // 불완전한 pak으로 교체해 기존 아카이브와
        // 북마크를 잃지 않도록 필수 자원을 먼저 본다.
        let names = archive.entryNames
        // 앱이 실제로 읽는 접두사만 필수다(96·101회차).
        // Dialog/BNR/Map/Region/D1Region/Room은 읽는
        // 코드가 없어 뺐다. pack_dice도 같은 기준이다.
        let requiredPrefixes = [
            "CHR/", "ABL/", "CRD/", "DMP/", "TIS/",
            "OBS/", "OBS2/", "OBS3/", "IMG/", "SND/",
            "SND2/", "SND3/", "Gif/",
        ]
        let mapResourcesComplete = maps.allSatisfy { map in
            let base = String(format: "DMP/%04d", map.id)
            return archive.contains(base + ".dmp")
                && archive.contains(base + ".dmo")
                && archive.contains(base + ".mve")
        }
        let bgmComplete = (0...6).allSatisfy { track in
            archive.contains(
                String(format: "MIDI/%02d.mp3", track))
                || archive.contains(
                    String(format: "MIDI/%02d.mid", track))
        }
        guard archive.entryCount >= 100,
              archive.contains("CRD/CardList.ini"),
              mapResourcesComplete, bgmComplete,
              requiredPrefixes.allSatisfy({ prefix in
                  names.contains { $0.hasPrefix(prefix) }
              }) else {
            throw ArchiveError.parseFailed(
                "필수 자원이 빠진 dice.pak이야")
        }
        // 카드 풀은 정확히 21종이어야 한다
        // (133회차 7번).
        let cardFiles = DiceParser.parseCardList(
            try archive.entryData("CRD/CardList.ini"))
        guard cardFiles.count == 21,
              cardFiles.allSatisfy({ file in
                  guard let data = try? archive.entryData(
                      "CRD/" + file),
                      let id = Int(file.dropLast(4))
                  else { return false }
                  return !DiceParser.parseCard(
                      data, id: id).name.isEmpty
              }) else {
            throw ArchiveError.parseFailed(
                "카드 풀이 21종이 아닌 dice.pak이야")
        }
        // 맵 자원 내용과 DMO 참조 대상까지 본다
        // (122회차 16번, 131회차 10번).
        for map in maps {
            let base = String(format: "DMP/%04d", map.id)
            let mapData = try DiceParser.parseMap(
                dmp: archive.entryData(base + ".dmp"),
                dmo: archive.entryData(base + ".dmo"))
            _ = try DiceParser.parseRoutes(
                mve: archive.entryData(base + ".mve"),
                map: mapData)
            guard mapData.tiles.allSatisfy({
                      archive.contains("TIS/" + $0.file)
                  }),
                  mapData.objects.allSatisfy({ object in
                      ["OBS", "OBS2", "OBS3"].contains {
                          archive.contains(
                              "\($0)/\(object.objectID).obs")
                              || archive.contains(String(
                                  format: "\($0)/%04d.obs",
                                  object.objectID))
                      } && (object.value == 0
                            || archive.contains(String(
                                format: "CHR/%04d.chr",
                                object.value)))
                  }) else {
                throw ArchiveError.parseFailed(
                    "맵 참조 자원이 빠진 dice.pak이야")
            }
        }
        // 전 항목을 압축 해제·CRC까지 확인한 뒤에만
        // 교체한다(80·93회차). 단 앱이 읽지 않는 원본
        // 묶음(BNR/Map/Region/D1Region/Dialog/Room)은
        // 검증 비용을 줄이려 건너뛴다(100회차 부분).
        // pak에서 제거하지는 않는다.
        let unusedPrefixes = [
            "BNR/", "Map/", "Region/", "D1Region/",
            "Dialog/", "Room/",
        ]
        for name in names
        where !unusedPrefixes.contains(where: {
            name.hasPrefix($0)
        }) {
            // CRC만이 아니라 자원 내용도 파싱한다
            // (122회차 16번).
            let data = try archive.entryData(name)
            try validateEntryContent(name: name, data: data)
        }
        // 북마크는 보안 범위 접근이 켜져 있는 동안
        // 만들어야 한다. 접근을 끊은 뒤 만들면 다음
        // 실행 때 파일을 찾지 못한다. 아마가미·
        // 악튜러스도 접근 중에 북마크를 만든다.
        let bookmark = try? url.bookmarkData(
            options: [], includingResourceValuesForKeys: nil,
            relativeTo: nil)
        // 검증 통과한 파일은 앱 안에도 복사해 둔다.
        // 북마크 복원이 깨져도 재실행 때 이 복사본으로
        // 자동 불러오기가 이어진다. 복사본 자체를
        // 불러온 경우에는 다시 쓰지 않는다.
        // 여기서는 임시 파일에만 쓰고, 세대 검사를
        // 통과한 적용 단계에서 복사본으로 바꾼다.
        // 오래된 불러오기가 늦게 끝나도 현재 적용본의
        // 복사본을 덮지 않는다(182회차 9번).
        var stagedCopyURL: URL?
        var copyWarning: String?
        if let cached = cachedPakURL() {
            if cached != url {
                do {
                    try FileManager.default.createDirectory(
                        at: cached.deletingLastPathComponent(),
                        withIntermediateDirectories: true)
                    let staged = cached
                        .deletingLastPathComponent()
                        .appendingPathComponent(
                            "dice.pak.staging-\(UUID().uuidString)")
                    try data.write(to: staged, options: .atomic)
                    // 249-5: 교체 전 임시 복사본도 백업에서
                    // 뺀다. 중간에 죽어 고아가 돼도 약 43MB가
                    // 백업에 들어가지 않는다.
                    Self.excludeFromBackup(staged)
                    stagedCopyURL = staged
                } catch {
                    // 241-3: 로그만이 아니라 화면 안내로도
                    // 돌려준다.
                    copyWarning =
                        "dice.pak을 앱 안에 복사하지 못했어. "
                        + "지금 게임은 되지만, 원래 파일이 "
                        + "사라지면 다음 실행 때 다시 "
                        + "불러와야 해."
                    GameLogStore.record(
                        "dice.pak 앱 안 복사 실패: "
                            + error.localizedDescription)
                }
            }
        } else {
            copyWarning =
                "dice.pak을 앱 안에 복사하지 못했어. "
                + "지금 게임은 되지만, 원래 파일이 "
                + "사라지면 다음 실행 때 다시 불러와야 해."
            GameLogStore.record(
                "dice.pak 앱 안 복사 실패: 복사 위치 없음")
        }
        return (archive, maps, bookmark, stagedCopyURL,
                copyWarning)
    }

    // 불러오기 내용 검증(122회차 16번). 앱이 읽는
    // 형식은 실제 파서로, 이미지는 서명으로 본다.
    private nonisolated static func validateEntryContent(
        name: String, data: Data
    ) throws {
        func fail() throws {
            throw ArchiveError.parseFailed(
                "자원 내용이 깨진 dice.pak이야: \(name)")
        }
        let lower = name.lowercased()
        let stem = name.split(separator: "/").last
            .map(String.init) ?? ""
        func numericID(_ ext: String) -> Int? {
            guard stem.count == 4 + ext.count,
                  stem.hasSuffix(ext),
                  stem.prefix(4).allSatisfy({
                      $0.isASCII && $0.isNumber
                  }) else { return nil }
            return Int(stem.prefix(4))
        }
        if lower.hasSuffix(".chr") {
            guard let id = numericID(".chr"),
                  (try? DiceParser.parseChessman(
                      data, id: id)) != nil
            else { try fail(); return }
        } else if lower.hasSuffix(".abl") {
            // Python parse_abl과 같은 기준이다
            // (182회차 15번): 게이지 최대치@252,
            // ID@256, 이름@260, 지속@324, 트리거@326,
            // @328은 0/2, 효과 타입@330, 보정량@332,
            // 버전@128은 336형 "1.0"·344형 빈 문자열,
            // 344형 꼬리는 u32 100 + u32 0이다.
            guard let id = numericID(".abl"),
                  data.count == 336 || data.count == 344,
                  (1...1000).contains(data.u32(at: 252)),
                  data.u32(at: 256) == id,
                  (1...10000).contains(id),
                  !cString(data, at: 260, length: 64).isEmpty,
                  data.u16(at: 324) <= 20000,
                  data.u16(at: 326) <= 1000,
                  [0, 2].contains(data.u16(at: 328)),
                  data.u16(at: 330) <= 20000,
                  data.u32(at: 332) <= 10000,
                  cString(data, at: 128, length: 64)
                      == (data.count == 336 ? "1.0" : ""),
                  data.count == 336
                      || (data.u32(at: 336) == 100
                          && data.u32(at: 340) == 0)
            else { try fail(); return }
        } else if name.hasPrefix("CRD/")
                    && lower.hasSuffix(".crd") {
            guard let id = numericID(".crd"),
                  !DiceParser.parseCard(data, id: id)
                      .name.isEmpty
            else { try fail(); return }
        } else if lower.hasSuffix(".obs")
                    || lower.hasSuffix(".tis")
                    || lower.hasSuffix(".spr") {
            // 첫 스프라이트 프레임 수만 보지 않는다
            // (182회차 14번). 뒤 스프라이트 헤더가
            // 깨지면 레이아웃 수집이 거기서 멈추고
            // 애니메이션 표 파싱이 실패하므로, OBS는
            // 표가 실제로 파싱되는지까지 본다. 원래
            // 애니메이션 없는 UI 시트 10종만 꼬리
            // 형태를 본다(Python pack_dice와 같음).
            let detail = SpriteDecoder
                .spriteLayoutsDetail(in: data)
            guard !detail.layouts.isEmpty,
                  detail.layouts.allSatisfy({
                      $0.frameCount > 0
                  })
            else { try fail(); return }
            if lower.hasSuffix(".obs") {
                let animationless: Set<String> = [
                    "obs/1167.obs", "obs/1170.obs",
                    "obs/1183.obs", "obs/1185.obs",
                    "obs/1186.obs", "obs/1187.obs",
                    "obs/1192.obs", "obs/1193.obs",
                    "obs/1197.obs", "obs/1198.obs"]
                if animationless.contains(lower) {
                    guard let last = detail.layouts.last
                    else { try fail(); return }
                    let tail = [UInt8](
                        data[last.endOffset...])
                    let expectedTail: [UInt8] =
                        (lower == "obs/1185.obs"
                            || lower == "obs/1186.obs")
                        ? [1, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF]
                            + [UInt8](repeating: 0, count: 38)
                        : [UInt8](repeating: 0, count: 38)
                    guard tail == expectedTail
                    else { try fail(); return }
                } else {
                    guard !SpriteDecoder
                        .animations(in: data).isEmpty
                    else { try fail(); return }
                }
            } else {
                // SPR/TIS 단일 스프라이트는 파일 끝에서
                // 끝나야 한다(꼬리 쓰레기 거부).
                guard detail.layouts.last?.endOffset
                        == data.count
                else { try fail(); return }
            }
        } else if lower.hasSuffix(".snd") {
            guard WavConverter.playableWav(from: data) != nil
            else { try fail(); return }
        } else if lower.hasSuffix(".gif") {
            guard Self.isValidGIF(data)
            else { try fail(); return }
        } else if lower.hasSuffix(".png") {
            guard Self.isValidPNG(data)
            else { try fail(); return }
        } else if lower.hasSuffix(".bmp") {
            guard Self.isValidBMP(data)
            else { try fail(); return }
        } else if lower.hasSuffix(".mp3") {
            guard Self.isValidMP3(data)
            else { try fail(); return }
        } else if lower.hasSuffix(".mid") {
            guard Self.isValidMID(data)
            else { try fail(); return }
        } else if lower.hasSuffix(".jpg")
                    || lower.hasSuffix(".jpeg") {
            // BG 배경 JPEG 5장도 내용 검사한다(178회차 12번).
            guard Self.isValidJPEG(data)
            else { try fail(); return }
        }
        // dmp/dmo/mve는 맵별로 위에서 파싱했고,
        // ini 등 나머지는 0바이트 거부로 충분하다.
    }


    // 구조 검증(139회차 15번). 서명만 보던 GIF/PNG/BMP/
    // MP3/MID를 블록·청크·프레임 단위로 걷는다.
    private nonisolated static func isValidGIF(
        _ data: Data
    ) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 14,
              Array(bytes[0..<6]) == Array("GIF87a".utf8)
                  || Array(bytes[0..<6])
                      == Array("GIF89a".utf8)
        else { return false }
        let width = Int(bytes[6]) | Int(bytes[7]) << 8
        let height = Int(bytes[8]) | Int(bytes[9]) << 8
        guard width > 0, height > 0,
              width <= 4096, height <= 4096
        else { return false }
        let globalPacked = bytes[10]
        var pos = 13
        if globalPacked & 0x80 != 0 {
            pos += 3 * (1 << (Int(globalPacked & 0x07) + 1))
            guard pos <= bytes.count else { return false }
        }
        func skipSubBlocks(_ start: Int) -> Int? {
            var cursor = start
            while cursor < bytes.count {
                let size = Int(bytes[cursor])
                cursor += 1
                if size == 0 { return cursor }
                cursor += size
                guard cursor <= bytes.count else {
                    return nil
                }
            }
            return nil
        }
        // LZW 페이로드를 모아 실제로 디코딩한다
        // (182회차 13번). 서브블록만 건너뛰면 깨진
        // LZW가 통과한다. Python _gif_lzw_decode와
        // 같은 규칙이며, 사전 항목은 길이와 첫
        // 심볼만 들고 있어 픽셀을 만들지 않는다.
        func collectSubBlocks(
            _ start: Int
        ) -> (payload: [UInt8], next: Int)? {
            var cursor = start
            var payload: [UInt8] = []
            while cursor < bytes.count {
                let size = Int(bytes[cursor])
                cursor += 1
                if size == 0 { return (payload, cursor) }
                guard cursor + size <= bytes.count
                else { return nil }
                payload.append(
                    contentsOf: bytes[cursor..<(cursor + size)])
                cursor += size
            }
            return nil
        }
        func isValidLZW(payload: [UInt8], minCode: Int,
                        expectedPixels: Int) -> Bool {
            let clear = 1 << minCode
            let eoi = clear + 1
            var bitPos = 0
            let totalBits = payload.count * 8
            func readCode(_ size: Int) -> Int? {
                guard bitPos + size <= totalBits
                else { return nil }
                var value = 0
                for i in 0..<size {
                    let bit = (payload[(bitPos + i) / 8]
                        >> ((bitPos + i) % 8)) & 1
                    value |= Int(bit) << i
                }
                bitPos += size
                return value
            }
            // 사전 항목의 (길이, 첫 심볼). 클리어/EOI
            // 자리는 길이 0이다.
            var lengths: [Int] = []
            var firsts: [Int] = []
            var codeSize = minCode + 1
            var previous: (length: Int, first: Int)?
            var pixels = 0
            while true {
                guard let code = readCode(codeSize)
                else { return false }
                if code == clear {
                    lengths = [Int](repeating: 1, count: clear)
                        + [0, 0]
                    firsts = Array(0..<clear) + [0, 0]
                    codeSize = minCode + 1
                    previous = nil
                    continue
                }
                guard !lengths.isEmpty else { return false }
                if code == eoi { break }
                guard let prev = previous else {
                    guard code < clear else { return false }
                    pixels += 1
                    previous = (1, code)
                    continue
                }
                let entry: (length: Int, first: Int)
                if code < lengths.count,
                   lengths[code] > 0 {
                    entry = (lengths[code], firsts[code])
                } else if code == lengths.count {
                    entry = (prev.length + 1, prev.first)
                } else {
                    return false
                }
                pixels += entry.length
                guard pixels <= expectedPixels
                else { return false }
                if lengths.count < 4096 {
                    lengths.append(prev.length + 1)
                    firsts.append(prev.first)
                    if lengths.count == (1 << codeSize),
                       codeSize < 12 {
                        codeSize += 1
                    }
                }
                previous = entry
            }
            return pixels == expectedPixels
        }
        var frames = 0
        while pos < bytes.count {
            let marker = bytes[pos]
            pos += 1
            if marker == 0x3B {
                return pos == bytes.count && frames > 0
            } else if marker == 0x21 {
                guard pos < bytes.count,
                      let next = skipSubBlocks(pos + 1)
                else { return false }
                pos = next
            } else if marker == 0x2C {
                guard pos + 9 <= bytes.count else {
                    return false
                }
                // 디스크립터 위치가 논리 화면 안에
                // 들어와야 한다(182회차 13번).
                let left = Int(bytes[pos])
                    | Int(bytes[pos + 1]) << 8
                let top = Int(bytes[pos + 2])
                    | Int(bytes[pos + 3]) << 8
                let imageWidth = Int(bytes[pos + 4])
                    | Int(bytes[pos + 5]) << 8
                let imageHeight = Int(bytes[pos + 6])
                    | Int(bytes[pos + 7]) << 8
                let packed = bytes[pos + 8]
                guard imageWidth > 0, imageHeight > 0,
                      left + imageWidth <= width,
                      top + imageHeight <= height,
                      // 예약 비트는 0, 전역·지역 색상표
                      // 중 하나는 있어야 한다.
                      packed & 0x18 == 0,
                      globalPacked & 0x80 != 0
                          || packed & 0x80 != 0
                else { return false }
                pos += 9
                if packed & 0x80 != 0 {
                    pos += 3 * (1 << (Int(packed & 0x07) + 1))
                    guard pos <= bytes.count
                    else { return false }
                }
                guard pos < bytes.count,
                      (2...8).contains(Int(bytes[pos])),
                      let collected = collectSubBlocks(pos + 1),
                      isValidLZW(
                          payload: collected.payload,
                          minCode: Int(bytes[pos]),
                          expectedPixels:
                              imageWidth * imageHeight)
                else { return false }
                pos = collected.next
                frames += 1
            } else {
                return false
            }
        }
        return false
    }

    private nonisolated static func isValidPNG(
        _ data: Data
    ) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 8,
              Array(bytes[0..<8]) == [
                  0x89, 0x50, 0x4E, 0x47,
                  0x0D, 0x0A, 0x1A, 0x0A]
        else { return false }
        var pos = 8
        var seenIHDR = false
        var seenIDAT = false
        while pos + 12 <= bytes.count {
            let length = Int(bytes[pos]) << 24
                | Int(bytes[pos + 1]) << 16
                | Int(bytes[pos + 2]) << 8
                | Int(bytes[pos + 3])
            guard length >= 0, length <= 64_000_000,
                  pos + 12 + length <= bytes.count
            else { return false }
            let type = Array(bytes[(pos + 4)..<(pos + 8)])
            guard type.allSatisfy({
                (65...90).contains($0)
                    || (97...122).contains($0)
            }) else { return false }
            let storedCRC = UInt32(bytes[pos + 8 + length]) << 24
                | UInt32(bytes[pos + 9 + length]) << 16
                | UInt32(bytes[pos + 10 + length]) << 8
                | UInt32(bytes[pos + 11 + length])
            guard crc32(Data(
                bytes[(pos + 4)..<(pos + 8 + length)]))
                == storedCRC
            else { return false }
            let typeName = String(
                bytes: type, encoding: .ascii) ?? ""
            if !seenIHDR {
                guard typeName == "IHDR", length == 13
                else { return false }
                let width = Int(bytes[pos + 8]) << 24
                    | Int(bytes[pos + 9]) << 16
                    | Int(bytes[pos + 10]) << 8
                    | Int(bytes[pos + 11])
                let height = Int(bytes[pos + 12]) << 24
                    | Int(bytes[pos + 13]) << 16
                    | Int(bytes[pos + 14]) << 8
                    | Int(bytes[pos + 15])
                guard width > 0, height > 0,
                      width <= 4096, height <= 4096
                else { return false }
                seenIHDR = true
            } else if typeName == "IHDR" {
                return false
            }
            if typeName == "IDAT" { seenIDAT = true }
            pos += 12 + length
            if typeName == "IEND" {
                return length == 0 && seenIDAT
                    && pos == bytes.count
            }
        }
        return false
    }

    private nonisolated static func isValidBMP(
        _ data: Data
    ) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 54,
              bytes[0] == 0x42, bytes[1] == 0x4D
        else { return false }
        func u32(_ offset: Int) -> Int {
            Int(bytes[offset])
                | Int(bytes[offset + 1]) << 8
                | Int(bytes[offset + 2]) << 16
                | Int(bytes[offset + 3]) << 24
        }
        func i32(_ offset: Int) -> Int {
            let value = u32(offset)
            return value >= 0x8000_0000
                ? value - 0x1_0000_0000 : value
        }
        let dataOffset = u32(10)
        let dibSize = u32(14)
        let width = i32(18)
        let height = i32(22)
        let planes = Int(bytes[26]) | Int(bytes[27]) << 8
        let bpp = Int(bytes[28]) | Int(bytes[29]) << 8
        let compression = u32(30)
        guard dibSize >= 40, width > 0, height != 0,
              width <= 4096, abs(height) <= 4096,
              planes == 1,
              [1, 4, 8, 16, 24, 32].contains(bpp),
              compression == 0 || compression == 3,
              dataOffset >= 14 + dibSize,
              dataOffset < bytes.count
        else { return false }
        let rowBytes = ((bpp * width + 31) / 32) * 4
        return dataOffset + rowBytes * abs(height)
            <= bytes.count
    }

    private nonisolated static func isValidMP3(
        _ data: Data
    ) -> Bool {
        let bytes = [UInt8](data)
        var pos = 0
        if bytes.count >= 10,
           Array(bytes[0..<3]) == Array("ID3".utf8) {
            guard (2...4).contains(Int(bytes[3])),
                  bytes[6] < 0x80, bytes[7] < 0x80,
                  bytes[8] < 0x80, bytes[9] < 0x80
            else { return false }
            let tagSize = Int(bytes[6]) << 21
                | Int(bytes[7]) << 14
                | Int(bytes[8]) << 7 | Int(bytes[9])
            pos = 10 + tagSize
            if bytes[3] == 4, bytes[5] & 0x10 != 0 {
                guard pos + 10 <= bytes.count,
                      Array(bytes[pos..<(pos + 3)])
                          == Array("3DI".utf8)
                else { return false }
                pos += 10
            }
        }
        var end = bytes.count
        if end - pos > 128,
           Array(bytes[(end - 128)..<(end - 125)])
               == Array("TAG".utf8) {
            end -= 128
        }
        let bitratesV1: [[Int]] = [
            [32, 64, 96, 128, 160, 192, 224, 256,
             288, 320, 352, 384, 416, 448],
            [32, 48, 56, 64, 80, 96, 112, 128,
             160, 192, 224, 256, 320, 384],
            [32, 40, 48, 56, 64, 80, 96, 112,
             128, 160, 192, 224, 256, 320],
        ]
        let bitratesV2: [[Int]] = [
            [32, 48, 56, 64, 80, 96, 112, 128,
             144, 160, 176, 192, 224, 256],
            [8, 16, 24, 32, 40, 48, 56, 64,
             80, 96, 112, 128, 144, 160],
            [8, 16, 24, 32, 40, 48, 56, 64,
             80, 96, 112, 128, 144, 160],
        ]
        var frames = 0
        var streamParams: [Int]? = nil
        while pos < end {
            guard pos + 4 <= end else { return false }
            let header = Int(bytes[pos]) << 24
                | Int(bytes[pos + 1]) << 16
                | Int(bytes[pos + 2]) << 8
                | Int(bytes[pos + 3])
            guard header >> 21 == 0x7FF else { return false }
            let versionBits = (header >> 19) & 0x3
            let layerBits = (header >> 17) & 0x3
            let bitrateIndex = (header >> 12) & 0xF
            let rateIndex = (header >> 10) & 0x3
            let padding = (header >> 9) & 0x1
            guard versionBits != 1, layerBits != 0,
                  (1...14).contains(bitrateIndex),
                  rateIndex < 3
            else { return false }
            let layer = 4 - layerBits
            let rates: [Int]
            switch versionBits {
            case 3: rates = [44100, 48000, 32000]
            case 2: rates = [22050, 24000, 16000]
            default: rates = [11025, 12000, 8000]
            }
            let rate = rates[rateIndex]
            let bitrate = (versionBits == 3
                ? bitratesV1 : bitratesV2)[layer - 1][
                    bitrateIndex - 1] * 1000
            let params = [versionBits, layer, rate,
                          (header >> 6) & 0x3]
            if let streamParams, streamParams != params {
                return false
            }
            streamParams = params
            let frameSize: Int
            if layer == 1 {
                frameSize = (12 * bitrate / rate
                    + padding) * 4
            } else if layer == 3, versionBits != 3 {
                frameSize = 72 * bitrate / rate + padding
            } else {
                frameSize = 144 * bitrate / rate + padding
            }
            guard frameSize >= 4, pos + frameSize <= end
            else { return false }
            pos += frameSize
            frames += 1
        }
        return frames > 0 && pos == end
    }

    // JPEG 구조 검증(178회차 12번). SOI·세그먼트·SOF
    // 치수·SOS 스캔·EOI 종료를 걷는다. 스캔 안의
    // FF00 채움과 RST 마커는 건너뛴다.
    private nonisolated static func isValidJPEG(
        _ data: Data
    ) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 4,
              bytes[0] == 0xFF, bytes[1] == 0xD8
        else { return false }
        var pos = 2
        var seenSOF = false
        var seenSOS = false
        while pos + 1 < bytes.count {
            guard bytes[pos] == 0xFF else { return false }
            var marker = bytes[pos + 1]
            // 채움 FF는 건너뛴다.
            while marker == 0xFF {
                pos += 1
                guard pos + 1 < bytes.count else {
                    return false
                }
                marker = bytes[pos + 1]
            }
            pos += 2
            if marker == 0xD9 {
                return seenSOF && seenSOS
                    && pos == bytes.count
            }
            if marker == 0x01
                || (0xD0...0xD7).contains(marker) {
                continue
            }
            guard marker != 0x00, marker != 0xD8,
                  pos + 2 <= bytes.count
            else { return false }
            let length = Int(bytes[pos]) << 8
                | Int(bytes[pos + 1])
            guard length >= 2,
                  pos + length <= bytes.count
            else { return false }
            let isSOF = (0xC0...0xCF).contains(marker)
                && marker != 0xC4 && marker != 0xC8
                && marker != 0xCC
            if isSOF {
                guard length >= 8 else { return false }
                let height = Int(bytes[pos + 3]) << 8
                    | Int(bytes[pos + 4])
                let width = Int(bytes[pos + 5]) << 8
                    | Int(bytes[pos + 6])
                guard width > 0, height > 0,
                      width <= 8192, height <= 8192
                else { return false }
                seenSOF = true
            }
            pos += length
            if marker == 0xDA {
                guard seenSOF else { return false }
                seenSOS = true
                // 스캔 데이터: FF00은 채움, FFD0~D7은
                // 재시작, 그 외 FF 마커에서 스캔이 끝난다.
                var scan = pos
                var ended = false
                while scan + 1 < bytes.count {
                    if bytes[scan] != 0xFF {
                        scan += 1
                        continue
                    }
                    let next = bytes[scan + 1]
                    if next == 0x00
                        || (0xD0...0xD7).contains(next) {
                        scan += 2
                        continue
                    }
                    if next == 0xFF {
                        scan += 1
                        continue
                    }
                    ended = true
                    break
                }
                guard ended else { return false }
                pos = scan
            }
        }
        return false
    }

    private nonisolated static func isValidMID(
        _ data: Data
    ) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 14,
              Array(bytes[0..<4]) == Array("MThd".utf8)
        else { return false }
        func u16be(_ offset: Int) -> Int {
            Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
        }
        func u32be(_ offset: Int) -> Int {
            Int(bytes[offset]) << 24
                | Int(bytes[offset + 1]) << 16
                | Int(bytes[offset + 2]) << 8
                | Int(bytes[offset + 3])
        }
        let headerLength = u32be(4)
        guard headerLength >= 6,
              8 + headerLength <= bytes.count
        else { return false }
        let format = u16be(8)
        let trackCount = u16be(10)
        let division = u16be(12)
        guard format == 0 || format == 1,
              trackCount > 0, division != 0,
              format != 0 || trackCount == 1
        else { return false }
        var pos = 8 + headerLength
        var tracks = 0
        while pos < bytes.count {
            guard pos + 8 <= bytes.count else {
                return false
            }
            let length = u32be(pos + 4)
            guard length >= 0,
                  pos + 8 + length <= bytes.count
            else { return false }
            if Array(bytes[pos..<(pos + 4)])
                == Array("MTrk".utf8) {
                tracks += 1
            }
            pos += 8 + length
        }
        return pos == bytes.count && tracks == trackCount
    }

    private nonisolated static func readCapped(
        url: URL, cap: Int
    ) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while data.count <= cap {
            let chunk = try handle.read(
                upToCount: min(1_000_000,
                               cap + 1 - data.count))
            guard let chunk, !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard data.count <= cap else {
            throw ArchiveError.parseFailed(
                "파일 크기가 올바르지 않아")
        }
        return data
    }

    private func applyLoadedArchive(
        _ archive: DiceArchive, maps: [MapInfo], url: URL,
        bookmark: Data?,
        fromCachedCopyFallback: Bool = false
    ) {
        // 검증 통과 뒤에야 옛 캐시를 비우고 교체한다.
        self.imageCache = [:]
        self.imageCacheOrder = []
        self.imageCacheBytes = 0
        self.uiImageCache = [:]
        self.uiImageCacheOrder = []
        self.uiImageCacheBytes = 0
        self.failedSpriteKeys = []
        self.failedSpriteOrder = []
        self.objectDataCache = [:]
        self.objectDataCacheOrder = []
        self.objectDataCacheBytes = 0
        self.animationCache = [:]
        self.animationCacheOrder = []
        self.frameCountCache = [:]
        self.abilityNameCache = nil
        self.chessmenCache = nil
        self.chessmanByIDCache = [:]
        self.failedChessmanIDs = []
        self.chessmanByNameCache = [:]
        self.failedChessmanNames = []
        self.failedUIImageEntries = []
        self.failedUIImageOrder = []
        self.cardPoolCache = nil
        self.archive = archive
        self.audio.setArchive(archive)
        self.audio.playMenuBGM()
        self.maps = maps
        self.errorMessage = nil
        // 접근 중에 만든 북마크를 그대로 저장한다.
        // 없을 때만 접근을 다시 켜서 만들어 본다.
        // 앱 안 복사본으로 연 경우에는 원래 파일
        // 북마크를 복사본 북마크로 덮지 않는다.
        // 241-4: 북마크 실패로 복사본을 열었으면 그 사실을
        // 남기고, 원래 파일로 여는 데 성공하면 지운다.
        cachedCopyNotice = fromCachedCopyFallback
            ? "원래 dice.pak을 찾지 못해 앱 안에 있던 "
                + "복사본으로 열었어. 최신 파일이면 "
                + "다시 불러와줘."
            : nil
        if url == Self.cachedPakURL() {
            bookmarkWarning = nil
        } else if let bookmark {
            UserDefaults.standard.set(
                bookmark, forKey: bookmarkKey)
            bookmarkWarning = nil
        } else {
            saveBookmark(url: url)
        }
        GameLogStore.record(
            "dice.pak 불러옴: \(archive.fileName) "
                + "항목 \(archive.entryCount)개 "
                + "지문 \(archive.fingerprint) "
                + "맵 \(maps.count)개")
    }

    func mapData(for info: MapInfo) throws -> MapData {
        guard let archive else { throw ArchiveError.entryNotFound("dice.pak") }
        let base = String(format: "DMP/%04d", info.id)
        return try DiceParser.parseMap(
            dmp: archive.entryData(base + ".dmp"),
            dmo: archive.entryData(base + ".dmo"))
    }

func routeGraph(for info: MapInfo, map: MapData) throws -> RouteGraph {
        guard let archive else { throw ArchiveError.entryNotFound("dice.pak") }
        let name = String(format: "DMP/%04d.mve", info.id)
        return try DiceParser.parseRoutes(mve: archive.entryData(name), map: map)
    }

    // 맵 ID의 원본 DMO 배치 몬스터 목록(48회차).
    // 세이브/방 스냅샷 배치 몬스터 대조에 쓴다.
    // BoardView.mapMonsterKeepers와 같은 규칙이다.
    func placedMonsterKeepers(mapID: Int) -> [KeeperState]? {
        guard let info = maps.first(where: { $0.id == mapID }),
              let data = try? mapData(for: info),
              let graph = try? routeGraph(for: info, map: data)
        else { return nil }
        var nodeByCell: [String: NodeRef] = [:]
        for (routeIndex, route) in graph.routes.enumerated() {
            for (index, node) in route.enumerated() {
                let key = "\(node.x),\(node.y)"
                if nodeByCell[key] == nil {
                    nodeByCell[key] = NodeRef(
                        route: routeIndex, index: index)
                }
            }
        }
        var keepers: [KeeperState] = []
        for object in data.objects {
            guard let monster = chessman(id: object.value),
                  monster.category == 3,
                  let position = nodeByCell[
                    "\(object.x),\(object.y)"]
            else { continue }
            keepers.append(KeeperState(
                id: keepers.count, owner: -1,
                name: monster.name,
                defenseDice: monster.defenseDice,
                position: position,
                objectID: object.objectID,
                attributeRaw: monster.attribute.rawValue))
        }
        return keepers
    }

    // 노드 방향값(표시 전용). 실패하면 빈 배열이고 화면
    // 벡터로 방향을 추정한다.
    func routeDirections(for info: MapInfo) -> [[Int]] {
        guard let archive,
              let data = try? archive.entryData(
                String(format: "DMP/%04d.mve", info.id))
        else { return [] }
        return DiceParser.parseNodeDirections(mve: data)
    }

    private var chessmenCache: [Chessman]?

    // 소환 가능한 체스맨(분류 1·2, 소환 수치 있음)을 소환 수치 순으로.
    func chessmen() -> [Chessman] {
        if let chessmenCache { return chessmenCache }
        guard let archive else { return [] }
        var result: [Chessman] = []
        var seenIDs: Set<Int> = []
        for name in archive.entryNames where name.hasPrefix("CHR/") && name.hasSuffix(".chr") {
            // CHR/NNNN.chr 정규형만 쓴다(79회차).
            // CHR/1.chr·CHR/abc.chr가 ID 중복·0이 되지 않게.
            let stem = name.dropFirst(4).dropLast(4)
            guard stem.count == 4,
                  stem.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let id = Int(stem), !seenIDs.contains(id)
            else { continue }
            seenIDs.insert(id)
            if let data = try? archive.entryData(name),
               let chessman = try? DiceParser.parseChessman(data, id: id),
               PartyRules.isSelectable(chessman),
               // 알 수 없는 어빌리티 ID는 선택 풀에서 뺀다.
               // 고르면 자동 저장이 이어하기 검증을 통과하지
               // 못한다(171회차 3번). 몬스터 조회는 그대로다.
               chessman.ability != nil {
                result.append(chessman)
            }
        }
        let sorted = result.sorted { $0.summonPoint > $1.summonPoint }
        chessmenCache = sorted
        return sorted
    }

    private var chessmanByIDCache: [Int: Chessman] = [:]
    private var failedChessmanIDs: Set<Int> = []
    private var failedChessmanNames: Set<String> = []

    // CHR 번호로 체스맨/몬스터를 찾는다. 소환 목록(chessmen)과
    // 달리 분류 3 몬스터(슬라임 등)도 포함한다. DMO 배치
    // 몬스터의 이름/방어 주사위를 여기서 가져온다.
    func chessman(id: Int) -> Chessman? {
        if let cached = chessmanByIDCache[id] { return cached }
        // 실패 결과도 캐시한다(96회차). 없는 ID마다
        // inflate·CRC·파싱을 반복하지 않는다.
        if failedChessmanIDs.contains(id) { return nil }
        guard let archive,
              let data = try? archive.entryData(
                String(format: "CHR/%04d.chr", id)),
              let chessman = try? DiceParser.parseChessman(
                data, id: id)
        else {
            if failedChessmanIDs.count < 512 {
                failedChessmanIDs.insert(id)
            }
            return nil
        }
        chessmanByIDCache[id] = chessman
        return chessman
    }

    private var chessmanByNameCache: [String: Chessman] = [:]

    func chessman(named name: String) -> Chessman? {
        guard !name.isEmpty else { return nil }
        if let cached = chessmanByNameCache[name] {
            return cached
        }
        if failedChessmanNames.contains(name) { return nil }
        // pak에 있는 CHR 전부에서 이름 조회한다.
        // 커스텀 ID 하드코딩 없음(132회차 10번).
        let candidateIDs = (archive?.entryNames ?? [])
            .compactMap { name -> Int? in
                guard name.hasPrefix("CHR/"),
                      name.hasSuffix(".chr") else { return nil }
                let stem = name.dropFirst(4).dropLast(4)
                guard stem.count == 4,
                      stem.allSatisfy({
                          $0.isASCII && $0.isNumber
                      }) else { return nil }
                return Int(stem)
            }.sorted()
        // 소환 키퍼 이름으로 원본 CHR/OBS를 찾는다.
        // 정확 일치를 먼저 본다(79회차). 예전에는 접두
        // 일치가 앞질러 "마리아"가 CHR068 마리아애슬린으로
        // 잡혔다. 마장기("마장기 test")처럼 정확히 같지
        // 않은 경우만 접두 일치를 본다.
        for id in candidateIDs {
            if let candidate = chessman(id: id),
               candidate.name == name {
                chessmanByNameCache[name] = candidate
                return candidate
            }
        }
        for id in candidateIDs {
            if let candidate = chessman(id: id),
               candidate.name.hasPrefix(name) {
                chessmanByNameCache[name] = candidate
                return candidate
            }
        }
        if failedChessmanNames.count < 512 {
            failedChessmanNames.insert(name)
        }
        return nil
    }

    private var abilityNameCache: [Int: String]?

    // ABL 어빌리티 이름. 이름은 오프셋 260의 char[64]다.
    func abilityNames() -> [Int: String] {
        if let abilityNameCache { return abilityNameCache }
        var result: [Int: String] = [:]
        if let archive {
            for name in archive.entryNames
            where name.hasPrefix("ABL/") && name.hasSuffix(".abl") {
                // ABL/NNNN.abl 정규형·중복·내부 ID(@256)를
                // 본다(79회차). 원본 ABL 내부 ID는 파일명과
                // 일치한다.
                let stem = name.dropFirst(4).dropLast(4)
                guard stem.count == 4,
                      stem.allSatisfy({
                          $0.isASCII && $0.isNumber
                      }),
                      let id = Int(stem), result[id] == nil
                else { continue }
                if let data = try? archive.entryData(name),
                   data.count == 336 || data.count == 344,
                   data.u32(at: 256) == id {
                    // 빈 이름은 채택하지 않는다(89회차).
                    // 호출 쪽 "없음" 폴백이 동작하게.
                    let abilityName = cString(
                        data, at: 260, length: 64)
                    if !abilityName.isEmpty {
                        result[id] = abilityName
                    }
                }
            }
        }
        // 커스텀 재굴림은 표기 통일(구 pak의 Reroll 포함).
        if result[901] != nil { result[901] = "재굴림" }
        abilityNameCache = result
        return result
    }

    // 정지 썸네일용. 대기 앞모습(슬롯 2) 첫 프레임을 쓰고,
    // 애니메이션 테이블이 없으면 프레임 0으로 폴백한다.
    func chessmanFrame(_ chessman: Chessman) -> SpriteFrame? {
        let animations = chessmanAnimations(chessman)
        if animations.count > 2, animations[2].isUsable,
           let first = animations[2].steps.first {
            return chessmanFrame(chessman, frameIndex: first.frame)
        }
        return chessmanFrame(chessman, frameIndex: 0)
    }

    func chessmanFrame(_ chessman: Chessman,
                       frameIndex: Int) -> SpriteFrame? {
        guard let objectID = Int(chessman.obsID) else { return nil }
        return objectFrame(objectID: objectID, frameIndex: frameIndex)
    }

    func chessmanFrame(
        _ chessman: Chessman,
        step: SpriteAnimation.FrameStep
    ) -> SpriteFrame? {
        guard let objectID = Int(chessman.obsID) else { return nil }
        return objectFrame(objectID: objectID, sprite: step.sprite,
                           frameIndex: step.frame)
    }

    // 체스맨 OBS 애니메이션 슬롯 목록. 슬롯 의미(추정 포함)는
    // SPRITE_DATA.md 참고: 0~2 대기 뒤/옆/앞, 3~5 이동 뒤/옆/앞,
    // 12 공격, 14 어빌리티/승리 포즈.
    func chessmanAnimations(
        _ chessman: Chessman
    ) -> [SpriteAnimation] {
        guard let objectID = Int(chessman.obsID) else { return [] }
        if let cached = animationCache[objectID] { return cached }
        var result: [SpriteAnimation] = []
        if let data = objectData(objectID: objectID) {
            result = SpriteDecoder.animations(in: data)
            frameCountCache[objectID]
                = SpriteDecoder.frameCount(in: data)
        }
        storeAnimationCache(objectID, result)
        return result
    }

    func chessmanFrameCount(_ chessman: Chessman) -> Int {
        guard let objectID = Int(chessman.obsID) else { return 0 }
        if let cached = frameCountCache[objectID] { return cached }
        _ = chessmanAnimations(chessman)
        return frameCountCache[objectID] ?? 0
    }

    // 효과 OBS(공격 빛 등) 애니메이션 슬롯과 프레임 수.
    // 효과 OBS도 OBS/OBS2/OBS3 중 하나에 있어 같은 경로로 읽는다.
    func effectAnimations(effectID: Int) -> [SpriteAnimation] {
        if let cached = animationCache[effectID] { return cached }
        var result: [SpriteAnimation] = []
        if let data = objectData(objectID: effectID) {
            result = SpriteDecoder.animations(in: data)
            frameCountCache[effectID]
                = SpriteDecoder.frameCount(in: data)
        }
        storeAnimationCache(effectID, result)
        return result
    }

    func effectFrameCount(effectID: Int) -> Int {
        if let cached = frameCountCache[effectID] { return cached }
        _ = effectAnimations(effectID: effectID)
        return frameCountCache[effectID] ?? 0
    }

    private func objectEntry(objectID: Int) -> String? {
        guard let archive else { return nil }
        // 1133은 OBS3판에만 슬롯 7이 추가돼 있어 그쪽을
        // 먼저 본다(스프라이트 0~6은 같은 계열).
        let prefixes = objectID == 1133
            ? ["OBS3", "OBS", "OBS2"] : ["OBS", "OBS2", "OBS3"]
        for prefix in prefixes {
            let entry = "\(prefix)/\(objectID).obs"
            if archive.contains(entry) { return entry }
        }
        // OBS/0074.obs처럼 0 패딩 이름도 찾는다(101회차).
        for prefix in prefixes {
            let entry = String(
                format: "\(prefix)/%04d.obs", objectID)
            if archive.contains(entry) { return entry }
        }
        return nil
    }

    private func objectData(objectID: Int) -> Data? {
        if let cached = objectDataCache[objectID] {
            objectDataCacheOrder.removeAll { $0 == objectID }
            objectDataCacheOrder.append(objectID)
            return cached
        }
        guard let archive, let entry = objectEntry(objectID: objectID),
              let data = try? archive.entryData(entry)
        else { return nil }
        // 단일 항목이 상한을 넘으면 캐시에 넣지 않는다
        // (99회차).
        guard data.count <= 32_000_000 else { return data }
        objectDataCache[objectID] = data
        objectDataCacheOrder.append(objectID)
        objectDataCacheBytes += data.count
        // 전체 비움 대신 LRU 축출. OBS 합계 약 26MB라
        // 32MB 상한이면 사실상 전부 보유한다.
        while objectDataCacheBytes > 32_000_000,
              objectDataCacheOrder.count > 1 {
            let victim = objectDataCacheOrder.removeFirst()
            if let removed = objectDataCache.removeValue(
                forKey: victim) {
                objectDataCacheBytes -= removed.count
            }
        }
        enforceCacheBudget()
        return data
    }

    // 이미지 캐시 히트 시 순서를 갱신해 LRU로 쓴다.
    private func touchImageCache(key: String) {
        imageCacheOrder.removeAll { $0 == key }
        imageCacheOrder.append(key)
    }

    // 이미지 캐시에 넣고 바이트 상한(약 64MB)을 넘으면
    // 오래된 것부터 버린다. 전부 비우면 화면 전체가
    // 다시 디코딩된다.
    private func storeImageCache(key: String,
                                 frame: SpriteFrame) {
        if let existing = imageCache[key] {
            imageCacheBytes -= existing.cacheBytes
        } else {
            imageCacheOrder.append(key)
        }
        imageCacheBytes += frame.cacheBytes
        imageCache[key] = frame
        // 바이트만이 아니라 개수 상한도 둔다(87회차).
        while (imageCacheBytes > 64_000_000
               || imageCache.count > 512),
              imageCacheOrder.count > 1 {
            let oldest = imageCacheOrder.removeFirst()
            if let removed = imageCache.removeValue(
                forKey: oldest) {
                imageCacheBytes -= removed.cacheBytes
            }
        }
        enforceCacheBudget()
    }

    // CHR ID -> CardData/chm_N.gif 번호. DBInfo.pak의
    // CSItemInfo.Dat 레코드(ChrNum)와 이름/능력치 대조로 확정했다.
    // 근거는 UI_RESOURCES.md 참고. 표에 없는 체스맨은 초상이
    // 없어 OBS 스프라이트로 폴백한다.
    private static let portraitNumbers: [Int: Int] = [
        40: 8, 42: 13, 43: 57, 44: 17, 45: 3, 46: 43, 47: 21, 48: 44,
        49: 23, 50: 32, 51: 38, 52: 31, 53: 34, 54: 35, 55: 33, 56: 45,
        58: 40, 59: 4, 60: 15, 61: 5, 62: 49, 63: 59, 64: 30, 65: 58,
        66: 39, 67: 6, 68: 9, 69: 2, 70: 52, 71: 50, 72: 41, 73: 46,
        74: 11, 75: 29, 76: 53, 77: 7, 78: 48, 79: 20, 80: 27, 81: 24,
        82: 1, 83: 37, 84: 19, 85: 28, 86: 16, 87: 22, 88: 25, 89: 18,
        90: 54, 91: 51, 92: 14, 93: 12, 94: 36, 95: 56, 96: 26, 97: 10,
        98: 47, 99: 42, 100: 55, 125: 101, 126: 102, 127: 103, 128: 104, 129: 105,
        130: 106, 131: 107, 132: 108, 133: 109, 134: 110, 135: 111, 136: 112, 137: 113,
        138: 114, 139: 115, 140: 116, 141: 117, 142: 118, 143: 119, 144: 120, 145: 121,
        146: 122, 147: 123, 157: 125, 158: 60, 159: 126, 160: 127, 161: 61, 162: 128,
        163: 129, 164: 62, 165: 130, 166: 131, 167: 132, 168: 133, 169: 63, 170: 135,
        171: 134,
        // 베라모드(각성)는 기존 베라모드 초상을 재사용한다.
        507: 507,
        // 나야트레이는 사용자가 준 얼굴 사진을 쓴다.
        509: 509,
        // 살라딘2(C)는 앞모습 원본 프레임 초상을 쓴다.
        510: 510,
        // 시라노는 사용자가 준 초상화를 쓴다.
        512: 512,
        // 제로는 사용자가 준 초상화를 쓴다.
        514: 514,
    ]

    // 플레이어 아바타. 양옆 패널은 체스맨 초상이 아니라 자기
    // 아바타다. 원본 Registry.pak의 치비 아바타 SAva 14종
    // (75x141, 녹색 크로마 배경)을 머리/어깨로 잘라 쓴다.
    // 전신 일러스트 BAva는 패널 아바타가 아니라 쓰지 않는다.
    // 구버전 pak에는 없어 체스맨 초상으로 폴백한다.
    static let avatarEntries: [String] = [
        "Registry/SAva00.gif", "Registry/SAva01.gif",
        "Registry/SAva02.gif", "Registry/SAva03.gif",
        "Registry/SAva04.gif", "Registry/SAva05.gif",
        "Registry/SAva06.gif", "Registry/SAva80.gif",
        "Registry/SAva81.gif", "Registry/SAva82.gif",
        "Registry/SAva83.gif", "Registry/SAva84.gif",
        "Registry/SAva85.gif", "Registry/SAva86.gif",
    ]

    func avatarImage(index: Int) -> UIImage? {
        let entries = Self.avatarEntries
        guard entries.indices.contains(index) else { return nil }
        // 75x141 치비 전신에서 머리/어깨 영역만 잘라 패널에
        // 맞추고, 녹색 크로마 배경은 투명하게 만든다.
        return uiImage(entry: entries[index],
                       crop: CGRect(x: 0, y: 2, width: 75,
                                    height: 80),
                       greenChromaKey: true)
    }

    // 게임 패널 치비 머리: 사용자가 2x 업스케일링한
    // PNG(AVA2X)를 먼저 읽고, 없으면 nil이라 호출 쪽이
    // 원본 OBS 1187로 폴백한다. PNG는 원본의 정확히
    // 2배 픽셀(높이 140, 너비 106~150)이라 scale=2로
    // 열면 표시 크기가 원본(높이 70, 너비 53~75)
    // 그대로다. 앵커는 원본 OBS 1187 프레임 값을 쓴다.
    func avatarPanelFrame(index: Int) -> SpriteFrame? {
        guard (0..<14).contains(index) else { return nil }
        // 2배 토글이 꺼져 있으면 사용자 2배 PNG를 쓰지
        // 않는다(100회차).
        guard Upscale2xSetting.isEnabled else { return nil }
        let entry = String(format: "AVA2X/%02d.png", index)
        if let cached = imageCache[entry] {
            touchImageCache(key: entry)
            return cached
        }
        // 실패를 기억해 손상된 2x를 매 프레임 다시
        // inflate/CRC 하지 않는다(47회차).
        if failedSpriteKeys.contains(entry) { return nil }
        let original = objectFrame(objectID: 1187,
                                   frameIndex: index)
        // 원본 OBS가 없어도 유효한 2x는 쓴다(82회차).
        // 치수·앵커는 원본 OBS 1187 실측값으로 폴백한다.
        let fallback: [(width: Int, height: Int,
                        anchorX: Int, anchorY: Int)] = [
            (75, 70, -37, -38), (66, 70, -33, -39),
            (57, 70, -28, -36), (62, 70, -31, -36),
            (64, 70, -32, -36), (69, 70, -34, -35),
            (70, 70, -35, -38), (61, 70, -30, -36),
            (56, 70, -28, -33), (55, 70, -30, -33),
            (61, 70, -30, -34), (73, 70, -36, -35),
            (66, 70, -33, -35), (53, 70, -26, -35),
        ]
        let expectedWidth = original?.width
            ?? fallback[index].width
        let expectedHeight = original?.height
            ?? fallback[index].height
        guard let archive, archive.contains(entry),
              let data = try? archive.entryData(entry),
              let image = UIImage(data: data, scale: 2),
              let cgImage = image.cgImage,
              // 원본 정확히 2배인지 검사한다(47회차).
              cgImage.width == expectedWidth * 2,
              cgImage.height == expectedHeight * 2
        else {
            markFailedSprite(entry)
            return nil
        }
        let decoded = SpriteFrame(
            width: expectedWidth,
            height: expectedHeight,
            anchorX: original?.anchorX
                ?? fallback[index].anchorX,
            anchorY: original?.anchorY
                ?? fallback[index].anchorY,
            image: image, decodedPixelScale: 2)
        storeImageCache(key: entry, frame: decoded)
        return decoded
    }

    // UI 이미지 캐시 바이트 회계(65회차). 스프라이트
    // 캐시와 같은 64MB 상한이고, 단일 이미지가 상한을
    // 넘으면 캐시에 넣지 않는다. 단 BG 배경은 같은
    // 캐시에 들어가 최대 동굴 1600x1792 한 장이
    // 디코딩 11,468,800바이트, 배경 5장 합계
    // 42,672,640바이트라 64MB 상한의 3분의 2를
    // 차지해 초상·UI 캐시를 밀어냈다(186회차 13번).
    // 배경은 최근 2장만 따로 남기고 64MB 회계에서
    // 빼서, 맵을 오가도 UI 캐시가 유지된다.
    private func uiImageBytes(_ image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 0 }
        return cg.width * cg.height * 4
    }

    private func storeUIImageCache(
        key: String, image: UIImage
    ) {
        let bytes = uiImageBytes(image)
        guard bytes > 0, bytes <= 64_000_000 else { return }
        let isBackground = key.hasPrefix("BG/")
        if let existing = uiImageCache[key] {
            if !isBackground {
                uiImageCacheBytes -= uiImageBytes(existing)
            }
        } else {
            uiImageCacheOrder.append(key)
        }
        uiImageCache[key] = image
        if !isBackground {
            uiImageCacheBytes += bytes
        }
        // 배경은 최근 2장만 남긴다(186회차 13번).
        var backgroundKeys = uiImageCacheOrder
            .filter { $0.hasPrefix("BG/") }
        while backgroundKeys.count > 2 {
            let victim = backgroundKeys.removeFirst()
            uiImageCacheOrder.removeAll { $0 == victim }
            uiImageCache[victim] = nil
        }
        while uiImageCache.count > 256
                || uiImageCacheBytes > 64_000_000 {
            // 배경은 회계 밖이라 UI 항목부터 밀어낸다.
            // 방금 넣은 항목 하나만 남으면 멈춘다.
            guard let victim = uiImageCacheOrder.first(
                where: { !$0.hasPrefix("BG/") }),
                  uiImageCacheOrder.count > 1
            else { break }
            uiImageCacheOrder.removeAll { $0 == victim }
            if let removed = uiImageCache.removeValue(
                forKey: victim) {
                uiImageCacheBytes -= uiImageBytes(removed)
            }
        }
        enforceCacheBudget()
    }

    // 체스맨 초상: 사용자가 2x 업스케일링한 PNG(CHM2X)를
    // 먼저 읽고, 없으면 원본 CardData/chm_*.gif로
    // 폴백한다. PNG는 원본의 정확히 2배 픽셀(112x138)이라
    // scale=2로 열면 표시 크기가 원본 56x69 그대로다.
    // 비율도 그대로다.
    func chessmanPortrait(_ chessman: Chessman) -> UIImage? {
        // 표에 없는 커스텀 ID는 같은 번호 초상을 쓴다
        // (132회차 10번).
        guard let number = Self.portraitNumbers[chessman.id]
            ?? (chessman.id > 220 ? chessman.id : nil)
        else {
            return nil
        }
        let entry = "CHM2X/chm_\(number).png"
        guard Upscale2xSetting.isEnabled else {
            return uiImage(entry: "CardData/chm_\(number).gif")
        }
        if let cached = uiImageCache[entry] {
            uiImageCacheOrder.removeAll { $0 == entry }
            uiImageCacheOrder.append(entry)
            return cached
        }
        if !failedUIImageEntries.contains(entry),
           let archive, archive.contains(entry),
           let data = try? archive.entryData(entry),
           let image = UIImage(data: data, scale: 2),
           // eXIf 방향 태그로 회전 표시되는 초상은
           // 원본 gif로 폴백한다(131회차 13번 앱 쪽).
           image.imageOrientation == .up,
           let cgImage = image.cgImage,
           // 원본 56x69의 정확히 2배만 쓴다(47회차).
           cgImage.width == 112, cgImage.height == 138 {
            storeUIImageCache(key: entry, image: image)
            return image
        }
        // 2x 실패를 기억하고 원본 gif로 폴백한다(47회차).
        markFailedUIImage(entry)
        return uiImage(entry: "CardData/chm_\(number).gif")
    }

    func cardPool() -> [CardKind] {
        // 매번 CardList와 CRD 22장을 다시 읽지 않는다
        // (100회차). pak 교체 때 비운다.
        if let cardPoolCache { return cardPoolCache }
        guard let archive,
              let listData = try? archive.entryData("CRD/CardList.ini")
        else { return [] }
        var seenIDs: Set<Int> = []
        var pool: [CardKind] = []
        for file in DiceParser.parseCardList(listData) {
            // NNNN.crd 형식·중복 ID를 본다(82회차).
            guard file.count == 8, file.hasSuffix(".crd"),
                  file.prefix(4).allSatisfy({
                      $0.isASCII && $0.isNumber
                  }),
                  let id = Int(file.dropLast(4)),
                  !seenIDs.contains(id),
                  let data = try? archive.entryData("CRD/" + file)
            else { continue }
            seenIDs.insert(id)
            let card = DiceParser.parseCard(data, id: id)
            if !card.name.isEmpty {
                pool.append(card)
            }
        }
        cardPoolCache = pool
        return pool
    }

    // 아이템 카드: 사용자가 2x 업스케일링한 PNG(CRD2X)를
    // 먼저 읽고, 없으면 원본 CRD 프레임으로 폴백한다.
    // PNG는 원본의 정확히 2배 픽셀(손패 114x140, 정면
    // 144x206)이라 scale=2로 열면 표시 크기가 원본
    // 57x70/72x103 그대로다. 비율·투명 여백도 그대로다.
    func cardFrame(id: Int, frame: Int = 0) -> SpriteFrame? {
        // 원본 카드 프레임은 0/1뿐이다(95회차).
        guard frame == 0 || frame == 1 else { return nil }
        guard Upscale2xSetting.isEnabled else {
            return uiFrame(
                entry: String(format: "CRD/%04d.crd", id),
                frame: frame)
        }
        let entry = String(format: "CRD2X/%04d_frame%d.png",
                           id, frame)
        if let cached = imageCache[entry] {
            touchImageCache(key: entry)
            return cached
        }
        if !failedSpriteKeys.contains(entry),
           let archive, archive.contains(entry),
           let data = try? archive.entryData(entry),
           let image = UIImage(data: data, scale: 2),
           let cgImage = image.cgImage,
           // 원본(정면 72x103/손패 57x70) 정확히 2배만
           // 쓴다(47회차).
           cgImage.width == (frame == 0 ? 144 : 114),
           cgImage.height == (frame == 0 ? 206 : 140) {
            let decoded = SpriteFrame(
                width: cgImage.width / 2,
                height: cgImage.height / 2,
                anchorX: 0, anchorY: 0, image: image,
                decodedPixelScale: 2)
            storeImageCache(key: entry, frame: decoded)
            return decoded
        }
        // 2x 실패를 기억해 30fps 손패 그리기가 매번
        // 재시도하지 않게 한다(47회차).
        markFailedSprite(entry)
        return uiFrame(entry: String(format: "CRD/%04d.crd", id),
                       frame: frame)
    }

    // 속성 이미지: 사용자가 2x 업스케일링한 PNG(ATTR2X)를
    // 먼저 읽고, 없으면 nil이라 호출 쪽이 원본으로 폴백한다.
    // PNG는 원본의 정확히 2배 픽셀이라 scale=2로 열면 표시
    // 크기가 원본 그대로다. 비율·투명 여백도 그대로다.
    private func attribute2xFrame(entry: String,
                                  expectedWidth: Int,
                                  expectedHeight: Int,
                                  anchorX: Int = 0,
                                  anchorY: Int = 0)
        -> SpriteFrame? {
        guard Upscale2xSetting.isEnabled else { return nil }
        if let cached = imageCache[entry] {
            touchImageCache(key: entry)
            return cached
        }
        if failedSpriteKeys.contains(entry) { return nil }
        guard let archive, archive.contains(entry),
              let data = try? archive.entryData(entry),
              let image = UIImage(data: data, scale: 2),
              let cgImage = image.cgImage,
              // 원본 정확히 2배인지 검사한다(47회차).
              cgImage.width == expectedWidth * 2,
              cgImage.height == expectedHeight * 2
        else {
            markFailedSprite(entry)
            return nil
        }
        let decoded = SpriteFrame(
            width: expectedWidth,
            height: expectedHeight,
            anchorX: anchorX, anchorY: anchorY, image: image,
            decodedPixelScale: 2)
        storeImageCache(key: entry, frame: decoded)
        return decoded
    }

    // 게임 속성 아이콘: 원본 Gif/Attribute.gif(20x110)의
    // 20x22 행 5개(디스크/소드/완드/컵/무). 체스맨
    // 선택 목록에서 쓴다. 상단 맵 속성 판은 OBS 1198이다.
    func attributeIconFrame(row: Int) -> SpriteFrame? {
        guard (0..<5).contains(row) else { return nil }
        return attribute2xFrame(
            entry: "ATTR2X/Attribute_row\(row).png",
            expectedWidth: 20, expectedHeight: 22)
    }

    // 전투 속성 보정 그림: 원본 OBS 1194 프레임 4장.
    // 앵커는 원본 OBS 1194 프레임 값을 쓴다.
    func attributeBonusFrame(frame: Int) -> SpriteFrame? {
        guard (0..<4).contains(frame) else { return nil }
        let original = objectFrame(objectID: 1194,
                                   frameIndex: frame)
        // 원본 OBS가 없어도 유효한 2x는 쓴다(82회차).
        // 치수·앵커는 원본 OBS 1194 실측값으로 폴백한다.
        let fallback: [(width: Int, height: Int,
                        anchorX: Int, anchorY: Int)] = [
            (36, 36, -18, -21), (71, 32, -35, -16),
            (57, 35, -28, -17), (42, 28, -21, -16),
        ]
        return attribute2xFrame(
            entry: "ATTR2X/OBS1194_frame\(frame).png",
            expectedWidth: original?.width
                ?? fallback[frame].width,
            expectedHeight: original?.height
                ?? fallback[frame].height,
            anchorX: original?.anchorX
                ?? fallback[frame].anchorX,
            anchorY: original?.anchorY
                ?? fallback[frame].anchorY)
    }

    // 상단 버튼 그림: 사용자가 2x 업스케일링한
    // menu.spr 프레임(UI2X)을 먼저 읽고, 없으면 nil이라
    // 호출 쪽이 원본 menu.spr로 폴백한다. frame1(메모
    // 눌림)은 검은 실루엣으로 와서 pak에 넣지 않았으므로
    // 항상 원본을 쓴다.
    func menuSpriteFrame(frame: Int) -> SpriteFrame? {
        guard (0..<9).contains(frame), frame != 1 else {
            return nil
        }
        let size = frame < 3 ? (23, 24)
            : frame < 6 ? (26, 24) : (26, 17)
        return attribute2xFrame(
            entry: "UI2X/menu_spr_frame\(frame).png",
            expectedWidth: size.0, expectedHeight: size.1)
    }

    // 상단 맵 속성 판: OBS 1198 프레임 2배본(UI2X)을
    // 먼저 읽고, 없으면 nil이라 원본 OBS로 폴백한다.
    // 앵커는 원본 프레임 값(-40,-16) 그대로다.
    func obs1198Frame(frame: Int) -> SpriteFrame? {
        guard (0..<5).contains(frame) else { return nil }
        return attribute2xFrame(
            entry: "UI2X/obs1198_frame\(frame).png",
            expectedWidth: 80, expectedHeight: 32,
            anchorX: -40, anchorY: -16)
    }

    // 맵 타일: 사용자가 2x 업스케일링한 PNG(TIS2X)를
    // 먼저 읽고, 없으면 원본 TIS 프레임으로 폴백한다.
    // PNG는 원본 타일(145x97)의 정확히 2배 픽셀이라
    // scale=2로 열면 표시 크기가 원본 그대로다.
    // 앵커·치수는 원본 TIS 프레임 값을 쓴다.
    func tileFrame(file: String) -> SpriteFrame? {
        let original = spriteFrame(entry: "TIS/" + file)
        guard Upscale2xSetting.isEnabled,
              file.hasSuffix(".tis") else {
            return original
        }
        let entry = "TIS2X/" + file.dropLast(4) + ".png"
        if let cached = imageCache[entry] {
            touchImageCache(key: entry)
            return cached
        }
        if failedSpriteKeys.contains(entry) {
            return original
        }
        guard let original,
              let archive, archive.contains(entry),
              let data = try? archive.entryData(entry),
              let image = UIImage(data: data, scale: 2),
              image.imageOrientation == .up,
              let cgImage = image.cgImage,
              // 원본 정확히 2배인지 검사한다.
              cgImage.width == original.width * 2,
              cgImage.height == original.height * 2
        else {
            markFailedSprite(entry)
            return original
        }
        let decoded = SpriteFrame(
            width: original.width,
            height: original.height,
            anchorX: original.anchorX,
            anchorY: original.anchorY,
            image: image, decodedPixelScale: 2)
        storeImageCache(key: entry, frame: decoded)
        return decoded
    }

    func objectFrame(objectID: Int) -> SpriteFrame? {
        objectFrame(objectID: objectID, frameIndex: 0)
    }

    // 프레임 번호별 캐시. 화면에 보이는 말의 현재 프레임만
    // 디코딩되므로, 안 보이는 말은 비용이 들지 않는다.
    func objectFrame(objectID: Int, frameIndex: Int) -> SpriteFrame? {
        objectFrame(objectID: objectID, sprite: 0,
                    frameIndex: frameIndex)
    }

    func objectFrame(objectID: Int, sprite: Int,
                     frameIndex: Int) -> SpriteFrame? {
        guard let entry = objectEntry(objectID: objectID)
        else { return nil }
        let key = "\(entry)#\(sprite)#\(frameIndex)"
        if let cached = imageCache[key] {
            touchImageCache(key: key)
            return cached
        }
        if failedSpriteKeys.contains(key) { return nil }
        guard let data = objectData(objectID: objectID),
              let frame = SpriteDecoder.frame(
                in: data, sprite: sprite, index: frameIndex)
        else {
            markFailedSprite(key)
            return nil
        }
        storeImageCache(key: key, frame: frame)
        return frame
    }

    // 원작 UI 자원. dice.pak에 없으면 nil이라 화면이 기존 방식으로
    // 폴백한다(구버전 pak 호환). 경로는 UI_RESOURCES.md 참고.
    func uiFrame(entry: String, frame: Int = 0) -> SpriteFrame? {
        let key = "\(entry)#\(frame)"
        if let cached = imageCache[key] {
            touchImageCache(key: key)
            return cached
        }
        if failedSpriteKeys.contains(key) { return nil }
        guard let archive, archive.contains(entry),
              let data = try? archive.entryData(entry),
              let decoded = SpriteDecoder.frame(in: data, index: frame)
        else {
            markFailedSprite(key)
            return nil
        }
        storeImageCache(key: key, frame: decoded)
        return decoded
    }

    // 보드 UI 2배 PNG(UI2X) 대응표. 사용자가 Waifu2x
    // 2x로 키운 그림이라 원본 BMP의 정확히 2배 픽셀이고,
    // scale=2로 열면 표시 크기가 원본 그대로다.
    // Gif/Panel.bmp는 현재 화면에서 쓰지 않지만 함께
    // 받아 넣어 뒀다.
    static let ui2xEntries: [String: String] = [
        "IMG/abilityBar.bmp": "UI2X/abilityBar.png",
        "IMG/avatarBack.bmp": "UI2X/avatarBack.png",
        "IMG/chatwnd.bmp": "UI2X/chatwnd.png",
        "IMG/columnTop.bmp": "UI2X/columnTop.png",
        "IMG/menu.bmp": "UI2X/menu.png",
        "IMG/minimap.bmp": "UI2X/minimap.png",
        "Gif/Panel.bmp": "UI2X/Panel.png",
        "IMG/selector.bmp": "UI2X/selector.png",
        "IMG/topbar.bmp": "UI2X/topbar.png",
        // 상단 합성본(800x72). 토글 켜짐이면 2배본,
        // 꺼짐이면 원본 합성본을 조각으로 잘라 쓴다.
        "IMG/topbar_composite.png":
            "UI2X/topbar_composite.png",
    ]

    func hasUI2x(entry: String) -> Bool {
        guard let mapped = Self.ui2xEntries[entry],
              let archive else { return false }
        return archive.contains(mapped)
    }

    // GIF/BMP UI 자원. crop은 원본 픽셀 좌표의 잘라낼 영역이다
    // (버튼 시트처럼 상태가 한 장에 붙은 자원용).
    // preferUI2x면 업스케일 토글이 켜져 있고 UI2X 항목이
    // 있을 때 2배 PNG를 먼저 읽는다. crop 좌표는 원본
    // 기준으로 받아 2배 픽셀 좌표로 바꿔 자른다.
    func uiImage(entry: String, crop: CGRect? = nil,
                 greenChromaKey: Bool = false,
                 redChromaKey: Bool = false,
                 purpleChromaKey: Bool = false,
                 chromaKey: DiceChromaKey? = nil,
                 preferUI2x: Bool = false) -> UIImage? {
        var effectiveEntry = entry
        var pixelScale: CGFloat = 1
        if preferUI2x, Upscale2xSetting.isEnabled,
           let mapped = Self.ui2xEntries[entry],
           let archive, archive.contains(mapped) {
            effectiveEntry = mapped
            pixelScale = 2
        }
        // 캐시 키는 소수 좌표를 절단하지 않는다(91회차).
        var key = crop.map {
            "\(effectiveEntry)@\($0.origin.x),\($0.origin.y),\($0.width)x\($0.height)"
        } ?? effectiveEntry
        if greenChromaKey { key += "#green" }
        if redChromaKey { key += "#red" }
        if purpleChromaKey { key += "#purple" }
        if let chromaKey { key += "#\(chromaKey)" }
        if let cached = uiImageCache[key] {
            uiImageCacheOrder.removeAll { $0 == key }
            uiImageCacheOrder.append(key)
            return cached
        }
        if failedUIImageEntries.contains(key) { return nil }
        guard let archive,
              archive.contains(effectiveEntry),
              let data = try? archive.entryData(
                effectiveEntry),
              var image = UIImage(data: data,
                                  scale: pixelScale),
              // 치수·픽셀 바이트 상한(65회차). 교체 pak의
              // 거대 이미지를 그대로 디코딩하지 않는다.
              let cgImage = image.cgImage,
              cgImage.width > 0, cgImage.height > 0,
              cgImage.width <= 4096, cgImage.height <= 4096,
              cgImage.width * cgImage.height <= 16_000_000
        else {
            markFailedUIImage(key)
            return nil
        }
        // 크롭/크로마키가 실패하면 전체 시트나 배경이
        // 그대로 보이는 대신 그리지 않는다.
        if let crop {
            // 크롭 결과가 기대 치수와 정확히 같아야 한다
            // (86회차). 부분 겹침 결과를 캐시에 넣지 않는다.
            // 2배 PNG는 픽셀 좌표도 2배다.
            let pixelCrop = CGRect(
                x: crop.origin.x * pixelScale,
                y: crop.origin.y * pixelScale,
                width: crop.width * pixelScale,
                height: crop.height * pixelScale)
            guard let cg = image.cgImage,
                  crop.origin.x >= 0, crop.origin.y >= 0,
                  crop.width > 0, crop.height > 0,
                  crop.origin.x == crop.origin.x.rounded(),
                  crop.origin.y == crop.origin.y.rounded(),
                  crop.width == crop.width.rounded(),
                  crop.height == crop.height.rounded(),
                  pixelCrop.maxX <= CGFloat(cg.width),
                  pixelCrop.maxY <= CGFloat(cg.height),
                  let cropped = cg.cropping(to: pixelCrop),
                  cropped.width == Int(pixelCrop.width),
                  cropped.height == Int(pixelCrop.height)
            else {
                markFailedUIImage(key)
                return nil
            }
            image = UIImage(cgImage: cropped,
                            scale: pixelScale,
                            orientation: image.imageOrientation)
        }
        if greenChromaKey {
            guard let keyed = Self.keyingOutGreen(image) else {
                markFailedUIImage(key)
                return nil
            }
            image = keyed
        }
        if redChromaKey {
            guard let keyed = Self.keyingOutRed(image) else {
                markFailedUIImage(key)
                return nil
            }
            image = keyed
        }
        if purpleChromaKey {
            guard let keyed = Self.keyingOutPurple(image) else {
                markFailedUIImage(key)
                return nil
            }
            image = keyed
        }
        if chromaKey == .waitRoomBadge
            || chromaKey == .statsIcon {
            guard let keyed = Self.keyingOutRoomBackground(
                image, badge: chromaKey == .waitRoomBadge)
            else {
                markFailedUIImage(key)
                return nil
            }
            image = keyed
        }
        storeUIImageCache(key: key, image: image)
        return image
    }

    // SAva 치비 아바타처럼 녹색(0,255,0) 배경인 GIF의 배경을
    // 투명하게 만든다. 가장자리 녹색 번짐도 함께 지운다.
    private static func keyingOutGreen(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width,
                                    height: height))
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i])
            let g = Int(pixels[i + 1])
            let b = Int(pixels[i + 2])
            if g > 160 && g > r * 2 && g > b * 2 {
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = 0
                pixels[i + 3] = 0
            }
        }
        guard let result = context.makeImage() else { return nil }
        return UIImage(cgImage: result,
                           scale: image.scale,
                           orientation: image.imageOrientation)
    }

    // topbar.bmp처럼 빨간색(251,0,0) 크로마 배경인
    // 오버레이 자원의 배경을 투명하게 만든다.
    private static func keyingOutRed(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width,
                                    height: height))
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i])
            let g = Int(pixels[i + 1])
            let b = Int(pixels[i + 2])
            if r > 200 && g < 80 && b < 80 {
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = 0
                pixels[i + 3] = 0
            }
        }
        guard let result = context.makeImage() else { return nil }
        return UIImage(cgImage: result,
                           scale: image.scale,
                           orientation: image.imageOrientation)
    }

    // Attribute.gif처럼 보라색 배경인 자원의 배경을
    // 투명하게 만든다. 아이콘 자체의 보라(컵)보다
    // 배경이 밝고 채도가 낮아 구분된다.
    private static func keyingOutPurple(
        _ image: UIImage
    ) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0,
                             count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width,
                                    height: height))
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i])
            let g = Int(pixels[i + 1])
            let b = Int(pixels[i + 2])
            if b > 110 && b > r + 35 && b > g + 35
                && r > 35 && r < 115 && g > 35 && g < 115 {
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = 0
                pixels[i + 3] = 0
            }
        }
        guard let result = context.makeImage() else { return nil }
        return UIImage(cgImage: result,
                           scale: image.scale,
                           orientation: image.imageOrientation)
    }

    // 방 화면 원본 그림에서 배경만 투명하게 만든다.
    // 배지(D1WaitRoom.gif): 행 배경은 R·G가 60 미만인
    // 어두운 남색이라, 파랑(2P)·청록(6P) 외곽선과
    // 구분된다. 아이콘(stats.bmp): 칸 배경은 R≈G이고
    // B만 40 넘게 높은 보라-파랑이라 흰 아이콘·회색
    // 그림자와 구분된다.
    private static func keyingOutRoomBackground(
        _ image: UIImage, badge: Bool
    ) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0,
                             count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width,
                                    height: height))
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i])
            let g = Int(pixels[i + 1])
            let b = Int(pixels[i + 2])
            let isBackground = badge
                ? (r < 60 && g < 60 && b > 80 && b < 160
                   && b > r + 50)
                : (b > r + 40 && abs(r - g) < 15)
            if isBackground {
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = 0
                pixels[i + 3] = 0
            }
        }
        guard let result = context.makeImage() else { return nil }
        return UIImage(cgImage: result,
                       scale: image.scale,
                       orientation: image.imageOrientation)
    }

    private func spriteFrame(entry: String) -> SpriteFrame? {
        if let cached = imageCache[entry] {
            touchImageCache(key: entry)
            return cached
        }
        if failedSpriteKeys.contains(entry) { return nil }
        guard let archive, archive.contains(entry),
              let data = try? archive.entryData(entry),
              let frame = SpriteDecoder.firstFrame(in: data)
        else {
            markFailedSprite(entry)
            return nil
        }
        storeImageCache(key: entry, frame: frame)
        return frame
    }

    private func saveBookmark(url: URL) {
        // 보안 범위 접근을 켠 상태에서 북마크를 만든다.
        // 끈 상태로 만들면 다음 실행 때 찾지 못한다.
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        if let bookmark = try? url.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
            bookmarkWarning = nil
        } else {
            bookmarkWarning = "dice.pak 위치를 저장하지 못했어. 다음 실행 때 다시 불러와줘."
            GameLogStore.record("dice.pak 북마크 저장 실패")
        }
    }

    private func restoreBookmark() {
        guard let bookmark = UserDefaults.standard.data(
            forKey: bookmarkKey) else {
            // 북마크가 없어도 앱 안 복사본이 있으면 연다.
            // 241-4: 복사본으로 열었다는 안내는 성공 뒤
            // 화면에 남긴다.
            if let cached = Self.cachedPakURL(),
               FileManager.default.fileExists(
                   atPath: cached.path) {
                load(url: cached,
                     fromCachedCopyFallback: true)
            }
            return
        }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark, options: [.withoutUI],
            relativeTo: nil, bookmarkDataIsStale: &stale)
        else {
            // 북마크가 깨졌으면 앱 안 복사본으로 연다.
            if let cached = Self.cachedPakURL(),
               FileManager.default.fileExists(
                   atPath: cached.path) {
                GameLogStore.record(
                    "dice.pak 북마크 복원 실패, "
                        + "앱 안 복사본으로 복원")
                load(url: cached,
                     fromCachedCopyFallback: true)
                return
            }
            errorMessage = "이전에 불러온 dice.pak을 찾지 못했어. 파일이 이동·삭제됐으면 다시 불러와줘."
            GameLogStore.record("dice.pak 북마크 복원 실패")
            return
        }
        // 불러오기가 비동기라 stale 북마크는 성공 시
        // 접근 중에 만든 새 북마크로 교체된다(100회차).
        _ = stale
        load(url: url, fallbackToCachedCopy: true)
    }
}

// 플레이어별 구분 색. avatar.spr 이름 바/색 점 순서인
// 빨강/파랑/노랑/초록/분홍/청록/주황/보라를 따른다.
func playerColor(_ id: Int) -> Color {
    switch ((id % 8) + 8) % 8 {
    case 0: return .red
    case 1: return .blue
    case 2: return .yellow
    case 3: return .green
    case 4: return .pink
    case 5: return .teal
    case 6: return .orange
    default: return .purple
    }
}

// 원작 화면의 보라색 UI 색상. 자원이 없을 때 그리는 폴백도 이 색을 쓴다.
extension View {
    // 그림 크기는 원본대로 두고 터치 영역만 넓힌다.
    // 아이폰 가로 무대 배율 약 0.655라 설계 67px가
    // 약 44pt다. 레이아웃 크기는 그대로 유지한다.
    func hitArea(width: CGFloat, height: CGFloat,
                 layoutWidth: CGFloat,
                 layoutHeight: CGFloat,
                 hitOffsetX: CGFloat = 0) -> some View {
        frame(width: width, height: height)
            .contentShape(Rectangle())
            .offset(x: hitOffsetX)
            .frame(width: layoutWidth, height: layoutHeight)
    }
}

enum DiceTheme {
    static let deep = Color(red: 0.10, green: 0.09, blue: 0.32)
    static let panel = Color(red: 0.24, green: 0.22, blue: 0.62)
    static let panelLight = Color(red: 0.42, green: 0.40, blue: 0.85)
    static let panelDark = Color(red: 0.13, green: 0.12, blue: 0.38)
    static let accent = Color(red: 0.20, green: 0.85, blue: 0.95)
    // 양옆 아바타 기둥 뒤 배경(아주 짙은 남색,
    // 원본 패널 내부색 31,40,76과 같다). 하단 패널
    // 이음새에는 단색 덮개를 쓰지 않는다.
    static let seamFill = Color(
        red: 31 / 255, green: 40 / 255, blue: 76 / 255)
    static let pink = Color(red: 0.95, green: 0.30, blue: 0.75)
}

// 주사위 한 개. 직접 그리지 않고 원본 OBS를 쓴다
// (2026-12-20 사용자 지적, 전 PAK 전수 대조로 찾음).
// - 사각 6면체: Dice/OBS.pak 1171.obs. 스프라이트0
//   프레임 0~5가 평면 눈 1~6(46x49, 1은 빨간 점),
//   6~11이 입체 눈, 18~27이 회전 프레임이다. 슬롯 12는
//   스프라이트2 굴러가는 프레임 16개 + 소리 이벤트
//   2125, 슬롯 20은 스프라이트0 회전 프레임이다.
// - 삼각 4면체: 1223.obs. 스프라이트0 프레임 0~3이
//   평면 눈 1~4(69x56~60), 슬롯 12는 스프라이트1
//   굴러가는 프레임 + 소리 2125, 슬롯 20은 회전이다.
// 멈춘 눈과 대기 칸(빨간 점 1)은 평면 프레임을 쓰고,
// 굴러가는 중에는 원본 슬롯 프레임을 진행도에 맞춰
// 재생한다. 전투는 슬롯 12, 맵 이동은 슬롯 20이다.
// 두 OBS와 2125.snd 모두 기존 dice.pak에 들어 있다.
struct DieView: View {
    @EnvironmentObject private var store: ArchiveStore
    let value: Int
    var size: CGFloat = 48
    // 삼각 주사위(4면체). 특정 체스맨은 이동 주사위가
    // 2개라 삼각 주사위 2개를 쓴다(CHR 능력치[7]=2).
    // 1개 체스맨은 사각 주사위(6면체) 1개다.
    var triangular: Bool = false
    // 굴러가는 중 진행도(0~1). nil이거나 1이면 멈춘 눈이다.
    var rollProgress: Double? = nil
    // 전투 주사위면 슬롯 12, 맵 이동 주사위면 슬롯 20.
    var battleRoll: Bool = false
    // 궤적 연출용 이동. 회전은 원본 프레임이 담당하므로
    // 뷰를 따로 돌리거나 찌그러뜨리지 않는다.
    var rollOffsetX: CGFloat = 0
    var rollOffsetY: CGFloat = 0
    // 이동 주사위가 멈추면 입체 눈(사각 1171 스프라이트0
    // 프레임 6~11, 삼각 1223 스프라이트0 프레임 4~7)을
    // 쓴다. 1223에는 스프라이트3이 없어 그쪽을 찾으면
    // 착지한 삼각 주사위가 투명해진다. 전투 주사위와
    // 대기 칸은 평면 눈이다.
    var cubeFace: Bool = false

    private var objectID: Int { triangular ? 1223 : 1171 }

    private var sprite: SpriteFrame? {
        if let progress = rollProgress, progress < 1 {
            let animations = store.effectAnimations(
                effectID: objectID)
            let slot = battleRoll ? 12 : 20
            if animations.count > slot,
               animations[slot].isUsable,
               let step = animations[slot].step(
                atTick: Int(progress
                    * Double(animations[slot].totalTicks)),
                loop: false),
               let frame = store.objectFrame(
                objectID: objectID, sprite: step.sprite,
                frameIndex: step.frame) {
                return frame
            }
        }
        let faces = triangular ? 4 : 6
        let index = min(max(value, 1), faces) - 1
        if cubeFace,
           let cube = store.objectFrame(
            objectID: objectID,
            frameIndex: (triangular ? 4 : 6) + index) {
            return cube
        }
        return store.objectFrame(objectID: objectID,
                                 frameIndex: index)
    }

    var body: some View {
        ZStack {
            if let sprite {
                // 평면 눈 너비(6면체 46, 4면체 69)를 size에
                // 맞춘 고정 배율이라 굴러가는 프레임은 원본
                // 비율대로 조금 크게 나온다(영상 대조).
                let baseWidth: CGFloat = cubeFace
                    ? (triangular ? 52 : 60)
                    : (triangular ? 69 : 46)
                let scale = size / baseWidth
                Image(uiImage: sprite.image)
                    .resizable()
                    .interpolation(.none)
                    .frame(width: CGFloat(sprite.width) * scale,
                           height: CGFloat(sprite.height) * scale)
                    .position(
                        x: size / 2
                            + (CGFloat(sprite.anchorX)
                               + CGFloat(sprite.width) / 2) * scale,
                        y: size / 2
                            + (CGFloat(sprite.anchorY)
                               + CGFloat(sprite.height) / 2)
                                * scale)
            } else {
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .offset(x: rollOffsetX, y: rollOffsetY)
    }
}

// dice.pak UI 자원 한 장. 없으면 아무것도 그리지 않는다(폴백은 호출 쪽).
// 원본 UI 자원의 크로마 배경 색. 호출 쪽은
// chroma: .green/.red/.purple로 지정한다. 갈색 크로마
// 자원은 없어 경로를 지웠다(45회차).
enum DiceChromaKey {
    case green
    case red
    case purple
    // D1WaitRoom.gif에 찍힌 1P~8P 색 배지의 어두운
    // 남색 행 배경만 지운다.
    case waitRoomBadge
    // stats.bmp 능력치 아이콘 칸의 보라-파랑 배경만
    // 지우고 흰 아이콘과 회색 그림자는 남긴다.
    case statsIcon
}

// 2배 업스케일링 보정(2026-12-21 사용자 지시).
// 원본 그림을 고품질 보간으로 픽셀만 2배로 키우고
// 표시 크기(포인트)는 그대로 둬서 좌표·앵커·탭 영역이
// 어긋나지 않는다. 맵 선택/체스맨 선택 화면과 게임
// 시작 후 맵(지형·타일·맵 오브젝트)에만 쓴다.
// 체스맨·전투·카드 등 나머지 그림은 원본 도트 그대로다.
// 설정에서 끄고 켤 수 있고 기본값은 켜짐이다.
enum Upscale2xSetting {
    static let key = "upscale2xEnabled"
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }
}

// 맵 바닥 배경 선택. 기본값 auto는 맵 분류와 맵 ID로
// 초급 마을·청록 숲, 중급 청록 숲·보라 절벽,
// 고급 얼음 동굴·어두운 동굴·보라 절벽을 번갈아
// 깔고, original은 원작 bgtile 마을 반복이다.
enum BoardBackgroundSetting {
    static let key = "boardBackground"
    static let auto = "auto"
    static let original = "original"
    static let village = "village"
    static let forest = "forest"
    static let cliff = "cliff"
    static let ice = "ice"
    static let cave = "cave"

    static func entry(choice: String, category: Int,
                      mapID: Int) -> String? {
        switch choice {
        case original:
            return nil
        case village:
            return "BG/village.jpg"
        case forest:
            return "BG/forest.jpg"
        case cliff:
            return "BG/cliff.jpg"
        case ice:
            return "BG/ice.jpg"
        case cave:
            return "BG/cave.jpg"
        default:
            // auto와 알 수 없는 값은 분류·맵 ID별 배정.
            // 같은 맵은 항상 같은 배경이라 재시작해도
            // 바뀌지 않는다.
            switch category {
            case 0:
                return mapID % 2 == 0
                    ? "BG/village.jpg" : "BG/forest.jpg"
            case 1:
                return mapID % 2 == 0
                    ? "BG/cliff.jpg" : "BG/forest.jpg"
            default:
                switch mapID % 3 {
                case 0: return "BG/ice.jpg"
                case 1: return "BG/cave.jpg"
                default: return "BG/cliff.jpg"
                }
            }
        }
    }
}

extension UIImage {
    // 상한 없는 캐시는 title/bgtile 업스케일본만으로
    // 13MB 넘게 쌓인다(46회차). 비용(픽셀 바이트) 상한
    // 32MB, 개수 상한 128로 제한한다.
    private static let upscaled2xCache: NSCache<UIImage, UIImage> = {
        let cache = NSCache<UIImage, UIImage>()
        cache.totalCostLimit = 32_000_000
        cache.countLimit = 128
        return cache
    }()

    // 242-4: 합계 예산 회계용 상한과 메모리 경고 비움.
    static var upscaled2xCacheCostLimit: Int {
        upscaled2xCache.totalCostLimit
    }

    static func clearUpscaled2xCache() {
        upscaled2xCache.removeAllObjects()
    }

    // enabled를 넘기면 그리기 경로에서 매 아이템마다
    // UserDefaults를 다시 읽지 않는다(46회차).
    func upscaled2x(enabled: Bool? = nil) -> UIImage {
        guard enabled ?? Upscale2xSetting.isEnabled
        else { return self }
        if let cached = Self.upscaled2xCache.object(forKey: self) {
            return cached
        }
        guard let cgImage, cgImage.width > 0,
              cgImage.height > 0 else { return self }
        // 거대 이미지를 4배 픽셀로 렌더링하지 않는다
        // (94회차). 현재 최대 title.BMP 800x600이다.
        guard cgImage.width <= 2048, cgImage.height <= 2048,
              cgImage.width * cgImage.height <= 2_000_000
        else { return self }
        let pixelSize = CGSize(
            width: CGFloat(cgImage.width) * 2,
            height: CGFloat(cgImage.height) * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(
            size: pixelSize, format: format).image { renderer in
            renderer.cgContext.interpolationQuality = .high
            draw(in: CGRect(origin: .zero, size: pixelSize))
        }
        guard let renderedCG = rendered.cgImage else { return self }
        // scale=2로 되돌려 포인트 크기를 원본과 같게 유지한다.
        let result = UIImage(cgImage: renderedCG, scale: 2,
                             orientation: imageOrientation)
        Self.upscaled2xCache.setObject(
            result, forKey: self,
            cost: renderedCG.width * renderedCG.height * 4)
        return result
    }
}

struct DiceResourceImage: View {
    @EnvironmentObject private var store: ArchiveStore
    @AppStorage(Upscale2xSetting.key)
    private var upscale2xEnabled = true
    let entry: String
    var frame: Int = 0
    var chroma: DiceChromaKey? = nil
    var crop: CGRect? = nil
    var greenChromaKey: Bool = false
    var redChromaKey: Bool = false
    var purpleChromaKey: Bool = false
    // true면 원본 그림만 2배 업스케일링 보정한다.
    // 설정 토글이 꺼져 있으면 원본 도트 그대로다.
    var upscale2x: Bool = false
    private var shouldUpscale: Bool {
        upscale2x && upscale2xEnabled
    }

    private var isBitmapEntry: Bool {
        let lower = entry.lowercased()
        return lower.hasSuffix(".gif")
            || lower.hasSuffix(".bmp")
            || lower.hasSuffix(".png")
    }

    var body: some View {
        Group {
            if !isBitmapEntry,
               let sprite = entry == "IMG/menu.spr"
                ? (store.menuSpriteFrame(frame: frame)
                   ?? store.uiFrame(entry: entry,
                                    frame: frame))
                : store.uiFrame(entry: entry, frame: frame) {
                // crop은 원본 프레임 픽셀 좌표다. 전투
                // 대좌+VS 한 장(winBattle.spr #1)에서
                // VS만 따로 움직일 때 조각으로 자른다.
                let sourceImage: UIImage = {
                    guard let crop,
                          let cgImage = sprite.image.cgImage,
                          let cropped = cgImage.cropping(to: crop)
                    else { return sprite.image }
                    return UIImage(
                        cgImage: cropped,
                        scale: sprite.image.scale,
                        orientation: sprite.image.imageOrientation)
                }()
                Image(uiImage: shouldUpscale
                      ? sourceImage.upscaled2x(
                            enabled: shouldUpscale)
                      : sourceImage)
                    .resizable()
                    .interpolation(
                        shouldUpscale
                            || sprite.decodedPixelScale > 1
                            ? .high : .none)
            } else if let image = store.uiImage(
                entry: entry, crop: crop,
                greenChromaKey: greenChromaKey
                    || chroma == .green,
                redChromaKey: redChromaKey
                    || chroma == .red,
                purpleChromaKey: purpleChromaKey
                    || chroma == .purple,
                chromaKey: chroma,
                preferUI2x: true) {
                // UI2X 2배 PNG를 읽었으면 고품질 보간으로
                // 그린다. 토글이 꺼져 있으면 원본 도트다.
                let usesUI2x = upscale2xEnabled
                    && store.hasUI2x(entry: entry)
                Image(uiImage: shouldUpscale && !usesUI2x
                      ? image.upscaled2x(enabled: shouldUpscale)
                      : image)
                    .resizable()
                    .interpolation(
                        shouldUpscale || usesUI2x
                            ? .high : .none)
            } else {
                Color.clear
            }
        }
    }
}


// 원본 OBS 글자/숫자/효과 한 프레임. 직접 그리지 않고
// dice.pak 안 원본 프레임만 쓴다. scale=1이면 원본 픽셀 크기다.
// 앵커는 프레임 중심 기준이라 호출 쪽 position이 그림 중심이 된다.
struct OriginalOBSImage: View {
    @EnvironmentObject private var store: ArchiveStore
    let objectID: Int
    var sprite: Int = 0
    var frame: Int = 0
    var scale: CGFloat = 1
    // true면 프레임 앵커를 원점에 맞춰, 호출 쪽
    // position이 그림 중심이 아니라 원본 원점이 된다.
    var useAnchor: Bool = false
    private var resolvedFrame: SpriteFrame? {
        // 상단 속성 판(1198)만 2배본을 먼저 쓴다.
        if objectID == 1198,
           let frame2x = store.obs1198Frame(frame: frame) {
            return frame2x
        }
        return store.objectFrame(
            objectID: objectID, sprite: sprite,
            frameIndex: frame)
    }
    var body: some View {
        if let f = resolvedFrame {
            let width = CGFloat(f.width) * scale
            let height = CGFloat(f.height) * scale
            Image(uiImage: f.image)
                .resizable()
                .interpolation(
                    f.decodedPixelScale > 1 ? .high : .none)
                .frame(width: width, height: height)
                .offset(
                    x: useAnchor
                        ? (CGFloat(f.anchorX)
                           + CGFloat(f.width) / 2) * scale
                        : 0,
                    y: useAnchor
                        ? (CGFloat(f.anchorY)
                           + CGFloat(f.height) / 2) * scale
                        : 0)
                .frame(width: width, height: height)
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }
}

// 게임 속성 아이콘 한 행. 사용자가 2x 업스케일링한
// ATTR2X PNG를 먼저 쓰고, 없으면 원본 Gif/Attribute.gif
// 행을 잘라 폴백한다. 표시 틀은 원본 20x22 그대로다.
struct AttributeIconImage: View {
    @EnvironmentObject private var store: ArchiveStore
    let row: Int
    // 폴백 원본 그림에 기존 2배 업스케일링 보정을
    // 적용할지. 체스맨 선택 목록만 켜져 있었다.
    var fallbackUpscale2x: Bool = false
    // 와이드 표에서 행과 함께 키운다(193회차 18번).
    var scale: CGFloat = 1
    var body: some View {
        Group {
            if let f = store.attributeIconFrame(row: row) {
                Image(uiImage: f.image)
                    .resizable()
                    .interpolation(.high)
            } else {
                DiceResourceImage(
                    entry: "Gif/Attribute.gif",
                    chroma: .purple,
                    crop: CGRect(
                        x: 0, y: CGFloat(row * 22),
                        width: 20, height: 22),
                    purpleChromaKey: true,
                    upscale2x: fallbackUpscale2x)
            }
        }
        .frame(width: 20 * scale, height: 22 * scale)
    }
}

// 전투 속성 보정 그림 한 프레임. 사용자가 2x
// 업스케일링한 ATTR2X PNG를 먼저 쓰고, 없으면 원본
// OBS 1194로 폴백한다. 앵커는 원본 값을 그대로 쓴다.
struct AttributeBonusImage: View {
    @EnvironmentObject private var store: ArchiveStore
    let frame: Int
    var body: some View {
        if let f = store.attributeBonusFrame(frame: frame) {
            let width = CGFloat(f.width)
            let height = CGFloat(f.height)
            Image(uiImage: f.image)
                .resizable()
                .interpolation(.high)
                .frame(width: width, height: height)
                .offset(
                    x: CGFloat(f.anchorX) + width / 2,
                    y: CGFloat(f.anchorY) + height / 2)
                .frame(width: width, height: height)
        } else {
            OriginalOBSImage(objectID: 1194, frame: frame,
                             useAnchor: true)
        }
    }
}

// IMG 스프라이트 한 프레임 앵커 적용판. winAbility
// 받침처럼 프레임마다 원본 위치가 있는 합성에 쓴다.
struct OriginalSpriteImage: View {
    @EnvironmentObject private var store: ArchiveStore
    let entry: String
    var frame: Int = 0
    var scale: CGFloat = 1
    var useAnchor: Bool = false
    var body: some View {
        if let f = store.uiFrame(entry: entry, frame: frame) {
            let width = CGFloat(f.width) * scale
            let height = CGFloat(f.height) * scale
            Image(uiImage: f.image)
                .resizable()
                .interpolation(.none)
                .frame(width: width, height: height)
                .offset(
                    x: useAnchor
                        ? (CGFloat(f.anchorX)
                           + CGFloat(f.width) / 2) * scale
                        : 0,
                    y: useAnchor
                        ? (CGFloat(f.anchorY)
                           + CGFloat(f.height) / 2) * scale
                        : 0)
                .frame(width: width, height: height)
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }
}

// 전투 합계 숫자: 원본 OBS 1167 #0~#9 큰 숫자.
// 두 자리로 맞추고, 100 이상은 자리수만큼 이어 붙인다.
struct OriginalBattleNumber: View {
    let value: Int
    var scale: CGFloat = 1
    var body: some View {
        let digits = String(format: "%02d", max(0, value)).compactMap { $0.wholeNumberValue }
        HStack(spacing: -6 * scale) {
            ForEach(Array(digits.enumerated()), id: \.offset) { _, digit in
                OriginalOBSImage(objectID: 1167, frame: digit, scale: scale)
            }
        }
        .accessibilityLabel("\(value)")
    }
}

// 보정 숫자: 원본 OBS 1167 작은 숫자 #10~#19와 + #20 / - #21.
struct OriginalBonusNumber: View {
    let value: Int
    var scale: CGFloat = 1
    var body: some View {
        let digits = String(abs(value)).compactMap { $0.wholeNumberValue }
        HStack(spacing: -3 * scale) {
            OriginalOBSImage(objectID: 1167, frame: value >= 0 ? 20 : 21, scale: scale)
            ForEach(Array(digits.enumerated()), id: \.offset) { _, digit in
                OriginalOBSImage(objectID: 1167, frame: 10 + digit, scale: scale)
            }
        }
        .accessibilityLabel(value > 0 ? "+\(value)" : "\(value)")
    }
}

// 합계 아래에서 올라오는 작은 합계 숫자. 원본 OBS 1167
// 작은 숫자 #10~#19를 쓰고, 00에서 처음 합계가 될 때는
// 부호 없이 두 자리로 보여준다(사용자 영상: 작은 13이
// 00 아래에서 올라와 합쳐진 뒤 큰 숫자가 13으로 바뀐다).
struct OriginalSmallBattleNumber: View {
    let value: Int
    var body: some View {
        let digits = String(format: "%02d", max(0, value))
            .compactMap { $0.wholeNumberValue }
        HStack(spacing: -3) {
            ForEach(Array(digits.enumerated()), id: \.offset) {
                _, digit in
                OriginalOBSImage(objectID: 1167,
                                 frame: 10 + digit)
            }
        }
        .accessibilityLabel("\(value)")
    }
}

// 차례 배너: 원본 OBS 1178 슬롯 0~7 PLAYER 1~8, 슬롯 8 Your Turn!!.
// START!는 #45~#49 프레임만 있고 전용 슬롯이 없어 Your Turn 뒤에
// 같은 프레임 계열로 이어 보여준다(추정). 효과 1181은 슬롯 레코드대로
// 배너 뒤에 겹친다.
struct OriginalTurnBanner: View {
    @EnvironmentObject private var store: ArchiveStore
    let player: Int
    let isLocal: Bool
    let startedAt: Date
    // 249-2: 저전력·발열·동작 줄이기 때는 보드가
    // 간격을 늘려 넘긴다. 틱은 날짜 기준이라 속도는
    // 그대로고 갱신만 거칠어진다.
    var frameInterval: Double = 1.0 / 30.0
    var body: some View {
        TimelineView(.animation(
            minimumInterval: frameInterval)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(startedAt)
            let tick = min(27, max(0, Int(elapsed * 30)))
            let slot = isLocal ? 8 : min(7, max(0, player))
            let animations = store.effectAnimations(effectID: 1178)
            let frame = animations.indices.contains(slot)
                ? (animations[slot].frameIndex(atTick: tick, loop: false) ?? (isLocal ? 44 : slot * 5 + 4))
                : (isLocal ? 44 : slot * 5 + 4)
            // 소멸은 Your Turn이 먼저 검은 실루엣으로
            // 사라지고 START!가 뒤따라 사라진다(video4).
            let turnFade = min(1, max(0,
                (elapsed - 0.52) / 0.16))
            let startFade = min(1, max(0,
                (elapsed - 0.66) / 0.16))
            ZStack {
                // 슬롯 종류 2 효과 1181(시작 2틱, 길이 27틱)
                if tick >= 2 {
                    let effectAnimations = store.effectAnimations(effectID: 1181)
                    let effectFrame = effectAnimations.first?.frameIndex(atTick: tick - 2, loop: false) ?? 0
                    // OBS 1181이 START! 자체다(1178 슬롯 스폰).
                    // 앵커 기준 중심: START는 원점 대비
                    // y+12.5, Your Turn은 y-22라 약 34px
                    // 간격을 둔다(중심 정렬 보정).
                    // 앵커 원점 기준으로 둬 PLAYER 2~8의
                    // 원점 편차까지 원본대로 맞춘다(43회차).
                    OriginalOBSImage(objectID: 1181,
                                     frame: effectFrame,
                                     useAnchor: true)
                        .offset(y: 13)
                        .brightness(-startFade)
                        .opacity(1 - startFade)
                }
                OriginalOBSImage(objectID: 1178, frame: frame,
                                 useAnchor: true)
                    .offset(y: -24)
                    .brightness(-turnFade)
                    .opacity(1 - turnFade)
            }
            .allowsHitTesting(false)
        }
    }
}

// ROLL 버튼은 맵과 전투가 다르다(2026-12-20 사용자 지적 +
// 원본 전수 대조).
// - 맵: 파란 다면체 주사위 + 노란 ROLL. 원본 Dice/OBS.pak의
//   1177.obs(8프레임, 62~90x65)이며 참고 사진
//   references/map-roll-button.png와 일치한다.
// - 전투: 분홍 원판 + 하늘색 구 + 파란 ROLL. 원본
//   Dice/IMG.pak의 eventRoll1.spr(16프레임, 69~91x51)이다.
// 보라색 원형 roll.spr(158x100x4)는 어느 쪽도 아니라 쓰지 않는다.
// 굴릴 수 있을 때는 원본 프레임이 커졌다 작아지는
// 순서로 움직인다. 맵 1177.obs 애니메이션 표는
// 16틱 왕복(0→7→7→0, 틱당 1프레임)이고, 전투
// eventRoll1.spr 16프레임도 같은 왕복 순서로 구워져
// 있다. 48회차 정정으로 가장 작은 프레임에 고정했더니
// 2026-12-22 실기기에서 맵 턴이 와도 ROLL 버튼이
// 안 움직인다고 지적받아 원본 표대로 복원했다.
// 굴릴 수 없을 때는 가장 작은 프레임(#0)으로 고정한다.
// 두 자원 모두 기존 dice.pak에 있다.
//
// 원본 eventRoll1.spr 16프레임은 전부 같은 채도라 눌린/비활성
// 전용 흐린 프레임이 없다. SwiftUI 기본 버튼 스타일(.plain
// 포함)은 누르는 동안 라벨을 흐리게 하고, .disabled도 흐리게
// 만들 수 있어 원본과 달라진다. 그래서 전투 ROLL은 눌림
// 상태(configuration.isPressed)를 전혀 반영하지 않는 스타일을
// 쓰고, 비활성은 .disabled 대신 입력 차단으로만 처리한다.
struct UndimmedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

struct RollButtonImage: View {
    enum Kind { case map, battle }
    @EnvironmentObject private var store: ArchiveStore
    var kind: Kind = .battle
    var animated: Bool = true
    // 249-2: 저전력·발열 때는 보드가 간격을 늘려
    // 넘긴다. 동작 줄이기에서는 호출 쪽이 animated를
    // 꺼 정지 프레임으로 둔다.
    var frameInterval: Double = 1.0 / 30.0

    var body: some View {
        if animated {
            // 원본 30틱/초로 16틱 한 바퀴(약 0.53초).
            // 맵은 1177.obs 표의 0→7→7→0 왕복,
            // 전투는 eventRoll1.spr 16프레임 순서 그대로다.
            TimelineView(.animation(
                minimumInterval: frameInterval)) { timeline in
                let tick = Int(
                    timeline.date.timeIntervalSinceReferenceDate
                        * 30)
                frameImage(index: frameIndex(tick: tick))
                    .frame(width: 96,
                           height: kind == .map ? 70 : 56)
            }
        } else {
            frameImage(index: 0)
                .frame(width: 96,
                       height: kind == .map ? 70 : 56)
        }
    }

    private func frameIndex(tick: Int) -> Int {
        let step = ((tick % 16) + 16) % 16
        if kind == .battle {
            return step
        }
        // 1177.obs 애니메이션 표: 0,1,…,7,7,6,…,0
        return step < 8 ? step : 15 - step
    }

    @ViewBuilder
    private func frameImage(index: Int) -> some View {
        let sprite = kind == .map
            ? store.objectFrame(objectID: 1177, frameIndex: index)
            : store.uiFrame(entry: "IMG/eventRoll1.spr", frame: index)
        if let sprite {
            // 앵커를 원점에 맞춘다. 맵 ROLL은 글자가
            // 커져도 큐브가 제자리에 남는다.
            Image(uiImage: sprite.image)
                .resizable()
                .interpolation(.none)
                .frame(width: CGFloat(sprite.width),
                       height: CGFloat(sprite.height))
                .offset(
                    x: CGFloat(sprite.anchorX)
                        + CGFloat(sprite.width) / 2,
                    y: CGFloat(sprite.anchorY)
                        + CGFloat(sprite.height) / 2)
        } else {
            Text("ROLL")
                .font(.title.bold())
                .foregroundStyle(kind == .map ? .yellow : .white)
        }
    }
}

// MARK: - 4:3 무대 (공통 래퍼)
//
// 원작 800x600 구도를 기준으로 하되, 화면 비율에 맞춘다.
// 세로 설계 단위 600은 유지하고 넓은 화면에서는 설계 폭을
// 넓혀 전체 화면을 채운다(StageMetrics.layout). 고정 UI의
// 설계 크기는 그대로라 아이폰/아이패드에서 비율이 맞는다.
//
// - designScaled=true: 내용을 설계 크기(넓어진 폭x600)로
//   배치하고 통째로 축소/확대한다. 보드/방 로비처럼 원작
//   구도를 그대로 옮긴 화면이 쓴다.
// - designScaled=false: 화면 전체를 실제 포인트 크기로 쓴다.
//   맵 목록처럼 스크롤 목록이 중심인 화면이 쓴다.
//
// 내비게이션 바/툴바/searchable/fileImporter/sheet는 무대 밖
// (호출 쪽)에 붙이므로 기존 흐름이 그대로 유지된다.

enum StageMetrics {
    static let designWidth: CGFloat = 800
    static let designHeight: CGFloat = 600

    // 화면 해상도/비율에 맞춘 무대 계산.
    // 원본 800x600 구도의 세로 설계 단위(600)는 유지하고,
    // 4:3보다 넓은 화면(아이폰 가로 약 19.5:9, 아이패드
    // mini 가로 약 3:2)에서는 검은 여백을 남기지 않고
    // 설계 폭을 화면 비율만큼 넓혀 전체 화면을 채운다.
    // 양쪽 기둥/하단 패널 같은 고정 UI는 설계 단위 그대로라
    // 넓은 화면에서 차지하는 비율이 줄고 보드 영역이 넓어진다.
    // 4:3보다 좁은 화면에서는 800 폭을 기준으로 줄이고
    // 남는 위아래만 검은 화면으로 둔다(가로 고정이라 드묾).
    static func layout(for size: CGSize)
        -> (designWidth: CGFloat, scale: CGFloat,
            stageSize: CGSize) {
        guard size.width > 0, size.height > 0 else {
            return (designWidth, 1,
                    CGSize(width: designWidth,
                           height: designHeight))
        }
        let scaleByHeight = size.height / designHeight
        let expandedWidth = size.width / scaleByHeight
        if expandedWidth >= designWidth {
            return (expandedWidth, scaleByHeight, size)
        }
        let scale = size.width / designWidth
        return (designWidth, scale,
                CGSize(width: size.width,
                       height: designHeight * scale))
    }
}

struct FourLeafStage<Content: View>: View {
    var designScaled: Bool = false
    // 넓어진 설계 폭을 호출 쪽(보드/로비 배치)에 알려준다.
    var onDesignWidth: ((CGFloat) -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            let layout = StageMetrics.layout(for: geometry.size)
            ZStack {
                Color.black.ignoresSafeArea()
                Group {
                    if designScaled {
                        content()
                            .frame(width: layout.designWidth,
                                   height: StageMetrics.designHeight)
                            .scaleEffect(layout.scale)
                            .frame(width: layout.stageSize.width,
                                   height: layout.stageSize.height)
                    } else {
                        // 목록 화면은 무대 비율에 묶지 않고
                        // 화면 전체를 쓴다.
                        content()
                            .frame(width: geometry.size.width,
                                   height: geometry.size.height)
                    }
                }
                .clipped()
            }
            .frame(width: geometry.size.width,
                   height: geometry.size.height)
            .onAppear { report(layout.designWidth) }
            .onChange(of: layout.designWidth) { width in
                report(width)
            }
        }
    }

    private func report(_ width: CGFloat) {
        guard let onDesignWidth else { return }
        // 뷰 갱신 중 상태 변경을 피한다.
        DispatchQueue.main.async { onDesignWidth(width) }
    }
}

// MARK: - 이어하기 저장 슬롯

enum SaveStore {
    static let slotCount = 3

    struct SlotSummary {
        var snapshot: GameSaveSnapshot?
        var errorMessage: String?
    }

    // 이어하기 목록이 렌더링마다 세이브 전체를 다시
    // 디코딩하지 않게 파일 지문(수정시각·크기) 기준
    // 캐시를 둔다(49회차).
    private static var cache: [Int: (stamp: String,
                                      summary: SlotSummary)] = [:]
    private static let cacheLock = NSLock()

    private static func stamp(slot: Int) -> String {
        [false, true].map { backup in
            guard let url = fileURL(slot: slot, backup: backup),
                  let values = try? url.resourceValues(
                    forKeys: [.fileSizeKey,
                              .contentModificationDateKey]),
                  let size = values.fileSize,
                  let date = values.contentModificationDate
            else { return "none" }
            return "\(size)-\(date.timeIntervalSince1970)"
        }.joined(separator: "|")
    }

    private static func fileURL(slot: Int,
                                backup: Bool = false) -> URL? {
        guard (1...slotCount).contains(slot),
              let documents = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask).first
        else { return nil }
        return documents
            .appendingPathComponent("saves", isDirectory: true)
            .appendingPathComponent(
                backup ? "slot\(slot).backup.json"
                    : "slot\(slot).json")
    }

    @discardableResult
    static func save(_ snapshot: GameSaveSnapshot,
                     slot: Int,
                     rotateBackup: Bool = true) -> Bool {
        guard let url = fileURL(slot: slot),
              let backupURL = fileURL(slot: slot, backup: true)
        else { return false }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            // 상태 변화 없는 중복 저장은 백업 세대를
            // 소모하지 않는다(131회차 7번).
            if let existing = try? decode(url),
               sameState(existing, snapshot) {
                // 138회차 5번: 같은 상태여도 경과 시간·
                // 저장 시각은 갱신한다. 백업 세대는
                // 소모하지 않는다.
                try data.write(to: url, options: [.atomic])
                cacheLock.lock()
                cache[slot] = nil
                cacheLock.unlock()
                return true
            }
            // 덮어쓰기 전에 직전 저장을 백업으로 남긴다.
            // 깨진 본 파일을 백업으로 복사해 멀쩡한
            // 백업을 오염시키지 않는다. 임시 파일에 먼저
            // 복사하고 성공했을 때만 백업을 교체한다.
            // 검증 실패 본 파일은 백업에 복사하지 않는다
            // (128회차 4번). 호출 쪽이 rotateBackup으로
            // 알린다.
            if rotateBackup,
               FileManager.default.fileExists(atPath: url.path),
               (try? decode(url)) != nil {
                let tempURL = backupURL
                    .appendingPathExtension("tmp")
                try? FileManager.default.removeItem(at: tempURL)
                if (try? FileManager.default.copyItem(
                    at: url, to: tempURL)) != nil {
                    // 삭제 후 이동이 아니라 원자 교체
                    // (129회차 1번).
                    if FileManager.default.fileExists(
                        atPath: backupURL.path) {
                        _ = try? FileManager.default
                            .replaceItemAt(
                                backupURL,
                                withItemAt: tempURL)
                    } else {
                        try? FileManager.default.moveItem(
                            at: tempURL, to: backupURL)
                    }
                }
            }
            try data.write(to: url, options: [.atomic])
            cacheLock.lock()
            cache[slot] = nil
            cacheLock.unlock()
            return true
        } catch {
            // 저장 실패로 게임을 멈추지 않는다.
            return false
        }
    }

    // savedAt·elapsedSeconds만 다른 같은 상태인지
    // (131회차 7번).
    private static func sameState(
        _ a: GameSaveSnapshot, _ b: GameSaveSnapshot
    ) -> Bool {
        func normalized(_ snapshot: GameSaveSnapshot)
            -> Data? {
            guard let data = try? JSONEncoder()
                    .encode(snapshot),
                  var root = (try? JSONSerialization
                      .jsonObject(with: data))
                      as? [String: Any]
            else { return nil }
            root["savedAt"] = nil
            root["elapsedSeconds"] = nil
            return try? JSONSerialization.data(
                withJSONObject: root, options: [.sortedKeys])
        }
        guard let left = normalized(a),
              let right = normalized(b)
        else { return false }
        return left == right
    }

    private static func decode(_ url: URL) throws
        -> GameSaveSnapshot {
        let fileSize = (try? url.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard fileSize > 0, fileSize <= 20_000_000 else {
            throw CocoaError(.fileReadTooLarge)
        }
        let data = try Data(contentsOf: url)
        // 버전이 다르면 전체를 풀지 않고 먼저 걸러낸다.
        // 구버전(0 이하)은 마이그레이션 대상이 아니라
        // 백업으로 넘어간다.
        struct Header: Decodable { var version: Int }
        let header = try JSONDecoder().decode(Header.self, from: data)
        guard header.version == GameSaveSnapshot.currentVersion else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try JSONDecoder().decode(
            GameSaveSnapshot.self, from: data)
    }

    static func load(slot: Int) -> SlotSummary {
        let currentStamp = stamp(slot: slot)
        cacheLock.lock()
        if let cached = cache[slot],
           cached.stamp == currentStamp {
            cacheLock.unlock()
            return cached.summary
        }
        cacheLock.unlock()
        let summary = loadUncached(slot: slot)
        cacheLock.lock()
        cache[slot] = (currentStamp, summary)
        cacheLock.unlock()
        return summary
    }

    private static func loadUncached(slot: Int) -> SlotSummary {
        guard let url = fileURL(slot: slot) else {
            return SlotSummary(snapshot: nil, errorMessage: nil)
        }
        let mainExists = FileManager.default.fileExists(
            atPath: url.path)
        if mainExists, let snapshot = try? decode(url) {
            return SlotSummary(snapshot: snapshot, errorMessage: nil)
        }
        // 본 파일이 깨졌거나 버전이 다르면 백업을 시도한다.
        if let backupURL = fileURL(slot: slot, backup: true),
           FileManager.default.fileExists(atPath: backupURL.path),
           let snapshot = try? decode(backupURL) {
            return SlotSummary(
                snapshot: snapshot,
                errorMessage: "저장이 깨져 백업으로 불러왔어")
        }
        let backupExists = fileURL(slot: slot, backup: true)
            .map { FileManager.default.fileExists(
                atPath: $0.path) } ?? false
        guard mainExists || backupExists else {
            return SlotSummary(snapshot: nil, errorMessage: nil)
        }
        return SlotSummary(snapshot: nil,
                           errorMessage: "저장 파일을 읽을 수 없어")
    }

    // 본 세이브 검증 실패 때 백업을 따로 읽는다(60회차).
    static func loadBackup(slot: Int) -> GameSaveSnapshot? {
        guard let url = fileURL(slot: slot, backup: true),
              FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return try? decode(url)
    }

    @discardableResult
    static func delete(slot: Int) -> Bool {
        // 본 파일·백업·백업 임시 파일을 전부 지우고,
        // 실제로 사라졌는지 확인해 돌려준다.
        for backup in [false, true] {
            guard let url = fileURL(slot: slot, backup: backup)
            else { continue }
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(
                at: url.appendingPathExtension("tmp"))
        }
        cacheLock.lock()
        cache[slot] = nil
        cacheLock.unlock()
        let summary = load(slot: slot)
        return summary.snapshot == nil
            && summary.errorMessage == nil
    }
}


// MARK: - 진단 로그 파일
//
// 원본 게임에는 없는 iOS 진단 기능이다. 게임을 켜면
// Documents/logs/4leaf-log.txt 하나만 자동으로 생기고, 파일앱의
// 4LEAF 폴더 > logs에서도 볼 수 있다(Info.plist 파일 공유 선언).
// 앱 상태,
// dice.pak 불러오기, 보드 진입, 게임 시작/이어하기, 모든
// 행동과 이벤트, 저장 결과, 오류가 같은 파일에 계속 쌓인다.
// 새로 켜면 이전 로그를 덮어쓴다. 예전 시간별 로그 파일이
// 남아 있으면 지워 로그 파일은 항상 하나만 둔다.
// 로그 용량은 10MB를 넘지 않는다. 넘으면 파일의 오래된
// 앞부분을 잘라 최신 기록을 남긴다.
// 방 패스워드 같은 비밀값은 넣지 않는다.

enum GameLogStore {
    static let maxBytes = 10 * 1024 * 1024
    static let fileName = "4leaf-log.txt"

    private static let lock = NSLock()
    private static var sessionURL: URL?
    private static var sessionSize = 0

    // 앱 시작 시 한 번만 파일을 만든다. 이미 만들었으면
    // 같은 파일을 계속 쓴다.
    static func startSession() {
        lock.lock()
        defer { lock.unlock() }
        _ = try? ensureSessionLocked()
    }

    // 한 줄 기록. 실패해도 게임을 멈추지 않는다.
    static func record(_ message: String) {
        let line = "[\(timestamp())] \(message)\n"
        lock.lock()
        defer { lock.unlock() }
        try? appendLocked(Data(line.utf8))
    }

    // 현재 자동 로그 파일. 설정에서 공유할 때 쓴다.
    static func currentLogFile() throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        let url = try ensureSessionLocked()
        let line = "[\(timestamp())] 로그 파일 공유 요청\n"
        try appendLocked(Data(line.utf8))
        return url
    }

    // 행동 하나와 그 행동으로 생긴 이벤트 전부를 남긴다.
    // 엔진의 보관 기록이 잘려도 자동 로그에는 순서대로 남는다.
    static func recordAction(_ action: GameAction,
                             accepted: Bool,
                             broadcast: Bool,
                             newEvents: [GameEvent],
                             engine: GameEngine) {
        var lines = [
            "행동 \(accepted ? "적용" : "거부"): "
                + actionText(action)
                + " broadcast=\(broadcast)",
            "  턴 \(engine.turn) 단계 \(phaseText(engine.phase)) "
                + "현재 \(String(describing: engine.currentPlayer)) "
                + "승자 \(String(describing: engine.winner)) "
                + "체크섬 \(engine.syncChecksum) "
                + "행동 전체 \(engine.totalActionCount)개 "
                + "이벤트 전체 \(engine.nextEventID)개",
        ]
        for event in newEvents {
            lines.append("  이벤트 \(eventText(event))")
        }
        record(lines.joined(separator: "\n"))
    }

    // 게임 시작/이어하기/방 시작/공유 시점의 전체 상태를
    // 자동 로그에 스냅샷으로 덧붙인다.
    @discardableResult
    static func appendSnapshot(info: MapInfo,
                               engine: GameEngine?,
                               archive: DiceArchive?,
                               localPlayer: Int,
                               isRoomGame: Bool,
                               saveSlot: Int,
                               loadError: String?,
                               note: String?) throws -> URL {
        let now = Date()
        var text = "\n[\(timestamp(now))] 전체 상태 스냅샷\n"
        text += logText(now: now, info: info, engine: engine,
                        archive: archive,
                        localPlayer: localPlayer,
                        isRoomGame: isRoomGame,
                        saveSlot: saveSlot,
                        loadError: loadError, note: note)
        lock.lock()
        defer { lock.unlock() }
        let url = try ensureSessionLocked()
        try appendLocked(Data(text.utf8))
        return url
    }

    // 243-3: 진단 로그 타임스탬프와 스냅샷 기록 시각을
    // 같은 기준으로 맞춘다. 기기 지역 시간에 UTC 오프셋을
    // 붙여 어느 시간대인지 바로 읽힌다.
    private static func timestamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime,
                                   .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    private static func ensureSessionLocked() throws -> URL {
        if let sessionURL,
           FileManager.default.fileExists(atPath: sessionURL.path) {
            // 241-2: 진단 로그는 백업에서 뺀다.
            ArchiveStore.excludeFromBackup(sessionURL)
            return sessionURL
        }
        guard let documents = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask).first
        else { throw CocoaError(.fileNoSuchFile) }
        let directory = documents.appendingPathComponent(
            "logs", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName)
        removeLegacyLogsLocked(in: directory, keeping: url)
        // 로그는 파일 하나만 두고 새로 켜면 덮어쓴다.
        // prev 사본을 남기면 총량이 상한의 두 배가 된다.
        let version = Bundle.main.infoDictionary?[
            "CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?[
            "CFBundleVersion"] as? String ?? "?"
        let header = """
        4LEAF iOS 자동 진단 로그
        [\(timestamp())] 게임 시작
        앱: \(version) (\(build))
        기기: \(UIDevice.current.model) \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)
        로그 용량 상한: \(maxBytes)바이트 (10MB)

        """
        let data = Data(header.utf8)
        // 같은 이름으로 덮어써 이전 실행 로그를 남기지 않는다.
        try data.write(to: url, options: [.atomic])
        // 241-2: 진단 로그는 백업에서 뺀다(세이브는 제외).
        ArchiveStore.excludeFromBackup(url)
        sessionURL = url
        sessionSize = data.count
        return url
    }

    private static func appendLocked(_ entry: Data) throws {
        let url = try ensureSessionLocked()
        if sessionSize + entry.count <= maxBytes {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: entry)
            sessionSize += entry.count
            return
        }
        // 현재 파일만으로 상한을 넘으면 오래된 앞부분을
        // 잘라 최신 기록과 새 기록을 남긴다.
        let marker = Data(
            "[\(timestamp())] 로그 10MB 상한으로 오래된 앞부분 삭제\n"
                .utf8)
        // 절반까지 잘라 두어 이후 기록마다 전체 파일을
        // 다시 쓰지 않는다.
        let keepCount = max(0, maxBytes / 2 - marker.count
                            - entry.count)
        var kept = Data()
        if keepCount > 0, let old = try? Data(contentsOf: url) {
            kept = Data(old.suffix(keepCount))
            if let newline = kept.firstIndex(of: 0x0A),
               newline + 1 < kept.count {
                kept = Data(kept.dropFirst(newline + 1))
            }
        }
        var combined = marker
        combined.append(kept)
        if entry.count > maxBytes - marker.count {
            combined.append(
                entry.suffix(maxBytes - marker.count))
        } else {
            combined.append(entry)
        }
        if combined.count > maxBytes {
            combined = Data(combined.suffix(maxBytes))
        }
        try combined.write(to: url, options: [.atomic])
        // 원자 교체 뒤에도 백업 제외를 다시 건다(241-2).
        ArchiveStore.excludeFromBackup(url)
        sessionSize = combined.count
    }

    // 예전 시간별 로그(4leaf-log-*.txt)를 지워 고정 이름
    // 로그 파일 하나만 남긴다.
    private static func removeLegacyLogsLocked(in directory: URL,
                                               keeping url: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])
        else { return }
        for file in files
        where file.pathExtension == "txt"
            && file.lastPathComponent.hasPrefix("4leaf-log-")
            && file != url {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func phaseText(_ phase: GamePhase) -> String {
        switch phase {
        case .awaitingRoll(let player):
            return "awaitingRoll player=\(player)"
        case .awaitingBranch(let player, let unit,
                             let options, let remaining):
            let opts = options
                .map { "\($0.route)-\($0.index)" }
                .joined(separator: ",")
            return "awaitingBranch player=\(player) "
                + "unit=\(unit) remaining=\(remaining) "
                + "options=[\(opts)]"
        case .awaitingJoin(let player, let prompt):
            return "awaitingJoin player=\(player) "
                + "active=\(prompt.activeUnitID) "
                + "candidate=\(prompt.candidateUnitID) "
                + "names=\(prompt.orderedNames)"
        case .awaitingBattle(let player, let context):
            return "awaitingBattle player=\(player) "
                + "stage=\(context.stage.rawValue) "
                + "attacker=\(context.attacker) "
                + "defender=\(String(describing: context.defenderPlayer)) "
                + "keeper=\(context.keeperName ?? "-") "
                + "attackRolls=\(context.attackRolls) "
                + "defenseRolls=\(context.defenseRolls) "
                + "totals=\(context.attackTotal)/\(context.defenseTotal)"
        case .finished(let winner):
            return "finished winner=\(winner)"
        }
    }

    private static func actionText(_ action: GameAction) -> String {
        switch action {
        case .roll(let unit):
            return "roll unit=\(unit)"
        case .chooseBranch(let index):
            return "chooseBranch index=\(index)"
        case .chooseJoin(let join):
            return "chooseJoin \(join)"
        case .useCard(let cardID, let unit, let parameter):
            return "useCard cardID=\(cardID) unit=\(unit) "
                + "parameter=\(parameter)"
        case .useAbility(let memberID, let unit,
                         let parameter):
            return "useAbility memberID=\(memberID) "
                + "unit=\(unit) parameter=\(parameter)"
        case .battleCard(let cardID):
            return "battleCard cardID=\(cardID)"
        case .passBattle:
            return "passBattle"
        }
    }

    private static func eventText(_ event: GameEvent) -> String {
        var line = "\(event.id): \(event.text)"
        if let presentation = event.presentation {
            line += " [\(presentation.kind.rawValue) "
                + "player=\(presentation.player)"
            if let label = presentation.label {
                line += " label=\(label)"
            }
            if !presentation.rolls.isEmpty {
                line += " rolls=\(presentation.rolls)"
            }
            if !presentation.secondaryRolls.isEmpty,
               presentation.battleRollSide != 0 {
                line += " vs \(presentation.secondaryRolls)"
            }
            line += "]"
        }
        return line
    }

    private static func logText(now: Date, info: MapInfo,
                                engine: GameEngine?,
                                archive: DiceArchive?,
                                localPlayer: Int,
                                isRoomGame: Bool,
                                saveSlot: Int,
                                loadError: String?,
                                note: String?) -> String {
        var lines: [String] = []
        let version = Bundle.main.infoDictionary?[
            "CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?[
            "CFBundleVersion"] as? String ?? "?"
        lines.append("4LEAF iOS 진단 로그 스냅샷")
        lines.append("기록: \(timestamp(now))")
        lines.append("앱: \(version) (\(build))")
        lines.append("기기: \(UIDevice.current.model) "
            + "\(UIDevice.current.systemName) "
            + "\(UIDevice.current.systemVersion)")
        lines.append("맵: id=\(info.id) category=\(info.category) "
            + "name=\(info.name)")
        lines.append("모드: \(isRoomGame ? "방 대전" : "오프라인") "
            + "localPlayer=\(localPlayer) saveSlot=\(saveSlot)")
        if let archive {
            lines.append("dice.pak: \(archive.fileName) "
                + "항목 \(archive.entryCount)개 "
                + "지문 \(archive.fingerprint)")
        } else {
            lines.append("dice.pak: 불러오지 않음")
        }
        if let loadError {
            lines.append("불러오기 오류: \(loadError)")
        }
        if let note {
            lines.append("비고: \(note)")
        }
        guard let engine else {
            lines.append("")
            lines.append("엔진 상태 없음 (게임 시작 전)")
            return lines.joined(separator: "\n") + "\n"
        }
        lines.append("턴: \(engine.turn)")
        lines.append("단계: \(phaseText(engine.phase))")
        lines.append("현재 플레이어: "
            + "\(String(describing: engine.currentPlayer))")
        lines.append("승자: \(String(describing: engine.winner))")
        lines.append("맵 속성: \(engine.mapAttribute.displayName)")
        lines.append("체크섬: \(engine.syncChecksum)")
        lines.append("행동: 전체 \(engine.totalActionCount)개, "
            + "보관 \(engine.actionLog.count)개")
        lines.append("이벤트: 전체 \(engine.nextEventID)개, "
            + "보관 \(engine.events.count)개")
        lines.append("")
        lines.append("[플레이어]")
        for player in engine.players {
            let team = player.team.map { " team=\($0)" } ?? ""
            lines.append("- \(player.id) \(player.displayName) "
                + "kind=\(player.kind.rawValue)\(team) "
                + "activeUnit=\(player.activeUnitIndex) "
                + "cards=\(player.cards.map { "\($0.name)(\($0.id))" })")
            for unit in player.units {
                let members = unit.members.map {
                    "\($0.name)(CHR\($0.id) "
                        + "공\($0.attackDice)/방\($0.defenseDice)/"
                        + "이동\($0.moveDice)/지력\($0.intellect) "
                        + "게이지 \(player.gaugeRaw(member: $0)))"
                }.joined(separator: ", ")
                let effects = unit.effects.map {
                    "\($0.kind.rawValue)x\($0.magnitude)"
                        + "(\($0.remainingTurns)턴)"
                }.joined(separator: ", ")
                lines.append("  말 \(unit.id): "
                    + "위치 \(unit.position.route)-\(unit.position.index) "
                    + "감옥 \(unit.jailedTurns)턴 "
                    + "이력 \(unit.history.count)칸")
                lines.append("    멤버: \(members)")
                if !effects.isEmpty {
                    lines.append("    효과: \(effects)")
                }
            }
        }
        if !engine.keepers.isEmpty {
            lines.append("")
            lines.append("[키퍼/배치 몬스터]")
            for keeper in engine.keepers {
                lines.append("- \(keeper.id) \(keeper.name) "
                    + "owner=\(keeper.owner) "
                    + "방어 \(keeper.defenseDice) "
                    + "위치 \(keeper.position.route)-\(keeper.position.index) "
                    + "OBS \(String(describing: keeper.resolvedObjectID))")
            }
        }
        if !engine.bombs.isEmpty {
            lines.append("")
            lines.append("[왕폭탄]")
            for bomb in engine.bombs {
                lines.append("- \(bomb.id) owner=\(bomb.owner) "
                    + "위치 \(bomb.position.route)-\(bomb.position.index) "
                    + "justInstalledBy="
                    + "\(String(describing: bomb.justInstalledBy))")
            }
        }
        lines.append("")
        lines.append("[행동 기록] (보관분, 오래된 것부터)")
        let firstAction = engine.totalActionCount
            - engine.actionLog.count
        for (offset, action) in engine.actionLog.enumerated() {
            lines.append("\(firstAction + offset): "
                + actionText(action))
        }
        lines.append("")
        lines.append("[이벤트 기록] (보관분, 오래된 것부터)")
        for event in engine.events {
            lines.append(eventText(event))
        }
        lines.append("")
        lines.append("[엔진 전체 상태 JSON]")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(engine),
           let json = String(data: data, encoding: .utf8) {
            lines.append(json)
        } else {
            lines.append("(JSON 인코딩 실패)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// 로그 파일 공유 시트. 파일 앱에 저장하거나 메시지로
// 보낼 수 있다.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(
        context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items,
                                 applicationActivities: nil)
    }

    func updateUIViewController(
        _ controller: UIActivityViewController,
        context: Context) {}
}

// MARK: - 오프라인 셋업 프리셋 (245-1)
//
// 마지막 오프라인 파티·소환 제한·전체 인원·사람 수·
// 저장 슬롯을 UserDefaults에 남긴다. 맵 목록으로
// 나갔다 돌아와도, 앱을 다시 켜도 셋업이 유지된다.
// 파티는 체스맨 ID 목록으로만 저장하고, 읽을 때
// 범위·중복을 검증해 깨진 값은 버린다.
enum OfflineSetupPreset {
    struct Preset: Codable {
        var rosterIDs: [[Int]]
        var budget: Int
        var playerCount: Int
        var humanCount: Int
        var slot: Int
    }

    private static let key = "offlineSetupPreset"

    static func load() -> Preset? {
        guard let data = UserDefaults.standard.data(forKey: key),
              data.count <= 65_536,
              let preset = try? JSONDecoder().decode(
                  Preset.self, from: data)
        else { return nil }
        // 범위 검증: 하나라도 벗어나면 프리셋 전체를
        // 버리고 기본값으로 시작한다.
        guard PartyRules.budgets.contains(preset.budget),
              (2...8).contains(preset.playerCount),
              (1...8).contains(preset.humanCount),
              preset.humanCount <= preset.playerCount,
              (1...SaveStore.slotCount).contains(preset.slot),
              preset.rosterIDs.count <= 8,
              preset.rosterIDs.allSatisfy({ ids in
                  ids.count <= PartyRules.maxRoster
                      && ids.allSatisfy { (1...100_000).contains($0) }
                      && Set(ids).count == ids.count
              })
        else { return nil }
        return preset
    }

    static func save(rosterIDs: [[Int]], budget: Int,
                     playerCount: Int, humanCount: Int,
                     slot: Int) {
        let preset = Preset(
            rosterIDs: Array(rosterIDs.prefix(8)).map {
                Array($0.prefix(PartyRules.maxRoster))
            },
            budget: PartyRules.budgets.contains(budget)
                ? budget : PartyRules.defaultBudget,
            playerCount: min(8, max(2, playerCount)),
            humanCount: min(8, max(1, humanCount)),
            slot: min(SaveStore.slotCount, max(1, slot)))
        guard let data = try? JSONEncoder().encode(preset),
              data.count <= 65_536
        else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

// MARK: - 맵 목록

struct ContentView: View {
    @EnvironmentObject private var store: ArchiveStore
    @State private var showingImporter = false
    @State private var saveRefresh = 0
    @AppStorage("mapCategory") private var mapCategory = -1
    @State private var showingSettings = false
    @State private var showingLoading = true
    @State private var resumeSlot: Int?
    @State private var selectedMap: MapInfo?

    var body: some View {
        NavigationStack {
            // 맵 목록/이어하기는 4:3 무대 안에서 스크롤한다.
            // 내비게이션/파일 피커는 무대 밖에 그대로 둔다.
            FourLeafStage {
                List {
                    Section {
                        ZStack {
                            DiceTheme.panelDark
                            DiceResourceImage(entry: "MainFrame/SnapLogo.gif", greenChromaKey: true, upscale2x: true)
                                .scaledToFit()
                                .frame(height: 54)
                        }
                        .frame(height: 104)
                        .clipped()
                        .listRowInsets(EdgeInsets())
                        if let archive = store.archive {
                            // 248-3: 지문과 크기를 함께 보여줘
                            // 어떤 pak인지 대조할 수 있게 한다.
                            Text("\(archive.fileName) · 항목 \(archive.entryCount)개 · 맵 \(store.maps.count)개 · 지문 \(archive.fingerprint) · \(archive.byteCount)바이트 (\(ByteCountFormatter.string(fromByteCount: Int64(archive.byteCount), countStyle: .file)))")
                                // 불러온 pak 정보를 키운다(218회차 16번).
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        // 248-2: 불러오는 동안 진행을 보여준다.
                        if store.isLoadingArchive {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("dice.pak 불러오는 중…")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button("dice.pak 불러오기") {
                            showingImporter = true
                        }
                        .disabled(store.isLoadingArchive)
                        Button("설정") { showingSettings = true }
                        if let errorMessage = store.errorMessage {
                            Text(errorMessage)
                                // 런처 오류를 키운다(218회차 17번).
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        }
                        if let bookmarkWarning
                            = store.bookmarkWarning {
                            Text(bookmarkWarning)
                                // 북마크 경고를 키운다(218회차 18번).
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        }
                        // 241-3: 앱 안 복사 실패 안내.
                        if let pakCopyWarning
                            = store.pakCopyWarning {
                            Text(pakCopyWarning)
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        }
                        // 241-4: 복사본으로 열었다는 안내.
                        if let cachedCopyNotice
                            = store.cachedCopyNotice {
                            Text(cachedCopyNotice)
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        }
                    }
                    if store.archive != nil {
                        Section {
                            NavigationLink {
                                RoomLobbyView()
                            } label: {
                                Label("방 대전 (같은 와이파이)",
                                      systemImage: "person.2.fill")
                            }
                            // 248-2: 불러오는 동안 방 진입 차단.
                            .disabled(store.isLoadingArchive)
                        }
                        Section("이어하기") {
                            ForEach(1...SaveStore.slotCount, id: \.self) { slot in
                                saveRow(slot: slot)
                            }
                        }
                        .id(saveRefresh)
                        Section("맵 분류") {
                            Picker("분류", selection: $mapCategory) {
                                Text("전체 \(store.maps.count)").tag(-1)
                                Text("초급 \(store.maps.filter { $0.category == 0 }.count)").tag(0)
                                Text("중급 \(store.maps.filter { $0.category == 1 }.count)").tag(1)
                                Text("고급 \(store.maps.filter { $0.category == 2 }.count)").tag(2)
                            }
                            .pickerStyle(.segmented)
                        }
                        // 맵 25개를 한 줄 목록이 아니라
                        // 5열 격자로 한눈에 보이게 한다
                        // (2026-12-24 사용자 그림). 순서는
                        // 원본 MapList 순서 그대로라 첫 칸이
                        // 마그나카르타, 둘째 칸이 슈발츠
                        // 슈트름이다. 칸 왼쪽 위 작은 글자는
                        // 원본 분류(0 초급/1 중급/2 고급)다.
                        Section("맵 선택") {
                            // List 안 LazyVGrid는 분류를 바꿔
                            // 칸 수가 줄었다 늘 때 행 높이를
                            // 옛 값으로 캐시해, 전체로 돌아오면
                            // 맵 선택 아래에 큰 빈 간격이 생기고
                            // 카드가 아래로 밀렸다(2026-12-31
                            // 폰·태블릿 실기기). 맵은 최대
                            // 25개뿐이라 지연 격자를 쓰지 않고
                            // 5개씩 행으로 직접 쌓아 높이가
                            // 행 수로 바로 정해지게 한다.
                            VStack(spacing: 8) {
                                ForEach(
                                    Array(visibleMapRows
                                        .enumerated()),
                                    id: \.offset) { _, row in
                                    HStack(spacing: 8) {
                                        ForEach(row) { info in
                                            mapGridCell(
                                                info: info)
                                        }
                                        // 마지막 행이 5개 미만이면
                                        // 빈 칸으로 폭을 맞춰 카드
                                        // 너비가 늘어나지 않게 한다.
                                        if row.count < 5 {
                                            ForEach(
                                                0..<(5 - row.count),
                                                id: \.self) { _ in
                                                Color.clear
                                                    .frame(
                                                        maxWidth:
                                                            .infinity)
                                                    .frame(height: 112)
                                            }
                                        }
                                    }
                                }
                            }
                            // 분류가 바뀌면 List가 옛 행 높이를
                            // 재사용하지 않게 격자를 새로 만든다.
                            .id(mapCategory)
                            .padding(.vertical, 4)
                            .listRowInsets(EdgeInsets(
                                top: 4, leading: 12,
                                bottom: 4, trailing: 12))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(LinearGradient(
                    colors: [DiceTheme.panelDark, DiceTheme.deep],
                    startPoint: .top, endPoint: .bottom))
                .environment(\.colorScheme, .dark)
            }
            .navigationTitle("4LEAF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DiceTheme.deep,
                               for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    AudioToggleButtons(audio: store.audio)
                }
            }
            .sheet(isPresented: $showingSettings) {
                // 247-2: 맵 목록에서는 지금 고른 분류의
                // 첫 맵을 배경 미리보기 기준으로 넘긴다.
                // 전체 분류면 기준 맵이 없다.
                SettingsView(
                    audio: store.audio,
                    currentMap: mapCategory == -1
                        ? nil : visibleMaps.first,
                    makeLogFile: {
                        try GameLogStore.currentLogFile()
                    })
                // 249-3: 보드 설정 시트와 같은 중간·큰
                // 높이로 띄워 맵 목록을 보며 조절한다.
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: [.data]) { result in
                switch result {
                case .success(let url):
                    // 수동 불러오기 뒤에는 로딩 타이틀을
                    // 다시 띄우지 않는다.
                    showingLoading = false
                    store.load(url: url)
                case .failure(let error):
                    // 248-1: 선택 취소는 실패가 아니다.
                    // 오류 문구를 남기지 않는다.
                    let nsError = error as NSError
                    if (error as? CocoaError)?.code
                        == .userCancelled
                        || nsError.code == NSUserCancelledError {
                        GameLogStore.record(
                            "dice.pak 선택 취소")
                    } else {
                        store.errorMessage =
                            "dice.pak 선택 실패: "
                            + error.localizedDescription
                        GameLogStore.record(
                            "dice.pak 선택 실패: "
                                + error.localizedDescription)
                    }
                }
            }
            .onAppear { saveRefresh += 1 }
            // item: 판 내비게이션은 iOS 17+ 전용이라
            // 배포 대상 iOS 16에서는 isPresented 판을 쓴다.
            // 뒤로 돌아오면 resumeSlot을 비워 다시 누를 수 있게 한다.
            .navigationDestination(
                isPresented: Binding(
                    get: { resumeSlot != nil },
                    set: { if !$0 { resumeSlot = nil } })) {
                if let slot = resumeSlot,
                   let snapshot = SaveStore.load(slot: slot).snapshot,
                   let info = store.maps.first(
                       where: { $0.id == snapshot.mapID }) {
                    // EXIT는 dismiss()에만 맡기지 않고
                    // 부모 내비게이션 상태를 직접 비운다.
                    // isPresented 목적지가 둘이라 dismiss
                    // 한 번으로 안 나가는 경우가 있었다
                    // (2026-12-26 실기기 로그).
                    BoardView(info: info, resumeSlot: slot,
                              onExit: {
                        resumeSlot = nil
                        selectedMap = nil
                    })
                }
            }
            // 맵 격자 칸은 NavigationLink가 아니라
            // 버튼+상태로 연다. List 한 행 안에
            // NavigationLink가 여럿 있으면 한 번
            // 눌러도 행 안 링크가 전부 눌려 보드가
            // 여러 겹 쌓이고, EXIT를 그만큼 눌러야
            // 나가지던 문제(2026-12-24 실기기 로그:
            // 보드 진입 5개, EXIT마다 보드 이탈 1개).
            .navigationDestination(
                isPresented: Binding(
                    get: { selectedMap != nil },
                    set: { if !$0 { selectedMap = nil } })) {
                if let info = selectedMap {
                    BoardView(info: info, onExit: {
                        selectedMap = nil
                        resumeSlot = nil
                    })
                }
            }
            .overlay {
                // 원본 로딩 화면 IMG/title.BMP(800x600).
                // 잠깐 보여주고 탭하면 바로 넘어간다.
                // scaledToFill이면 넓은 화면에서 폭에 맞춰
                // 커져 아래 Now Loading이 잘린다(빌드 #81
                // 실기기). 원본 4:3 비율 그대로 전부 보이게
                // 맞추고 남는 곳은 검은 배경으로 둔다.
                if showingLoading, store.archive != nil {
                    ZStack {
                        Color.black
                        DiceResourceImage(entry: "IMG/title.BMP", upscale2x: true)
                            .aspectRatio(800.0 / 600.0,
                                         contentMode: .fit)
                            .frame(maxWidth: .infinity,
                                   maxHeight: .infinity)
                    }
                    .ignoresSafeArea()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("로딩 중")
                    .accessibilityHint("탭하면 바로 넘어간다")
                    .accessibilityAddTraits(.isButton)
                    .onTapGesture { showingLoading = false }
                    .task {
                        try? await Task.sleep(
                            nanoseconds: 1_400_000_000)
                        showingLoading = false
                    }
                }
            }
        }
    }

    // 분류 필터(전체/초급/중급/고급)를 적용한 맵.
    // 전체면 원본 MapList 순서로 25개가 5×5 격자가 된다.
    private var visibleMaps: [MapInfo] {
        if mapCategory == -1 { return store.maps }
        return store.maps.filter { $0.category == mapCategory }
    }

    // 보이는 맵을 5개씩 행으로 나눈다. 전체 25개면
    // 5행, 초급 5개면 1행, 중급·고급 10개면 2행이다.
    private var visibleMapRows: [[MapInfo]] {
        stride(from: 0, to: visibleMaps.count, by: 5).map {
            Array(visibleMaps[$0..<min($0 + 5,
                                        visibleMaps.count)])
        }
    }

    // 격자 한 칸. 왼쪽 위에 분류를 작게, 가운데 맵 이름과
    // 설명을 작게 넣는다(176회차 22번). 누르면 기존과
    // 같이 BoardView(셋업/미리보기)로 간다.
    private func mapGridCell(info: MapInfo) -> some View {
        let categoryName = ["초급", "중급", "고급"][
            min(2, max(0, info.category))]
        let description = info.descriptions
            .filter { !$0.isEmpty && $0 != "..." }
            .joined(separator: " ")
        return Button {
            selectedMap = info
        } label: {
            ZStack(alignment: .topLeading) {
                // 분류 라벨을 키운다(209회차 16번).
                // 분류 라벨을 더 키운다(226회차 17번).
                Text(categoryName)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(DiceTheme.accent)
                    .padding(6)
                VStack(spacing: 2) {
                    // 이름·설명이 분류와 겹치지 않게
                    // 칸을 키우고 최소 배율을 올린다
                    // (206회차 19번, 208회차 16번).
                    Text(info.name)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if !description.isEmpty {
                        // 맵 설명을 키우고 밝게 한다(228회차 16번).
                        Text(description)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.85))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .minimumScaleFactor(0.9)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 20)
                .frame(maxWidth: .infinity,
                       maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 112)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(DiceTheme.panelDark.opacity(0.85)))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(DiceTheme.panelLight, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 248-2: 불러오는 동안 맵 선택 차단.
        .disabled(store.isLoadingArchive)
        .accessibilityLabel(
            "\(categoryName) \(info.name) " + description)
    }

    @ViewBuilder
    private func saveRow(slot: Int) -> some View {
        let summary = SaveStore.load(slot: slot)
        if let snapshot = summary.snapshot,
           store.maps.first(where: { $0.id == snapshot.mapID }) == nil {
            HStack {
                Text("슬롯 \(slot) · \(snapshot.mapName) 맵을 찾을 수 없어")
                    // 맵 없음 안내를 키운다(218회차 19번).
                    .font(.subheadline.bold())
                    .foregroundStyle(.orange)
                Spacer()
                deleteButton(slot: slot)
            }
        } else if let snapshot = summary.snapshot,
           let info = store.maps.first(where: { $0.id == snapshot.mapID }) {
            HStack {
                // 행 전체가 NavigationLink면 휴지통 탭까지
                // 보드 진입으로 먹혀 삭제가 안 된다.
                // 이어하기와 삭제를 각각 버튼으로 나눈다.
                Button {
                    resumeSlot = slot
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        // 표시 이름은 현재 맵 이름으로
                        // (130회차 3번).
                        Text("슬롯 \(slot) · \(info.name)")
                            // 슬롯 제목을 키운다(220회차 19번).
                            .font(.headline)
                        Text("\(snapshot.engine.players.count)명 · 사람 \(snapshot.engine.players.filter { $0.kind == .human }.count)명 · 소환 \(snapshot.budget) · \(snapshot.engine.turn)턴\(snapshot.elapsedSeconds.map { " · 플레이 \(Self.playTimeText($0))" } ?? "")")
                            // 이어하기 요약을 키운다(218회차 20번).
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        // 243-2: 저장 시각은 초까지, 상대
                        // 시간과 함께 보여준다.
                        Text("저장 \(Self.savedAtText(snapshot.savedAt))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let errorMessage = summary.errorMessage {
                            Text(errorMessage)
                                // 슬롯 오류를 키운다(218회차 21번).
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                // List 행에 버튼이 둘일 때는 둘 다
                // borderless여야 탭이 섞이지 않는다.
                .buttonStyle(.borderless)
                // 248-2: 불러오는 동안 이어하기 차단.
                .disabled(store.isLoadingArchive)
                deleteButton(slot: slot)
            }
        } else if let errorMessage = summary.errorMessage {
            HStack {
                Text("슬롯 \(slot) · \(errorMessage)")
                    .font(.subheadline.bold())
                    .foregroundStyle(.orange)
                Spacer()
                deleteButton(slot: slot)
            }
        } else {
            Text("슬롯 \(slot) · 비어 있음")
                // 빈 슬롯 안내를 키운다(218회차 22번).
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    // 243-1: 59초 이하는 초, 1시간 이상은 시간+분으로
    // 환산한다. 그 사이는 기존대로 분이다.
    private static func playTimeText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        if total < 60 { return "\(total)초" }
        if total < 3600 { return "\(total / 60)분" }
        return "\(total / 3600)시간 \(total % 3600 / 60)분"
    }

    // 243-2: 저장 시각(초 포함)과 상대 시간. 미래
    // 시각이면 그 사실을 그대로 적는다.
    private static func savedAtText(_ date: Date) -> String {
        let stamp = date.formatted(
            .dateTime.year().month().day()
                .hour().minute().second())
        let diff = Date().timeIntervalSince(date)
        if diff < 0 {
            let ahead = Int(-diff)
            let amount = ahead < 60
                ? "\(ahead)초"
                : (ahead < 3600
                    ? "\(ahead / 60)분"
                    : (ahead < 86_400
                        ? "\(ahead / 3600)시간"
                        : "\(ahead / 86_400)일"))
            return "\(stamp) · 미래 시각이야 (\(amount) 뒤)"
        }
        if diff < 60 { return "\(stamp) · 방금" }
        if diff < 3600 {
            return "\(stamp) · \(Int(diff) / 60)분 전"
        }
        if diff < 86_400 {
            return "\(stamp) · \(Int(diff) / 3600)시간 전"
        }
        return "\(stamp) · \(Int(diff) / 86_400)일 전"
    }

    private func deleteButton(slot: Int) -> some View {
        // 확인창을 거치지 않고 바로 지운다. 빌드 #81
        // 실기기에서 휴지통을 눌러도 삭제 기록이 로그에
        // 남지 않아, 확인창 단계에서 막힌 것으로 보고
        // 탭 즉시 삭제+결과 로그로 바꿨다.
        Button(role: .destructive) {
            GameLogStore.record(
                "이어하기 슬롯 \(slot) 삭제 버튼 탭")
            let deleted = SaveStore.delete(slot: slot)
            GameLogStore.record(
                "이어하기 슬롯 \(slot) 삭제 "
                    + (deleted ? "성공" : "실패"))
            saveRefresh += 1
        } label: {
            Image(systemName: "trash")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.red)
        .accessibilityLabel("슬롯 \(slot) 저장 삭제")
    }
}

// MARK: - 보드 화면 연출 상태

struct PawnKey: Hashable {
    let player: Int
    let unitID: Int
}

struct MoveSegment {
    let key: PawnKey
    let from: CGPoint
    let to: CGPoint
    let start: Date
    let duration: Double
    // 원작 이동(사용자 설명 + 참고 영상 프레임 대조):
    // 이어진 말판은 중심에서 중심까지 연속으로 걷고
    // 깜빡이지 않는다. 말판이 끊긴 구간에서는 출발
    // 말판 중심에서 이동 방향으로 몸만 돌리고 제자리
    // 발 동작을 하며 투명하게 사라진다. 끝자락까지
    // 걸어가지 않는다(2026-12-22 사용자 사진·영상 정정:
    // 중심에서 옆으로만 돌리고 제자리 걸음에서 사라짐).
    // 보이지 않는 동안 카메라가 이동한 뒤 다음 말판
    // 중심에서 투명하게 나타난다.
    // fade가 false인 구간은 연속 걷기/카메라
    // 이동 전용이다.
    var fade: Bool = false
    // 끊긴 구간은 다음 발판 중심에서 제자리 발 동작을
    // 하며 서서히 나타나고, 완전히 불투명해진 뒤에도
    // 바로 걷지 않는다. 제자리 발 동작으로 잠깐
    // 서 있다가 다음 이동을 시작한다
    // (2026-12-22 사용자 정정).
    static let gapFadeInHold: Double = 0.24
    // 워프/시작 귀환은 중심에서 더 길고 크게 사라졌다
    // 나타난다(끝자락 걷기 없음).
    var bigFade: Bool = false
    // 목적 칸. 나타남 구간 오프셋/미니맵 점 기준이다.
    var toRef: NodeRef? = nil
    // 구간 중 핀치로 배율이 바뀌면 목표 오프셋을 새
    // 배율로 다시 계산하므로 var다(246-1).
    var fromOffset: CGSize
    var toOffset: CGSize
    // 카메라가 목적지를 따라가는 구간인지. 따라가지
    // 않는 구간은 핀치해도 목적지로 끌려가지 않는다.
    var followsTarget: Bool = true

    private static func smooth(_ t: CGFloat) -> CGFloat {
        let t = min(1, max(0, t))
        return t * t * (3 - 2 * t)
    }

    // 진행도 -> (발밑 위치, 불투명도).
    // 이어진 말판 이동/후퇴는 불투명도 1로 중심에서
    // 중심까지 연속으로 걷는다. 끊긴 구간은 출발 중심
    // 제자리에서 투명하게 사라짐 30%, 보이지 않는
    // 구간(카메라 팬) 40%, 다음 말판 중심에서 투명하게
    // 나타남 30%다. 위치는 사라짐 내내 출발 중심,
    // 나타남 내내 다음 중심으로 고정된다.
    // 큰 페이드(워프/귀환)는 중심에서 사라져 다음
    // 중심에 나타난다.
    func moveState(progress: CGFloat)
        -> (center: CGPoint, opacity: CGFloat) {
        let p = min(1, max(0, progress))
        if bigFade {
            // 사라짐 0~0.3, 빈 구체 정지 0.3~0.45,
            // 카메라 팬 0.45~0.75, 나타남 0.75~1.0.
            if p < 0.3 {
                return (from, 1 - Self.smooth(p / 0.3))
            }
            if p < 0.75 {
                return (p < 0.45 ? from : to, 0)
            }
            return (to, Self.smooth((p - 0.75) / 0.25))
        }
        guard fade else {
            return (CGPoint(
                x: from.x + (to.x - from.x) * p,
                y: from.y + (to.y - from.y) * p), 1)
        }
        if p < 0.30 {
            return (from, 1 - Self.smooth(p / 0.30))
        }
        if p < 0.70 {
            return (to, 0)
        }
        return (to, Self.smooth((p - 0.70) / 0.30))
    }

    // 카메라 이동 진행도. 이어진 말판은 이동과 같은
    // 속도로 따라간다. 끊긴 구간은 제자리 사라짐 동안
    // 카메라를 고정하고, 말이 보이지 않는
    // 0.30~0.70 구간에만 다음 말판으로 팬한 뒤 다시
    // 고정한다. 전 구간 선형 팬이면 페이드 중 말이
    // 화면에서 뒤로 밀렸다 앞으로 튀어 보인다.
    func cameraProgress(progress: CGFloat) -> CGFloat {
        let p = min(1, max(0, progress))
        if bigFade {
            if p < 0.45 { return 0 }
            if p > 0.75 { return 1 }
            return Self.smooth((p - 0.45) / 0.3)
        }
        guard fade else { return p }
        if p < 0.30 { return 0 }
        if p > 0.70 { return 1 }
        return Self.smooth((p - 0.30) / 0.40)
    }

    func progress(at now: Date) -> CGFloat {
        guard duration > 0 else { return 1 }
        return min(1, max(0, CGFloat(now.timeIntervalSince(start) / duration)))
    }
}

struct HighlightState {
    let center: CGPoint
    let kind: PresentationKind
    let start: Date
    let duration: Double
    // 연출 주인공 말. 전투는 공격 측, 어빌리티/승리는 발동 측이다.
    var player: Int = -1
    var unitID: Int = -1
}

struct DiceOverlayState {
    var sides: Int = 6
    var displayed: [Int]
    var final: [Int]
    var label: String
    var settled: Bool
    var startedAt: Date = Date()
    // 지금 튀어 나오는 주사위 번호. 주사위 2개는 한 번에
    // 던지지 않고 하나 튀어 나와 값이 나오고, 다음 하나가
    // 튀어 나와 값이 나온다(빌드 #32 피드백). 아직 차례가
    // 아닌 주사위는 화면에 나오지 않는다.
    var rollingIndex: Int? = nil
}

// BATTLE 화면 상태. 엔진 판정과 무관한 표시 전용이다.
// 순서: 화면 전환 -> ROLL -> 왼쪽(덮친 쪽·공격 측) 앞에 빛 ->
// 공격 연출 -> 왼쪽 주사위 -> 오른쪽(방어 측) 앞에 빛 -> 공격
// 연출 -> 오른쪽 주사위 -> 합계 확정 -> 결과 표시 -> 복귀.
// 덮친 쪽은 항상 왼쪽 side 0에 배치되고 왼쪽이 선공,
// 오른쪽 side 1이 후공이다. 누가 내 캐릭터인지와 무관하다
// (2026-12-21 실기기 로그·사용자 확인, video4 전투 구간).
// 빛 단계는 슬롯 13 선행 연출이다. 슬롯 13 포즈
// 프레임과 효과 레코드를 같은 틱으로 함께 재생한다.
// 효과만 대기 자세(슬롯 1) 위에 얹으면 살라딘처럼
// 긴 효과(1124, 50틱)가 공격 이펙트만 먼저 나온
// 것처럼 보인다(SPRITE_DATA.md 근거).
struct BattleScreenState {
    let attacker: Int
    let attackerUnitID: Int
    let defenderPlayer: Int?
    let defenderUnitID: Int?
    let keeperID: Int?
    let keeperName: String?
    let keeperDefenseDice: Int
    let keeperObjectID: Int?
    var attackDice: [Int] = []
    var defenseDice: [Int] = []
    var attackTotal: Int? = nil // nil이면 00으로 표시
    var defenseTotal: Int? = nil
    var attackingSide: Int? = nil // 0 왼쪽 공격 측, 1 오른쪽 방어 측
    var attackStartedAt: Date? = nil
    var attackDuration: Double = 0.9
    // 공격 직전 빛 단계. 양쪽 진영 모두 같은 순서로 재생한다.
    var glowSide: Int? = nil
    // 빛을 보여줄 멤버. nil이면 직접 참가자, 값이 있으면
    // 지력 지원 파티원 앞에 빛이 나온다.
    var glowMemberID: Int? = nil
    var glowStartedAt: Date? = nil
    var glowDuration: Double = 13.0 / 30.0
    var rollingSide: Int? = nil
    var rollingStartedAt: Date? = nil
    // 다음에 확정될 주사위 번호(= 이미 확정된 개수).
    // 원본 영상(video4)처럼 주사위 전부가 한꺼번에 돌기
    // 시작하고, 숫자는 이 번호 순서대로 하나씩 확정된다.
    var rollingDieIndex: Int? = nil
    // 합계 카운트업 표시값. 최종 합계와 따로 둬서 00에서
    // 최종값까지 숫자가 올라가는 연출을 만든다.
    var attackCountUp: Double = 0
    var defenseCountUp: Double = 0
    var rollPressed: Bool = false
    var deathSide: Int? = nil // 진 쪽 죽는 연출
    var deathStartedAt: Date? = nil
    // 보정 숫자(+3 등)가 합계 아래에서 올라오는 단계.
    // 합계는 먼저 주사위 눈 합만 보여주고, 결과 확정 때
    // 보정이 올라와 최종 합계가 된다(원본 참고 영상).
    var bonusStartedAt: Date? = nil
    var bonusSide: Int? = nil
    var bonusValue: Int? = nil
    // 지력 지원 멤버의 속성. 영상 대조 결과 +@ 단계에
    // 속성 아이콘은 뜨지 않아 표시에는 쓰지 않는다.
    var bonusAttribute: ChessmanAttribute? = nil
    // 양쪽 주사위 합 뒤 지력 지원 +@를 이미 보여줬는지.
    // 결과 단계에서 같은 보정을 두 번 보여주지 않는다.
    var bonusShown: Bool = false
    // WIN/LOSE 글자를 띄울 승자 쪽. nil이면 아직 결과 전.
    var resultWinSide: Int? = nil
    var resultText: String? = nil
    var bannerText: String? = nil
    // 속성 보정 ±2 연출(OBS 1194->1196->1195).
    var attributeBonusSide: Int? = nil
    var attributeBonusValue: Int = 0
    var attributeBonusAttribute: ChessmanAttribute = .none
    var attributeBonusStartedAt: Date? = nil
    // 합계 아래에서 올라오는 작은 숫자. 큰 합계는 작은
    // 숫자가 올라와 닿은 뒤에야 바뀐다(양쪽 동일).
    // nil이면 올라오는 숫자가 없다.
    var attackRisingTotal: Int? = nil
    var defenseRisingTotal: Int? = nil
    var attackRisingStartedAt: Date? = nil
    var defenseRisingStartedAt: Date? = nil
    // 흰 섬광 뒤 진 쪽 대좌가 비는 상태.
    var vanishedSide: Int? = nil
    // 전투 화면 진입 시각. 첫 프레임은 배경이 밝고
    // ROLL 주사위가 없다(video4).
    var enteredAt: Date = Date()

    init(context: BattleContext) {
        attacker = context.attacker
        attackerUnitID = context.attackerUnitID
        defenderPlayer = context.defenderPlayer
        defenderUnitID = context.defenderUnitID
        keeperID = context.keeperID
        keeperName = context.keeperName
        // 자리표시용 유효 개수(아마게돈 반감 반영).
        keeperDefenseDice = context.effectiveKeeperDefenseDice
            ?? context.keeperDefenseDice
        keeperObjectID = context.keeperObjectID
        if context.stage == .defenderRoll {
            // 왼쪽(덮친 쪽) 공개가 끝난 상태로 들어온 경우다.
            // 오른쪽 합계는 아직 00이고 주사위는 자리표시다.
            attackDice = context.attackRolls
            attackTotal = context.attackTotal
            attackCountUp = Double(max(
                0, context.attackTotal
                    - (context.attackSupportTotal ?? 0)))
        } else if context.stage == .response {
            attackDice = context.attackRolls
            defenseDice = context.defenseRolls
            attackTotal = context.attackTotal
            defenseTotal = context.defenseTotal
            // 합계 표시는 주사위 눈 합부터. 보정은 결과
            // 확정 때 +숫자가 올라오며 더해진다.
            attackCountUp = Double(context.attackRolls.reduce(0, +))
            defenseCountUp = Double(
                context.defenseRolls.reduce(0, +))
        }
    }

    // 연출 이벤트에 실린 상대 신원으로 만든다. 한 행동
    // 안에서 전투가 연달아 이어지면 최종 엔진 단계는
    // 마지막 전투라, 앞 전투 화면을 최종 단계로 만들면
    // 상대가 겹쳐 같은 몬스터와 반복 전투해 보인다.
    init?(presentation: PresentationEvent) {
        guard presentation.battleKeeperName != nil
                || presentation.battleDefenderPlayer != nil
        else { return nil }
        attacker = presentation.player
        attackerUnitID = presentation.unitID ?? 0
        defenderPlayer = presentation.battleDefenderPlayer
        defenderUnitID = presentation.battleDefenderUnitID
        keeperID = presentation.battleKeeperID
        keeperName = presentation.battleKeeperName
        keeperDefenseDice =
            presentation.battleKeeperDefenseDice ?? 0
        keeperObjectID = presentation.battleKeeperObjectID
    }

    func matches(_ presentation: PresentationEvent) -> Bool {
        guard presentation.battleKeeperName != nil
                || presentation.battleDefenderPlayer != nil
        else { return true }
        return attacker == presentation.player
            && attackerUnitID == (presentation.unitID ?? attackerUnitID)
            && defenderPlayer == presentation.battleDefenderPlayer
            && defenderUnitID == presentation.battleDefenderUnitID
            && keeperID == presentation.battleKeeperID
            && keeperName == presentation.battleKeeperName
    }
}

// MARK: - 보드 화면
//
// 원작 800x600 구성을 4:3 무대로 고정한다. 무대 안은 설계
// 크기(800x600) 그대로 배치하고 통째로 축소해 화면 가운데
// 두며, 남는 좌우/위아래 공간은 검은 화면으로 둔다.
// 화면을 억지로 늘리지 않는다.

struct BoardView: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let info: MapInfo
    var resumeSlot: Int? = nil
    // 방 대전이면 세션과 시작 설정이 들어온다. 오프라인이면 nil이다.
    @ObservedObject var room: RoomSession
    var roomSetup: RoomGameSetup? = nil
    // EXIT로 나갈 때 부모 내비게이션 상태를 직접 비우는
    // 콜백. 없으면 dismiss()로 나간다.
    var onExit: (() -> Void)? = nil

    init(info: MapInfo, resumeSlot: Int? = nil,
         room: RoomSession? = nil, roomSetup: RoomGameSetup? = nil,
         onExit: (() -> Void)? = nil) {
        self.info = info
        self.resumeSlot = resumeSlot
        self.roomSetup = roomSetup
        self.onExit = onExit
        _room = ObservedObject(wrappedValue: room ?? .inert)
    }

    // EXIT 한 번으로 확실히 나간다. 부모 상태가 있으면
    // 그걸 비워 pop하고, 없으면 dismiss()를 쓴다.
    private func exitBoard() {
        GameLogStore.record(
            "EXIT 나가기 실행: 맵 id=\(info.id) "
                + "모드=\(isRoomGame ? "방 대전" : "오프라인")")
        if let onExit {
            onExit()
        } else {
            dismiss()
        }
    }

    // EXIT 탭 한 번으로 나간다. 버튼과 보조 탭
    // 제스처가 같은 터치에서 둘 다 발화해도 한 번만
    // 실행하고, 방 대전 확인창을 취소하면 다시 누를
    // 수 있게 풀어준다.
    private func requestExit() {
        guard !exitTapHandled else { return }
        exitTapHandled = true
        GameLogStore.record(
            "EXIT 탭: 맵 id=\(info.id) "
                + "모드=\(isRoomGame ? "방 대전" : "오프라인")")
        if isRoomGame {
            showingExitConfirm = true
        } else {
            exitBoard()
        }
    }

    // 이 기기가 지금 조작하는 플레이어. 방에서는 호스트 0 /
    // 게스트 슬롯이고, 오프라인 한 기기 다인전에서는 지금
    // 결정 차례인 사람이다. 컴퓨터 차례에는 마지막으로
    // 조작한 사람의 손패를 그대로 보여준다(컴퓨터
    // 손패를 보여주지 않는다). 연출 중에는 행동 전
    // 스냅샷 기준으로 잡아 다음 사람 손패가 연출 도중에
    // 먼저 뜨지 않게 한다.
    private var localPlayerID: Int {
        if roomSetup != nil { return room.localPlayerIndex }
        let shown = presentationEngine ?? engine
        if let shown, let current = shown.currentPlayer,
           shown.players.indices.contains(current),
           shown.players[current].kind == .human {
            return current
        }
        if let shown,
           shown.players.indices.contains(lastHumanPlayerID),
           shown.players[lastHumanPlayerID].kind == .human {
            return lastHumanPlayerID
        }
        return shown?.players.first(where: {
            $0.kind == .human
        })?.id ?? 0
    }

    // 우측 하단 ABILITY 칸 표시 주체. 조작 권한(localPlayerID)과
    // 분리한다. 한 기기에서 사람끼리 전투하면 공격 측이 ROLL을
    // 누른 뒤 방어 측 차례가 돼도, 방어 측이 실제로 ROLL을
    // 누르기 전까지는 공격 측 체스맨을 그대로 보여준다
    // (2026-12-21 사용자 지시, 실기기 사진). 방어 측이 누르는
    // 순간 방어 측으로 바뀌고, 대응 카드 단계와 동점 재대결도
    // 마지막으로 ROLL을 누른 사람 기준으로 유지한다. 손패·카드
    // 선택·ROLL 권한은 기존대로 지금 결정 차례인 사람 기준이다.
    private var abilityPanelPlayerID: Int {
        guard !isRoomGame, let shown = presentationEngine else {
            return localPlayerID
        }
        if let id = battleAbilityPlayerID,
           shown.players.indices.contains(id),
           shown.players[id].kind == .human,
           battleScreen != nil || isAwaitingBattle(shown) {
            return id
        }
        // 이어하기처럼 전투 중간 상태로 들어와 마지막으로 누른
        // 사람을 모르면 단계에서 역산한다. 굴리기 전이면 공격
        // 측, 굴린 뒤 대응 결정이면 직전에 누른 반대쪽이다.
        if case .awaitingBattle(let player, let context) = shown.phase,
           let id = initialBattleAbilityPlayerID(
               engine: shown, attacker: context.attacker,
               defender: context.defenderPlayer,
               stage: context.stage, decisionPlayer: player) {
            return id
        }
        return localPlayerID
    }

    private func initialBattleAbilityPlayerID(
        engine: GameEngine, attacker: Int, defender: Int?,
        stage: BattleContext.Stage, decisionPlayer: Int
    ) -> Int? {
        guard !isRoomGame, let defender,
              engine.players.indices.contains(attacker),
              engine.players.indices.contains(defender),
              engine.players[attacker].kind == .human,
              engine.players[defender].kind == .human
        else { return nil }
        switch stage {
        case .preRoll:
            return attacker
        case .defenderRoll:
            // 왼쪽 공개 뒤 오른쪽 ROLL 전이라 마지막으로
            // 굴린 공격 측을 그대로 보여준다.
            return attacker
        case .response:
            return decisionPlayer == attacker ? defender : attacker
        }
    }

    // 오프라인에서 사람 승자가 있으면 패배 BGM/YOU LOSE를
    // 띄우지 않는다. 방에서는 내 팀 기준 그대로다.
    private func localSideWon(_ engine: GameEngine) -> Bool {
        if engine.teamWinners.contains(localPlayerID) {
            return true
        }
        guard !isRoomGame, let winner = engine.winner,
              engine.players.indices.contains(winner)
        else { return false }
        return engine.players[winner].kind == .human
    }
    private var isRoomGame: Bool { roomSetup != nil }
    // 239-1: 자동 잠금 해제는 실제 게임 보드에서만 켠다.
    // 셋업 미리보기(엔진 없음)·파티 선택·결과(승자 확정)·
    // 불러오기 오류 화면에서는 끈다.
    private var shouldDisableIdleTimer: Bool {
        engine != nil && loadError == nil
            && engine?.winner == nil
            && !showingPartySelection
            // 249-4: 카드·어빌리티·설정 시트를 열어 둔
            // 동안은 보드 연출이 멈춰 있어 자동 잠금을
            // 풀어 두지 않는다.
            && !showingCards && !showingAbilities
            && !showingSettings
            // 251-1: 방 나가기 확인 알림을 열어 둔
            // 동안도 시트와 같이 자동 잠금을 푼다.
            && !showingExitConfirm
    }
    private func updateIdleTimerDisabled() {
        UIApplication.shared.isIdleTimerDisabled =
            shouldDisableIdleTimer
    }
    // 방에서 지금 결정할 수 있는 상태인지 (연결 + 호스트 응답 대기 아님)
    private var canDecide: Bool {
        entryInputUnlocked
            && (!isRoomGame
                || (room.isConnected && !pendingGuestAction))
    }
    private var presentationEngine: GameEngine? {
        isAnimating ? (presentationSnapshot ?? engine) : engine
    }

    @State private var mapData: MapData?
    @State private var graph: RouteGraph?
    @State private var engine: GameEngine?
    @State private var loadError: String?
    @State private var showingPartySelection = false
    @State private var showingCards = false
    @State private var showingAbilities = false
    @State private var selectedUnit = 0
    @AppStorage("avatarIndex") private var localAvatarIndex = 0
    // 한 기기 다인전에서 사람마다 고른 아바타(쉼표 구분).
    @AppStorage("humanAvatarIndices")
    private var humanAvatarIndicesRaw = ""
    @AppStorage(Upscale2xSetting.key)
    private var upscale2xEnabled = true
    @AppStorage(BoardBackgroundSetting.key)
    private var boardBackground = BoardBackgroundSetting.auto
    @State private var lastRoster: [Chessman] = []
    @State private var lastHumanRosters: [[Chessman]] = []
    @State private var lastBudget = PartyRules.defaultBudget
    @State private var lastPlayerCount = 2
    @State private var lastHumanCount = 1
    @State private var lastHumanPlayerID = 0
    @State private var saveSlot = 1
    // 컴퓨터 연출 속도 배율(작을수록 빠름). 다인전에서 답답하지 않게.
    @State private var playbackSpeed: Double = 1
    @State private var hasAdjustedView = false
    @State private var offset: CGSize = .zero
    @State private var dragStart: CGSize = .zero
    @State private var scale: CGFloat = 1
    @State private var scaleStart: CGFloat = 1
    // 연출 재생
    @State private var displayPositions: [PawnKey: NodeRef] = [:]
    // 말 방향: 0 뒤, 1 옆(왼쪽), 2 앞, 3 옆(오른쪽 거울상),
    // 4 뒤(오른쪽 거울상), 5 앞(왼쪽 거울상). 이동 구간에서만
    // 이 방향 모습을 보이고, 평소에는 정면(2)을 바라본다
    // (2026-12-21 사용자 지시).
    @State private var pawnFacings: [PawnKey: Int] = [:]
    // 제로(CHR 514) 정지 기본 자세용 마지막 가로 방향.
    // true면 왼쪽, 없거나 false면 오른쪽(게임 시작 기본)이다.
    // 세로 이동에서는 바꾸지 않아 마지막 가로 방향을 유지한다
    // (2026-12-28 사용자 지시).
    @State private var pawnLastHorizontalIsLeft: [PawnKey: Bool] = [:]
    // 237-3: 합류로 이미 방향을 이전한 후보 말 키.
    // 연달은 합류에서 같은 후보를 다시 이전하지 않는다.
    @State private var transferredJoinCandidateKeys: Set<PawnKey> = []
    // MVE 노드 방향값(표시 전용, 경로별).
    @State private var nodeDirections: [[Int]] = []
    @State private var activeSegment: MoveSegment?
    // 연속 이동 구간을 빈틈없이 잇기 위한 다음 구간 시작 시각.
    @State private var nextMoveStart: Date?
    @State private var highlight: HighlightState?
    @State private var diceOverlay: DiceOverlayState?
    @State private var bannerText: String?
    @State private var battleScreen: BattleScreenState?
    // 사람끼리 전투에서 마지막으로 ROLL을 누른 사람.
    // 우측 하단 ABILITY 칸 표시 전용이다.
    @State private var battleAbilityPlayerID: Int?
    @State private var selectedBattleCardID: Int?
    @State private var selectedBattleCardIndex: Int?
    @State private var inspectedPlayerID: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // 242-3: 저전력 모드·발열(serious/critical)에서는
    // 보드·전투 갱신 간격을 늘려 배터리 소모를 줄인다.
    // 상태 변경 알림으로 갱신하고 복귀 때도 다시 본다.
    @State private var powerConstrained =
        BoardView.currentPowerConstrained()

    private static func currentPowerConstrained() -> Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled
            || info.thermalState == .serious
            || info.thermalState == .critical
    }

    // 동작 줄이기가 우선하고, 그다음 저전력·발열이면
    // 30fps를 15fps로 낮춘다(보드 캔버스·결과 오버레이).
    private var boardFrameInterval: Double {
        reduceMotion ? 1.0
            : (powerConstrained ? 1.0 / 15.0 : 1.0 / 30.0)
    }

    // 동작 줄이기 기존 처리가 없던 보드 연출은
    // 저전력·발열 때만 30fps를 15fps로 낮춘다.
    private var boardAnimationInterval: Double {
        powerConstrained ? 1.0 / 15.0 : 1.0 / 30.0
    }

    // 249-2: ROLL·턴 배너 전용 간격. 동작 줄이기라도
    // 배너 페이드가 한 프레임으로 뭉개지지 않게
    // 1초까지는 늘리지 않고 15fps로 낮춘다.
    private var rollBannerFrameInterval: Double {
        (reduceMotion || powerConstrained)
            ? 1.0 / 15.0 : 1.0 / 30.0
    }

    // 전투·이동 주사위 60fps를 저전력·발열 때
    // 30fps로 낮춘다. 틱은 날짜 기준이라 연출
    // 속도는 그대로다.
    private var fastFrameInterval: Double {
        powerConstrained ? 1.0 / 30.0 : 1.0 / 60.0
    }
    // 244-1: 미니맵을 색상만으로 구분하지 않게 한다.
    @Environment(\.accessibilityDifferentiateWithoutColor)
    private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast)
    private var colorSchemeContrast
    // 전투가 끝나는 행동에서 캡처한 최종 합계/결과 문구.
    // 결과 표시 단계에서 화면에 반영한다.
    @State private var pendingBattleTotals: (Int, Int)?
    @State private var pendingBattleResult: String?
    @State private var turnBannerPlayer: Int?
    @State private var turnBannerUnitID: Int?
    @State private var turnBannerStartedAt = Date()
    @State private var winOverlayStartedAt: Date?
    @State private var winOverlayWinner: Int?
    @State private var announcedTurnKey = ""
    // 연출 선반영 방지: 행동 적용 전 엔진 스냅샷을 연출 동안
    // 손패/게이지/키퍼/차례 표시에 쓴다.
    @State private var presentationSnapshot: GameEngine?
    // 전투 결과 연출이 끝난 키퍼. 스냅샷은 행동 전 상태라
    // 격파 뒤 타일 효과로 이동할 때 죽은 배치 몬스터가
    // 다시 보이지 않게 이 ID만 보드 표시에서 뺀다.
    @State private var defeatedKeeperIDsDuringPlayback: Set<Int> = []
    @State private var showingChessmanInfo = false
    // 보드 진입 연출 시작 시각. 하단 패널/ROLL은 먼저
    // 완성돼 있고 손패/배너는 약 2초, 체스맨은 약
    // 3초에 나타난다(video4).
    @State private var boardEntryStartedAt: Date?
    // 진입 배너 구간(약 2.9초) 입력 차단 해제 여부.
    @State private var entryInputUnlocked = true
    // TOTAL TIME 기준 게임 시작 시각.
    @State private var gameStartedAt: Date?
    // 238-3: 비활성화된 시각. 복귀 때 이 구간만큼
    // 시작 시각을 밀어 백그라운드 시간을 플레이
    // 시간에서 뺀다.
    @State private var inactiveSince: Date?
    // 238-2: 이 게임(슬롯)에 확정된 아바타 배정.
    // 이어하기에서는 스냅샷 값, 새 게임에서는 시작
    // 시점 배정을 들고 있어 전역 설정이 바뀌어도
    // 저장 당시 얼굴이 유지된다. nil이면 전역 설정
    // 폴백(구버전 저장)이다.
    @State private var snapshotAvatarIndices: [Int]?
    @State private var snapshotAvatarBaseIndex: Int?
    @State private var saveError: String?
    @State private var showingSettings = false
    @State private var isAnimating = false
    @State private var skipRequested = false
    @State private var visibleEventLimit: Int?
    @State private var playbackTask: Task<Void, Never>?
    @State private var playbackGeneration = 0
    // 방 대전: 게스트 행동 요청의 호스트 응답 대기, 연출 중 도착한
    // 원격 메시지 대기열.
    @State private var pendingGuestAction = false
    @State private var gameChatText = ""
    @State private var gameChatAllyOnly = false
    @State private var showingExitConfirm = false
    // EXIT 버튼과 보조 탭 제스처가 같은 터치에서 둘 다
    // 발화해도 나가기는 한 번만 실행한다.
    @State private var exitTapHandled = false
    @State private var exitTouchLogged = false
    @State private var pendingRoomMessages: [RoomMessage] = []
    // 카메라. viewSize는 무대 설계 크기 기준 보드 뷰포트다.
    @State private var viewSize: CGSize = .zero
    @State private var layoutWide = true
    @State private var fitScale: CGFloat = 1
    @State private var followSuspended = false
    @State private var overviewMode = false
    // 242-1/242-2: 정지 그림이 된 뒤 TimelineView를 멈춘다.
    @State private var cardHandEntrySettled = false
    @State private var winOverlayTickSettled = false
    // 246-1: 이동·강조 구간 중 사용자가 팬한 양. 구간
    // 보간값에 더해 보여주고 구간 끝 오프셋에도 남긴다.
    @State private var segmentCameraUserDelta: CGSize = .zero
    // 246-2: focusCamera/전체 보기 애니메이션의 시작·목표값.
    // 애니메이션 중 제스처가 시작되면 목표값이 아니라
    // 지금 표시되는 보간값에서 시작한다.
    @State private var cameraAnimationStartedAt: Date?
    @State private var cameraAnimationFromOffset: CGSize = .zero
    @State private var cameraAnimationToOffset: CGSize = .zero
    @State private var cameraAnimationFromScale: CGFloat = 1
    @State private var cameraAnimationToScale: CGFloat = 1
    // 246-3: 제스처 취소 시 GestureState가 풀리는 것으로
    // 잔류 상태를 정리한다.
    @State private var cameraDragInProgress = false
    @State private var cameraPinchInProgress = false
    @State private var minimapDragInProgress = false
    @GestureState private var cameraDragGestureActive = false
    @GestureState private var cameraPinchGestureActive = false
    @GestureState private var minimapGestureActive = false
    @State private var lastCameraTurnKey = ""
    // 원작 사진 배율: 타일 145px가 무대에서 약 180px로 보인다.
    private let defaultCameraScale: CGFloat = 1.25

    // 무대 설계 크기. 세로는 원작 600, 폭은 화면 비율에 따라
    // 800 이상으로 넓어진다(아이폰 가로 약 1300, 아이패드
    // mini 가로 약 914). FourLeafStage가 알려준다.
    @State private var stageWidthValue: CGFloat =
        StageMetrics.designWidth
    private var stageWidth: CGFloat {
        max(StageMetrics.designWidth, stageWidthValue)
    }
    private let stageHeight: CGFloat = StageMetrics.designHeight

    // 원작 800x600 비율: 상단 바 30 + 보드 418 + 하단 152.
    // 하단은 minimap.bmp 172 + chatwnd.bmp 406 + selector.bmp 222.
    // 스마트폰(가로 약 19.5:9, 설계 폭 약 1300)은 화면
    // 높이가 작아 설계 단위 그대로면 UI가 물리적으로
    // 작게 보인다(2026-12-24 사용자 지적). 설계 폭이
    // 1100 이상인 와이드 스마트폰에서만 UI를 1.25배로
    // 키운다. 아이패드 mini(설계 폭 약 914)와 4:3
    // 아이패드(800)는 기존 그대로다. 보드 타일 크기와
    // 카메라 배율(defaultCameraScale/scale)은 건드리지
    // 않고, 상단 바·하단 패널이 차지하는 높이만 늘어
    // 보드 뷰포트가 그만큼 줄어든다.
    private var phoneUIScale: CGFloat {
        stageWidth >= 1100 ? 1.25 : 1
    }
    // 하단 패널만 세로 배율을 따로 둔다. 가로·글자
    // 크기는 1.25배를 유지하되 높이는 1.1배(152->167.2)
    // 로 낮춰 보드 높이를 372.5에서 395.3으로 넓힌다.
    // 1.25배 높이(190)에서는 전투 ROLL 아래가 하단
    // 창에 잘리고 2줄 주사위가 창에 닿을 듯 붙었다
    // (2026-12-25 실기기 사진). 내용을 잘라내지 않고
    // 세로로만 살짝 눌러 미니맵·채팅·어빌리티 칸이
    // 모두 그대로 보이게 한다. 태블릿은 1배 그대로다.
    private var phonePanelScale: CGFloat {
        phoneUIScale > 1 ? 1.1 : 1
    }
    private var stageTopBarHeight: CGFloat {
        30 * phoneUIScale
    }
    private var stagePanelHeight: CGFloat {
        152 * phonePanelScale
    }

    private var stageBoardSize: CGSize {
        CGSize(width: stageWidth,
               height: stageHeight - stageTopBarHeight
                   - stagePanelHeight)
    }

    var body: some View {
        FourLeafStage(designScaled: true,
                      onDesignWidth: { width in
            if abs(width - stageWidthValue) > 0.5 {
                stageWidthValue = width
                viewSize = CGSize(
                    width: max(StageMetrics.designWidth, width),
                    height: stageBoardSize.height)
                if let mapData {
                    let bounds = boardBounds(mapData)
                    if bounds.width > 0, bounds.height > 0 {
                        fitScale = min(
                            max(200, viewSize.width - 208)
                                / bounds.width,
                            max(120, viewSize.height - 8)
                                / bounds.height)
                        if overviewMode {
                            scale = fitScale
                            scaleStart = fitScale
                        }
                    }
                }
            }
        }) {
            stageContent
        }
        .onAppear {
            updateIdleTimerDisabled()
            GameLogStore.record(
                "보드 진입: 맵 id=\(info.id) "
                    + "category=\(info.category) name=\(info.name) "
                    + "모드=\(isRoomGame ? "방 대전" : "오프라인") "
                    + "localPlayer=\(localPlayerID) "
                    + "resumeSlot=\(String(describing: resumeSlot))")
            layoutWide = true
            viewSize = stageBoardSize
            if mapData == nil {
                load(size: stageBoardSize, wide: true)
            }
            // 보드 화면에 들어오기 전에 도착한 원격 행동 처리.
            drainRoomMessages()
            // 이어하기로 전투 중 상태에 바로 들어온 경우만
            // 전투 BGM(04번), 아니면 보드 BGM이다. 단
            // 오프라인 셋업(맵 선택 뒤 체스맨 고르는 단계,
            // 엔진 없음)에서는 원본 00번을 틀고,
            // 게임 시작(startGame) 시점에 보드곡 네 곡
            // (08·01·02·03) 중 랜덤으로 하나를 골라
            // 골인해 끝날 때까지 유지한다
            // (2026-12-27 사용자 배정).
            // 이어하기·방 대전은 바로 보드곡이다.
            if effectiveBattleScreen != nil {
                store.audio.playBattleBGM()
            } else if let engine, engine.winner != nil {
                // 결과 상태로 다시 들어온 경우도 원본 결과곡.
                if localSideWon(engine) {
                    store.audio.playWinBGM()
                } else {
                    store.audio.playLoseBGM()
                }
            } else if engine == nil, resumeSlot == nil,
                      !isRoomGame {
                store.audio.playSetupBGM()
            } else {
                store.audio.playBoardBGM()
            }
        }
        // 242-3: 저전력·발열 상태 변경을 받아 갱신
        // 간격을 다시 맞춘다. 저전력 알림은
        // ProcessInfo 멤버가 아니라
        // Notification.Name.NSProcessInfoPowerStateDidChange
        // 로만 노출된다(빌드 #295). 발열 알림은
        // ProcessInfo.thermalStateDidChangeNotification이
        // 맞다. 두 알림 다 메인 큐로 받아 상태를 바꾼다.
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name
                .NSProcessInfoPowerStateDidChange)
            .receive(on: DispatchQueue.main)) { _ in
            powerConstrained = Self.currentPowerConstrained()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: ProcessInfo
                .thermalStateDidChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in
            powerConstrained = Self.currentPowerConstrained()
        }
        // BATTLE 화면이 열리면 전투 BGM(04번), 닫히면 원래
        // 보드 BGM으로 돌아간다. 화면은 도착 시점에만 열리므로
        // 걸어가는 도중에는 바뀌지 않는다.
        .onChange(of: effectiveBattleScreen == nil) { isClosed in
            if isClosed {
                if let engine, engine.winner != nil {
                    if localSideWon(engine) {
                        store.audio.playWinBGM()
                    } else {
                        store.audio.playLoseBGM()
                    }
                } else {
                    store.audio.playBoardBGMAfterBattle()
                }
            } else {
                store.audio.playBattleBGM()
            }
        }
        .onChange(of: scenePhase) { phase in
            // 비활성화 때 꺼진 자동 잠금 방지를 보드 복귀
            // 시 복원한다(49회차). onAppear는 재호출되지
            // 않는다.
            if phase == .active {
                // 242-3: 백그라운드에서 놓친 저전력·발열
                // 변경을 복귀 때 다시 본다.
                powerConstrained =
                    Self.currentPowerConstrained()
                // 238-3: 비활성 구간을 TOTAL TIME에서
                // 제외한다. 시작 시각을 그만큼 뒤로 민다.
                if let since = inactiveSince {
                    inactiveSince = nil
                    if let started = gameStartedAt {
                        gameStartedAt = started
                            .addingTimeInterval(
                                max(0, Date()
                                    .timeIntervalSince(since)))
                    }
                }
                updateIdleTimerDisabled()
            } else {
                // 238-3: 처음 비활성화된 시각만 기록한다
                // (inactive->background 전이에서 덮지 않음).
                if inactiveSince == nil {
                    inactiveSince = Date()
                }
                // 마지막 행동 이후 플레이 시간도 자동저장에
                // 반영한다(65회차). 방 게임은 persistSave가
                // 스스로 건너뛴다.
                persistSave()
            }
        }
        .onDisappear {
            persistSave()
            UIApplication.shared.isIdleTimerDisabled = false
            GameLogStore.record(
                "보드 이탈: 맵 id=\(info.id) name=\(info.name)")
            playbackTask?.cancel()
            // 예약/재생 중 효과음이 메뉴에서 울리지 않게
            // 세대와 큐를 모두 정리한다(43회차).
            playbackGeneration += 1
            store.audio.stopAllEffects()
            store.audio.cancelQueuedCues()
            if isRoomGame { room.leave() }
            if store.archive != nil { store.audio.playMenuBGM() }
        }
        .onChange(of: store.audio.soundEnabled) { enabled in
            // 효과음을 끄면 예약된 소리도 취소한다. 다시
            // 켜도 옛 예약이 발화하지 않는다(43회차).
            if !enabled {
                playbackGeneration += 1
                store.audio.cancelQueuedCues()
            }
        }
        .onChange(of: room.inboundVersion) { _ in
            drainRoomMessages()
        }
        .onChange(of: loadError) { error in
            if let error {
                GameLogStore.record(
                    "보드 오류: 맵 id=\(info.id) \(error)")
            }
            updateIdleTimerDisabled()
        }
        // 239-1: 파티 선택을 열고 닫거나 게임이 시작·종료돼
        // 결과 화면이 되면 자동 잠금 해제를 다시 맞춘다.
        .onChange(of: showingPartySelection) { _ in
            updateIdleTimerDisabled()
        }
        // 249-4: 시트를 열고 닫을 때도 자동 잠금을
        // 다시 맞춘다.
        .onChange(of: showingCards) { _ in
            updateIdleTimerDisabled()
        }
        .onChange(of: showingAbilities) { _ in
            updateIdleTimerDisabled()
        }
        .onChange(of: showingSettings) { _ in
            updateIdleTimerDisabled()
        }
        .onChange(of: showingExitConfirm) { _ in
            updateIdleTimerDisabled()
        }
        .onChange(of: engine == nil) { _ in
            updateIdleTimerDisabled()
        }
        .onChange(of: engine?.winner) { _ in
            updateIdleTimerDisabled()
        }
        .onChange(of: selectedUnit) { _ in
            // 내 차례에 다른 말을 고르면 그 말을 중심으로 본다.
            if !isAnimating, engine?.currentPlayer == localPlayerID {
                focusCurrentPawn(resetScale: false, animated: true)
            }
        }
        .task(id: "\(engine?.nextEventID ?? -1)-\(isAnimating)") {
            await runComputerTurns()
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .alert(
            "방 대전을 나갈까? 재입장 정보가 지워져.",
            isPresented: $showingExitConfirm) {
            Button("나가기", role: .destructive) {
                exitBoard()
            }
            Button("취소", role: .cancel) {
                exitTapHandled = false
            }
        }
        // 파티 선택은 원작 방 화면 전체 구도라 시트로 띄우면
        // 아이패드에서 가운데 작은 창+검은 여백이 된다.
        // 전체 화면으로 띄워 FourLeafStage가 아이폰/아이패드
        // 화면 비율만큼 설계 폭을 넓혀 꽉 채우게 한다.
        .fullScreenCover(isPresented: $showingPartySelection) {
            PartySelectionView(initialRoster: lastRoster,
                               mapName: info.name,
                               initialBudget: lastBudget,
                               initialPlayerCount: lastPlayerCount,
                               initialHumanCount: lastHumanCount,
                               initialSlot: saveSlot) {
                rosters, budget, playerCount, humanCount, slot in
                startGame(rosters: rosters, budget: budget,
                          playerCount: playerCount,
                          humanCount: humanCount, slot: slot)
            }
        }
        .sheet(isPresented: $showingCards) {
            if let engine {
                CardHandView(engine: engine, player: localPlayerID,
                             unit: selectedUnit) { action in
                    apply(action)
                }
                // 244-2: 중간 높이로 띄워 보드를 보며 고른다.
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showingSettings) {
            // 247-2: 보드에서는 현재 맵을 배경 미리보기
            // 기준으로 넘긴다.
            SettingsView(audio: store.audio, currentMap: info,
                         makeLogFile: {
                try GameLogStore.appendSnapshot(
                    info: info, engine: engine,
                    archive: store.archive,
                    localPlayer: localPlayerID,
                    isRoomGame: isRoomGame,
                    saveSlot: saveSlot,
                    loadError: loadError,
                    note: isAnimating
                        ? "연출 재생 중 생성 (엔진은 행동 적용 후 상태)"
                        : nil)
            })
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingAbilities) {
            if let engine {
                let panelPlayer = abilityPanelPlayerID
                AbilityView(
                    engine: engine, player: panelPlayer,
                    unit: panelPlayer == localPlayerID
                        ? selectedUnit
                        : engine.players[panelPlayer]
                            .activeUnitIndex) { action in
                    apply(action)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    // 4:3 무대 안쪽. 보드 영역 + 하단 패널을 설계 크기로 쌓는다.
    @ViewBuilder
    private var stageContent: some View {
        VStack(spacing: 0) {
            stageTopBar
                .frame(width: stageWidth, height: stageTopBarHeight)
                // topbar.bmp 장식이 바 아래로 튀어나와
                // 보드 위에 겹치므로 보드보다 앞에 둔다.
                .zIndex(1)
            boardStack(wide: true, boardSize: stageBoardSize)
                .frame(width: stageWidth, height: stageBoardSize.height)
            gamePanel(wide: true, panelHeight: stagePanelHeight)
                .frame(width: stageWidth, height: stagePanelHeight)
        }
        .background(Color.black)
        // EXIT 터치 전용 오버레이. 상단 바 안 버튼은
        // hitArea를 키워도 조상 프레임(높이 30*배율)
        // 밖으로 나간 부분이 닿지 않아 실기기에서
        // 5번 눌러야 나갔다(2026-12-27 로그: EXIT 탭
        // 1번만 기록). 실제 레이아웃 크기를 가진
        // 투명 버튼을 무대 위에 얹는다. 오버레이를
        // 얹은 뒤에도 같은 보고가 다시 와서(2026-12-27
        // 로그 4leaf-log-2f860787.txt: EXIT 탭·나가기
        // 실행·보드 이탈 각 1번, 앞선 탭은 기록 없음)
        // 영역을 오른쪽 기둥 안쪽 EXIT 그림 중심
        // (무대 오른쪽에서 (96+45)*배율)과 아래
        // (y 0~72)로 넓히고,
        // 버튼 눌림이 취소돼도 손을 뗄 때 받는 보조
        // 탭 제스처를 함께 둔다. 터치 시작도 로그에
        // 남겨 다음에는 빗나간 건지 취소된 건지 가른다.
        .overlay(alignment: .topLeading) {
            Button {
                requestExit()
            } label: {
                Color.clear
                    .frame(width: 124 * phoneUIScale,
                           height: 72 * phoneUIScale)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel("나가기")
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !exitTouchLogged {
                            exitTouchLogged = true
                            GameLogStore.record(
                                "EXIT 터치 시작: 맵 id=\(info.id) "
                                    + "모드=\(isRoomGame ? "방 대전" : "오프라인")")
                        }
                    }
                    .onEnded { value in
                        exitTouchLogged = false
                        // 손가락이 조금 움직여도 탭으로
                        // 본다. 크게 끌면 보드 팬으로 보고
                        // 나가지 않는다.
                        if abs(value.translation.width) < 40
                            && abs(value.translation.height) < 40 {
                            requestExit()
                        }
                    })
            .position(
                x: stageWidth
                    - (96 + 45) * phoneUIScale,
                y: 36 * phoneUIScale)
        }
    }

    // 상단 보라색 바와 EXIT. 합성본(800x72, 기둥 96 +
    // 가운데 608 + 기둥 96)을 조각으로 잘라 쓴다
    // (2027-01-02 사용자 확정). 한 장으로 늘리면 화면
    // 폭이 달라질 때 기둥·방패·아이콘이 같이 늘어나므로,
    // 양쪽 기둥·모서리·가운데 방패는 원본 폭 그대로
    // 고정하고 아이콘 없는 가운데 구간만 늘인다.
    // 합성본에 박힌 편지·얼굴·EXIT는 조각에서 제외해
    // 버튼 그림(menu.spr 2배본)과 겹치지 않게 하고,
    // 가운데 속성 판(OBS 1198 2배본)도 따로 얹는다.
    // 토글 켜짐이면 2배 합성본, 꺼짐이면 원본 합성본이다.
    // 합성본이 없는 구 pak에서는 아래 기존 조각 방식으로
    // 폴백한다.
    @ViewBuilder
    private var stageTopBar: some View {
        ZStack {
            if store.uiImage(
                entry: "IMG/topbar_composite.png") != nil {
                HStack(spacing: 0) {
                    DiceResourceImage(
                        entry: "IMG/topbar_composite.png",
                        crop: CGRect(x: 0, y: 0,
                                     width: 96, height: 30))
                        .frame(width: 96 * phoneUIScale,
                               height: 30 * phoneUIScale)
                    DiceResourceImage(
                        entry: "IMG/topbar_composite.png",
                        crop: CGRect(x: 220, y: 0,
                                     width: 140, height: 30))
                        .frame(
                            width: max(
                                0, stageWidth
                                    - 192 * phoneUIScale),
                            height: 30 * phoneUIScale)
                    DiceResourceImage(
                        entry: "IMG/topbar_composite.png",
                        crop: CGRect(x: 704, y: 0,
                                     width: 96, height: 30))
                        .frame(width: 96 * phoneUIScale,
                               height: 30 * phoneUIScale)
                }
                .frame(width: stageWidth,
                       height: stageTopBarHeight)
                .clipped()
                Group {
                    // 줄 구간만 늘리고 모서리·방패는 고정한다.
                    DiceResourceImage(
                        entry: "IMG/topbar_composite.png",
                        crop: CGRect(x: 220, y: 30,
                                     width: 143, height: 42))
                        .frame(
                            width: max(
                                0, stageWidth / 2
                                    - 174 * phoneUIScale),
                            height: 42 * phoneUIScale)
                        .frame(width: stageWidth,
                               height: 30 * phoneUIScale,
                               alignment: .leading)
                        .offset(x: 137 * phoneUIScale)
                    DiceResourceImage(
                        entry: "IMG/topbar_composite.png",
                        crop: CGRect(x: 437, y: 30,
                                     width: 143, height: 42))
                        .frame(
                            width: max(
                                0, stageWidth / 2
                                    - 174 * phoneUIScale),
                            height: 42 * phoneUIScale)
                        .frame(width: stageWidth,
                               height: 30 * phoneUIScale,
                               alignment: .trailing)
                        .offset(x: -137 * phoneUIScale)
                    DiceResourceImage(
                        entry: "IMG/topbar_composite.png",
                        crop: CGRect(x: 96, y: 30,
                                     width: 41, height: 42))
                        .frame(width: 41 * phoneUIScale,
                               height: 42 * phoneUIScale)
                        .frame(width: stageWidth,
                               height: 30 * phoneUIScale,
                               alignment: .leading)
                        .offset(x: 96 * phoneUIScale)
                    DiceResourceImage(
                        entry: "IMG/topbar_composite.png",
                        crop: CGRect(x: 663, y: 30,
                                     width: 41, height: 42))
                        .frame(width: 41 * phoneUIScale,
                               height: 42 * phoneUIScale)
                        .frame(width: stageWidth,
                               height: 30 * phoneUIScale,
                               alignment: .trailing)
                        .offset(x: -96 * phoneUIScale)
                    DiceResourceImage(
                        entry: "IMG/topbar_composite.png",
                        crop: CGRect(x: 363, y: 30,
                                     width: 74, height: 42))
                        .frame(width: 74 * phoneUIScale,
                               height: 42 * phoneUIScale)
                        .frame(width: stageWidth,
                               height: 30 * phoneUIScale,
                               alignment: .center)
                }
                .offset(y: 36 * phoneUIScale)
                .allowsHitTesting(false)
            } else {
            HStack(spacing: 0) {
                // columnTop.bmp는 96x64라 30 높이에 눌러
                // 넣지 않고 위쪽 30만 잘라 보여준다.
                DiceResourceImage(entry: "IMG/columnTop.bmp")
                    .frame(width: 96 * phoneUIScale,
                           height: 64 * phoneUIScale)
                    .frame(width: 96 * phoneUIScale,
                           height: 30 * phoneUIScale,
                           alignment: .top)
                    .clipped()
                // menu.bmp 한 장을 가운데 두면 그림에 박힌
                // 편지·얼굴·EXIT가 버튼 그림과 겹쳐 얼굴이
                // 두 개로 보이고 EXIT가 가운데로 몰린다
                // (2027-01-01 사용자 샘플). 아이콘이 없는
                // 가운데 조각(x 124~484)만 양쪽 기둥 사이
                // 폭으로 늘려 배경으로 쓰고, 편지·얼굴·EXIT는
                // menu.spr 버튼 그림으로 따로 얹는다.
                // 조각 중심 x 304가 원본 중심이자 topbar
                // 방패 중심과 같아야 menu 아래 밝은 줄의
                // 어두운 간격이 방패와 맞아 양쪽 줄 길이가
                // 대칭이 된다(x 120이면 간격이 오른쪽으로
                // 밀려 오른쪽 줄이 짧아 보인다).
                DiceResourceImage(
                    entry: "IMG/menu.bmp",
                    crop: CGRect(x: 124, y: 0,
                                 width: 360, height: 30))
                    .frame(
                        width: max(
                            0, stageWidth
                                - 192 * phoneUIScale),
                        height: 30 * phoneUIScale)
                    .clipped()
                DiceResourceImage(entry: "IMG/columnTop.bmp")
                    .frame(width: 96 * phoneUIScale,
                           height: 64 * phoneUIScale)
                    .frame(width: 96 * phoneUIScale,
                           height: 30 * phoneUIScale,
                           alignment: .top)
                    .clipped()
            }
            .frame(width: stageWidth,
                   height: stageTopBarHeight)
            .clipped()
            // menu 아래 밝은 줄(y 28~29)은 원본에서
            // 왼쪽 x 91~268·오른쪽 x 339~538로 방패
            // 양쪽 끝(x 267·340)에 닿는다. 배경 조각을
            // 기둥 사이 폭으로 늘리고 방패만 원본 폭으로
            // 두면 줄 끝과 방패 사이에 간격이 생긴다
            // (2027-01-02 사용자 사진). 원본 줄 조각
            // 왼쪽 x 124~268·오른쪽 x 339~483을 각각
            // 기둥 안쪽 끝부터 방패 대각선 가장자리
            // (가운데에서 29*배율)까지 늘려 양쪽 다
            // 닿게 잇는다. 방패 조각(x 267~340) 끝까지만
            // 이으면 대각선이 x 274·333까지 안으로
            // 들어가 있어 줄 끝이 살짝 떨어져 보인다
            // (2027-01-02 사용자 사진).
            Group {
                DiceResourceImage(
                    entry: "IMG/menu.bmp",
                    crop: CGRect(x: 124, y: 28,
                                 width: 145, height: 2))
                    .frame(
                        width: max(
                            0, (stageWidth
                                - 192 * phoneUIScale) / 2
                                - 29 * phoneUIScale),
                        height: 2 * phoneUIScale)
                    .frame(
                        width: max(
                            0, stageWidth
                                - 192 * phoneUIScale),
                        height: 30 * phoneUIScale,
                        alignment: .bottomLeading)
                DiceResourceImage(
                    entry: "IMG/menu.bmp",
                    crop: CGRect(x: 339, y: 28,
                                 width: 145, height: 2))
                    .frame(
                        width: max(
                            0, (stageWidth
                                - 192 * phoneUIScale) / 2
                                - 29 * phoneUIScale),
                        height: 2 * phoneUIScale)
                    .frame(
                        width: max(
                            0, stageWidth
                                - 192 * phoneUIScale),
                        height: 30 * phoneUIScale,
                        alignment: .bottomTrailing)
            }
            .allowsHitTesting(false)
            // topbar.bmp(608x42, 빨간 크로마 오버레이)는
            // 한 장으로 늘리면 넓은 화면에서 양쪽 모서리
            // 장식과 가운데 방패가 가로로만 늘어나 줄이
            // 끊기고 튀어나온 부분이 어긋난다
            // (2027-01-01 사용자 확대 사진). 원본 조각으로
            // 나눠 튀어나온 부분을 양옆·가운데로 옮긴다:
            // 줄만 있는 조각(x 41~266, 맨 위 두 줄)을
            // 기둥 사이 폭으로 늘려 줄을 잇고, 왼쪽
            // 모서리(x 0~40)·오른쪽 모서리(x 567~607)·
            // 가운데 방패(x 267~340)는 원본 폭 그대로
            // 양쪽 끝과 가운데에 붙인다. 모서리 끝은
            // 아바타 기둥 안쪽 끝에 닿되 아바타 영역을
            // 덮지 않는다. 바 높이(30)만큼 아래로 내려
            // 맨 위 두 줄이 바 아래변의 밝은 선이 되고
            // 방패·모서리가 바 아래로 튀어나온다.
            // 레이아웃 높이는 바 높이(30*배율)로 묶고
            // 그림만 아래로 넘치게 한다(clipped 없음).
            Group {
                DiceResourceImage(
                    entry: "IMG/topbar.bmp",
                    crop: CGRect(x: 41, y: 0,
                                 width: 225, height: 42),
                    redChromaKey: true)
                    .frame(
                        width: max(
                            0, stageWidth
                                - 192 * phoneUIScale),
                        height: 42 * phoneUIScale)
                    .frame(
                        width: max(
                            0, stageWidth
                                - 192 * phoneUIScale),
                        height: 30 * phoneUIScale)
                DiceResourceImage(
                    entry: "IMG/topbar.bmp",
                    crop: CGRect(x: 0, y: 0,
                                 width: 41, height: 42),
                    redChromaKey: true)
                    .frame(width: 41 * phoneUIScale,
                           height: 42 * phoneUIScale)
                    .frame(
                        width: max(
                            0, stageWidth
                                - 192 * phoneUIScale),
                        height: 30 * phoneUIScale,
                        alignment: .leading)
                DiceResourceImage(
                    entry: "IMG/topbar.bmp",
                    crop: CGRect(x: 567, y: 0,
                                 width: 41, height: 42),
                    redChromaKey: true)
                    .frame(width: 41 * phoneUIScale,
                           height: 42 * phoneUIScale)
                    .frame(
                        width: max(
                            0, stageWidth
                                - 192 * phoneUIScale),
                        height: 30 * phoneUIScale,
                        alignment: .trailing)
                DiceResourceImage(
                    entry: "IMG/topbar.bmp",
                    crop: CGRect(x: 267, y: 0,
                                 width: 74, height: 42),
                    redChromaKey: true)
                    .frame(width: 74 * phoneUIScale,
                           height: 42 * phoneUIScale)
                    .frame(
                        width: max(
                            0, stageWidth
                                - 192 * phoneUIScale),
                        height: 30 * phoneUIScale,
                        alignment: .center)
            }
            .offset(y: 36 * phoneUIScale)
            .allowsHitTesting(false)
            }
            // 가운데 맵 속성 판은 OBS 1198 프레임 5장
            // (80x32, 디스크/검/완드/컵/무 =
            // ChessmanAttribute.rawValue 순서)이다.
            // 바 맨 위(y 0)부터 32 높이로 가운데 둔다.
            // 작은 Gif/Attribute.gif 아이콘은 체스맨
            // 선택 목록용이라 상단에는 쓰지 않는다.
            if let engine {
                OriginalOBSImage(
                    objectID: 1198,
                    frame: engine.mapAttribute.rawValue,
                    scale: phoneUIScale)
                    // 레이아웃 높이는 바 높이로 묶어
                    // ZStack 중심이 밀리지 않게 한다.
                    // 그림은 자르지 않아 아래로 2만큼
                    // 넘친다.
                    .frame(width: 80 * phoneUIScale,
                           height: 30 * phoneUIScale)
                    .offset(y: 1 * phoneUIScale)
                    .allowsHitTesting(false)
                    .accessibilityLabel(
                        "맵 속성 \(engine.mapAttribute.displayName)")
            }
            HStack(spacing: 2) {
                Button { showingSettings = true } label: {
                    DiceResourceImage(
                        entry: "IMG/menu.spr",
                        frame: showingSettings ? 1 : 0)
                        .frame(width: 23, height: 24)
                        .hitArea(width: 44, height: 44,
                                 layoutWidth: 44, layoutHeight: 24)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel("설정")
                Button { toggleOverview() } label: {
                    DiceResourceImage(
                        entry: "IMG/menu.spr",
                        frame: overviewMode ? 4 : 3)
                        .frame(width: 26, height: 24)
                        .hitArea(width: 44, height: 44,
                                 layoutWidth: 44, layoutHeight: 24)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel(
                    overviewMode ? "말 보기" : "전체 보기")
                Spacer()
            }
            // 편지·얼굴 버튼 줄은 기존 608 폭으로 묶어
            // 가운데 둬 샘플 위치를 유지한다. 스피커·음표는
            // 상단 바에 두지 않는다(2027-01-01 사용자
            // 샘플). 오디오 조절은 설정 시트와 맵 목록
            // 도구막대에 그대로 있다.
            .padding(.leading, 14)
            .frame(width: 608)
            .scaleEffect(phoneUIScale)
            // EXIT 그림은 오른쪽 기둥 안쪽에 붙인다.
            // 실제 탭은 무대 오버레이 버튼이 같은 중심
            // (무대 오른쪽에서 (96+45)*배율)에서 받는다.
            Group {
                if store.uiImage(entry: "IMG/menu.bmp") == nil {
                    // 폴백 글자를 키운다(210회차 17번).
                    Text("EXIT")
                        .font(.system(size: 14.5, weight: .heavy))
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.55),
                                    in: RoundedRectangle(
                                        cornerRadius: 3))
                } else {
                    DiceResourceImage(
                        entry: "IMG/menu.spr", frame: 6)
                        .frame(width: 26, height: 17)
                }
            }
            .frame(width: 54, height: 24)
            .hitArea(width: 64, height: 60,
                     layoutWidth: 54, layoutHeight: 24,
                     hitOffsetX: 5)
            .scaleEffect(phoneUIScale)
            .offset(
                x: stageWidth / 2
                    - (96 + 45) * phoneUIScale,
                y: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .frame(width: stageWidth, height: stageTopBarHeight)
        // 바깥 clipped를 걸면 EXIT처럼 바 높이보다 큰
        // 터치 영역이 바 경계에서 잘린다. 그림들은 각자
        // 프레임 안에서 잘라 그리므로 바깥 클립은 뺀다.
    }

    // 보드 영역: 캔버스 + 전체 보기 + (가로) 사이드 패널/손패/ROLL
    // + 배너/주사위 오버레이. 가로에서는 하단 패널 위 영역만 쓴다.
    @ViewBuilder
    private func boardStack(wide: Bool, boardSize: CGSize) -> some View {
        ZStack {
            DiceTheme.deep.ignoresSafeArea()
            if let mapData {
                // 대기 애니메이션을 위해 항상 다시 그린다.
                // 간격을 연출 시작/종료 때 바꾸면 스케줄이
                // 갈리며 한 프레임이 튀어 깜빡여 보이므로
                // 60fps로 고정한다.
                TimelineView(.animation(
                    minimumInterval: boardFrameInterval)) { timeline in
                    boardCanvas(mapData, now: timeline.date)
                }
            } else if let loadError {
                VStack(spacing: 12) {
                    Text(loadError).foregroundStyle(.white)
                    Button("다시 시도") {
                        self.loadError = nil
                        load(size: stageBoardSize, wide: true)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
            } else {
                ProgressView().tint(.white)
            }
            if wide, let engine {
                // 전투 중에도 양쪽 96px 기둥은 남는다(원본 영상).
                HStack(alignment: .top, spacing: 0) {
                    playerSidePanel(presentationEngine ?? engine, side: 0,
                                    boardHeight: boardSize.height)
                    Spacer()
                    playerSidePanel(presentationEngine ?? engine, side: 1,
                                    boardHeight: boardSize.height)
                }
                .padding(.top, 0)
                .padding(.horizontal, 0)
                if effectiveBattleScreen == nil {
                    cardHandStrip(presentationEngine ?? engine)
                    rollButtonOverlay(engine)
                }
            }
            // 원본 보드에는 타일/카드/워프 라벨 캡슐이
            // 없다. bannerText는 하단 상태 표시와 이벤트
            // 창 구분에만 쓴다.
            if let battle = effectiveBattleScreen, let engine {
                battleScreenView(
                    battle, engine: engine,
                    boardSize: CGSize(
                        width: max(608, boardSize.width
                                   - 192 * phoneUIScale),
                        height: boardSize.height))
                    .frame(width: max(608, boardSize.width
                                      - 192 * phoneUIScale),
                           height: boardSize.height)
                    .position(x: boardSize.width / 2,
                              y: boardSize.height / 2)
                // 전투 손패는 보드 손패와 같은 자리에 둔다.
                // 왼쪽 끝 137은 아바타 기둥(96)에 붙인
                // 상단 장식 폭(41)만큼 오른쪽이라 장식과
                // 겹치지 않는다(2027-01-01 사용자 지시).
                battleCardHand(battle, engine: engine)
                    .frame(maxWidth: .infinity,
                           maxHeight: .infinity,
                           alignment: .topLeading)
                    .padding(.leading, 137 * phoneUIScale + 6)
                    .padding(.top, 14 * phoneUIScale)
            }
            if let turnBannerPlayer, effectiveBattleScreen == nil {
                // 원본처럼 보드 중앙에 고정한다(video4).
                OriginalTurnBanner(
                    player: turnBannerPlayer,
                    isLocal: turnBannerPlayer == localPlayerID,
                    startedAt: turnBannerStartedAt,
                    frameInterval: rollBannerFrameInterval)
                    .position(x: boardSize.width / 2,
                              y: boardSize.height / 2)
            }
            // 분기 화살표(원본 OBS 1117, 6방향)
            branchArrows(boardSize: boardSize)
            // 감옥/DOA/어빌리티 원본 창
            eventWindowOverlay()
            // 합류 확인 창(콤비로 진행?). 원본 dialog.bmp
            // 틀 위에 묻고 예/아니오로 고른다.
            if !isAnimating, canDecide, let engine,
               case .awaitingJoin(let player, let prompt)
                = engine.phase,
               player == localPlayerID,
               effectiveBattleScreen == nil {
                comboDialog(prompt: prompt)
            }
            // 상대(원격/컴퓨터) 합류 결정 중에는 원본처럼
            // 확인창 대신 "결정중" 표시만 띄운다.
            if !isAnimating, let engine,
               case .awaitingJoin(let player, let prompt)
                = engine.phase,
               engine.remoteJoining || player != localPlayerID,
               effectiveBattleScreen == nil {
                comboDecidingDialog(prompt: prompt)
            }
            if let diceOverlay {
                diceOverlayView(diceOverlay)
                    .allowsHitTesting(false)
            }
            if let winner = engine?.winner, !isAnimating,
               effectiveBattleScreen == nil {
                winOverlay(winner: winner)
                    .allowsHitTesting(false)
            }
        }
        .clipped()
    }


    // 분기 선택 화살표: 원본 OBS 1117 슬롯 0~5(6방향, 24틱).
    // 보드 위 선택지 칸에 화살표를 띄우고 탭으로 고른다.
    @ViewBuilder
    private func branchArrows(boardSize: CGSize) -> some View {
        if !isAnimating, canDecide, let engine, let graph,
           let mapData,
           case .awaitingBranch(let player, let unit, let options, _) = engine.phase,
           player == localPlayerID,
           engine.players[player].units.indices.contains(unit) {
            let current: RouteNode = graph.node(
                engine.players[player].units[unit].position)
            let bounds: CGRect = boardBounds(mapData)
            TimelineView(.animation(
                minimumInterval: boardAnimationInterval)) { timeline in
                let tick: Int = Int(
                    timeline.date
                        .timeIntervalSinceReferenceDate * 30) % 24
                ZStack {
                    ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                        // 빌드 #323: 계산은 아래 도우미
                        // 함수로 빼고 타입을 명시한다.
                        // 뷰 본문 안에서 한꺼번에 추론하면
                        // 타입 검사 시간 초과가 난다.
                        let node: RouteNode = graph.node(option)
                        let center: CGPoint = MapData.center(
                            x: node.x, y: node.y)
                        let screen: CGPoint = branchScreenPoint(
                            center: center, bounds: bounds,
                            boardSize: boardSize)
                        let currentCenter: CGPoint =
                            MapData.center(
                                x: current.x, y: current.y)
                        let direction: Int =
                            branchArrowDirection(
                                option: option, node: node,
                                current: current, center: center,
                                currentCenter: currentCenter)
                        let frame: Int = branchArrowFrame(
                            direction: direction, tick: tick)
                        // OBS 1117 앵커 원점은 현재 칸이다.
                        // 선택지 칸에 두면 화살표가 한 칸 더
                        // 밀리고 탭 영역과 그림이 어긋난다
                        // (빌드 #78 실기기 피드백).
                        let sprite: SpriteFrame? =
                            store.objectFrame(
                                objectID: 1117, frameIndex: frame)
                        let arrowWidth: CGFloat =
                            CGFloat(sprite?.width ?? 88) * scale
                        let arrowHeight: CGFloat =
                            CGFloat(sprite?.height ?? 62) * scale
                        let currentScreen: CGPoint =
                            branchScreenPoint(
                                center: currentCenter,
                                bounds: bounds,
                                boardSize: boardSize)
                        let arrowCenter: CGPoint =
                            branchArrowCenter(
                                sprite: sprite,
                                currentScreen: currentScreen,
                                fallback: screen)
                        Button {
                            apply(.chooseBranch(index))
                        } label: {
                            OriginalOBSImage(
                                objectID: 1117, frame: frame,
                                scale: scale)
                                .frame(width: arrowWidth,
                                       height: arrowHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .position(arrowCenter)
                        .accessibilityLabel(branchLabel(option))
                    }
                }
            }
        }
    }

    // 분기 화살표 화면 좌표. 중간 변수에 CGFloat를
    // 명시해 타입 추론 부담을 줄인다(빌드 #323).
    private func branchScreenPoint(
        center: CGPoint, bounds: CGRect,
        boardSize: CGSize
    ) -> CGPoint {
        let dx: CGFloat = center.x - bounds.midX
        let dy: CGFloat = center.y - bounds.midY
        let x: CGFloat = boardSize.width / 2
            + offset.width + dx * scale
        let y: CGFloat = boardSize.height / 2
            + offset.height + dy * scale
        return CGPoint(x: x, y: y)
    }

    // 분기 화살표 방향 슬롯. 방향은 격자 각도가 아니라
    // 화면 벡터로 정한다. OBS 1117 슬롯 0~5는 화면
    // 기준 왼쪽위/위/오른쪽위/오른쪽아래/아래/왼쪽아래를
    // 가리킨다(프레임 앵커 중심 각도 약 -154/-90/-26/26/
    // 90/154도). 격자 dx/dy 각도를 그대로 쓰면
    // 아이소메트릭 변환((x-y)*104, (x+y)*40.5)을
    // 거치지 않아 화살표가 거꾸로 나온다(빌드 #49).
    // 동쪽(격자 델타 1,-1, 방향값 2)과 서쪽(-1,1,
    // 방향값 5)은 화면 각도가 0/180도라 각도만으로
    // 고르면 반대쪽 세로 슬롯으로 나온다(253회차 1번,
    // 맵 193 워프게이트 상자 분기 포함). 선택지 노드
    // 방향값으로 오른쪽아래(3)/왼쪽아래(5) 슬롯을
    // 고정한다. 나머지 방향은 OBS 1117 프레임 중심
    // 실측 각도(-154/-90/-26/14/90/166)로 고른다.
    private func branchArrowDirection(
        option: NodeRef, node: RouteNode,
        current: RouteNode, center: CGPoint,
        currentCenter: CGPoint
    ) -> Int {
        let optionDirection: Int?
        if nodeDirections.indices.contains(option.route),
           nodeDirections[option.route].indices
            .contains(option.index) {
            optionDirection =
                nodeDirections[option.route][option.index]
        } else {
            optionDirection = nil
        }
        if optionDirection == 2,
           node.x - current.x == 1,
           node.y - current.y == -1 {
            return 3
        }
        if optionDirection == 5,
           node.x - current.x == -1,
           node.y - current.y == 1 {
            return 5
        }
        let dx: Double = Double(center.x - currentCenter.x)
        let dy: Double = Double(center.y - currentCenter.y)
        let angle: Double = atan2(dy, dx) * 180 / .pi
        let slotAngles = [-154.0, -90,
                          -26, 14, 90, 166]
        var best: Int = 3
        var bestDiff: Double = 360
        for (slot, slotAngle) in slotAngles.enumerated() {
            let raw: Double = abs(angle - slotAngle)
            let diff: Double = min(raw, 360 - raw)
            if diff < bestDiff {
                bestDiff = diff
                best = slot
            }
        }
        return best
    }

    private func branchArrowFrame(
        direction: Int, tick: Int
    ) -> Int {
        let animations = store.effectAnimations(
            effectID: 1117)
        guard animations.indices.contains(direction) else {
            return direction
        }
        return animations[direction].frameIndex(
            atTick: tick, loop: true) ?? direction
    }

    private func branchArrowCenter(
        sprite: SpriteFrame?, currentScreen: CGPoint,
        fallback: CGPoint
    ) -> CGPoint {
        guard let sprite else { return fallback }
        let dx: CGFloat = (CGFloat(sprite.anchorX)
            + CGFloat(sprite.width) / 2) * scale
        let dy: CGFloat = (CGFloat(sprite.anchorY)
            + CGFloat(sprite.height) / 2) * scale
        return CGPoint(x: currentScreen.x + dx,
                       y: currentScreen.y + dy)
    }

    private func eventMember(
        _ highlight: HighlightState) -> Chessman? {
        guard let engine = presentationEngine,
              !engine.players.isEmpty else { return nil }
        // 발동 플레이어가 비어 있어도 제단만 뜨고 멤버가
        // 사라지지 않게 현재/로컬 플레이어로 폴백한다.
        let playerIndex = engine.players.indices
            .contains(highlight.player)
            ? highlight.player
            : (engine.players.indices.contains(localPlayerID)
               ? localPlayerID : 0)
        let player = engine.players[playerIndex]
        let unit = player.units.first { $0.id == highlight.unitID }
            ?? player.activeUnit
        return unit.members.first ?? player.leader
    }

    // 어빌리티 제단 발동 멤버 프레임. 슬롯 14 어빌리티
    // 포즈를 틱대로 재생하고, 없으면 대기 앞모습 슬롯 2,
    // 그래도 없으면 초상으로 폴백해 제단 위에 멤버가
    // 반드시 보이게 한다.
    private func abilityMemberFrame(
        _ member: Chessman, tick: Int
    ) -> SpriteFrame? {
        let animations = store.chessmanAnimations(member)
        for slot in [14, 2] where animations.indices.contains(slot) {
            if let step = animations[slot].step(
                atTick: tick, loop: false),
               let frame = store.chessmanFrame(
                   member, step: step) {
                return frame
            }
        }
        if let frame = store.chessmanFrame(member) {
            return frame
        }
        if let portrait = store.chessmanPortrait(member) {
            return SpriteFrame(
                width: 56, height: 69,
                anchorX: -28, anchorY: -69,
                image: portrait)
        }
        return nil
    }

    // 어빌리티 제단 슬롯 14 자체 효과 스폰. 별빛
    // 1118은 제단 뒤에 따로 그리므로 중복해 그리지
    // 않고, 그 밖의 효과(시라노 보라 소용돌이 513
    // 등)는 멤버 앞에 원본 시작 틱·길이·dx/dy 그대로
    // 겹친다. 제단에서는 슬롯 14 프레임만 그리고
    // 스폰을 버려 시라노 마법 동작만 취하고 이펙트가
    // 안 나왔다(2026-12-25 실기기 지적).
    @ViewBuilder
    private func abilityAltarEffects(
        _ member: Chessman, tick: Int
    ) -> some View {
        let animations = store.chessmanAnimations(member)
        if animations.indices.contains(14),
           animations[14].isUsable {
            ForEach(Array(animations[14].effects.enumerated()),
                    id: \.offset) { _, effect in
                if effect.effectID != 1118,
                   tick >= effect.start,
                   tick < effect.start + effect.duration {
                    let effectAnimations = store
                        .effectAnimations(
                            effectID: effect.effectID)
                    if effectAnimations.indices
                        .contains(effect.variant),
                       effectAnimations[effect.variant]
                        .isUsable,
                       let step = effectAnimations[
                        effect.variant].step(
                            atTick: tick - effect.start,
                            loop: false) {
                        OriginalOBSImage(
                            objectID: effect.effectID,
                            sprite: step.sprite,
                            frame: step.frame,
                            useAnchor: true)
                            .position(
                                x: 190 + CGFloat(effect.dx),
                                y: 190 + CGFloat(effect.dy))
                            .zIndex(4)
                    }
                }
            }
        }
    }

    private var hasEventWindow: Bool {
        guard let highlight, let label = bannerText else {
            return false
        }
        return highlight.kind == .ability
            || label.contains("감옥")
            || label.contains("DOA")
            || label.contains("사느냐")
    }

    // 감옥/DOA/어빌리티 원본 창. highlight 라벨로 구분한다.
    @ViewBuilder
    private func eventWindowOverlay() -> some View {
        if let highlight, let label = bannerText {
            TimelineView(.animation(
                minimumInterval: boardAnimationInterval)) { timeline in
                let tick = Int(timeline.date.timeIntervalSince(highlight.start)
                    / max(0.1, playbackSpeed) * 30)
                ZStack {
                    if highlight.kind == .ability {
                        // winAbility.spr: 프레임 0이 제단,
                        // 1~5가 41x29 받침이다. 받침을
                        // 제단 크기로 늘리지 않고 앵커
                        // 위치에 원본 크기로 둔다.
                        OriginalSpriteImage(
                            entry: "IMG/winAbility.spr",
                            frame: 0, useAnchor: true)
                            .zIndex(0)
                        ForEach(1...5, id: \.self) { index in
                            OriginalSpriteImage(
                                entry: "IMG/winAbility.spr",
                                frame: index, useAnchor: true)
                                .zIndex(1)
                        }
                        // 별빛(1118)은 체스맨 뒤에 둔다.
                        let animations = store.effectAnimations(effectID: 1118)
                        let effectFrame = animations.first?.frameIndex(atTick: min(65, tick), loop: false) ?? 0
                        OriginalOBSImage(objectID: 1118,
                                         frame: effectFrame,
                                         useAnchor: true)
                            // 1118은 전투 빛 1099와 같은 종류 3
                            // 매개변수 9 빛 효과라 가산 합성한다.
                            .blendMode(.plusLighter)
                            .offset(y: 40)
                            .zIndex(2)
                        // 발동 멤버. winAbility 프레임 0
                        // (330x284, 앵커 (-165,-206)) 원점은
                        // 프레임 안 (165,206), 별모양 마법진
                        // 중심이다. 받침 프레임 1~5 앵커
                        // y 81~134는 제단 앞 받침이라 발
                        // 위치가 아니다. 380x380 창의 중심
                        // (190,190)에 멤버 앵커 원점을 고정
                        // 좌표로 맞춰 마법진 중심 위에 세우고,
                        // 제단·받침·별빛보다 앞에 둔다.
                        // 실기기 사진에서 제단만 보이고
                        // 멤버가 없던 문제의 수정이다.
                        if let member = eventMember(highlight) {
                            // 슬롯 14 동작과 자체 효과를
                            // 제단 연출 시간(별빛 1118
                            // 66틱)에 비례해 재생한다.
                            // 원본 슬롯 14는 69~75틱이라
                            // 거의 그대로고, 시라노처럼
                            // 20틱인 마법 동작·이펙트
                            // 513도 처음 0.67초에 끝나지
                            // 않고 제단이 떠 있는 동안
                            // 손 뻗는 동작에 맞춰 보인다.
                            let memberAnimations = store
                                .chessmanAnimations(member)
                            let slotTicks = memberAnimations
                                .indices.contains(14)
                                && memberAnimations[14]
                                    .isUsable
                                ? memberAnimations[14]
                                    .totalTicks : 0
                            let highlightTicks = max(
                                1, Int(highlight.duration
                                    / max(0.1, playbackSpeed)
                                    * 30))
                            let memberTick = slotTicks > 0
                                ? min(slotTicks - 1,
                                      max(0, tick) * slotTicks
                                          / highlightTicks)
                                : tick
                            if let frame = abilityMemberFrame(
                                member, tick: memberTick) {
                                Image(uiImage: frame.image)
                                    .resizable()
                                    .interpolation(.none)
                                    .frame(
                                        width: CGFloat(
                                            frame.width),
                                        height: CGFloat(
                                            frame.height))
                                    .position(
                                        x: 190
                                            + CGFloat(
                                                frame.anchorX)
                                            + CGFloat(
                                                frame.width) / 2,
                                        y: 190
                                            + CGFloat(
                                                frame.anchorY)
                                            + CGFloat(
                                                frame.height) / 2)
                                    .zIndex(3)
                            }
                            abilityAltarEffects(
                                member, tick: memberTick)
                        }
                    } else if label.contains("감옥") {
                        // winJail 창 안에 멤버를 세우고
                        // OBS 1174 우리를 앞에 겹친다.
                        // 둘 다 앵커 원점이 발밑이다.
                        OriginalSpriteImage(
                            entry: "IMG/winJail.spr",
                            frame: 0, useAnchor: true)
                        if let member = eventMember(highlight),
                           let frame = store.chessmanFrame(member) {
                            // 어빌리티 창처럼 앵커 원점을
                            // 창 원점에 맞춘다.
                            Image(uiImage: frame.image)
                                .resizable()
                                .interpolation(.none)
                                .frame(
                                    width: CGFloat(frame.width),
                                    height: CGFloat(frame.height))
                                .offset(
                                    x: CGFloat(frame.anchorX)
                                        + CGFloat(frame.width) / 2,
                                    y: CGFloat(frame.anchorY)
                                        + CGFloat(frame.height) / 2)
                        }
                        // winJail 우리와 픽셀이 겹치는 위치는
                        // 앵커 기준 y+1이다(픽셀 대조).
                        OriginalOBSImage(objectID: 1174,
                                         frame: 0,
                                         useAnchor: true)
                            .offset(y: 1)
                    } else if label.contains("DOA") || label.contains("사느냐") {
                        OriginalSpriteImage(
                            entry: "IMG/winDoa.spr",
                            frame: 0, useAnchor: true)
                    }
                }
                .frame(width: 380, height: 380)
                .allowsHitTesting(false)
            }
        }
    }

    // 체스맨정보 탭: 원본 stats.bmp 틀 위에 선택 말 멤버 능력치.
    @ViewBuilder
    private func chessmanInfoPanel(_ engine: GameEngine) -> some View {
        // player/unit은 ZStack 밖 accessibilityLabel에서도 쓰므로
        // ZStack 앞에 둔다(빌드 #195 범위 오류·타입 검사 시간 초과).
        let shownID = inspectedPlayerID.flatMap {
            engine.players.indices.contains($0) ? $0 : nil
        } ?? localPlayerID
        let player = engine.players[shownID]
        let unit = shownID == localPlayerID
            && player.units.indices.contains(selectedUnit)
            ? player.units[selectedUnit] : player.activeUnit
        let infoParts: [String] = unit.members.prefix(4).map { member in
            "\(member.name) 이동 \(member.moveDice) "
                + "공격 \(member.attackDice) "
                + "방어 \(member.defenseDice) "
                + "지력 \(member.intellect) "
                + "게이지 \(player.gaugePercent(member: member))"
        }
        let infoLabel: String =
            "\(player.displayName) 체스맨정보 " + infoParts.joined(separator: ", ")
        ZStack(alignment: .topLeading) {
            DiceResourceImage(entry: "IMG/stats.bmp")
                .frame(width: 164, height: 125)
            // stats.bmp 격자: 열은 이동/공격/방어/지력/
            // 게이지, 행은 멤버다. 값을 칸 중심에 둔다.
            let columnX: [CGFloat] = [52, 76, 100, 124, 148]
            let rowY: [CGFloat] = [42, 66, 90, 114]
            ForEach(Array(unit.members.prefix(4).enumerated()),
                    id: \.offset) { row, member in
                // 행 주인을 왼쪽에 적는다(177회차 18번).
                // 멤버 이름은 두 줄까지 접어 작게
                // 줄이지 않는다(203회차 16번).
                Text(row == 0
                     ? "★\(member.name)" : member.name)
                    // 멤버 이름을 키우고 덜 줄인다(215회차 16번).
                    // 멤버 이름을 더 키우고 덜 줄인다(225회차 17번).
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.center)
                    .frame(width: 50)
                    .position(x: 25, y: rowY[row])
                let values = [member.moveDice, member.attackDice,
                              member.defenseDice, member.intellect,
                              player.gaugePercent(member: member)]
                ForEach(Array(values.enumerated()),
                        id: \.offset) { column, value in
                    // 능력치 숫자를 키운다(212회차 17번).
                    Text("\(value)")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(.white)
                        .position(x: columnX[column],
                                  y: rowY[row])
                }
            }
            // 이름·감옥·다음 버튼이 겹치지 않게
            // 자리를 나눈다(203회차 17번, 207회차 18번).
            Text(player.displayName)
                // 플레이어 이름을 키우고 덜 줄인다(213회차 16번).
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: 70, alignment: .leading)
                .position(x: 38, y: 12)
            Button("다음") {
                inspectedPlayerID = (shownID + 1)
                    % engine.players.count
            }
            // 다음 버튼 글자를 키운다(213회차 17번).
            // 다음 버튼 글자를 더 키운다(226회차 19번).
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(DiceTheme.accent)
            .buttonStyle(.plain)
            .frame(width: 36, height: 20)
            // 터치 영역만 넓힌다(209회차 17번).
            // 터치 영역을 더 넓힌다(226회차 19번).
            .contentShape(Rectangle().inset(by: -8))
            .position(x: 142, y: 12)
            .accessibilityLabel("다음 플레이어 체스맨정보")
            if unit.jailedTurns > 0 {
                // 감옥 턴을 키우고 이름·버튼 사이로
                // 옮긴다(212회차 16번).
                // 감옥 턴을 더 키우고 덜 줄인다(229회차 16번).
                Text("감옥 \(unit.jailedTurns)턴")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(width: 52)
                    .position(x: 99, y: 12)
            }
        }
        .frame(width: 164, height: 125)
        .offset(y: 27)
        .accessibilityLabel(infoLabel)
    }

    // 파티/콤비 합류 창. 원본 영상(video4 0:12, 0:17)과
    // 참고 사진 party-dialog.png: dialog.bmp(292x110) 틀에
    // "이름 - 이름 - 이름 / 파티로 진행하겠습니까?" 두 줄이
    // 검은 글자로 뜨고, 아래 확인/취소 버튼은 원본
    // okcancelbut.bmp(256x36, 64x18 칸 4열x2행)에서 잘라 쓴다.
    @ViewBuilder
    private func comboDialog(prompt: JoinPrompt) -> some View {
        let names = prompt.orderedNames // 실제 합류 순서와 같게
        ZStack {
            DiceResourceImage(entry: "IMG/dialog.bmp")
                .frame(width: 332, height: 110)
            VStack(spacing: 4) {
                // 이름 목록은 세 줄까지 보여준다
                // (203회차 18번).
                Text(names.joined(separator: " - "))
                    // 합류 이름을 키우고 덜 줄인다(215회차 21번).
                    .font(.system(size: 14.5, weight: .heavy))
                    .foregroundStyle(.black)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.center)
                Text(names.count >= 3
                     ? "파티로 진행하겠습니까?"
                     : "콤비로 진행하겠습니까?")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(.black)
                HStack(spacing: 24) {
                    Button {
                        apply(.chooseJoin(true))
                    } label: {
                        DiceResourceImage(
                            entry: "IMG/okcancelbut.bmp",
                            crop: CGRect(x: 0, y: 0,
                                         width: 64, height: 18))
                            .frame(width: 62, height: 18)
                            .hitArea(width: 80, height: 44,
                                     layoutWidth: 62,
                                     layoutHeight: 18)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("확인")
                    Button {
                        apply(.chooseJoin(false))
                    } label: {
                        DiceResourceImage(
                            entry: "IMG/okcancelbut.bmp",
                            crop: CGRect(x: 0, y: 18,
                                         width: 64, height: 18))
                            .frame(width: 62, height: 18)
                            .hitArea(width: 80, height: 44,
                                     layoutWidth: 62,
                                     layoutHeight: 18)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("취소")
                }
                .padding(.top, 2)
            }
            .padding(.top, 10)
            .frame(width: 312)
        }
        .frame(width: 332, height: 110)
    }

    // 상대 합류 결정 중 표시. 원본 문자열 "콤비로 진행
    // 결정중" / "파티로 진행 결정중..."을 같은 dialog.bmp
    // 틀에 버튼 없이 띄운다.
    @ViewBuilder
    private func comboDecidingDialog(prompt: JoinPrompt) -> some View {
        let names = prompt.orderedNames
        ZStack {
            DiceResourceImage(entry: "IMG/dialog.bmp")
                .frame(width: 332, height: 110)
            VStack(spacing: 4) {
                // 결정중 이름도 세 줄까지 보여준다
                // (207회차 16번).
                Text(names.joined(separator: " - "))
                    // 결정중 이름을 키우고 덜 줄인다(221회차 22번).
                    .font(.system(size: 14.5, weight: .heavy))
                    .foregroundStyle(.black)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.center)
                Text(names.count >= 3
                     ? "파티로 진행 결정중..."
                     : "콤비로 진행 결정중")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(.black)
            }
            .padding(.top, 10)
            .frame(width: 312)
        }
        .frame(width: 332, height: 110)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func gamePanel(wide: Bool, panelHeight: CGFloat) -> some View {
        // 원작 하단 자원 폭: 미니맵 172 + 채팅 406 +
        // 어빌리티 선택 222 = 800, 높이 152. 넓어진 화면에서는
        // 미니맵/어빌리티는 원본 크기 그대로 두고 채팅 영역만
        // 늘어난 폭을 가져간다.
        // 스마트폰에서는 미니맵/채팅/어빌리티를 원본 설계
        // 크기(172/406/222x152)로 그린 뒤 가로는
        // phoneUIScale배, 세로는 phonePanelScale배로
        // 확대한다. 하단 창 높이를 낮춰 전투 ROLL·주사위가
        // 창에 잘리거나 닿지 않게 보드 높이를 넓히기
        // 위해서다(2026-12-25 실기기 사진). 내부 좌표·
        // 글자·버튼은 잘리지 않고 세로로만 살짝 눌리며,
        // 채팅 설계 폭만 줄어든 만큼 조정해 전체 폭이
        // 무대 폭과 정확히 맞는다.
        let uiScale = phoneUIScale
        let panelScale = phonePanelScale
        let chatDesignWidth = max(
            406, (stageWidth - 394 * uiScale) / uiScale)
        HStack(alignment: .top, spacing: 0) {
            minimapView(height: 152)
                .frame(width: 172, height: 152)
                .scaleEffect(x: uiScale, y: panelScale,
                             anchor: .topLeading)
                .frame(width: 172 * uiScale,
                       height: panelHeight,
                       alignment: .topLeading)
            chatPanel(height: 152, width: chatDesignWidth)
                .frame(width: chatDesignWidth, height: 152)
                .scaleEffect(x: uiScale, y: panelScale,
                             anchor: .topLeading)
                .frame(width: chatDesignWidth * uiScale,
                       height: panelHeight,
                       alignment: .topLeading)
            selectorPanel(height: 152)
                .frame(width: 222, height: 152)
                .scaleEffect(x: uiScale, y: panelScale,
                             anchor: .topLeading)
                .frame(width: 222 * uiScale,
                       height: panelHeight,
                       alignment: .topLeading)
        }
        .frame(width: stageWidth, height: panelHeight)
        // 하단 패널 이음새에는 단색 채움을 넣지 않는다.
        // 원본 모서리가 검게 보이는 그대로 둔다
        // (2026-12-24 사용자 지정).
        .clipped()
    }

    // 하단 가운데 채팅 창(chatwnd.bmp). 상태/로그/결정 버튼을
    // 원작 채팅 영역 안에 넣는다.
    @ViewBuilder
    private func chatPanel(height: CGFloat,
                           width: CGFloat = 406) -> some View {
        ZStack(alignment: .topLeading) {
            // 원본 chatwnd.bmp는 406x152다. 넓어진 화면에서
            // scaledToFill로 두면 폭에 맞춰 세로까지 커져
            // ZStack 높이가 152를 넘고, topLeading 내용
            // (시작/카드/어빌리티 버튼)이 위로 밀려 잘린다
            // (빌드 #52 실기기 피드백). 배경은 패널 크기에
            // 정확히 묶고 가로로만 늘린다.
            // 원본 406 폭으로 가운데만 두면 미니맵과
            // 어빌리티 사이 양옆이 빈 공간으로 남는다
            // (2026-12-22 2인 로컬 실기기 사진). 틀 전체를
            // 늘이면 오른쪽 위 모두/동맹 글자까지 퍼지므로,
            // 3조각으로 채운다. 왼쪽 188과 오른쪽 202는
            // 원본 크기 그대로라 모서리·모두/동맹·아래
            // 입력 바 양끝이 찌그러지지 않는다. 가운데는
            // 가로로 완전히 균일한 열(x 195~196, 세로
            // 프로파일만 있음)만 늘린다. 16px 구간을
            // 늘이면 아래 입력 바 경계의 점선이 가로로
            // 퍼져 선·자글자글함이 보였다
            // (2026-12-24 사용자 지적).
            HStack(spacing: 0) {
                DiceResourceImage(
                    entry: "IMG/chatwnd.bmp",
                    crop: CGRect(x: 0, y: 0,
                                 width: 188, height: 152))
                    .frame(width: 188, height: height)
                DiceResourceImage(
                    entry: "IMG/chatwnd.bmp",
                    crop: CGRect(x: 195, y: 0,
                                 width: 2, height: 152))
                    .frame(width: max(16, width - 390),
                           height: height)
                DiceResourceImage(
                    entry: "IMG/chatwnd.bmp",
                    crop: CGRect(x: 204, y: 0,
                                 width: 202, height: 152))
                    .frame(width: 202, height: height)
            }
            .frame(width: width, height: height)
            .clipped()
            // 내용(기록/채팅 입력/버튼)도 틀과 같은 넓어진
            // 폭 전체를 쓴다. 기록 줄과 채팅 입력칸이
            // 빈 공간까지 길어진다.
            panelContent(wide: true)
                .padding(.leading, 14)
                .padding(.trailing, 12)
                .padding(.top, 32)
                .padding(.bottom, 24)
                .frame(width: width, height: height,
                       alignment: .topLeading)
                .clipped()
        }
        .frame(width: width, height: height)
        .clipped()
    }

    @ViewBuilder
    private func panelContent(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: wide ? 3 : 8) {
            if let engine {
                if isRoomGame {
                    Text(roomStatusText)
                        .font(.system(size: 11, weight: .bold))
                        .onChange(of: roomStatusText) { text in
                            UIAccessibility.post(
                                notification: .announcement,
                                argument: text)
                        }
                        .foregroundStyle(room.isConnected
                                         ? .white.opacity(0.85) : .orange)
                }
                if isRoomGame {
                    // 게임 중에도 채팅이 끊기지 않게 하단
                    // 채팅 창에서 바로 보낸다(모두/동맹).
                    if let last = room.chatLog.last {
                        Text(last).font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        Picker("", selection: $gameChatAllyOnly) {
                            Text("모두").tag(false)
                            Text("동맹").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 92)
                        // 251-4: 제목이 빈 피커라 용도를
                        // 접근성 라벨로 알린다.
                        .accessibilityLabel("채팅 대상")
                        TextField("채팅 입력", text: $gameChatText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .autocorrectionDisabled(true)
                            .textInputAutocapitalization(.never)
                            .onSubmit {
                                room.sendChat(gameChatText, channel: gameChatAllyOnly ? .alliance : .all)
                                gameChatText = ""
                            }
                        Button("보내기") {
                            room.sendChat(gameChatText, channel: gameChatAllyOnly ? .alliance : .all)
                            gameChatText = ""
                        }
                        .disabled(!room.isConnected
                                  || gameChatText.isEmpty)
                    }
                }
                Text(isAnimating
                     ? Self.panelDisplayText(bannerText ?? "연출 중…")
                     : statusText(presentationEngine ?? engine))
                    // 패널 상태 글자를 키우고 덜 줄인다(223회차 16번).
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(.white)
                    // 상태 문구는 두 줄·축소로 끝까지
                    // 보여준다(203회차 20번).
                    .lineLimit(2)
                    .minimumScaleFactor(0.9)
                    .onChange(of: statusText(engine)) { text in
                        UIAccessibility.post(
                            notification: .announcement,
                            argument: text)
                    }
                if let saveError {
                    // 저장 오류도 두 줄로 보여준다
                    // (203회차 21번).
                    Text(saveError)
                        // 저장 오류를 키우고 덜 줄인다(213회차 19번).
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                        .minimumScaleFactor(0.9)
                }
                ForEach(visibleEvents(engine, limit: 2)) { event in
                    // 이벤트도 두 줄로 보여준다
                    // (203회차 22번).
                    Text(Self.panelDisplayText(event.text))
                        // 이벤트를 키우고 덜 줄인다(213회차 20번).
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                        .minimumScaleFactor(0.9)
                }
                // 합류 확인은 보드 가운데 콤비 창에서 한다.
                if !isAnimating,
                   case .awaitingBattle(let player, let context) = engine.phase {
                    battlePanel(engine: engine, player: player, context: context)
                }
                // 다른 말 만충 안내는 버튼 줄 밖 별도
                // 줄로 빼 버튼을 밀지 않고 크게 보여준다
                // (204회차 22번, 211회차 16번).
                if !isAnimating, canDecide,
                   case .awaitingRoll(let player) = engine.phase,
                   player == localPlayerID,
                   !selectedUnitGaugeFull(engine),
                   engine.players[localPlayerID]
                    .abilityGauge >= 100 {
                    Text("다른 말 게이지 만충 · ABILITY 칸에서 말 바꿔줘")
                        // 다른 말 만충 안내를 키우고 두 줄까지
                        // 보여준다(214회차 17번, 224회차 16번).
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                        .minimumScaleFactor(0.9)
                }
                // 스크롤 표시를 켠다(204회차 19번).
                ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 8) {
                    // 체스맨(말) 바꾸기는 채팅 영역 버튼이
                    // 아니라 우측 하단 ABILITY 칸을 눌러
                    // 한다(2026-12-22 사용자 지시, 원본
                    // selector 칸). 여기에는 말 이름 버튼을
                    // 두지 않는다.
                    if isAnimating {
                        Button("건너뛰기") {
                            skipRequested = true
                            playbackGeneration += 1
                            store.audio.stopAllEffects()
                        }
                            .buttonStyle(.borderedProminent)
                    }
                    if !isAnimating, canDecide,
                       case .awaitingRoll(let player) = engine.phase,
                       player == localPlayerID {
                        Button("카드") { showingCards = true }
                            .buttonStyle(.bordered)
                        // 버튼 활성 범위를 시트와 같은 선택
                        // 말로 맞춘다(177회차 20번). 다른 말만
                        // 만충이면 이유를 옆에 적는다.
                        Button("어빌리티") { showingAbilities = true }
                            .buttonStyle(.bordered)
                            .disabled(
                                !selectedUnitGaugeFull(engine))
                    }
                    if !wide, !isAnimating, canDecide,
                       case .awaitingRoll(let player) = engine.phase,
                       player == localPlayerID {
                        Button("주사위 굴리기") {
                            let unit = min(selectedUnit,
                                           engine.players[localPlayerID].units.count - 1)
                            apply(.roll(unit: unit))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if !isAnimating, canDecide,
                       case .awaitingBranch(let player, _, let options, _) = engine.phase,
                       player == localPlayerID {
                        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                            Button(branchLabel(option)) {
                                apply(.chooseBranch(index))
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    if !isAnimating, !isRoomGame, engine.winner != nil {
                        Button("다시 시작") {
                            startGame(
                                rosters: lastHumanRosters.isEmpty
                                    ? [lastRoster] : lastHumanRosters,
                                budget: lastBudget,
                                playerCount: lastPlayerCount,
                                humanCount: lastHumanCount,
                                slot: saveSlot)
                        }
                        .buttonStyle(.borderedProminent)
                        Button("파티 바꾸기") { showingPartySelection = true }
                            .buttonStyle(.bordered)
                    }
                    if isRoomGame, room.isHost,
                       !isAnimating, engine.winner == nil,
                       let current = engine.currentPlayer,
                       current >= 1,
                       current < (roomSetup?.humanCount ?? 2),
                       room.disconnectedHumanSlots.contains(current)
                           || !room.isConnected,
                       let action = engine.computerAction() {
                        Button("컴퓨터가 대신 진행") { apply(action) }
                            .buttonStyle(.bordered)
                    }
                    Spacer(minLength: 0)
                }
                }
            } else {
                if let loadError {
                    Text(loadError)
                        // 불러오기 오류를 키운다(220회차 20번).
                        .font(.headline)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
                if !isRoomGame {
                    HStack {
                        Spacer()
                        Button("체스맨 선택하고 게임 시작") {
                            showingPartySelection = true
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(graph == nil)
                        Spacer()
                    }
                }
            }
        }
        .controlSize(.small)
    }

    // 선택 말 멤버 중 게이지 만충이 있는지(177회차 20번).
    private func selectedUnitGaugeFull(
        _ engine: GameEngine
    ) -> Bool {
        let player = engine.players[localPlayerID]
        guard player.units.indices.contains(selectedUnit)
        else { return false }
        return player.units[selectedUnit].members.contains {
            player.gaugeFull(member: $0)
        }
    }

    private func playerSummary(_ engine: GameEngine,
                               player: PlayerState) -> String {
        let distance = engine.bestGoalDistance(player: player.id)
            .map { "목표 \($0)칸" } ?? "목표 -"
        return "\(distance) · 카드 \(player.cards.count) · 게이지 \(player.abilityGauge)%"
    }


    // 원작 보드 화면처럼 홀수 플레이어는 왼쪽, 짝수는 오른쪽에
    // 세운다. 열 폭 96, 카드 높이는 아바타 몸에 맞춘 틀
    // 78 + 이름 바 13 = 91에 배율을 곱한 값으로 딱 맞춘다.
    // 원본 치비 머리(OBS 1187)는 14종 모두 높이 70이고
    // 앵커 Y가 -33~-39라, 틀 92면 몸 아래 빈 공간이
    // 크게 남는다(2026-12-25 사용자 캡처). 틀 78이면
    // 앵커가 가장 위인 얼굴도 윗변이 잘리지 않고 이름
    // 바가 몸 바로 아래에 붙는다. 박스 아래 빈 공간은
    // 기둥 배경으로 하단 패널까지 채운다.
    @ViewBuilder
    private func playerSidePanel(_ engine: GameEngine,
                                 side: Int,
                                 boardHeight: CGFloat) -> some View {
        let players = engine.players.filter { $0.id % 2 == side }
        // 스마트폰은 하단 패널이 커져 보드 높이가
        // 줄었다. 카드 높이를 무조건 boardHeight/4로
        // 나누면 아바타 틀(78*phoneUIScale)이 카드보다
        // 커져 얼굴 아래가 이름 바에 가려진다
        // (2026-12-24 실기기 사진). 인원이 적으면
        // 아바타+이름 바 높이만큼 주고, 많으면 보드
        // 높이를 인원수로 나눈다.
        let cardHeight = min(
            91 * phoneUIScale,
            boardHeight / CGFloat(max(players.count, 1)))
        // 원본 avatarBack.bmp(96x96)는 파란 그라데이션
        // 기둥 텍스처다. 아바타 박스 아래 빈 공간도
        // 기둥이 하단 패널까지 이어지게 보드 높이
        // 전체에 깐다(2026-12-25 사용자 캡처).
        ZStack(alignment: .top) {
            DiceTheme.seamFill
                .frame(width: 96 * phoneUIScale,
                       height: boardHeight)
            DiceResourceImage(entry: "IMG/avatarBack.bmp")
                .scaledToFill()
                .frame(width: 96 * phoneUIScale,
                       height: boardHeight)
                .clipped()
            VStack(spacing: 0) {
                ForEach(players) { player in
                    playerCard(engine, player: player,
                               height: cardHeight)
                }
            }
        }
        .frame(width: 96 * phoneUIScale, height: boardHeight,
               alignment: .top)
        .clipped()
    }

    // 내 아바타는 파티 선택에서 고른 것, 컴퓨터/상대는 서로
    // 겹치지 않게 나머지 아바타를 순서대로 배정한다.
    private func avatarIndex(for playerID: Int) -> Int {
        let count = ArchiveStore.avatarEntries.count
        if let indices = roomSetup?.avatarIndices,
           indices.indices.contains(playerID),
           indices[playerID] >= 0 {
            return min(indices[playerID], count - 1)
        }
        // 238-2: 슬롯 스냅샷에 확정 배정이 있으면 전역
        // 설정보다 먼저 쓴다. 슬롯을 바꿔도 저장 당시
        // 얼굴이 유지된다.
        if !isRoomGame,
           let indices = snapshotAvatarIndices,
           indices.indices.contains(playerID) {
            return min(max(0, indices[playerID]), count - 1)
        }
        // 238-2: 확정 배정이 없어도 파생 기준이 저장돼
        // 있으면 컴퓨터 얼굴을 그 기준으로 재현한다.
        let mine = min(
            max(0, snapshotAvatarBaseIndex ?? localAvatarIndex),
            count - 1)
        if !isRoomGame {
            // 사람마다 파티 선택에서 고른 아바타를 쓴다
            // (41회차). 저장값이 없는 사람/컴퓨터는 기존
            // 자리 순서 배정으로 폴백한다.
            let saved = humanAvatarIndicesRaw
                .split(separator: ",")
                .compactMap { Int($0) }
            if let engine,
               engine.players.indices.contains(playerID),
               engine.players[playerID].kind == .human {
                let order = engine.players[..<playerID]
                    .filter { $0.kind == .human }.count
                if saved.indices.contains(order) {
                    return min(max(0, saved[order]),
                               count - 1)
                }
            }
            return (mine + playerID) % count
        }
        if playerID == localPlayerID { return mine }
        let others = (0..<count).filter { $0 != mine }
        let order = playerID < localPlayerID
            ? playerID : playerID - 1
        return others[order % others.count]
    }

    @ViewBuilder
    private func playerCard(_ engine: GameEngine,
                            player: PlayerState,
                            height: CGFloat) -> some View {
        let isWinner = engine.winner == player.id
        let isCurrent = engine.currentPlayer == player.id
            || isWinner
        // 카드 높이가 아바타 틀+이름 바보다 작으면
        // (스마트폰 4명 열) 아바타만 그만큼 줄여
        // 얼굴이 이름 바에 가려지지 않게 한다.
        let avatarScale = min(
            phoneUIScale,
            max(0.5, (height - 13 * phoneUIScale) / 78))
        ZStack(alignment: .topLeading) {
            // 원본 아바타 틀(avatar.spr 프레임 31, 92x92
            // 테두리)을 몸 높이에 맞춰 92x78로 줄인다.
            DiceResourceImage(entry: "IMG/avatar.spr", frame: 31)
                .frame(width: 92 * avatarScale,
                       height: 78 * avatarScale)
                .offset(
                    x: (96 * phoneUIScale
                        - 92 * avatarScale) / 2, y: 0)
            // 치비 머리(OBS 1187, 아바타 순서와 같은
            // 14종)를 틀 안에 원본 크기로 둔다. 없으면
            // SAva/초상/OBS로 폴백한다.
            Group {
                if let f = store.avatarPanelFrame(
                    index: avatarIndex(for: player.id)) {
                    // 사용자가 2x 업스케일링한 PNG를 원본
                    // 표시 크기와 앵커 그대로 둔다.
                    Image(uiImage: f.image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: CGFloat(f.width),
                               height: CGFloat(f.height))
                        .offset(
                            x: CGFloat(f.anchorX)
                                + CGFloat(f.width) / 2,
                            y: CGFloat(f.anchorY)
                                + CGFloat(f.height) / 2)
                        .frame(width: CGFloat(f.width),
                               height: CGFloat(f.height))
                } else if store.objectFrame(
                    objectID: 1187,
                    frameIndex: avatarIndex(for: player.id)) != nil {
                    OriginalOBSImage(
                        objectID: 1187,
                        frame: avatarIndex(for: player.id),
                        useAnchor: true)
                } else if let avatar = store.avatarImage(
                    index: avatarIndex(for: player.id)) {
                    Image(uiImage: avatar)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                        .frame(width: 75, height: 70)
                } else if let portrait = store.chessmanPortrait(player.leader) {
                    Image(uiImage: portrait)
                        .resizable()
                        .interpolation(
                            portrait.scale > 1 ? .high : .none)
                        .scaledToFit()
                        .frame(width: 75, height: 70)
                } else if let frame = store.chessmanFrame(player.leader) {
                    Image(uiImage: frame.image)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                        .frame(width: 75, height: 70)
                } else {
                    Rectangle().fill(DiceTheme.panel)
                        .frame(width: 75, height: 70)
                }
            }
            // 원본 치비 아바타(OBS 1187 14종)는 전부
            // 왼쪽을 보는 방향이다. 오른쪽 열(2P·4P…)은
            // 원본 그대로 왼쪽을 봐 상대를 마주보지만,
            // 왼쪽 열(1P·3P…)은 거울상으로 뒤집어야
            // 오른쪽을 봐 서로 마주본다(avatar-panels.png,
            // 2026-12-21 사용자 지적). 배지·이름 바는
            // 뒤집지 않는다.
            .scaleEffect(x: (player.id % 2 == 0 ? -1 : 1)
                             * avatarScale,
                         y: avatarScale)
            .frame(width: 96 * phoneUIScale,
                   height: 78 * avatarScale,
                   alignment: .center)
            // 1P~8P 배지와 CL 배지는 원본 크기 그대로다.
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    // 배지 프레임은 폭·앵커가 제각각이라
                    // 28x17 틀에 늘리지 않고 원본 크기에
                    // 앵커 오프셋만 적용한다.
                    OriginalSpriteImage(
                        entry: "IMG/avatar.spr",
                        frame: player.id)
                        .offset(
                            x: CGFloat(store.uiFrame(
                                entry: "IMG/avatar.spr",
                                frame: player.id)?.anchorX ?? 0),
                            y: CGFloat(store.uiFrame(
                                entry: "IMG/avatar.spr",
                                frame: player.id)?.anchorY ?? 0))
                        .frame(width: 28, height: 17,
                               alignment: .topLeading)
                    if store.uiFrame(entry: "IMG/avatar.spr",
                                     frame: player.id) == nil {
                        Text("\(player.id + 1)P")
                            .font(.system(size: 15, weight: .heavy))
                            .foregroundStyle(.white)
                            .shadow(color: .black, radius: 2)
                    }
                }
                OriginalSpriteImage(
                    entry: "IMG/avatar.spr", frame: 8)
                    .offset(
                        x: CGFloat(store.uiFrame(
                            entry: "IMG/avatar.spr",
                            frame: 8)?.anchorX ?? 0),
                        y: CGFloat(store.uiFrame(
                            entry: "IMG/avatar.spr",
                            frame: 8)?.anchorY ?? 0))
                    .frame(width: 21, height: 31,
                           alignment: .topLeading)
            }
            .padding(.leading, 4)
            .padding(.top, 4)
            .scaleEffect(avatarScale, anchor: .topLeading)
            // 색 점(avatar.spr 프레임 23~30).
            DiceResourceImage(entry: "IMG/avatar.spr",
                              frame: 23 + player.id)
                .frame(width: 8 * avatarScale,
                       height: 8 * avatarScale)
                .offset(x: 96 * phoneUIScale
                            - 12 * avatarScale,
                        y: 4 * avatarScale)
            // 이름 색 바(avatar.spr #15~22, 88x13 원본).
            // 바를 64로 줄인 채 글자 틀만 86으로 두면
            // ZStack 가운데 정렬 때문에 글자가 왼쪽으로
            // 밀려 첫 글자가 잘린다(2026-12-27 실기기
            // 사진, 오른쪽 '컴퓨터 1'). 원본 폭 88로
            // 되돌리고 왼쪽 정렬로 고정한다. 오프셋 4와
            // 합쳐 92라 열 폭 96 안에 들어간다.
            ZStack(alignment: .leading) {
                DiceResourceImage(entry: "IMG/avatar.spr",
                                  frame: 15 + player.id)
                    .frame(width: 88 * phoneUIScale,
                                   height: 13 * phoneUIScale)
                if store.uiFrame(entry: "IMG/avatar.spr",
                                 frame: 15 + player.id) == nil {
                    Rectangle().fill(playerColor(player.id))
                        .frame(width: 88 * phoneUIScale,
                                   height: 13 * phoneUIScale)
                }
                Text(player.displayName.isEmpty
                     ? "플레이어 \(player.id + 1)" : player.displayName)
                    // 이름 바 글자를 키우고 덜 줄인다
                    // (204회차 16번, 210회차 18번, 223회차 17번).
                    // 이름 바 글자를 더 키우고 덜 줄인다(228회차 18번).
                    .font(.system(size: 13 * phoneUIScale,
                                  weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(width: 84 * phoneUIScale,
                           alignment: .leading)
                    .padding(.leading, 2 * phoneUIScale)
            }
            .frame(width: 88 * phoneUIScale,
                   height: 13 * phoneUIScale,
                   alignment: .leading)
            .offset(x: 4 * phoneUIScale,
                    y: height - 13 * phoneUIScale)
        }
        // ZStack 자체 높이는 아바타 틀 78이라, 카드
        // 높이 틀에 가운데 정렬하면 전체가 아래로
        // 밀려 이름 바 아랫부분이 잘린다(2026-12-21
        // 실기기 사진). 위쪽에 붙여 이름 바가 카드
        // 맨 아래에 온전히 들어가게 한다.
        .frame(width: 96 * phoneUIScale, height: height,
               alignment: .topLeading)
        .overlay(Rectangle().stroke(
            isCurrent ? DiceTheme.pink : Color.clear,
            lineWidth: 3))
        .clipped()
        .accessibilityLabel(
            "\(player.id + 1)P \(player.displayName.isEmpty ? "플레이어 \(player.id + 1)" : player.displayName)\(player.team.map { ", 팀 \($0 + 1)\(engine.players.indices.contains(localPlayerID) && engine.players[localPlayerID].team == $0 ? ", 아군" : ", 상대")" } ?? "")\(isWinner ? ", 승리" : (isCurrent ? ", 현재 차례" : ""))")
    }

    // 왼쪽 카드 손패. 원본은 아바타 기둥(96) 바로
    // 오른쪽에 붙지만(board-screen.png, video4),
    // 기둥 끝에 붙인 상단 장식(폭 41)과 겹치지 않게
    // 장식 오른쪽 끝(137)부터 둔다
    // (2027-01-01 사용자 지시).
    // 기울기는 CRD 프레임 1에 구워져 있어 추가
    // 회전을 하지 않는다.
    @ViewBuilder
    private func cardHandStrip(_ engine: GameEngine) -> some View {
        let cards = engine.players[localPlayerID].cards
        if !cards.isEmpty {
            Group {
                if cardHandEntrySettled {
                    // 242-1: 진입 2초 뒤에는 정지 그림이라
                    // 30fps TimelineView를 돌리지 않는다.
                    cardHandContent(engine, entryProgress: 1)
                } else {
                    TimelineView(.animation(
                        minimumInterval: boardAnimationInterval)) { timeline in
                        // 보드 진입: 손패는 약 2초에 최종
                        // 위치에 불투명하게 한 번에 나타난다
                        // (video4). 미끄러짐·페이드는 없다.
                        let entryElapsed =
                            boardEntryStartedAt.map {
                                timeline.date
                                    .timeIntervalSince($0)
                            } ?? 99
                        cardHandContent(
                            engine,
                            entryProgress: entryElapsed >= 2.0
                                ? 1 : 0)
                    }
                }
            }
            .task(id: boardEntryStartedAt) {
                guard let started = boardEntryStartedAt else {
                    cardHandEntrySettled = true
                    return
                }
                let remaining = 2.0
                    - Date().timeIntervalSince(started)
                if remaining > 0 {
                    cardHandEntrySettled = false
                    try? await Task.sleep(nanoseconds:
                        UInt64(remaining * 1_000_000_000))
                    if Task.isCancelled { return }
                }
                cardHandEntrySettled = true
            }
        }
    }

    @ViewBuilder
    private func cardHandContent(
        _ engine: GameEngine, entryProgress: Double
    ) -> some View {
        let cards = engine.players[localPlayerID].cards
        VStack(spacing: 0) {
            ForEach(Array(cards.prefix(5).enumerated()),
                    id: \.offset) { index, card in
                Button {
                    if !isAnimating, entryInputUnlocked {
                        showingCards = true
                    }
                } label: {
                    if let frame = store.cardFrame(id: card.id, frame: 1) {
                        Image(uiImage: frame.image)
                            .resizable()
                            .interpolation(
                                frame.decodedPixelScale > 1
                                    ? .high : .none)
                            .frame(width: 57, height: 70)
                            .offset(y: CGFloat(index) * -20)
                    } else {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(.white)
                            .frame(width: 57, height: 70)
                            .offset(y: CGFloat(index) * -20)
                    }
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .allowsHitTesting(entryProgress > 0)
                .accessibilityHidden(entryProgress == 0)
                .accessibilityLabel("카드 \(card.name)")
                .accessibilityHint("카드 목록을 연다")
            }
        }
        .scaleEffect(phoneUIScale, anchor: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .topLeading)
        .padding(.leading, 137 * phoneUIScale + 6)
        .padding(.top, 14 * phoneUIScale)
        .opacity(entryProgress)
    }

    // 맵 ROLL 버튼 (OBS 1177 파란 주사위). 사진처럼 오른쪽
    // 플레이어 열 왼쪽,
    // 보드 아래쪽에 둔다. 내 차례에 굴릴 때만 눌린다.
    @ViewBuilder
    private func rollButtonOverlay(_ engine: GameEngine) -> some View {
        let awaitingRoll: Bool = {
            if case .awaitingRoll = engine.phase { return true }
            return false
        }()
        let canRoll = !isAnimating && canDecide
            && engine.currentPlayer == localPlayerID && awaitingRoll
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button {
                    guard canRoll else { return }
                    let unit = min(
                        selectedUnit,
                        engine.players[localPlayerID].units.count - 1)
                    apply(.roll(unit: unit))
                } label: {
                    // 맵 ROLL도 전투 ROLL처럼 비활성/눌림 때
                    // 흐려지지 않는다. 입력만 막는다.
                    RollButtonImage(
                        kind: .map,
                        animated: canRoll && !reduceMotion,
                        frameInterval: rollBannerFrameInterval)
                }
                .buttonStyle(UndimmedButtonStyle())
                .hoverEffect(.highlight)
                .allowsHitTesting(canRoll)
                .accessibilityLabel("주사위 굴리기")
                .accessibilityHint(canRoll
                    ? "주사위를 굴린다" : "지금은 굴릴 수 없어")
                .scaleEffect(phoneUIScale,
                             anchor: .bottomTrailing)
            }
        }
        .padding(.trailing, 183 * phoneUIScale)
        .padding(.bottom, 38 * phoneUIScale)
    }

    // 하단 왼쪽 미니맵. minimap.bmp(172x152) 틀에 칸/말 점,
    // 현재 카메라 시야(빨간 틀)와 현재 말 표시를 얹는다.
    // 탭하면 전체 보기와 줌인 말 보기를 오간다.
    private var minimapSummary: String {
        guard let engine = presentationEngine, let graph else {
            return "미니맵"
        }
        let parts = engine.players.map { player in
            let nodes = player.units.map { unit in
                let node = graph.node(unit.position)
                return "좌표 \(node.x),\(node.y)"
            }.joined(separator: " ")
            return "\(player.id + 1)P \(player.displayName) \(nodes)"
        }
        return "미니맵 " + parts.joined(separator: ", ")
            + (overviewMode ? ", 전체 보기" : ", 말 보기")
    }

    // 246-4: 미니맵 탭/드래그 위치로 카메라를 옮긴다.
    // 캔버스와 같은 inset/tileScale/origin 역산이다.
    private func moveCameraFromMinimap(
        location: CGPoint, height: CGFloat) {
        guard let mapData else { return }
        let inset = CGRect(x: 8, y: 30, width: 172 - 16,
                           height: height - 38)
        let tileScale = min(
            inset.width / CGFloat(max(1, mapData.width - 1)),
            inset.height / CGFloat(max(1, mapData.height - 1)))
        guard tileScale > 0 else { return }
        let originX = inset.midX - tileScale
            * CGFloat(max(0, mapData.width - 1)) / 2
        let originY = inset.midY - tileScale
            * CGFloat(max(0, mapData.height - 1)) / 2
        let gridX = min(
            max((location.x - originX) / tileScale, 0),
            CGFloat(max(0, mapData.width - 1)))
        let gridY = min(
            max((location.y - originY) / tileScale, 0),
            CGFloat(max(0, mapData.height - 1)))
        let center = CGPoint(
            x: (gridX - gridY) * 104,
            y: (gridX + gridY) * 40.5)
        minimapDragInProgress = true
        hasAdjustedView = true
        followSuspended = true
        let displayedScale = displayedCameraScale(now: Date())
        cameraAnimationStartedAt = nil
        scale = overviewMode
            ? max(fitScale, defaultCameraScale) : displayedScale
        overviewMode = false
        scaleStart = scale
        let desired = cameraOffset(
            for: center, scaleValue: scale)
        offset = desired
        dragStart = desired
        // 구간 연출 중이면 팬 델타로 들고 간다(246-1).
        if let interpolated =
            segmentInterpolatedOffset(now: Date()) {
            segmentCameraUserDelta = CGSize(
                width: desired.width - interpolated.width,
                height: desired.height - interpolated.height)
        }
    }

    @ViewBuilder
    private func minimapView(height: CGFloat) -> some View {
        // 244-1: 색상 없이 구분/대비 증가 시 모양·글자로
        // 타일 종류를 가르고 시야 틀도 타일과 구분한다.
        let minimapDifferentiate = differentiateWithoutColor
            || colorSchemeContrast == .increased
        ZStack {
            DiceResourceImage(entry: "IMG/minimap.bmp")
                .frame(width: 172, height: height)
                .clipped()
                .accessibilityLabel(minimapSummary)
            if store.uiImage(entry: "IMG/minimap.bmp") == nil {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        // 폴백 머리글을 키운다(210회차 19번).
                        Text("미니맵")
                            // 폴백 머리글을 더 키운다(223회차 18번).
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 76, height: 28)
                            .background(DiceTheme.panel)
                        Text("체스맨정보")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(DiceTheme.accent)
                            .frame(width: 96, height: 28)
                            .background(DiceTheme.panelDark)
                    }
                    Spacer()
                }
            }
            if let mapData, let graph {
                Canvas { context, size in
                    let inset = CGRect(x: 8, y: 30,
                                       width: size.width - 16,
                                       height: size.height - 38)
                    // 타일 간격은 맵 크기와 무관하게
                    // 가로/세로 같은 배율로 맞춘다.
                    let tileScale = min(
                        inset.width
                            / CGFloat(max(1, mapData.width - 1)),
                        inset.height
                            / CGFloat(max(1, mapData.height - 1)))
                    let originX = inset.midX - tileScale
                        * CGFloat(max(0, mapData.width - 1)) / 2
                    let originY = inset.midY - tileScale
                        * CGFloat(max(0, mapData.height - 1)) / 2
                    func point(x: CGFloat, y: CGFloat) -> CGPoint {
                        CGPoint(x: originX + tileScale * x,
                                y: originY + tileScale * y)
                    }
                    for y in 0..<mapData.height {
                        for x in 0..<mapData.width
                        where !mapData.cells[y * mapData.width + x].isEmpty {
                            let c = point(x: CGFloat(x), y: CGFloat(y))
                            // 타일 종류별 색으로 촘촘히 채운다.
                            let kind = TileKind(tileName: mapData.cells[y * mapData.width + x])
                            let color: Color = {
                                switch kind {
                                case .start: return .green
                                case .goal: return .yellow
                                case .jail, .curse, .doa, .arena: return .red
                                case .warp1, .warp3, .warp4: return .cyan
                                case .ability, .soulPool, .blessing, .clover: return .pink
                                case .box, .randomOnce, .randomEvery: return .orange
                                case .cup, .sword, .wand, .disk: return .purple
                                default: return Color(red: 0.55, green: 0.75, blue: 0.45)
                                }
                            }()
                            if minimapDifferentiate {
                                let marker: String = {
                                    switch kind {
                                    case .start: return "S"
                                    case .goal: return "G"
                                    case .jail, .curse, .doa,
                                         .arena: return "!"
                                    case .warp1, .warp3,
                                         .warp4: return "W"
                                    case .ability: return "A"
                                    case .soulPool, .blessing,
                                         .clover: return "+"
                                    case .box: return "B"
                                    case .randomOnce,
                                         .randomEvery: return "?"
                                    case .cup: return "C"
                                    case .sword: return "X"
                                    case .wand: return "M"
                                    case .disk: return "D"
                                    default: return ""
                                    }
                                }()
                                let r: CGFloat = 3.5
                                let path: Path = {
                                    switch kind {
                                    case .start, .warp1, .warp3,
                                         .warp4:
                                        return Path(ellipseIn: CGRect(
                                            x: c.x - r, y: c.y - r,
                                            width: r * 2,
                                            height: r * 2))
                                    case .goal:
                                        var path = Path()
                                        path.move(to: CGPoint(
                                            x: c.x, y: c.y - r))
                                        path.addLine(to: CGPoint(
                                            x: c.x + r, y: c.y))
                                        path.addLine(to: CGPoint(
                                            x: c.x, y: c.y + r))
                                        path.addLine(to: CGPoint(
                                            x: c.x - r, y: c.y))
                                        path.closeSubpath()
                                        return path
                                    case .jail, .curse, .doa,
                                         .arena:
                                        var path = Path()
                                        path.move(to: CGPoint(
                                            x: c.x, y: c.y - r))
                                        path.addLine(to: CGPoint(
                                            x: c.x + r,
                                            y: c.y + r))
                                        path.addLine(to: CGPoint(
                                            x: c.x - r,
                                            y: c.y + r))
                                        path.closeSubpath()
                                        return path
                                    case .soulPool, .blessing,
                                         .clover:
                                        let a = r / 3
                                        var path = Path()
                                        path.move(to: CGPoint(
                                            x: c.x - a, y: c.y - r))
                                        path.addLine(to: CGPoint(
                                            x: c.x + a, y: c.y - r))
                                        path.addLine(to: CGPoint(
                                            x: c.x + a, y: c.y - a))
                                        path.addLine(to: CGPoint(
                                            x: c.x + r, y: c.y - a))
                                        path.addLine(to: CGPoint(
                                            x: c.x + r, y: c.y + a))
                                        path.addLine(to: CGPoint(
                                            x: c.x + a, y: c.y + a))
                                        path.addLine(to: CGPoint(
                                            x: c.x + a, y: c.y + r))
                                        path.addLine(to: CGPoint(
                                            x: c.x - a, y: c.y + r))
                                        path.addLine(to: CGPoint(
                                            x: c.x - a, y: c.y + a))
                                        path.addLine(to: CGPoint(
                                            x: c.x - r, y: c.y + a))
                                        path.addLine(to: CGPoint(
                                            x: c.x - r, y: c.y - a))
                                        path.addLine(to: CGPoint(
                                            x: c.x - a, y: c.y - a))
                                        path.closeSubpath()
                                        return path
                                    case .cup, .sword, .wand,
                                         .disk:
                                        var path = Path()
                                        for index in 0..<5 {
                                            let angle = -Double.pi / 2
                                                + Double(index)
                                                * 2 * Double.pi / 5
                                            let point = CGPoint(
                                                x: c.x + r * CGFloat(
                                                    cos(angle)),
                                                y: c.y + r * CGFloat(
                                                    sin(angle)))
                                            if index == 0 {
                                                path.move(to: point)
                                            } else {
                                                path.addLine(
                                                    to: point)
                                            }
                                        }
                                        path.closeSubpath()
                                        return path
                                    default:
                                        return Path(CGRect(
                                            x: c.x - r, y: c.y - r,
                                            width: r * 2,
                                            height: r * 2))
                                    }
                                }()
                                context.fill(
                                    path,
                                    with: .color(
                                        color.opacity(0.95)))
                                context.stroke(
                                    path, with: .color(.black),
                                    lineWidth: 1)
                                if !marker.isEmpty,
                                   tileScale >= 6.5 {
                                    context.draw(
                                        Text(marker)
                                            .font(.system(
                                                size: 6,
                                                weight: .heavy))
                                            .foregroundColor(.black),
                                        at: c)
                                }
                            } else {
                                context.fill(
                                    Path(CGRect(
                                        x: c.x - 2, y: c.y - 2,
                                        width: 4, height: 4)),
                                    with: .color(
                                        color.opacity(0.95)))
                            }
                        }
                    }
                    // 현재 카메라 시야: 원본처럼 축에 평행한
                    // 작은 빨간 직사각형이다.
                    if !overviewMode {
                        let bounds = boardBounds(mapData)
                        // 보간된 카메라 위치를 써서 시야
                        // 틀이 점프하지 않게 한다.
                        let liveOffset = liveCameraOffset(now: Date())
                        let liveScale = max(
                            displayedCameraScale(now: Date()),
                            0.01)
                        let center = CGPoint(
                            x: bounds.midX - liveOffset.width / liveScale,
                            y: bounds.midY - liveOffset.height / liveScale)
                        func gridPoint(_ p: CGPoint) -> CGPoint {
                            let a = p.x / 104
                            let b = p.y / 40.5
                            return point(x: (a + b) / 2, y: (b - a) / 2)
                        }
                        let c = gridPoint(center)
                        let w = max(28, viewSize.width / liveScale / 12)
                        let h = max(22, viewSize.height / liveScale / 12)
                        let framePath = Path(CGRect(
                            x: c.x - w / 2, y: c.y - h / 2,
                            width: w, height: h))
                        if minimapDifferentiate {
                            // 빨강 타일 위에서도 섞이지 않게
                            // 검은 외곽+흰 점선으로 그린다.
                            context.stroke(
                                framePath, with: .color(.black),
                                lineWidth: 4)
                            context.stroke(
                                framePath, with: .color(.white),
                                style: StrokeStyle(
                                    lineWidth: 2.5,
                                    dash: [6, 3]))
                        } else {
                            context.stroke(
                                framePath, with: .color(.red),
                                lineWidth: 1.5)
                        }
                    }
                    if let engine = presentationEngine {
                        for player in engine.players {
                            for unit in player.units {
                                var ref = displayPositions[
                                    PawnKey(player: player.id,
                                            unitID: unit.id)]
                                    ?? unit.position
                                if let segment = activeSegment,
                                   segment.key == PawnKey(
                                    player: player.id,
                                    unitID: unit.id),
                                   segment.fade || segment.bigFade,
                                   segment.progress(at: Date())
                                    >= (segment.bigFade ? 0.45 : 0.30),
                                   let toRef = segment.toRef {
                                    ref = toRef
                                }
                                let node = graph.node(ref)
                                let c = point(x: CGFloat(node.x),
                                              y: CGFloat(node.y))
                                // 플레이어 색으로 구분하고
                                // 현재 말은 흰 링, 내 말은 크게
                                // 표시한다(184회차 16번).
                                let isCurrent = presentationEngine?
                                    .currentPlayer == player.id
                                let dot: CGFloat = player.id
                                    == localPlayerID ? 6 : 4
                                context.fill(
                                    Path(CGRect(
                                        x: c.x - dot / 2,
                                        y: c.y - dot / 2,
                                        width: dot, height: dot)),
                                    with: .color(playerColor(player.id)))
                                if isCurrent {
                                    context.stroke(
                                        Path(CGRect(
                                            x: c.x - 5, y: c.y - 5,
                                            width: 10, height: 10)),
                                        with: .color(.white),
                                        lineWidth: 1.5)
                                }
                                if minimapDifferentiate {
                                    context.draw(
                                        Text("\(player.id + 1)")
                                            .font(.system(
                                                size: 7,
                                                weight: .heavy))
                                            .foregroundColor(.black),
                                        at: c)
                                }
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
                .hoverEffect(.highlight)
                // 246-4: 미니맵 탭/드래그로 카메라 이동.
                // 위쪽 탭 버튼은 오버레이라 그대로 눌린다.
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($minimapGestureActive) {
                            _, state, _ in
                            state = true
                        }
                        .onChanged { value in
                            moveCameraFromMinimap(
                                location: value.location,
                                height: height)
                        }
                        .onEnded { _ in
                            finishMinimapDragGesture()
                        })
            }
        }
        .onChange(of: minimapGestureActive) { active in
            if !active { finishMinimapDragGesture() }
        }
        .overlay(alignment: .top) {
            HStack(spacing: 0) {
                Button {
                    // 체스맨정보에서 돌아올 때는 탭 전환만
                    // 하고, 미니맵 탭을 다시 누를 때만
                    // 전체보기를 오간다.
                    if showingChessmanInfo {
                        showingChessmanInfo = false
                    } else {
                        toggleOverview()
                    }
                } label: {
                    DiceResourceImage(entry: "IMG/minipanel.spr", frame: showingChessmanInfo ? 0 : 1)
                        .frame(width: 75, height: 20)
                        .hitArea(width: 75, height: 44,
                                 layoutWidth: 75, layoutHeight: 20)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel("미니맵")
                .accessibilityHint(showingChessmanInfo
                    ? "미니맵으로 돌아간다"
                    : (overviewMode
                        ? "다시 누르면 말 보기로 돌아간다"
                        : "다시 누르면 전체 보기로 바꾼다"))
                .accessibilityAddTraits(
                    showingChessmanInfo ? [] : .isSelected)
                Button { showingChessmanInfo.toggle() } label: {
                    DiceResourceImage(entry: "IMG/minipanel.spr", frame: showingChessmanInfo ? 3 : 2)
                        .frame(width: 75, height: 20)
                        .hitArea(width: 75, height: 44,
                                 layoutWidth: 75, layoutHeight: 20)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel("체스맨정보")
                .accessibilityAddTraits(
                    showingChessmanInfo ? .isSelected : [])
            }
            // minipanel.spr 탭(75x20 두 개)은 minimap.bmp에
            // 이미 그려진 탭 위에 겹쳐 얹는다. 가운데
            // 정렬하면 x 11에서 시작해 원본 탭(x 5, y 3)과
            // 6px 어긋나 왼쪽 모서리 조각이 겹쳐
            // 튀어나온다(2026-12-24 실기기 캡처).
            // 원본 탭 자리에 정확히 맞춘다.
            .padding(.leading, 5)
            .padding(.top, 3)
            .frame(width: 172, height: height,
                   alignment: .topLeading)
        }
        .overlay {
            if showingChessmanInfo, let engine = presentationEngine {
                chessmanInfoPanel(engine)
            }
        }
        .frame(width: 172, height: height)
        .clipped()
    }

    // 하단 오른쪽 어빌리티 칸. selector.bmp(222x152) 틀 위에
    // 자기 선택 말의 체스맨 2칸을 사진처럼 나란히 둔다.
    // 왼쪽 아이콘 열의 돋보기는 전체 보기, 화살표는 말 중심.
    @ViewBuilder
    private func selectorPanel(height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            DiceResourceImage(entry: "IMG/selector.bmp")
                .frame(width: 222, height: height)
                .clipped()
            if store.uiImage(entry: "IMG/selector.bmp") == nil {
                Rectangle().stroke(DiceTheme.panelLight.opacity(0.7),
                                   lineWidth: 1)
            }
            // 왼쪽 아이콘 열 (원작 아이콘 위에 투명 버튼)
            VStack(spacing: 6) {
                Button { toggleOverview() } label: {
                    Color.clear.frame(width: 28, height: 28)
                        .hitArea(width: 44, height: 44,
                                 layoutWidth: 28, layoutHeight: 28,
                                 hitOffsetX: -6)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel(overviewMode ? "말 보기" : "전체 보기")
                Button {
                    followSuspended = false
                    overviewMode = false
                    focusCurrentPawn(resetScale: true, animated: true)
                } label: {
                    Color.clear.frame(width: 28, height: 28)
                        .hitArea(width: 44, height: 44,
                                 layoutWidth: 28, layoutHeight: 28,
                                 hitOffsetX: -6)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel("현재 말로 돌아가기")
            }
            .offset(x: 1, y: 24)
            if let engine = presentationEngine {
                let player = engine.players[abilityPanelPlayerID]
                // ABILITY 칸은 선택한 말의 합류 멤버만이 아니라
                // 자기 파티 체스맨을 보여준다. 두 명을 넣으면
                // 합류 전이어도 두 칸에 모두 나온다(빌드 #37
                // 피드백). 원작 틀은 2칸이라 앞의 두 명까지다.
                let members = player.roster
                // selector.bmp 222x152: 92x72 칸 2x2 원점
                // (38,8) 추정(38+184=222, 8+144=152).
                VStack(spacing: 0) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(0..<2, id: \.self) { column in
                                let slot = row * 2 + column
                                abilitySlot(
                                    member: slot < members.count
                                        ? members[slot] : nil,
                                    gauge: slot < members.count
                                        ? player.gaugePercent(
                                            member: members[slot]) : 0,
                                    mapAttribute:
                                        engine.mapAttribute)
                            }
                        }
                    }
                }
                .offset(x: 38, y: 8)
            }
        }
        .frame(width: 222, height: height)
        .clipped()
    }

    // 아이콘은 멤버 속성이 아니라 맵 속성을 따른다
    // (video4: 속성 서로 다른 세 슬롯 모두 S, 맵 속성
    // SWORD). 밝은 짝 프레임은 만충 표시가 아니므로
    // 게이지로 바꾸지 않는다. 디스크/무속성 대응
    // 프레임은 미확정이라 빈 칸 6을 쓴다(추정).
    private func abilitySelectorFrame(
        member: Chessman?, mapAttribute: ChessmanAttribute
    ) -> Int {
        guard member != nil else { return 6 }
        switch mapAttribute {
        // 맵 속성 확정 전(.none)에도 원본 영상 시작부터
        // 주황 S 아이콘이 보인다(video4 0.96초). 디스크
        // 아이콘은 미확정이라 빈 칸을 유지한다.
        case .sword, .none: return 0
        case .cup: return 2
        case .wand: return 4
        case .disk: return 6
        }
    }

    // 우측 하단 ABILITY 칸의 체스맨이 속한 말 번호.
    // 칸 표시 주체가 지금 조작하는 사람일 때만 바꾼다.
    // 사람끼리 전투에서 공격 측 칸을 보여주는 동안
    // 방어 측 선택 말이 바뀌면 안 된다.
    private func abilitySlotUnitIndex(
        member: Chessman
    ) -> Int? {
        guard abilityPanelPlayerID == localPlayerID,
              let engine,
              engine.players.indices.contains(localPlayerID)
        else { return nil }
        return engine.players[localPlayerID].units
            .firstIndex { $0.members.contains(member) }
    }

    // 우측 하단 칸은 눌리는 자리가 둘로 나뉜다
    // (원본 selector 칸, 2026-12-22 사용자 정정).
    // 체스맨 이미지를 누르면 그 체스맨의 말로
    // 바꾸기만 하고 어빌리티는 발동하지 않는다.
    // 자기 차례 굴리기 전 단계에서만 바꾼다.
    private func tapChessmanImage(member: Chessman) {
        guard !isAnimating, canDecide, let engine,
              case .awaitingRoll(let player) = engine.phase,
              player == localPlayerID,
              let index = abilitySlotUnitIndex(member: member)
        else { return }
        selectedUnit = index
    }

    // ABILITY 글자 바를 눌러야 그 체스맨 어빌리티가
    // 발동된다. 발동할 수 있을 때(게이지 만충·역할
    // 위치 일치)만 그 말을 활성으로 바꾸고 바로
    // 발동한다. FreeWarp/ExWarp처럼 목적지 칸수를
    // 골라야 하는 어빌리티만 칸수 선택 창을 연다.
    private func tapAbilityBar(member: Chessman) {
        guard !isAnimating, canDecide, let engine,
              case .awaitingRoll(let player) = engine.phase,
              player == localPlayerID,
              let index = abilitySlotUnitIndex(member: member),
              engine.canUseAbility(
                player: localPlayerID, unit: index,
                member: member)
        else { return }
        selectedUnit = index
        if member.ability?.parameterRange != nil {
            showingAbilities = true
        } else {
            apply(.useAbility(memberID: member.id,
                              unit: index, parameter: 0))
        }
    }

    private var canSwitchUnitNow: Bool {
        guard !isAnimating, canDecide, let engine,
              case .awaitingRoll(let player) = engine.phase
        else { return false }
        return player == localPlayerID
    }

    @ViewBuilder
    private func abilitySlot(
        member: Chessman?, gauge: Int,
        mapAttribute: ChessmanAttribute = .none
    ) -> some View {
        // 눌리는 자리는 둘이다. 위 체스맨 이미지
        // (92x56)는 말 바꾸기, 아래 ABILITY 바
        // (92x16)는 어빌리티 발동이다.
        ZStack(alignment: .top) {
                // 원본 ABILITY 칸 틀은 IMG/selector.spr
                // 92x72다(S/P/달 아이콘 + 아래 ABILITY
                // 띠). 직접 그린 사각형으로 대체하지
                // 않는다(ability-panel.png 대조).
                // 프레임-속성 대응은 추정이다
                // (UI_RESOURCES.md): 검 0, 컵 2, 완드 4,
                // 그 외 빈 칸 6. 게이지 100%면 밝은
                // 짝 프레임(+1)을 쓴다.
                DiceResourceImage(
                    entry: "IMG/selector.spr",
                    frame: abilitySelectorFrame(
                        member: member,
                        mapAttribute: mapAttribute))
                    .scaledToFill()
                    .frame(width: 92, height: 72)
                if store.uiFrame(entry: "IMG/selector.spr",
                                 frame: 0) == nil {
                    Rectangle().fill(
                        DiceTheme.panelDark.opacity(0.55))
                }
                if let member {
                    VStack(spacing: 0) {
                        // 체스맨은 전신이 아니라 상반신만
                        // 보인다(ability-panel.png). 원본
                        // (video4 살라딘 43x80/셰라자드
                        // 39x67/버몬트 49x76 대조)은 OBS
                        // 앞모습 프레임을 원본 크기(1배)로
                        // 칸 가운데에 두고 윗변을 칸 위에서
                        // 12px 내려, ABILITY 띠 위 56px에서
                        // 잘라 다리를 띠 아래로 숨긴다.
                        // 92x96에 맞춰 키우면(살라딘 1.2배,
                        // 셰라자드 1.43배) 머리가 칸 윗변에
                        // 붙고 몸이 옆으로 퍼져 칸 밖으로
                        // 튀어나와 보인다. 넓은 프레임만
                        // 너비 76px(양옆 여백 8px)로 줄여
                        // 어느 체스맨도 칸 안에 들어간다.
                        Button {
                            tapChessmanImage(member: member)
                        } label: {
                        Group {
                            if let frame = store.chessmanFrame(member) {
                                // 베라모드(각성) OBS 507 앞모습
                                // 첫 프레임은 오라 포함 59x111이고
                                // 캐릭터 본체(41x77)는 프레임
                                // 위에서 27px 아래에서 시작한다.
                                // 다른 체스맨 기준(기존 베라모드
                                // 27x79, 살라딘 43x80: 원본 크기
                                // 1배, 머리 윗변 칸 위 12px)에
                                // 맞추려면 오라 높이로 줄이지
                                // 말고 1배로 두고 프레임 윗변을
                                // -15px에 둬 캐릭터 머리가 12px에
                                // 오게 한다. 오라 윗부분만 칸
                                // 위에서 잘리고 양옆 오라는 남는다.
                                // 그 밖의 높은 프레임은 높이
                                // 92px 기준으로 줄인다.
                                // 나야트레이 OBS 509 앞모습
                                // 첫 프레임은 42x88로 살라딘
                                // 43x80·셰라자드 39x67·버몬트
                                // 49x76보다 키가 커서, 같은
                                // 윗변 12px이면 상반신이 덜
                                // 보인다. 사용자 지시로
                                // 무기 끝은 프레임 윗변
                                // (y=0)에 있어, 사용자 지시로
                                // 무기 끝이 칸 윗변에 닿기
                                // 직전인 1px 아래에 둔다.
                                let awakened = member.obsID == "507"
                                let nayatrei = member.obsID == "509"
                                let scale = awakened
                                    ? min(1, 76 / CGFloat(
                                        max(1, frame.width)))
                                    : min(
                                        1, 76 / CGFloat(
                                            max(1, frame.width)),
                                        92 / CGFloat(
                                            max(1, frame.height)))
                                Image(uiImage: frame.image)
                                    .resizable()
                                    .interpolation(.none)
                                    .frame(
                                        width: CGFloat(frame.width)
                                            * scale,
                                        height: CGFloat(frame.height)
                                            * scale)
                                    .offset(y: awakened ? -15
                                                : nayatrei ? 1 : 12)
                            } else if let portrait =
                                        store.chessmanPortrait(member) {
                                Image(uiImage: portrait)
                                    .resizable()
                                    .interpolation(
                                        portrait.scale > 1
                                            ? .high : .none)
                                    .scaledToFit()
                                    .frame(width: 76, height: 44)
                                    .padding(.top, 12)
                            } else {
                                Color.clear
                            }
                        }
                        .frame(width: 92, height: 56,
                               alignment: .top)
                        .clipped()
                        // ABILITY 칸 체스맨은 자기 턴이
                        // 아니어도 색이 꺼지지 않고 항상
                        // 켜져 있다(2026-12-21 사용자 정정).
                        .saturation(1)
                        .brightness(0)
                        .opacity(1)
                        .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        // .disabled를 쓰면 연출 중 라벨이
                        // 흐려져 아바타 불이 꺼져 보인다.
                        // 입력만 막고 그림은 그대로 둔다.
                        .allowsHitTesting(
                            !(isAnimating
                              || !entryInputUnlocked))
                        .accessibilityLabel(
                            "\(member.name) 체스맨")
                        .accessibilityHint(
                            canSwitchUnitNow
                                && abilitySlotUnitIndex(member: member) != nil
                                ? "이 체스맨의 말로 바꾼다"
                                : "지금은 자기 차례 굴리기 전이 아니라 바꿀 수 없어")
                        .accessibilityAddTraits(
                            abilitySlotUnitIndex(
                                member: member)
                                == selectedUnit
                                ? .isSelected : [])
                        // ABILITY 바: 퍼센트 숫자는 보여주지
                        // 않고, ABILITY 글씨에 게이지가 차는
                        // 식으로 표시한다(참고 사진
                        // ability-gauge.png). abilityBar.bmp
                        // 92x64는 상태 4종(16px씩)이라 기본
                        // 상태 위에 밝은 상태를 게이지 비율
                        // 너비만큼 잘라 겹친다. 100%면 분홍
                        // 상태 전체다.
                        Button {
                            tapAbilityBar(member: member)
                        } label: {
                        ZStack(alignment: .leading) {
                            DiceResourceImage(
                                entry: "IMG/abilityBar.bmp",
                                crop: CGRect(
                                    x: 0, y: 0,
                                    width: 92, height: 16))
                                .scaledToFill()
                                .frame(width: 92, height: 16)
                            DiceResourceImage(
                                entry: "IMG/abilityBar.bmp",
                                crop: CGRect(
                                    x: 0,
                                    y: gauge >= 100 ? 32 : 16,
                                    width: 92, height: 16))
                                .scaledToFill()
                                .frame(width: 92, height: 16)
                                .frame(
                                    width: 92 * CGFloat(
                                        min(100, max(0, gauge)))
                                        / 100,
                                    alignment: .leading)
                                .clipped()
                            if store.uiImage(
                                entry: "IMG/abilityBar.bmp") == nil {
                                // 폴백 글자를 키운다
                                // (210회차 20번).
                                Text("ABILITY")
                                    // 폴백 글자를 더 키운다(223회차 19번).
                                    .font(.system(size: 14,
                                                  weight: .heavy))
                                    .foregroundStyle(
                                        gauge >= 100
                                            ? DiceTheme.pink
                                            : DiceTheme.accent)
                            }
                        }
                        .frame(width: 92, height: 16)
                        .clipped()
                        .contentShape(Rectangle())
                        // 우측 하단 ABILITY 칸에는 체스맨
                        // 이름을 보여주지 않는다(사용자 지시).
                        }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .allowsHitTesting(
                            !(isAnimating
                              || !entryInputUnlocked))
                        .accessibilityLabel(
                            "\(member.name) \(member.ability?.displayName ?? "어빌리티 없음") ABILITY "
                                + "게이지 \(gauge)퍼센트")
                        .accessibilityHint(
                            member.ability == nil
                                ? "어빌리티가 없어"
                                : (gauge < 100
                                    ? "게이지가 아직 안 찼어"
                                    : (canSwitchUnitNow
                                        ? "ABILITY를 눌러 \(member.ability?.displayName ?? "어빌리티")를 발동한다"
                                        : "자기 차례 굴리기 전에만 발동할 수 있어")))
                    }
                }
            }
        .frame(width: 92, height: 72)
        .clipped()
    }

    // 승리/패배 오버레이. 원본 OBS 1182 YOU WIN/LOSE,
    // OBS 1169 GOAL(161틱, 소리 2157, 효과 1179),
    // IMG/winResult.spr 결과 헤더와 OBS 1186 결과 표
    // 조각(앵커 합성)을 쓴다.
    @ViewBuilder
    private func winOverlay(winner: Int) -> some View {
        // 242-2: 틱이 160에서 멈춘 뒤에는 정지 그림이라
        // TimelineView 갱신을 중단한다(paused).
        TimelineView(.animation(
            minimumInterval: boardFrameInterval,
            paused: reduceMotion || winOverlayTickSettled)) { timeline in
            // 등장 시점부터 161틱을 처음부터 재생한다.
            // 절대 시각 위상으로 시작하면 마지막 프레임
            // 근처에서 멈춘 그림이 된다.
            let started = winOverlayStartedAt ?? timeline.date
            let tick = reduceMotion ? 160 : min(160, max(0, Int(
                timeline.date.timeIntervalSince(started) * 30)))
            let localWon = engine.map(localSideWon)
                ?? (winner == localPlayerID)
            let overlayScale = min(
                0.78, stageBoardSize.height / 533)
            ZStack {
                Color.black.opacity(0.25)
                VStack(spacing: 4) {
                    // GOAL은 승자가 누구든 보여주고,
                    // YOU WIN/LOSE는 내 팀 기준으로 가른다.
                    // GOAL 왼쪽 끝을 고정해 오른쪽으로
                    // 자라고, 높이를 고정해 아래 표가
                    // 튀지 않게 한다.
                    let animations = store.effectAnimations(effectID: 1169)
                    let frame = animations.first?.frameIndex(atTick: tick, loop: false) ?? 40
                    ZStack {
                        ForEach(Array((animations.first?.effects ?? [])
                            .enumerated()), id: \.offset) { _, step in
                            if tick >= step.start,
                               tick < step.start + step.duration {
                                let effectAnimations = store
                                    .effectAnimations(effectID: step.effectID)
                                // 없는 변이를 변이 0으로
                                // 대신 재생하지 않는다(42회차).
                                if effectAnimations.indices
                                    .contains(step.variant),
                                   effectAnimations[step.variant]
                                    .isUsable {
                                    let effectFrame =
                                        effectAnimations[step.variant]
                                        .frameIndex(
                                            atTick: tick - step.start,
                                            loop: false) ?? 0
                                    OriginalOBSImage(
                                        objectID: step.effectID,
                                        frame: effectFrame)
                                        .offset(
                                            x: CGFloat(step.dx),
                                            y: CGFloat(step.dy))
                                }
                            }
                        }
                        OriginalOBSImage(objectID: 1169, frame: frame)
                            .frame(width: 300, height: 120,
                                   alignment: .leading)
                    }
                    .frame(width: 300, height: 120)
                    OriginalOBSImage(objectID: 1182,
                                     frame: localWon ? 0 : 1)
                    // 결과 표 앵커 합성. 원점은 표 중심
                    // 기준이며 winResult 헤더, 행 틀 #8,
                    // 배지 #0~7, 왕관 #11, 세로선 #10,
                    // TOTAL TIME #9가 원본 위치에 놓인다.
                    ZStack {
                        OriginalSpriteImage(
                            entry: "IMG/winResult.spr",
                            frame: 0, useAnchor: true)
                            .offset(y: 120)
                        if let engine {
                            // 승자·팀 승자를 첫 행으로 올린다.
                            // GP·WIN RATE 기록은 엔진에 없어
                            // 지어내지 않고 —로 표시한다
                            // (172회차 16번).
                            let rankedPlayers = engine.players
                                .enumerated().sorted { lhs, rhs in
                                    let lhsWin = engine
                                        .teamWinners
                                        .contains(lhs.element.id)
                                    let rhsWin = engine
                                        .teamWinners
                                        .contains(rhs.element.id)
                                    if lhsWin != rhsWin {
                                        return lhsWin
                                    }
                                    // 미완주자는 목표까지 거리순
                                    // (179회차 22번).
                                    let lhsDistance = engine
                                        .bestGoalDistance(
                                            player: lhs.element.id)
                                        ?? Int.max
                                    let rhsDistance = engine
                                        .bestGoalDistance(
                                            player: rhs.element.id)
                                        ?? Int.max
                                    if lhsDistance != rhsDistance {
                                        return lhsDistance < rhsDistance
                                    }
                                    return lhs.offset < rhs.offset
                                }.map(\.element)
                            ForEach(Array(rankedPlayers.enumerated()),
                                    id: \.offset) { row, player in
                                let rowY = CGFloat(row) * 30 + 120
                                OriginalOBSImage(
                                    objectID: 1186, frame: 8,
                                    useAnchor: true)
                                    .offset(y: rowY)
                                OriginalOBSImage(
                                    objectID: 1186, frame: 10,
                                    useAnchor: true)
                                    .offset(y: rowY)
                                if engine.teamWinners
                                    .contains(player.id) {
                                    OriginalOBSImage(
                                        objectID: 1186, frame: 11,
                                        useAnchor: true)
                                        .offset(y: rowY)
                                }
                                OriginalOBSImage(
                                    objectID: 1186,
                                    frame: min(7, player.id),
                                    useAnchor: true)
                                    .offset(y: rowY)
                                Text(engine.teamWinners
                                        .contains(player.id)
                                     ? "\(row + 1)위 \(player.displayName)"
                                     : player.displayName)
                                    // 순위 이름 폭을 넓힌다
                                    // (204회차 17번).
                                    // 순위 이름을 키우고 덜 줄인다(215회차 20번).
                                    .font(.system(size: 15,
                                                  weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                    // 행 틀 #8 실측 칸:
                                    // PLAYER -223~-108,
                                    // CL -105~-76,
                                    // COMPLETE -57~32,
                                    // GP 47~136,
                                    // WIN RATE 149~254.
                                    // 글자는 각 칸 안에 둔다
                                    // (2026-12-28 실기기 사진:
                                    // 완주 문구가 GP 칸에,
                                    // GP 표시가 WIN RATE
                                    // 칸에 밀려 있었다).
                                    .frame(width: 100,
                                           alignment: .leading)
                                    .offset(x: -164,
                                            y: rowY - 83)
                                let completed = engine
                                    .teamWinners
                                    .contains(player.id)
                                Text(completed
                                     ? "완주 \(engine.turn)턴"
                                     : "미완주 · 목표 \(engine.bestGoalDistance(player: player.id).map { "\($0)칸" } ?? "-")")
                                    // 완주 문구 폭을 묶어 GP와
                                    // 겹치지 않게 한다(207회차 22번).
                                    // 완주 문구를 키우고 덜 줄인다(229회차 17번).
                                    .font(.system(size: 14,
                                                  weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(width: 85,
                                           alignment: .center)
                                    .offset(x: -13, y: rowY - 83)
                                // GP 기록 없음 표시를 키운다(227회차 20번).
                                Text("—")
                                    .font(.system(size: 14.5,
                                                  weight: .bold))
                                    .foregroundStyle(.white)
                                    .offset(x: 92, y: rowY - 83)
                                    .accessibilityLabel("\(player.displayName) GP 기록 없음")
                                // WIN RATE 기록 없음 표시를 키운다(227회차 21번).
                                Text("—")
                                    .font(.system(size: 14.5,
                                                  weight: .bold))
                                    .foregroundStyle(.white)
                                    .offset(x: 202, y: rowY - 83)
                                    .accessibilityLabel(
                                        "\(player.displayName) WIN RATE 기록 없음")
                            }
                        }
                        // TOTAL TIME #9 앵커 y는 168이라
                        // 같은 오프셋 120이면 표 한참 아래
                        // (중심+288)에 놓여 보이지 않았다.
                        // 실제 행 수 바로 아래에 붙인다.
                        // 행 틀 아래끝은 중심 기준
                        // 52+(행수-1)*30이고, 원본 8행
                        // 기준 간격은 26이다.
                        let resultRowCount =
                            engine?.players.count ?? 2
                        OriginalOBSImage(objectID: 1186, frame: 9,
                                         useAnchor: true)
                            .offset(y: CGFloat(
                                        resultRowCount - 1) * 30
                                    - 90)
                        if let started = gameStartedAt
                            ?? winOverlayStartedAt {
                            let seconds = max(0, Int(
                                timeline.date
                                    .timeIntervalSince(started)))
                            Text(String(
                                format: "%02d:%02d:%02d",
                                seconds / 3600,
                                seconds / 60 % 60,
                                seconds % 60))
                                // 플레이 시간을 키운다
                                // (211회차 17번).
                                .font(.system(size: 15,
                                              weight: .bold))
                                .foregroundStyle(.white)
                                .monospacedDigit()
                                .accessibilityLabel(
                                    "총 플레이 시간 "
                                    + "\(seconds / 3600)시간 "
                                    + "\(seconds / 60 % 60)분 "
                                    + "\(seconds % 60)초")
                                // #9 그림의 콜론 자리
                                // (원점 기준 x 31~42,
                                // 71~82)에 숫자를 맞춘다.
                                .offset(
                                    x: 52,
                                    y: 89
                                        + CGFloat(
                                            (engine?.players
                                                .count ?? 2) - 1)
                                            * 30)
                        }
                    }
                    .frame(width: 620, height: 330)
                }
                // GOAL+WIN/LOSE+표 합계 약 533px가 보드
                // 높이 418px를 넘어 위아래가 잘리므로
                // 전체를 0.78배로 줄여 안에 넣는다.
                // scaleEffect는 레이아웃 크기를 줄이지
                // 않아, 줄인 크기만큼 프레임을 다시 잡지
                // 않으면 보드 ZStack이 533 높이로 커져
                // 손패 카드가 위로 잘리고 아바타 기둥과
                // ROLL이 밀린다(2026-12-28 실기기 사진).
                .scaleEffect(overlayScale)
                .frame(width: 620 * overlayScale,
                       height: 533 * overlayScale)
            }
            .onAppear {
                if winOverlayWinner != winner {
                    winOverlayWinner = winner
                    winOverlayTickSettled = false
                    winOverlayStartedAt = Date()
                    // OBS 1169 소리 이벤트(2157 GOAL,
                    // 2166 스폰)를 틱에 맞춰 재생한다.
                    let animations = store
                        .effectAnimations(effectID: 1169)
                    for sound in animations.first?.sounds ?? [] {
                        let delay = Double(sound.start) / 30.0
                        if delay <= 0.01 {
                            store.audio.playSoundID(sound.soundID)
                        } else {
                            let generation = playbackGeneration
                            Task { @MainActor in
                                try? await Task.sleep(
                                    nanoseconds: UInt64(
                                        delay * 1_000_000_000))
                                guard !skipRequested,
                                      generation == playbackGeneration,
                                      winOverlayWinner == winner
                                else { return }
                                store.audio.playSoundID(
                                    sound.soundID)
                            }
                        }
                    }
                }
            }
        }
        .task(id: winOverlayStartedAt) {
            guard let started = winOverlayStartedAt else {
                return
            }
            let remaining = 161.0 / 30.0
                - Date().timeIntervalSince(started)
            if remaining > 0 {
                try? await Task.sleep(nanoseconds:
                    UInt64(remaining * 1_000_000_000))
                if Task.isCancelled { return }
            }
            winOverlayTickSettled = true
        }
    }

    private func recordLogSnapshot(_ note: String) {
        _ = try? GameLogStore.appendSnapshot(
            info: info, engine: engine, archive: store.archive,
            localPlayer: localPlayerID, isRoomGame: isRoomGame,
            saveSlot: saveSlot, loadError: loadError, note: note)
    }

    // 249-1/251-2: 제로가 든 말의 마지막 가로 방향만
    // "플레이어:말" 키로 뽑는다. 이어하기 저장과 방
    // 스냅샷이 같은 형식을 쓴다. 죽은 말 키는 남기지
    // 않는다.
    private func zeroLastHorizontalSnapshot(
        engine: GameEngine) -> [String: Bool]? {
        var facing: [String: Bool] = [:]
        for player in engine.players {
            for unit in player.units
            where unit.members.contains(where: {
                $0.id == 514
            }) {
                let key = PawnKey(player: player.id,
                                  unitID: unit.id)
                if let isLeft =
                    pawnLastHorizontalIsLeft[key] {
                    facing["\(player.id):\(unit.id)"] =
                        isLeft
                }
            }
        }
        return facing.isEmpty ? nil : facing
    }

    // 실재하고 제로가 든 말 키만 받아들인다.
    private func validatedZeroFacing(
        _ raw: [String: Bool]?,
        engine: GameEngine) -> [PawnKey: Bool] {
        var restored: [PawnKey: Bool] = [:]
        for (rawKey, isLeft) in raw ?? [:] {
            let parts = rawKey.split(separator: ":")
            guard parts.count == 2,
                  let playerID = Int(parts[0]),
                  let unitID = Int(parts[1]),
                  engine.players.indices.contains(playerID),
                  engine.players[playerID].units
                      .contains(where: {
                          $0.id == unitID
                              && $0.members.contains(
                                  where: { $0.id == 514 })
                      })
            else { continue }
            restored[PawnKey(player: playerID,
                             unitID: unitID)] = isLeft
        }
        return restored
    }

    // 진행 중 게임을 슬롯에 자동 저장한다. 끝나면 슬롯을 비운다.
    private func persistSave() {
        guard !isRoomGame, let engine else { return }
        if engine.winner != nil {
            let deleted = SaveStore.delete(slot: saveSlot)
            saveError = deleted ? nil
                : "끝난 게임 저장 슬롯을 지우지 못했어"
            GameLogStore.record(
                "게임 종료로 저장 슬롯 \(saveSlot) 삭제 "
                    + (deleted ? "성공" : "실패")
                    + " 승자=\(String(describing: engine.winner))")
            return
        }
        var snapshot = GameSaveSnapshot(
            version: GameSaveSnapshot.currentVersion,
            savedAt: Date(),
            mapID: info.id,
            mapName: info.name,
            budget: lastBudget,
            archiveFingerprint: store.archive?.fingerprint ?? "",
            engine: engine)
        // 238-3: 비활성 중 저장(inactive->background
        // 전이 포함)도 비활성화 시점까지만 센다.
        snapshot.elapsedSeconds = gameStartedAt.map {
            max(0, (inactiveSince ?? Date())
                .timeIntervalSince($0))
        }
        // 238-1: 고른 보드곡을 슬롯에 함께 저장한다.
        snapshot.boardBGMEntry =
            store.audio.currentBoardBGMEntry
        // 238-2: 사람+컴퓨터 확정 배정과 파생 기준을
        // 슬롯에 함께 저장한다.
        snapshot.avatarIndices = engine.players.map {
            avatarIndex(for: $0.id)
        }
        snapshot.avatarBaseIndex = min(
            max(0, snapshotAvatarBaseIndex ?? localAvatarIndex),
            ArchiveStore.avatarEntries.count - 1)
        // 249-1: 제로 마지막 가로 방향을 슬롯에 함께
        // 저장한다.
        snapshot.zeroLastHorizontalIsLeft =
            zeroLastHorizontalSnapshot(engine: engine)
        // 기존 본 파일이 검증 실패 상태면 백업을
        // 덮지 않는다(128회차 4번).
        var rotateBackup = true
        if let graph,
           let existing = SaveStore.load(
               slot: saveSlot).snapshot,
           // 138회차 6번: 다른 맵이어도 검증 실패 본
           // 파일이 정상 백업을 덮지 않게 한다.
           existing.mapID != info.id
               || existing.validationError(
               currentGraph: graph,
               chessmanCatalog: store.chessmen(),
               cardCatalog: store.cardPool(),
               placedKeepers: store.placedMonsterKeepers(
                   mapID: existing.mapID)) != nil {
            rotateBackup = false
        }
        let saved = SaveStore.save(
            snapshot, slot: saveSlot,
            rotateBackup: rotateBackup)
        saveError = saved ? nil : "자동 저장 실패"
        GameLogStore.record(
            "자동 저장 \(saved ? "성공" : "실패"): "
                + "슬롯 \(saveSlot) 턴 \(engine.turn) "
                + "체크섬 \(engine.syncChecksum)")
    }

    // 하단 채팅·기록 패널 표시 전용 문구. 원본
    // chatwnd.bmp 영역은 채팅 창이라 주사위 결과값을
    // 글자로 보여주지 않는다. 엔진 이벤트와 자동 로그
    // 파일에는 결과값을 그대로 남겨 진단에 쓴다.
    static func panelDisplayText(_ text: String) -> String {
        if let range = text.range(of: "재굴림 어빌리티 발동:") {
            return String(text[..<range.upperBound].dropLast())
        }
        if text.hasPrefix("전투 "), text.contains("[") {
            return "전투 주사위 굴림"
        }
        if let range = text.range(of: " 주사위 [") {
            return String(text[..<range.lowerBound]) + " 주사위 굴림"
        }
        if text.hasPrefix("주사위 [") {
            return "주사위 굴림"
        }
        var result = text
        let replacements: [(String, String)] = [
            (" \\(\\d+, \\d+\\), ", ", "),
            (" \\(\\d+, \\d+\\)", ""),
            (" \\(\\d+\\), 게이지 \\+\\d+ 후 100%",
             ", 게이지 충전 후 100%"),
            (" \\(\\d+\\), 게이지 \\+\\d+", ", 게이지 충전"),
        ]
        for (pattern, replacement) in replacements {
            result = result.replacingOccurrences(
                of: pattern, with: replacement,
                options: .regularExpression)
        }
        return result
    }

    // 연출 중에는 아직 재생하지 않은 이벤트를 숨긴다.
    private func visibleEvents(_ engine: GameEngine,
                               limit maxCount: Int = 3) -> [GameEvent] {
        let limit = visibleEventLimit ?? Int.max
        return Array(engine.events
            .filter { $0.id <= limit && !$0.text.isEmpty }
            .suffix(maxCount))
    }

    @ViewBuilder
    private func diceOverlayView(_ overlay: DiceOverlayState) -> some View {
        // 이동 주사위만 여기서 그린다. 전투 주사위는
        // BATTLE 화면이 재생한다. 주사위는 개별로 하나씩
        // 튀어 나와 ROLL 위에 멈추고, 이동이 끝날 때까지
        // 그 자리에 남는다(video4).
        // 242-2: settled 뒤에는 정지 그림이라 60fps
        // TimelineView를 돌리지 않는다.
        if overlay.settled {
            diceOverlayContent(overlay, date: overlay.startedAt)
        } else {
            TimelineView(.animation(
                minimumInterval: fastFrameInterval)) { timeline in
                diceOverlayContent(
                    overlay, date: timeline.date)
            }
        }
    }

    @ViewBuilder
    private func diceOverlayContent(
        _ overlay: DiceOverlayState, date: Date
    ) -> some View {
            let rollingProgress = min(1, date
                .timeIntervalSince(overlay.startedAt)
                / max(0.1, 1.4 * playbackSpeed))
            ZStack {
                ForEach(Array(overlay.displayed.enumerated()),
                        id: \.offset) { index, value in
                    let isRolling = !overlay.settled
                        && overlay.rollingIndex == index
                    let isWaiting = !overlay.settled
                        && (overlay.rollingIndex ?? 0) < index
                    let progress = isRolling
                        ? rollingProgress : 1
                    let t = Self.diceRollTransform(
                        progress: progress, index: index)
                    let count = overlay.displayed.count
                    let dieSize: CGFloat = overlay.sides == 4
                        ? 52 : 56
                    // 맵 ROLL 중심(오른쪽 기둥 왼쪽 135,
                    // 보드 y 345) 위에 놓인다.
                    let rollCenterX = Double(stageWidth) - 231
                    // 삼각 주사위 2개 중심 간격은 약 75px,
                    // 사각은 58px이다(video4).
                    let spacing = overlay.sides == 4
                        ? 75.0 : 58.0
                    let finalX = rollCenterX
                        + (Double(index)
                           - Double(count - 1) / 2) * spacing
                    // 카메라가 말을 중심에 두므로 파티 근처
                    // (보드 중심 부근)에서 나타나 ROLL로 간다.
                    let startX = Double(stageWidth) / 2 - 40
                    let travel = min(1, progress * 1.15)
                    let zigzag = sin(progress * .pi * 5)
                        * 46 * (1 - progress)
                    let baseX = startX
                        + (finalX - startX) * travel + zigzag
                    // 착지 중심은 맵 ROLL 중심(보드 y345)
                    // 보다 약 75px 위인 y270이다(video4).
                    let baseY = 170 + 100 * travel
                    // 비행 중 그림자는 지면에 따로 있고,
                    // 착지 뒤에는 없다.
                    if isRolling, progress < 0.92 {
                        Ellipse()
                            .fill(.black.opacity(0.35))
                            .frame(width: 40, height: 10)
                            .position(x: baseX, y: 292)
                            .opacity(1 - progress)
                    }
                    DieView(value: value, size: dieSize,
                            triangular: overlay.sides == 4,
                            rollProgress: isRolling
                                ? progress : nil,
                            rollOffsetX: t.offsetX,
                            rollOffsetY: t.offsetY,
                            cubeFace: !isRolling)
                        .opacity(isWaiting ? 0 : 1)
                        .position(x: baseX, y: baseY)
                }
            }
    }

    // 합계 숫자: 원본 OBS 1167 큰 숫자 #0~#9.
    private func battleTotal(_ value: Int?) -> some View {
        OriginalBattleNumber(value: value ?? 0)
    }

    // 맵 이동 주사위 연출(참고 영상 dice-roll.mp4): ROLL을
    // 누르면 큰 주사위가 보드 위쪽에서 튀며 굴러 내려와
    // 우측 하단 ROLL 근처에서 최종 눈으로 멈춘다.
    // 전투 주사위는 이 연출을
    // 쓰지 않는다(battleDiceSpinProgress 참고).
    // 주사위 그림은 원본 OBS 1171/1223 슬롯 20 회전
    // 프레임이 담당하고, 여기서는 떨어짐/튐 궤적만
    // 재현한다. 진행도 0에서 위쪽
    // (-150)에서 떨어져 0.42에 첫 착지, 이후 튐 높이가
    // 줄어들며 1에서 정지 상태로 수렴한다.
    static func diceRollTransform(progress: Double, index: Int)
        -> (rotation: Double, offsetX: CGFloat, offsetY: CGFloat,
            scale: CGFloat, scaleY: CGFloat) {
        let p = min(1, max(0, progress))
        // 주사위마다 따로 재생되므로 시차는 두지 않는다.
        let t = p
        let dropHeight = 150.0
        let offsetY: Double
        var squash = 1.0
        if t < 0.42 {
            // 중력 낙하: 가속하며 떨어진다.
            let u = t / 0.42
            offsetY = -dropHeight * (1 - u * u)
        } else if t < 0.68 {
            // 첫 튐
            let u = (t - 0.42) / 0.26
            offsetY = -52 * 4 * u * (1 - u)
            squash = 1 - 0.18 * exp(-u * 9)
        } else if t < 0.86 {
            // 둘째 튐
            let u = (t - 0.68) / 0.18
            offsetY = -24 * 4 * u * (1 - u)
            squash = 1 - 0.12 * exp(-u * 9)
        } else {
            // 마지막 작은 튐 뒤 정지
            let u = (t - 0.86) / 0.14
            offsetY = -8 * 4 * u * (1 - u)
            squash = 1 - 0.06 * exp(-u * 9)
        }
        let direction = index % 2 == 0 ? 1.0 : -1.0
        // 회전/찌그러짐은 원본 프레임 그대로 두고 뷰는
        // 돌리지 않는다. 궤적만 재현한다.
        _ = squash
        let offsetX = direction * 26 * (1 - t) * (1 - t)
        return (0, CGFloat(offsetX), CGFloat(offsetY), 1, 1)
    }

    // 전투 주사위 연출(진짜 원본 video4/original-gameplay.mp4
    // 프레임 대조, 2026-12-21 사용자 재확인): 공격 모션 뒤
    // 주사위 전부가 한꺼번에 돌기 시작하고, 숫자는 왼쪽부터
    // 하나씩 확정된다. 아직 확정되지 않은 주사위는 전부
    // 원본 1171 슬롯 12 프레임을 계속 돌리고, 확정된
    // 주사위만 평면 최종 눈으로 멈춘다. 맵 이동 주사위처럼
    // 위에서 떨어져 튀지는 않는다.
    // rollingProgress는 확정 간격(0.96초) 단위의 경과
    // 사이클 수라 1을 넘을 수 있다. 주사위마다 위상을
    // 조금씩 어긋나게 해 같은 프레임으로 얼어 보이지
    // 않게 한다. 이전 동시 굴림이 끊겨 보인 건 진행도를
    // 1에서 잘라 프레임이 멈췄기 때문이다(빌드 #78).
    static func battleDiceSpinProgress(cycles: Double,
                                       index: Int) -> Double {
        // 원본 두 전투 모두 굴러가는 주사위 전부가 같은
        // 방향·같은 눈 패턴으로 동기화돼 돈다(video4
        // 31.2~34.4초, 56.0~59.6초). 위상 오프셋 없음.
        _ = index
        return cycles - floor(cycles)
    }

    // 전투 양쪽 주사위와 ROLL 위 주사위는 같은 크기를 쓴다.
    // 원본 영상(video4)과 battle-roll-big-dice.png에서
    // ROLL 위 주사위는 옆 자리표시 주사위와 같은 크기다.
    // 기존 84는 옆 주사위(48)보다 훨씬 크게 나왔다.
    static func battleDiceSize(count: Int) -> CGFloat {
        // 개수와 무관하게 원본 평면 프레임 크기다.
        46
    }

    // 전투 주사위 첫 줄은 발판에 밀착시킨다.
    // 원본 파일 분석: Dice/IMG.pak winBattle.spr #0
    // (222x42, 앵커 -112,-205)을 video4(640x480=
    // 800x600의 0.8배) 전투 프레임에 맞추면 원점이
    // 약 (398,269)이고, #1 대좌(355x113, 앵커
    // -180,-4) 윗변은 stage y 265, 보드 기준
    // (상단 바 30 제외) 235.5다. 녹색 상판 테두리는
    // 프레임 y 5~10, 앞 테두리는 y 38~45라 영상
    // 녹색 행(216~221, 231~247)과 일치한다.
    // 주사위 흰 면 윗변은 stage y 약 340, 보드
    // 기준 310이고 평면 프레임(46x49) 여백을 빼면
    // 그리드 윗변은 약 305다. 기존 245는 대좌·
    // 체스맨과 함께 약 60px 위로 올라가 있었다
    // (battle-original-vs-ios.png,
    // battle-platform-tight-original.png,
    // build58-platform-floating.png).
    // 4개 이상이면 둘째 줄부터 아래로 늘어난다.
    // 그리드 중심을 고정하면 개수에 따라 첫 줄 위치가
    // 달라진다.
    static func battleDiceGridCenterY(count: Int) -> CGFloat {
        let size = battleDiceSize(count: count)
        let rows = max(1, (count + 2) / 3)
        let height = CGFloat(rows) * size
            + CGFloat(rows - 1) * 5
        return 305 + height / 2
    }

    @ViewBuilder
    private func diceGrid(_ values: [Int],
                          rollingProgress: Double? = nil,
                          rollingIndex: Int? = nil) -> some View {
        // 주사위는 원본 1171.obs 평면 눈/슬롯 12 프레임을
        // 쓴다. video4 프레임 대조: 전부가 한꺼번에 돌기
        // 시작하고 숫자는 하나씩 확정된다. rollingIndex는
        // 다음에 확정될 번호라, 그 앞은 최종 눈으로 멈춰
        // 있고 그 번호부터 끝까지 전부 돌고 있다.
        let size = Self.battleDiceSize(count: values.count)
        let columns = Array(
            repeating: GridItem(.fixed(size), spacing: 5),
            count: max(1, min(3, values.count)))
        LazyVGrid(columns: columns, spacing: 5) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                if let rollingProgress,
                   let rollingIndex, index >= rollingIndex {
                    DieView(
                        value: value, size: size,
                        rollProgress: Self.battleDiceSpinProgress(
                            cycles: rollingProgress, index: index),
                        battleRoll: true)
                } else {
                    DieView(value: value, size: size)
                }
            }
        }
        .frame(width: CGFloat(min(3, max(1, values.count))) * size
               + CGFloat(min(3, max(1, values.count)) - 1) * 5,
               alignment: .center)
    }

    @ViewBuilder
    private func boardCanvas(_ data: MapData, now: Date) -> some View {
        Canvas { context, size in
            draw(data, in: &context, size: size, now: now)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gesture(dragGesture)
        .simultaneousGesture(magnificationGesture)
        // 246-3: 시스템 중단으로 onEnded 없이 취소되면
        // GestureState가 풀리는 시점에 정리한다.
        .onChange(of: cameraDragGestureActive) { active in
            if !active { finishCameraDragGesture() }
        }
        .onChange(of: cameraPinchGestureActive) { active in
            if !active { finishCameraPinchGesture() }
        }
        // 보드 탭 건너뛰기는 두지 않는다. ROLL 버튼 탭이 캔버스
        // 탭으로 함께 인식되면 이동/빛/주사위 연출이 시작하자마자
        // 건너뛰어져 체스맨이 이동하지 않는 것처럼 보인다.
        // 건너뛰기는 하단 패널 버튼으로만 한다.
    }

    // 하단 패널의 전투 표시는 정보 전용이다. 카드 선택과 ROLL은
    // BATTLE 화면에서 한다.
    @ViewBuilder
    private func battlePanel(engine: GameEngine, player: Int,
                             context: BattleContext) -> some View {
        if context.stage == .defenderRoll {
            // 방어 측 카드 선택은 후공 ROLL에 붙어 있다.
            // 왼쪽 선공은 이미 자동으로 재생된 뒤다.
            Text(player == localPlayerID
                 ? "\(engine.players[player].displayName) · BATTLE 화면에서 카드를 고르고 ROLL을 눌러"
                 : "\(engine.players[player].displayName) 전투 차례")
                // 전투 패널 안내를 키운다(215회차 19번).
                .font(.system(size: 14.5))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        } else if context.stage == .response {
            // 전투 합계를 크게 보여준다(211회차 22번).
            Text("전투 합계 \(context.attackTotal) vs \(context.defenseTotal)")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
        } else {
            Text(player == localPlayerID
                 ? "\(engine.players[player].displayName) · BATTLE 화면에서 카드를 고르고 ROLL을 눌러"
                 : "\(engine.players[player].displayName) 전투 차례")
                // 전투 패널 안내를 키운다(215회차 19번).
                .font(.system(size: 14.5))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
    }

    private var roomStatusText: String {
        if !room.isConnected {
            return room.statusMessage.isEmpty
                ? "연결이 끊겼어. 다시 붙으면 이어서 할 수 있어."
                : room.statusMessage
        }
        if pendingGuestAction { return "호스트 응답을 기다리는 중이야." }
        return room.isHost
            ? "방 대전 · 호스트 · \(room.peerName)와(과) 대전 중"
            : "방 대전 · \(room.peerName) 방"
    }

    private func statusText(_ engine: GameEngine) -> String {
        if let winner = engine.winner {
            return "\(engine.players[winner].displayName) 승리"
        }
        let current = engine.currentPlayer ?? 0
        if case .awaitingBattle(_, let context) = engine.phase {
            let stage = context.stage == .preRoll ? "주사위 굴리기 전" : context.stage == .defenderRoll ? "방어 측 주사위 대기" : "주사위 결과"
            return "\(engine.turn)턴 · 전투 · \(stage)"
        }
        if case .awaitingJoin = engine.phase {
            let who = engine.players[current].displayName
            return "\(engine.turn)턴 · \(who) 차례 · 합류 선택"
        }
        let who = engine.players[current].displayName
        let shownUnit = current == localPlayerID
            && engine.players[current].units.indices
                .contains(selectedUnit)
            ? engine.players[current].units[selectedUnit]
            : engine.players[current].activeUnit
        let party = shownUnit.members.map(\.name)
            .joined(separator: ", ")
        return "\(engine.turn)턴 · \(who) 차례 · \(party)"
    }

    private func branchLabel(_ option: NodeRef) -> String {
        guard let graph else { return "분기" }
        let node = graph.node(option)
        return "\(node.tile.displayName) 쪽 (\(node.x), \(node.y))"
    }

    // DMO에 배치된 몬스터를 엔진 키퍼로 바꾼다.
    // 원본 확인: DMO 레코드 보조값은 CHR 파일 번호이고,
    // 분류 3(슬라임/좀비/해골병사 등, 방어 주사위 있음)이
    // 말판에 배치된 적이다. 게이트웨이(분류 0)와 나무/
    // 푸딩산(분류 4)은 장식이라 제외한다. 경로 노드가
    // 없는 칸(연습/더미 밖)의 몬스터는 닿을 수 없어 뺀다.
    private func mapMonsterKeepers(
        graph: RouteGraph, data: MapData
    ) -> [KeeperState] {
        var nodeByCell: [String: NodeRef] = [:]
        for (routeIndex, route) in graph.routes.enumerated() {
            for (index, node) in route.enumerated() {
                let key = "\(node.x),\(node.y)"
                if nodeByCell[key] == nil {
                    nodeByCell[key] = NodeRef(
                        route: routeIndex, index: index)
                }
            }
        }
        var keepers: [KeeperState] = []
        for object in data.objects {
            guard let monster = store.chessman(id: object.value),
                  monster.category == 3,
                  let position = nodeByCell[
                    "\(object.x),\(object.y)"]
            else { continue }
            keepers.append(KeeperState(
                id: keepers.count, owner: -1,
                name: monster.name,
                defenseDice: monster.defenseDice,
                position: position,
                objectID: object.objectID,
                attributeRaw: monster.attribute.rawValue))
        }
        return keepers
    }

    // 보드 진입 연출 시작. 손패·배너는 약 2초에 한 번에
    // 나타나고 체스맨은 배너 뒤에 선행 표시되며, 배너
    // 구간 입력은 약 2.9초까지 막는다(video4).
    private func markBoardEntry(skipEntry: Bool = false,
                                elapsedSeconds: Double? = nil) {
        // 238-3: 새 진입에서는 비활성 구간 기록을 비운다.
        inactiveSince = nil
        let started = Date()
        // 이어하기는 진입 연출을 재생하지 않고, TOTAL TIME은
        // 저장 전 경과 시간을 이어받는다.
        boardEntryStartedAt = skipEntry
            ? started.addingTimeInterval(-99) : started
        gameStartedAt = started.addingTimeInterval(
            -(elapsedSeconds ?? 0))
        entryInputUnlocked = skipEntry
        cardHandEntrySettled = skipEntry
        if skipEntry { return }
        Task { @MainActor in
            try? await Task.sleep(
                nanoseconds: 2_900_000_000)
            if boardEntryStartedAt == started {
                entryInputUnlocked = true
            }
        }
    }

    private func startGame(rosters: [[Chessman]], budget: Int,
                           playerCount: Int, humanCount: Int,
                           slot: Int) {
        guard let graph else { return }
        let humanCount = min(8, max(1, humanCount))
        let playerCount = min(8, max(humanCount, playerCount, 2))
        guard rosters.count == humanCount,
              rosters.allSatisfy({
                  PartyRules.isValid(roster: $0, budget: budget)
              }) else {
            loadError = "파티 구성이 소환 수치 제한을 넘었어"
            GameLogStore.record(
                "게임 시작 거부: 파티 소환 수치 제한 초과 "
                    + "budget=\(budget) rosters=\(rosters.map { $0.map(\.name) })")
            return
        }
        // 컴퓨터 파티·카드 풀을 먼저 구성해 빈 파티와
        // 21종 미만 풀로 시작하지 않는다
        // (130회차 1번, 133회차 7번).
        let seed = UInt64.random(in: 1...UInt64.max)
        var usedIDs = Set(rosters.flatMap { $0.map(\.id) })
        var parties: [[Chessman]] = rosters
        for index in humanCount..<playerCount {
            let computer = PartyRules.computerRoster(
                from: store.chessmen(), budget: budget,
                seed: seed &+ UInt64(index) &* 0x9E37_79B9,
                excluding: usedIDs)
            usedIDs.formUnion(computer.map(\.id))
            parties.append(computer)
        }
        let cardPool = store.cardPool()
        guard parties.allSatisfy({ !$0.isEmpty }),
              cardPool.count == 21 else {
            loadError = parties.contains(where: { $0.isEmpty })
                ? "컴퓨터 파티를 구성할 체스맨이 부족해"
                : "카드 풀이 21종이 아니야"
            GameLogStore.record(
                "게임 시작 거부: parties=\(parties.map(\.count)) "
                    + "cardPool=\(cardPool.count)")
            return
        }
        lastRoster = rosters.first ?? []
        lastHumanRosters = rosters
        lastBudget = budget
        lastPlayerCount = playerCount
        lastHumanCount = humanCount
        lastHumanPlayerID = 0
        saveSlot = min(SaveStore.slotCount, max(1, slot))
        selectedUnit = 0
        playbackTask?.cancel()
        playbackGeneration += 1
        store.audio.stopAllEffects()
        isAnimating = false
        skipRequested = false
        activeSegment = nil
        segmentCameraUserDelta = .zero
        cameraAnimationStartedAt = nil
        highlight = nil
        diceOverlay = nil
        bannerText = nil
        battleScreen = nil
        battleAbilityPlayerID = nil
        store.audio.cancelQueuedCues()
        selectedBattleCardID = nil
        pendingBattleTotals = nil
        pendingBattleResult = nil
        defeatedKeeperIDsDuringPlayback = []
        visibleEventLimit = nil
        displayPositions = [:]
        pawnLastHorizontalIsLeft = [:]
        transferredJoinCandidateKeys = []
        engine = GameEngine(
            graph: graph,
            playerKinds: Array(repeating: .human, count: humanCount)
                + Array(repeating: .computer,
                        count: lastPlayerCount - humanCount),
            parties: parties,
            cardPool: cardPool,
            seed: seed,
            playerNames: (0..<lastPlayerCount).map { index in
                if index < humanCount {
                    return humanCount == 1
                        ? "나" : "플레이어 \(index + 1)"
                }
                return "컴퓨터 \(index - humanCount + 1)"
            },
            mapKeepers: mapData.map {
                mapMonsterKeepers(graph: graph, data: $0)
            } ?? [])
        // 238-2: 새 게임 배정을 지금 전역 설정 기준으로
        // 확정한다. 이전 게임 확정값이 새 파티 선택을
        // 덮지 않게 먼저 비운다.
        snapshotAvatarIndices = nil
        snapshotAvatarBaseIndex = localAvatarIndex
        snapshotAvatarIndices = (0..<lastPlayerCount).map {
            avatarIndex(for: $0)
        }
        // 245-1: 마지막 오프라인 셋업으로 남긴다.
        OfflineSetupPreset.save(
            rosterIDs: rosters.map { $0.map(\.id) },
            budget: budget, playerCount: lastPlayerCount,
            humanCount: humanCount, slot: saveSlot)
        syncDisplayPositions()
        markBoardEntry()
        // 셋업곡 00번에서 게임 시작 시점에 보드곡 네 곡
        // (08·01·02·03) 중 랜덤으로 하나를 새로 골라
        // 골인해 끝날 때까지 유지한다.
        store.audio.playBoardBGMForNewGame()
        winOverlayStartedAt = nil
        winOverlayWinner = nil
        GameLogStore.record(
            "오프라인 게임 시작: 인원 \(lastPlayerCount) "
                + "사람 \(humanCount) "
                + "budget=\(budget) 슬롯 \(saveSlot) "
                + "파티=\(parties.map { $0.map(\.name) })")
        recordLogSnapshot("오프라인 게임 시작")
        persistSave()
        announcedTurnKey = ""
        finishPlaybackSideEffects()
    }

    // 결정 입력의 진입점. 방 대전 게스트는 직접 적용하지 않고
    // 호스트에게 요청만 보낸다. 호스트/오프라인은 여기서 적용한다.
    @discardableResult
    private func apply(_ action: GameAction) -> Bool {
        guard !isAnimating, engine != nil else {
            saveError = "연출 중에는 사용할 수 없어."
            return false
        }
        if isRoomGame, !room.isHost {
            guard room.isConnected, !pendingGuestAction,
                  engine?.currentPlayer == localPlayerID
            else { return false }
            pendingGuestAction = true
            GameLogStore.record(
                "방 행동 요청: localPlayer=\(localPlayerID) "
                    + "action=\(String(describing: action))")
            room.requestAction(action)
            return true
        }
        return applyAuthoritative(action, broadcast: isRoomGame)
    }

    // 엔진에 행동을 적용하고 연출을 재생한다. 받아들여지지 않은
    // 행동(행동 로그에 안 남은 것)은 상태를 바꾸지 않고 버린다.
    @discardableResult
    private func applyAuthoritative(_ action: GameAction,
                                    broadcast: Bool) -> Bool {
        guard !isAnimating, var probe = engine else { return false }
        if displayPositions.isEmpty { syncDisplayPositions() }
        let before = probe.events.last?.id ?? -1
        let logBefore = probe.totalActionCount
        presentationSnapshot = probe
        // 컴퓨터 행동 연출은 인원이 많을수록 빠르게 재생한다.
        // 2인전은 원본 속도를 유지한다. 예전에는 2인전 CPU
        // 행동에도 0.75배 시간이 걸려 전투 주사위가 빠르게
        // 돌았다(2026-12-24 실기기 로그).
        if let actor = probe.currentPlayer,
           probe.players[actor].kind == .computer {
            switch probe.players.count {
            case 5...:
                playbackSpeed = 0.55
            case 3...4:
                playbackSpeed = 0.75
            default:
                playbackSpeed = 1
            }
        } else {
            playbackSpeed = 1
        }
        let engineBeforeAction = engine
        probe.apply(action)
        guard probe.totalActionCount > logBefore else {
            GameLogStore.recordAction(
                action, accepted: false, broadcast: broadcast,
                newEvents: probe.events.filter { $0.id > before },
                engine: probe)
            presentationSnapshot = nil
            return false
        }
        engine = probe
        // 맵을 드래그해 둘러본 뒤에도 다음 행동의 이동
        // 연출부터는 카메라가 말을 다시 따라간다.
        // 전체 보기(overviewMode)만 명시적으로 유지한다.
        if !overviewMode {
            followSuspended = false
        }
        GameLogStore.recordAction(
            action, accepted: true, broadcast: broadcast,
            newEvents: probe.events.filter { $0.id > before },
            engine: probe)
        if broadcast {
            // 연출 재생 전에 전파해 상대 기기도 같이 재생하게 한다.
            room.broadcastApplied(action: action, engine: probe)
        }
        persistSave()
        remapSelectedUnit(from: engineBeforeAction, to: probe)
        let engine = probe
        let newEvents = engine.events.filter { $0.id > before }
        // 전투 주사위가 있는 행동은 playSteps가 주사위
        // 구간별로 결과를 캡처한다. 여기서 마지막 결과만
        // 캡처하면 연달아 이어진 앞 전투 결과가 덮인다.
        if !newEvents.contains(where: {
            $0.presentation?.kind == .dice
                && $0.presentation?.battleRollSide != 0
                && !($0.presentation?.secondaryRolls.isEmpty
                     ?? true)
        }) {
            captureBattleOutcome(
                newEvents: newEvents,
                battleEnded: !isAwaitingBattle(probe)
                    || newEvents.contains {
                        $0.presentation?.kind == .battle
                    })
        }
        let steps = newEvents.filter { $0.presentation != nil }
        if steps.isEmpty {
            store.audio.play(cues: newEvents.compactMap(\.sound))
            syncDisplayPositions()
            if battleScreen != nil,
               !isAwaitingBattle(engine) {
                // 연출 단계 없이 전투가 끝난 경우(키퍼 격파 등)도
                // 죽는 연출/결과를 보여준 뒤 보드로 돌아간다.
                skipRequested = false
                isAnimating = true
                playbackTask = Task { @MainActor in
                    await showBattleResultThenClose()
                    isAnimating = false
                    finishPlaybackSideEffects()
                    processPendingRoomMessages()
                }
                return true
            }
            finishPlaybackSideEffects()
            processPendingRoomMessages()
            return true
        }
        // 연출이 끝날 때까지 결정 UI와 컴퓨터 턴을 멈춘다.
        // 엔진은 이미 중단 지점(합류/분기/전투)까지 진행한 상태다.
        visibleEventLimit = before
        skipRequested = false
        isAnimating = true
        let hasMoveStep = steps.contains {
            $0.presentation?.kind == .move
                || $0.presentation?.kind == .retreat
        }
        _ = hasMoveStep
        playbackGeneration += 1
        let generation = playbackGeneration
        playbackTask = Task { @MainActor in
            await playSteps(newEvents)
            // 취소된 옛 연출이 새 연출 상태를 덮지 않는다.
            if generation != playbackGeneration { return }
        }
        return true
    }

    // 합류·분리로 말 배열 순서가 바뀌어도 골랐던 말을
    // 따라간다(178회차 19번). 옛 선택 말의 멤버 ID가
    // 든 새 말 인덱스로 옮긴다.
    private func remapSelectedUnit(from old: GameEngine?,
                                   to new: GameEngine) {
        guard let old,
              old.players.indices.contains(localPlayerID),
              new.players.indices.contains(localPlayerID)
        else { return }
        let oldUnits = old.players[localPlayerID].units
        guard oldUnits.indices.contains(selectedUnit)
        else { return }
        let memberIDs = Set(
            oldUnits[selectedUnit].members.map(\.id))
        let newUnits = new.players[localPlayerID].units
        if let index = newUnits.firstIndex(where: { unit in
            unit.members.contains { memberIDs.contains($0.id) }
        }) {
            selectedUnit = index
        } else if selectedUnit >= newUnits.count {
            selectedUnit = max(0, newUnits.count - 1)
        }
    }

    // MARK: 방 대전 메시지 처리

    private func drainRoomMessages() {
        pendingRoomMessages.append(contentsOf: room.takeInbound())
        processPendingRoomMessages()
    }

    // 연출 재생 중에는 원격 행동을 순서대로 쌓아뒀다 끝나면 적용한다.
    private func processPendingRoomMessages() {
        guard isRoomGame, !isAnimating,
              !pendingRoomMessages.isEmpty else { return }
        let message = pendingRoomMessages.removeFirst()
        switch message {
        case .actionRequest(let baseSeq, let action):
            // 호스트만 받는다. 게스트 차례 결정이고 순서가 맞을 때만
            // 적용하고, 아니면 스냅샷으로 상대 상태를 맞춘다.
            guard room.isHost, let engine,
                  engine.currentPlayer == 1,
                  baseSeq == room.lastAppliedSeq,
                  applyAuthoritative(action, broadcast: true)
            else {
                if room.isHost, let engine {
                    room.sendSnapshot(
                        engine: engine, toSlot: 1,
                        zeroLastHorizontalIsLeft:
                            zeroLastHorizontalSnapshot(
                                engine: engine))
                }
                processPendingRoomMessages()
                return
            }
        case .actionRequestFrom(let slot, let baseSeq, let action):
            // 사람 3명 이상: 차례인 게스트 슬롯의 결정만 받는다.
            guard room.isHost, let engine,
                  engine.currentPlayer == slot,
                  baseSeq == room.lastAppliedSeq,
                  applyAuthoritative(action, broadcast: true)
            else {
                if room.isHost, let engine {
                    room.sendSnapshot(
                        engine: engine, toSlot: slot,
                        zeroLastHorizontalIsLeft:
                            zeroLastHorizontalSnapshot(
                                engine: engine))
                }
                processPendingRoomMessages()
                return
            }
        case .actionApplied(let seq, let action, let checksum):
            // 게스트만 받는다. 번호가 어긋나면 스냅샷을 요청한다.
            pendingGuestAction = false
            guard !room.isHost else { break }
            guard seq == room.lastAppliedSeq + 1 else {
                room.requestSnapshot()
                break
            }
            if applyAuthoritative(action, broadcast: false) {
                room.noteApplied(seq: seq)
                if let engine,
                   !RoomSyncChecksum.matches(checksum,
                                             engine: engine) {
                    room.requestSnapshot()
                }
            } else {
                room.requestSnapshot()
            }
        case .snapshotRequest:
            if room.isHost, let engine {
                room.sendSnapshot(
                    engine: engine,
                    toSlot: room.nextSnapshotRequestSlot(),
                    zeroLastHorizontalIsLeft:
                        zeroLastHorizontalSnapshot(
                            engine: engine))
            }
            processPendingRoomMessages()
            return
        case .snapshot(let seq, let snapshotEngine, _,
                       let zeroFacing):
            if !room.isHost {
                pendingGuestAction = false
                playbackTask?.cancel()
                isAnimating = false
                foldSegmentCameraUserDelta()
                activeSegment = nil
                highlight = nil
                diceOverlay = nil
                bannerText = nil
                battleScreen = nil
                battleAbilityPlayerID = nil
                selectedBattleCardID = nil
                pendingBattleTotals = nil
                pendingBattleResult = nil
                visibleEventLimit = nil
                let engineBeforeSnapshot = engine
                engine = snapshotEngine
                // 251-2: 호스트가 실어 보낸 제로 방향으로
                // 재입장 쪽 기본 자세도 맞춘다. 구버전
                // 호스트(nil)면 지금 방향을 그대로 둔다.
                if zeroFacing != nil {
                    pawnLastHorizontalIsLeft =
                        validatedZeroFacing(
                            zeroFacing,
                            engine: snapshotEngine)
                }
                GameLogStore.record(
                    "방 스냅샷 수신: seq=\(seq) "
                        + "체크섬 \(snapshotEngine.syncChecksum)")
                recordLogSnapshot("방 스냅샷 수신 seq=\(seq)")
                room.resetAppliedSeq(seq)
                remapSelectedUnit(
                    from: engineBeforeSnapshot,
                    to: snapshotEngine)
                // 같은 차례 스냅샷 복구 뒤에도 카메라가
                // 현재 말을 다시 찾게 한다(178회차 20번).
                lastCameraTurnKey = ""
                if !overviewMode {
                    followSuspended = false
                }
                syncDisplayPositions()
                finishPlaybackSideEffects()
            }
            processPendingRoomMessages()
            return
        default:
            processPendingRoomMessages()
            return
        }
        // 행동 적용으로 연출이 시작됐으면 끝나고 이어서 처리한다.
        if !isAnimating {
            processPendingRoomMessages()
        }
    }

    private func finishPlaybackSideEffects() {
        presentationSnapshot = nil
        if !isRoomGame, let engine,
           let current = engine.currentPlayer,
           engine.players.indices.contains(current),
           engine.players[current].kind == .human {
            if lastHumanPlayerID != current {
                // 차례가 바뀐 사람의 선택 말은 첫 말부터 고른다.
                selectedUnit = 0
            }
            lastHumanPlayerID = current
        }
        defeatedKeeperIDsDuringPlayback = []
        if let engine, engine.winner != nil {
            if localSideWon(engine) {
                store.audio.playWinBGM()
            } else {
                store.audio.playLoseBGM()
            }
        }
        updateCameraAfterPlayback()
        // 차례 배너: 원본 OBS 1178. 같은 차례 안에서도
        // 유닛이 바뀌면 다시 뜨고, 컴퓨터 차례는 PLAYER n이다.
        guard let engine, engine.winner == nil,
              let player = engine.currentPlayer,
              case .awaitingRoll = engine.phase
        else { return }
        let unitID = engine.players[player].activeUnit.id
        let key = "\(engine.turn)-\(player)-\(unitID)"
        guard announcedTurnKey != key else { return }
        announcedTurnKey = key
        // 보드 진입 직후에는 손패와 함께 약 2초에 뜬다.
        let entryDelay = boardEntryStartedAt.map {
            max(0, 2.0 - Date().timeIntervalSince($0))
        } ?? 0
        // 240-2: EXIT로 세대가 바뀌거나 새 게임이 시작되면
        // 예약된 배너·소리가 메뉴/새 게임에서 울리지 않게
        // 세대 검사를 함께 한다.
        let generation = playbackGeneration
        Task { @MainActor in
            if entryDelay > 0 {
                try? await Task.sleep(nanoseconds:
                    UInt64(entryDelay * 1_000_000_000))
            }
            guard generation == playbackGeneration,
                  announcedTurnKey == key else { return }
            turnBannerPlayer = player
            turnBannerUnitID = unitID
            turnBannerStartedAt = Date()
            if player == localPlayerID {
                // 소리 2144는 시작 틱 2다.
                try? await Task.sleep(nanoseconds: 66_000_000)
                guard generation == playbackGeneration,
                      announcedTurnKey == key else { return }
                store.audio.playSoundID(2144)
            }
            let started = turnBannerStartedAt
            try? await Task.sleep(nanoseconds: 850_000_000)
            if generation == playbackGeneration,
               turnBannerStartedAt == started {
                turnBannerPlayer = nil
            }
        }
    }

    // 237-1: 제로 정지 기본 자세의 마지막 가로 방향은
    // 가로로 실제로 걸은 이동에서만 갱신한다. 워프·시작
    // 귀환의 출발-도착 변위와 끊긴 발판 페이드(사라졌다
    // 나타남)는 걷지 않았으므로 방향을 바꾸지 않는다.
    private func recordWalkedHorizontalDirection(
        _ presentation: PresentationEvent) {
        guard presentation.kind == .move
                || presentation.kind == .retreat,
              let graph, let unitID = presentation.unitID,
              let from = presentation.from,
              let to = presentation.to
        else { return }
        let fromNode = graph.node(from)
        let toNode = graph.node(to)
        if fromNode.x == toNode.x, fromNode.y == toNode.y {
            return
        }
        let fromCenter = MapData.center(
            x: fromNode.x, y: fromNode.y)
        let toCenter = MapData.center(x: toNode.x, y: toNode.y)
        let moveDX = toCenter.x - fromCenter.x
        let moveDY = toCenter.y - fromCenter.y
        // 끊긴 발판 구간은 페이드라 가로로 걷지 않는다.
        // 구체로 걸어 들어가고 나오는 구간만 예외다.
        let stepDistance = Double(hypot(moveDX, moveDY))
        func directionValue(_ ref: NodeRef) -> Int? {
            guard nodeDirections.indices.contains(ref.route),
                  nodeDirections[ref.route].indices
                      .contains(ref.index)
            else { return nil }
            return nodeDirections[ref.route][ref.index]
        }
        let sphereEntry = presentation.kind == .move
            && toNode.linkType == 12
            && toNode.tile == .dummy
            && hasTeleportSphere(toNode)
        let sphereExit = presentation.kind == .retreat
            && fromNode.linkType == 12
            && fromNode.tile == .dummy
            && hasTeleportSphere(fromNode)
        let isGap: Bool
        switch presentation.kind {
        case .move:
            isGap = !sphereEntry
                && (stepDistance > 150
                    || directionValue(to) == 12)
        case .retreat:
            isGap = !sphereExit
                && (stepDistance > 150
                    || directionValue(from) == 12)
        default:
            isGap = false
        }
        guard !isGap else { return }
        if abs(moveDX) > abs(moveDY) {
            let key = PawnKey(
                player: presentation.player, unitID: unitID)
            pawnLastHorizontalIsLeft[key] = moveDX < 0
        }
    }

    // 237-3: 합류 후보 쪽 제로의 마지막 가로 방향을
    // 합류 뒤 살아남는 활성 말 키로 이어준다. 후보
    // 제로가 한 번도 가로로 걷지 않았으면 기본 오른쪽
    // (false)으로 이어 활성 말의 이동 방향에 끌려가지
    // 않게 한다.
    private func transferPawnLastHorizontalAfterJoin(
        _ presentation: PresentationEvent,
        snapshot: GameEngine?) {
        guard presentation.kind == .join,
              let activeUnitID = presentation.unitID,
              let snapshot, let engine,
              snapshot.players.indices
                  .contains(presentation.player),
              engine.players.indices
                  .contains(presentation.player)
        else { return }
        let finalUnitIDs = Set(
            engine.players[presentation.player].units.map(\.id))
        guard let candidate = snapshot
            .players[presentation.player].units.first(where: {
                !finalUnitIDs.contains($0.id)
                    && $0.members.contains { $0.id == 514 }
                    && !transferredJoinCandidateKeys.contains(
                        PawnKey(player: presentation.player,
                                unitID: $0.id))
            })
        else { return }
        let candidateKey = PawnKey(
            player: presentation.player, unitID: candidate.id)
        transferredJoinCandidateKeys.insert(candidateKey)
        pawnLastHorizontalIsLeft[
            PawnKey(player: presentation.player,
                    unitID: activeUnitID)] =
            pawnLastHorizontalIsLeft[candidateKey] ?? false
        pawnLastHorizontalIsLeft.removeValue(
            forKey: candidateKey)
    }

    private func syncDisplayPositions() {
        guard let engine else { displayPositions = [:]; return }
        var positions: [PawnKey: NodeRef] = [:]
        for player in engine.players {
            for unit in player.units {
                positions[PawnKey(player: player.id, unitID: unit.id)]
                    = unit.position
            }
        }
        displayPositions = positions
    }

    // 끊긴 말판 구간은 원본 MVE에서 실제 발판 ->
    // 더미 연결 노드(연결종류 12, 더미 타일, 진입
    // 0칸) -> 방향값 12 도착 노드 순서다(도달 가능
    // 끊긴 진입 139개 전부 더미 연결 노드에서 온다).
    // 구간을 따로 재생하면 체스맨이 실제 발판 끝을
    // 지나 발판 없는 더미 중심까지 불투명하게 걸어간
    // 뒤에야 허공에서 사라져, 발판 끝에서 사라지는
    // 모습이 되지 않는다. 더미를 거치는 연속 이동은
    // 한 구간으로 합쳐 실제 발판 중심에서 페이드
    // 아웃하고 다음 발판 중심에서 페이드 인하게 한다.
    // 후퇴도 마찬가지로 더미를 거치면 한 구간으로
    // 합쳐 실제 발판 중심에서 나타난다.
    // 단, 더미 노드에 원본 DMO 텔레포트 구체(OBS
    // 1162)가 배치된 경우는 예외다(전 맵 연결종류 12
    // 더미 138개 중 100개, 맵 193 워프 게이트 시작
    // 분기 (2,0)/(1,1) 포함). 화살표를 고르면 구체
    // 안으로 걸어 들어가서 사라져야 하는데, 합치면
    // 분기 발판 중심에서 안 가고 사라진다
    // (2026-12-24 사용자 실기기 영상·로그: 맵 193
    // 분기 (1,0)에서 0-2 선택). 구체 더미는 합치지
    // 않아 진입 구간을 걷고, 구체 중심에서 페이드
    // 아웃한다. 후퇴는 구체 안에서 나타나 걸어
    // 나온다.
    private func hasTeleportSphere(
        _ node: RouteNode) -> Bool {
        mapData?.objects.contains {
            $0.objectID == 1162
                && $0.x == node.x && $0.y == node.y
        } ?? false
    }

    private func coalescingDummyMoves(
        _ events: [GameEvent]) -> [GameEvent] {
        guard let graph else { return events }
        var merged: [GameEvent] = []
        for event in events {
            guard let last = merged.last,
                  let first = last.presentation,
                  let second = event.presentation,
                  first.kind == second.kind,
                  first.kind == .move
                    || first.kind == .retreat,
                  first.player == second.player,
                  first.unitID == second.unitID,
                  let from = first.from,
                  let middle = first.to,
                  second.from == middle,
                  let to = second.to,
                  graph.contains(middle)
            else {
                merged.append(event)
                continue
            }
            let middleNode = graph.node(middle)
            guard middleNode.linkType == 12,
                  middleNode.tile == .dummy,
                  !hasTeleportSphere(middleNode)
            else {
                merged.append(event)
                continue
            }
            merged[merged.count - 1] = GameEvent(
                id: event.id, text: event.text,
                sound: event.sound ?? last.sound,
                presentation: PresentationEvent(
                    kind: second.kind,
                    player: second.player,
                    unitID: second.unitID,
                    from: from, to: to,
                    label: second.label))
        }
        return merged
    }

    @MainActor
    private func playSteps(_ rawEvents: [GameEvent]) async {
        let events = coalescingDummyMoves(rawEvents)
        // 237-2: 건너뛰면 재생 전 방향 상태에서 전체
        // 이벤트를 순서대로 다시 적용해 최종 이동 방향과
        // 맞춘다.
        let horizontalBeforePlayback = pawnLastHorizontalIsLeft
        let transferredBeforePlayback =
            transferredJoinCandidateKeys
        let snapshotBeforePlayback = presentationSnapshot
        // 한 행동 안에서 전투가 연달아 이어질 수 있다.
        // 예: 리치와 14대14 동점 재대결로 이긴 뒤 랜덤
        // 타일 4칸 전진 중 아지다하카와 다시 전투가
        // 시작되면 최종 엔진 단계는 아지다하카 전투다.
        // 최종 단계만 보고 앞 전투 결과/죽는 연출을
        // 건너뛰면 리치 화면 그대로 세 번 굴려 세 번째에
        // 죽는 것처럼 보인다. 그래서 전투 주사위마다
        // 다음 전투 시작/주사위 전까지의 결과 구간을
        // 따로 캡처해, 동점 대사와 격파 결과를 그
        // 전투 화면에서 먼저 보여준다.
        // 대응 카드 결정을 기다리며 끝난 앞 행동의
        // 전투 결과 구간은 다음 행동으로 이어진다.
        let carriedOutcome = battleScreen != nil
            && (pendingBattleTotals != nil
                || pendingBattleResult != nil)
        var playedBattleDice = carriedOutcome
        var battleOutcomeShown = !carriedOutcome
        if !carriedOutcome {
            pendingBattleTotals = nil
            pendingBattleResult = nil
        }
        // presentation 없는 이벤트 소리는 연출 종료 뒤로
        // 몰지 않고 이벤트 순서대로, 다음 연출 단계
        // 직전에 재생한다(43회차).
        var pendingCues: [SoundCue] = []
        func flushPendingCues() {
            var deduped: [SoundCue] = []
            for cue in pendingCues where deduped.last != cue {
                // 결과 연출이 이미 낸 패배/자폭 소리는
                // 다시 울리지 않는다.
                if playedBattleDice,
                   cue == .lose || cue == .battle {
                    continue
                }
                deduped.append(cue)
            }
            pendingCues = []
            if !deduped.isEmpty {
                store.audio.play(cues: deduped)
            }
        }
        for (index, event) in events.enumerated() {
            if skipRequested || Task.isCancelled { break }
            guard let presentation = event.presentation else {
                if let sound = event.sound {
                    pendingCues.append(sound)
                }
                continue
            }
            let isBattleDice = presentation.kind == .dice
                && (presentation.battleRollSide != nil
                    || !presentation.secondaryRolls.isEmpty)
            let isDefenderBattleDice = isBattleDice
                && presentation.battleRollSide != 0
            if battleScreen != nil, playedBattleDice,
               !battleOutcomeShown {
                if isBattleDice {
                    // 동점 재대결이면 대사만 보여주고 같은
                    // 화면에서 다시 굴린다. 상대가 바뀐
                    // 주사위면 앞 전투 결과를 닫고 연다.
                    let totals = pendingBattleTotals
                    let isTie = totals.map { $0.0 == $0.1 }
                        ?? false
                    let sameBattle = battleScreen?
                        .matches(presentation) ?? true
                    if isTie, sameBattle {
                        await showBattleResultThenClose(
                            closeAfter: false)
                    } else if !sameBattle {
                        await showBattleResultThenClose()
                    }
                    if skipRequested || Task.isCancelled {
                        break
                    }
                    battleOutcomeShown = true
                } else if presentation.kind != .card
                            || (presentation.label?
                                .contains("획득") ?? false) {
                    // 타일/이동/다음 전투 시작 등 보드
                    // 단계로 넘어가기 전에 앞 전투의
                    // WIN/LOSE와 죽는 연출을 보여주고
                    // 닫는다. 최종 단계가 다음 전투
                    // 대기 중이어도 마찬가지다.
                    await showBattleResultThenClose()
                    if skipRequested || Task.isCancelled {
                        break
                    }
                    battleOutcomeShown = true
                }
            } else if battleScreen != nil,
                      presentation.kind != .battle,
                      presentation.kind != .dice,
                      presentation.kind != .card,
                      let engine, !isAwaitingBattle(engine) {
                // 주사위 없이 끝난 전투(자폭/무효화 등)의
                // 기존 경로다.
                await showBattleResultThenClose()
                if skipRequested || Task.isCancelled { break }
            }
            visibleEventLimit = event.id
            flushPendingCues()
            // 주사위 소리는 굴리기 시작에 맞춰 따로 낸다.
            // 전투는 양쪽 순서대로, 이동은 주사위마다 한 번씩이다.
            let isDice = presentation.kind == .dice
            if let sound = event.sound, !isDice {
                store.audio.play(sound)
            }
            await playStep(presentation)
            if isDefenderBattleDice {
                playedBattleDice = true
                battleOutcomeShown = false
                captureBattleOutcomeSegment(
                    events: events, diceIndex: index,
                    presentation: presentation)
            }
        }
        // 뒤에 보드 연출 단계가 없어도(키퍼 격파 뒤 턴 종료 등)
        // 결과와 죽는 연출을 먼저 보여주고 BATTLE을 닫는다.
        if !skipRequested, !Task.isCancelled,
           battleScreen != nil, let engine,
           !isAwaitingBattle(engine) {
            await showBattleResultThenClose()
        }
        if skipRequested || Task.isCancelled {
            pawnLastHorizontalIsLeft = horizontalBeforePlayback
            transferredJoinCandidateKeys =
                transferredBeforePlayback
            for event in events {
                guard let presentation = event.presentation
                else { continue }
                recordWalkedHorizontalDirection(presentation)
                transferPawnLastHorizontalAfterJoin(
                    presentation,
                    snapshot: snapshotBeforePlayback)
            }
        }
        // 건너뛰기/취소/완료 모두 최종 엔진 상태로 맞춘다.
        foldSegmentCameraUserDelta()
        activeSegment = nil
        nextMoveStart = nil
        highlight = nil
        diceOverlay = nil
        bannerText = nil
        syncBattleScreenAfterPlayback()
        syncDisplayPositions()
        visibleEventLimit = nil
        isAnimating = false
        if !skipRequested {
            flushPendingCues()
        }
        finishPlaybackSideEffects()
        processPendingRoomMessages()
    }

    // 전투 주사위 한 번의 결과 구간만 캡처한다. 대응
    // 카드로 바뀐 최종 합계와 격파/무효화/자폭/동점
    // 대사를 다음 전투 시작이나 다음 전투 주사위
    // 전까지에서 찾는다.
    private func captureBattleOutcomeSegment(
        events: [GameEvent], diceIndex: Int,
        presentation: PresentationEvent) {
        pendingBattleTotals = (
            presentation.primaryTotal
                ?? presentation.rolls.reduce(0, +),
            presentation.secondaryTotal
                ?? presentation.secondaryRolls.reduce(0, +))
        pendingBattleResult = nil
        for event in events.dropFirst(diceIndex + 1) {
            if let next = event.presentation,
               next.kind == .battle
                || (next.kind == .dice
                    && (next.battleRollSide != nil
                        || !next.secondaryRolls.isEmpty)) {
                break
            }
            if let totals = Self.parseBattleTotals(event.text) {
                pendingBattleTotals = totals
            }
            let text = event.text
            if text.contains("자폭으로 양쪽 모두") {
                pendingBattleResult =
                    "자폭! 양쪽 모두 시작 지점으로"
            } else if text.contains("전투 무효화") {
                pendingBattleResult = "전투 무효화"
            } else if text.contains("격파")
                        || text.contains("승부가 안 나겠소")
                        || text.contains("전투 동점") {
                pendingBattleResult = text
            }
        }
    }

    @MainActor
    private func playStep(_ presentation: PresentationEvent) async {
        switch presentation.kind {
        case .dice:
            await playDice(presentation)
        case .move, .retreat, .warp, .returnToStart:
            await playMove(presentation)
        case .branch, .joinPrompt, .join, .decline,
             .battle, .card, .ability, .tile, .win:
            await playHighlight(presentation)
        }
    }

    @MainActor
    private func wait(_ rawSeconds: Double,
                      realTime: Bool = false) async {
        // 벽시계가 바뀌어도 연출 시간이 흔들리지 않게
        // 단조 시계로 기다린다. 전투 주사위처럼 원본
        // 속도를 지켜야 하는 구간은 CPU 연출 배속을
        // 적용하지 않는다.
        let deadline = ProcessInfo.processInfo.systemUptime
            + rawSeconds * (realTime ? 1 : playbackSpeed)
        while true {
            if skipRequested || Task.isCancelled { return }
            let remaining = deadline
                - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 { return }
            let slice = min(0.008, remaining)
            try? await Task.sleep(
                nanoseconds: UInt64(slice * 1_000_000_000))
        }
    }

    // 마감 시각 기준 대기. 명목 시간 누적 방식은 Task.sleep
    // 초과분만큼 구간이 늘어져 칸 사이에서 말 투명도가
    // 튀어 깜빡여 보였다.
    @MainActor
    private func waitUntil(_ deadline: Date) async {
        while true {
            if skipRequested || Task.isCancelled { return }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return }
            let slice = min(0.008, remaining)
            try? await Task.sleep(
                nanoseconds: UInt64(slice * 1_000_000_000))
        }
    }

    @MainActor
    private func playDice(_ presentation: PresentationEvent) async {
        bannerText = nil
        if presentation.battleRollSide != nil
            || !presentation.secondaryRolls.isEmpty {
            await playBattleDice(presentation)
            return
        }
        if let graph, let to = presentation.to {
            let node = graph.node(to)
            focusCamera(
                on: MapData.center(x: node.x, y: node.y),
                resetScale: false, animated: true)
        }
        diceOverlay = DiceOverlayState(
            sides: presentation.sides,
            displayed: presentation.rolls,
            final: presentation.rolls,
            label: presentation.label ?? "주사위",
            settled: false,
            startedAt: Date(),
            rollingIndex: 0)
        // 주사위 2개는 한 번에 던지지 않는다. 하나 튀어
        // 나와 값이 나오고, 다음 하나가 튀어 나와 값이
        // 나온다(빌드 #32 피드백). 먼저 나온 주사위는
        // 최종 눈으로 멈춰 있고 다음 주사위는 그 뒤에
        // 나온다. 무작위 표시는 UI 전용이라 엔진 RNG/행동
        // 로그 재현성에 영향이 없다.
        for index in presentation.rolls.indices {
            if skipRequested { return }
            diceOverlay?.rollingIndex = index
            diceOverlay?.startedAt = Date()
            // 통통 튀는 소리(SND/3000 저역 클릭)는 착지
            // 순간마다 낸다. 궤적 착지는 진행도
            // 0.42/0.68/0.86/1.0(diceRollTransform)이다.
            // 고역 3001을 쓰면 전기 소리로 들린다.
            for bounceWait in [0.59, 0.37, 0.25, 0.19] {
                let slices = max(1, Int(bounceWait / 0.07))
                for _ in 0..<slices {
                    if skipRequested { return }
                    diceOverlay?.displayed[index] = Int.random(
                        in: 1...max(2, presentation.sides))
                    await wait(bounceWait / Double(slices))
                }
                store.audio.play(.dice)
            }
            diceOverlay?.displayed[index] = presentation.rolls[index]
            await wait(0.15)
        }
        diceOverlay?.rollingIndex = nil
        diceOverlay?.displayed = presentation.rolls
        diceOverlay?.settled = true
        await wait(0.1)
        // 이동 중에도 굴린 주사위는 ROLL 위에 남아 있다.
        // 이동 구간이 끝나면 playMove가 지운다.
    }

    // 전투 주사위 순서: ROLL -> 왼쪽(덮친 쪽·공격 측) 앞에 빛 ->
    // 공격 연출 -> 왼쪽 주사위 굴러감 -> 00 자리에 왼쪽
    // 합계 카운트업 -> 오른쪽(방어 측) 앞에 빛 -> 공격 연출 ->
    // 오른쪽 주사위 -> 오른쪽 합계 카운트업 -> 두 번째
    // 파티원 앞에 빛 -> 그 파티원 지력(CHR 능력치[9])이
    // +@로 올라와 합계에 더해진다. CPU가 덮치면 CPU가
    // 왼쪽에 배치돼 선공이고, 오른쪽인 나는 후공이다
    // (2026-12-21 실기기 로그·사용자 확인, video4 전투 구간).
    @MainActor
    private func playBattleDice(
        _ presentation: PresentationEvent
    ) async {
        ensureBattleScreen(presentation: presentation)
        guard var battle = battleScreen else { return }
        // 공개는 왼쪽(덮친 쪽, side 0) 먼저, 오른쪽(방어 측,
        // side 1)은 그쪽 ROLL 뒤에 따로 재생한다. 구버전
        // 이벤트(battleRollSide 없음)는 양쪽을 한 번에 재생한다.
        let sides = presentation.battleRollSide.map { [$0] }
            ?? [battleFirstSide(battle),
                1 - battleFirstSide(battle)]
        if sides.contains(0) {
            // 동점 다시 굴리기면 합계를 00으로 되돌리고 같은
            // 순서를 다시 재생한다.
            battle.attackDice = Array(
                repeating: 1, count: presentation.rolls.count)
            // 왼쪽 공개 이벤트는 아직 공개되지 않은 오른쪽
            // 눈을 숨기려고 secondaryRolls를 비워 보낸다
            // (엔진 logBattleRoll side 0). 그 빈 배열을
            // 주사위 0개로 읽으면 오른쪽 자리표시가 왼쪽
            // ROLL 순간 사라졌다가 오른쪽 ROLL 때 다시
            // 나타난다(2026-12-25 실기기 영상: 왼쪽 합 12,
            // 오른쪽 합 4인 노동자스켈톤전). 원본처럼 양쪽
            // 자리표시는 전투 내내 함께 있어야 하므로,
            // 오른쪽을 함께 공개하는 이벤트일 때만 개수를
            // secondaryRolls에 맞추고, 왼쪽만 공개할 때는
            // 기존 개수를 유지한 채 자리표시로만 되돌린다.
            // 화면이 자리표시 없이 만들어진 경우에만 추정
            // 개수로 채운다.
            let defensePlaceholderCount: Int
            if sides.contains(1)
                || !presentation.secondaryRolls.isEmpty {
                defensePlaceholderCount =
                    presentation.secondaryRolls.count
            } else if battle.defenseDice.isEmpty {
                defensePlaceholderCount =
                    estimatedBattleDiceCount(battle, side: 1)
            } else {
                defensePlaceholderCount = battle.defenseDice.count
            }
            battle.defenseDice = Array(
                repeating: 1,
                count: defensePlaceholderCount)
            battle.attackTotal = nil
            battle.defenseTotal = nil
            battle.attackCountUp = 0
            battle.defenseCountUp = 0
            battle.attackRisingTotal = nil
            battle.defenseRisingTotal = nil
            battle.attackRisingStartedAt = nil
            battle.defenseRisingStartedAt = nil
            battle.deathSide = nil
            battle.deathStartedAt = nil
            battle.bonusStartedAt = nil
            battle.bonusSide = nil
            battle.bonusValue = nil
            battle.bonusShown = false
            battle.resultWinSide = nil
            battle.resultText = nil
            battle.bannerText = nil
        }
        // 오른쪽만 공개하는 구간으로 바로 들어와도(이어하기·
        // 화면 재생성) 빛·공격 구간부터 양쪽 자리표시가
        // 보여야 한다. 주사위 확정 직전에야 개수를 맞추면
        // 그때까지 오른쪽 칸이 비어 보인다.
        if battle.attackDice.isEmpty {
            // 오른쪽 공개 이벤트의 rolls는 이미 공개된 왼쪽
            // 최종 눈이라 자리표시가 아니라 그대로 보여준다.
            if sides.contains(1), !presentation.rolls.isEmpty {
                battle.attackDice = presentation.rolls
            } else {
                let attackPlaceholderCount =
                    presentation.rolls.isEmpty
                    ? estimatedBattleDiceCount(battle, side: 0)
                    : presentation.rolls.count
                battle.attackDice = Array(
                    repeating: 1, count: attackPlaceholderCount)
            }
        }
        if battle.defenseDice.isEmpty {
            let defensePlaceholderCount =
                presentation.secondaryRolls.isEmpty
                ? estimatedBattleDiceCount(battle, side: 1)
                : presentation.secondaryRolls.count
            battle.defenseDice = Array(
                repeating: 1, count: defensePlaceholderCount)
        }
        battle.glowSide = nil
        battle.glowMemberID = nil
        battle.glowStartedAt = nil
        battle.rollPressed = true
        battleScreen = battle

        let firstSide = battleFirstSide(battle)
        for side in sides {
            if skipRequested { return }
            // 캐릭터 앞에 작은 빛이 나타났다 사라진 뒤에만
            // 공격 모션을 취한다(video3/battle-light.mp4:
            // 0.93초 영상에서 작은 반짝임이 먼저 나오고
            // 사라진다). 상대 적/몬스터 차례도 같은 순서다.
            battleScreen?.attackingSide = nil
            battleScreen?.glowSide = side
            battleScreen?.glowMemberID = nil
            battleScreen?.glowStartedAt = Date()
            playBattleGlowSound(battle, side: side)
            let glowRaw = battleGlowRawDuration(
                battle, side: side)
            battleScreen?.glowDuration = glowRaw * playbackSpeed
            await wait(glowRaw)
            if skipRequested { return }
            battleScreen?.glowSide = nil
            battleScreen?.glowStartedAt = nil
            // 공격 자세/연출 + 공격 효과음. 시간은 공격
            // 슬롯 12 총 틱을 원본 틱 속도(30틱/초)로
            // 나눈 값이다. 고정 0.75초로 압축하면 총
            // 64틱(크리스티앙2) 같은 긴 공격이 원본보다
            // 훨씬 빨라진다(빌드 #42 피드백).
            battleScreen?.attackingSide = side
            battleScreen?.attackStartedAt = Date()
            // 원본 총 틱 그대로 재생한다. 효과 그림이
            // 부모보다 늦게 끝나면 그 끝까지 연장한다
            // (42·43회차). 27틱 하한은 두지 않는다.
            // 효과 레코드 길이는 소리 길이까지 포함할 수
            // 있어 그대로 기다리면 안 된다. 띰띰해_지연_
            // OBS 1250 슬롯 12는 총 48틱인데 효과 1253
            // 변이 2 레코드가 시작 18틱/길이 90틱이라
            // 108틱(3.6초)까지 기다렸고, 효과 그림 자체는
            // 변이 총 20틱이라 38틱에 끝났다. 공격 모션
            // 뒤 주사위까지 딜레이가 생긴 원인이다
            // (2026-12-22 실기기 보고).
            let attackRaw = Double(max(
                battleAttackTotalTicks(battle, side: side),
                battleEffectSteps(battle, side: side)
                    .map {
                        $0.start
                            + battleEffectVisualDuration($0)
                    }.max() ?? 0))
                / 30.0
                / battleAttackSpeed(battle, side: side)
            battleScreen?.attackDuration
                = attackRaw * playbackSpeed
            playBattleAttackSound(side: side)
            await wait(attackRaw)
            if skipRequested { return }
            // 주사위 굴러가기: 전부가 한꺼번에 돌기 시작하고
            // 숫자는 왼쪽부터 하나씩 확정된다(video4 원본,
            // 2026-12-21 사용자 재확인). 위에서 떨어져 튀지
            // 않는다. 확정된 주사위만 최종 눈으로 멈추고,
            // 나머지는 확정될 때까지 계속 돈다.
            battleScreen?.attackingSide = nil
            battleScreen?.rollingSide = side
            let finalRolls = side == 0
                ? presentation.rolls : presentation.secondaryRolls
            // 방어 측 발키리 카드로 후공 주사위가 늘어난
            // 경우 자리표시 개수를 최종 개수에 맞춘다.
            if side == 0,
               battleScreen?.attackDice.count != finalRolls.count {
                battleScreen?.attackDice = Array(
                    repeating: 1, count: finalRolls.count)
            }
            if side == 1,
               battleScreen?.defenseDice.count != finalRolls.count {
                battleScreen?.defenseDice = Array(
                    repeating: 1, count: finalRolls.count)
            }
            // 철가면 Destroy/데미안 Block/흑태자 GS 고정
            // 주사위는 개별 굴림을 건너뛰고 전부 6으로
            // 한꺼번에 확정된다(Dice.dll 고정 플래그).
            let fixedUnit = battleUnit(battle, side: side)
            let isFixed = !finalRolls.isEmpty
                && finalRolls.allSatisfy { $0 == 6 }
                && ((side == 0
                        ? presentation.primaryFixedDice
                        : presentation.secondaryFixedDice)
                    ?? (fixedUnit?.hasEffect(
                        side == 0 ? .fixedAttack : .fixedDefense)
                    ?? false))
            if isFixed {
                store.audio.playBattleDice()
                if side == 0 {
                    battleScreen?.attackDice = finalRolls
                } else {
                    battleScreen?.defenseDice = finalRolls
                }
                await wait(0.45)
            }
            if !isFixed, !finalRolls.isEmpty {
                // 전부 동시에 돌기 시작한다. 시작 시각은 한 번만
                // 잡고, 확정 간격마다 다음 번호만 최종 눈으로
                // 바꾼다. 시작 시각을 확정마다 새로 잡으면
                // 남은 주사위 프레임이 처음으로 되돌아간다.
                // 확정 간격은 약 0.96초다(video4). CPU 연출
                // 배속을 적용하면 주사위 회전까지 빨라지므로
                // 이 구간만 실제 시간으로 기다린다.
                battleScreen?.rollingDieIndex = 0
                battleScreen?.rollingStartedAt = Date()
                store.audio.playBattleDice()
                for dieIndex in finalRolls.indices {
                    if skipRequested { return }
                    // 주사위마다 소리 2125를 낸다. 두 개마다
                    // 내면 하나 나오고 하나 빠지는 것처럼
                    // 들린다(2026-12-21 실기기 영상). 소리는
                    // 약 1.36초라 확정 간격 0.96초에서 살짝
                    // 겹치지만 효과음 플레이어가 겹쳐 재생한다.
                    if dieIndex > 0 {
                        store.audio.playBattleDice()
                    }
                    await wait(0.96, realTime: true)
                    if side == 0 {
                        battleScreen?.attackDice[dieIndex]
                            = finalRolls[dieIndex]
                    } else {
                        battleScreen?.defenseDice[dieIndex]
                            = finalRolls[dieIndex]
                    }
                    battleScreen?.rollingDieIndex = dieIndex + 1
                }
                await wait(0.2)
            }
            battleScreen?.rollingSide = nil
            battleScreen?.rollingStartedAt = nil
            battleScreen?.rollingDieIndex = nil
            // 00 자리에 주사위 눈 합이 카운트업으로 올라간다.
            // 지력 지원 등 보정은 양쪽 주사위가 끝난 뒤
            // 결과 확정 때 +숫자가 올라오며 더해진다(영상:
            // 15 -> +3 -> 18). 최종 합계는 따로 보관한다.
            let total = side == 0
                ? (presentation.primaryTotal
                   ?? finalRolls.reduce(0, +))
                : (presentation.secondaryTotal
                   ?? finalRolls.reduce(0, +))
            if side == 0 {
                battleScreen?.attackTotal = total
            } else {
                battleScreen?.defenseTotal = total
            }
            // 역할 속성 보정 ±2는 서포트 연출 전에
            // 합계에 들어가 있다. OBS 1194 속성 그림
            // -> 1196 +2/-2(소리 2162/2165) -> 1195
            // 봉인 사슬을 재생한다.
            let bonus = battleAttributeBonus(
                battle, side: side)
            let initialTotal = max(
                0, finalRolls.reduce(0, +) + bonus.value
                    + bonus.finalEffect)
            if bonus.value != 0 {
                battleScreen?.attributeBonusSide = side
                battleScreen?.attributeBonusValue = bonus.value
                battleScreen?.attributeBonusAttribute
                    = bonus.attribute
                battleScreen?.attributeBonusStartedAt = Date()
                let generation = playbackGeneration
                Task { @MainActor in
                    try? await Task.sleep(
                        nanoseconds: 33_000_000)
                    guard !skipRequested,
                          generation == playbackGeneration
                    else { return }
                    store.audio.playSoundID(
                        bonus.value > 0 ? 2162 : 2165)
                }
                // 1194 슬롯 30틱(1초) 안에 끝낸다.
                await wait(0.4)
                await countUpBattleTotal(
                    side: side, to: initialTotal)
                await wait(0.42)
                battleScreen?.attributeBonusSide = nil
                battleScreen?.attributeBonusStartedAt = nil
            } else {
                await wait(0.3)
                await countUpBattleTotal(
                    side: side, to: initialTotal)
            }
            await wait(0.25)
        }
        // 양쪽 주사위 합이 나온 뒤에야 파티 지력 지원이
        // 붙는다. 왼쪽 공개만으로는 지원 연출을 하지 않는다.
        if sides.contains(1) {
            await playBattleSupport(firstSide: firstSide)
        }
        battleScreen?.rollPressed = false
    }

    // 직접 참가하지 않은 파티원의 지력 지원 목록.
    // 공격 참가자는 members[0], 방어 참가자는 2인 이상일
    // 때 members[1]이고, 나머지가 각자 지력(CHR
    // 능력치[9]) + 지력/팀지력 효과 보너스를 더한다.
    // 엔진 UnitState.intellectSupport와 같은 계산을
    // 멤버별로 나눈 것이다. 살라딘2(공격 4개/지력 1) +
    // 크리스티앙2(지력 3) 파티면 +3이 붙는 구조다.
    // 역할 속성 보정과 최종값 효과. 공격은 검,
    // 방어는 완드 역할이며 맵 속성과 같으면 +2,
    // 반대면 -2다(엔진 attributeBonus와 같은 계산).
    private func battleAttributeBonus(
        _ battle: BattleScreenState, side: Int
    ) -> (value: Int, attribute: ChessmanAttribute,
          finalEffect: Int) {
        guard let unit = battleUnit(battle, side: side),
              let participant = battleParticipant(
                battle, side: side),
              let engine
        else { return (0, .none, 0) }
        let role: ChessmanAttribute = side == 0 ? .sword : .wand
        let value = GameEngine.attributeBonus(
            member: participant, role: role,
            mapAttribute: engine.mapAttribute)
        let finalEffect = unit.effectMagnitude(
            side == 0 ? .attackFinal : .defenseFinal,
            sourceMemberID: participant.id)
        return (value, role, finalEffect)
    }

    private func battleSupportBonuses(
        _ battle: BattleScreenState, side: Int
    ) -> [(member: Chessman, value: Int)] {
        guard let unit = battleUnit(battle, side: side),
              unit.members.count > 1 else { return [] }
        let participant = battleParticipantIndex(
            side: side, memberCount: unit.members.count)
        return unit.members.enumerated().compactMap {
            index, member in
            guard index != participant else { return nil }
            // 컵 역할 속성 보정까지 멤버별로 나눈다.
            // 기여도는 엔진과 같이 0~9로 제한한다.
            let cupBonus = engine.map {
                GameEngine.attributeBonus(
                    member: member, role: .cup,
                    mapAttribute: $0.mapAttribute)
            } ?? 0
            let value = max(0, min(9, member.intellect
                + unit.effectMagnitude(
                    .intellect, sourceMemberID: member.id)
                + unit.effectMagnitude(.teamIntellect)
                + cupBonus))
            return (member, value)
        }
    }

    // 양쪽 합계 뒤 지력 지원 연출. 지원 파티원 앞에
    // 그 멤버 원본 효과 빛이 나오고, +@가 올라와 합계에
    // 더해진다. 3인 파티는 한 명씩 순서대로 보여준다
    // (영상은 2인 파티만 확인돼 한 명씩은 추정이다).
    // 카드/고정값 등 나머지 보정은 빛 없이 +@만 보여준다.
    @MainActor
    private func playBattleSupport(firstSide: Int) async {
        guard let battle = battleScreen, !battle.bonusShown
        else { return }
        for side in [firstSide, 1 - firstSide] {
            if skipRequested { return }
            guard let current = battleScreen else { return }
            let total = side == 0 ? current.attackTotal
                : current.defenseTotal
            guard let total else { continue }
            var supports = battleSupportBonuses(
                current, side: side)
            let shownBase = Int((side == 0
                ? current.attackCountUp
                : current.defenseCountUp).rounded())
            // 나머지 보정(지혜의반지 등) 차액을 마지막
            // 지원자에 합쳐 +@가 쪼개지지 않게 한다.
            if !supports.isEmpty {
                let residual = total - shownBase
                    - supports.reduce(0) { $0 + $1.value }
                if residual != 0 {
                    let last = supports[supports.count - 1]
                    supports[supports.count - 1] =
                        (last.member, last.value + residual)
                }
            }
            var shown = 0
            for support in supports where support.value != 0 {
                if skipRequested { return }
                // 두 번째 파티원 앞에 빛이 먼저 나온다.
                battleScreen?.glowSide = side
                battleScreen?.glowMemberID = support.member.id
                battleScreen?.glowStartedAt = Date()
                playBattleGlowSound(
                    current, side: side,
                    memberID: support.member.id)
                let glowRaw = battleGlowRawDuration(
                    current, side: side,
                    memberID: support.member.id)
                battleScreen?.glowDuration
                    = glowRaw * playbackSpeed
                await wait(glowRaw)
                battleScreen?.glowSide = nil
                battleScreen?.glowMemberID = nil
                battleScreen?.glowStartedAt = nil
                await playBattleBonus(
                    side: side, value: support.value,
                    attribute: support.member.attribute)
                shown += support.value
            }
            let residual = total - shownBase - shown
                - supports.filter { $0.value == 0 }
                    .reduce(0) { $0 + $1.value }
            if residual != 0 {
                await playBattleBonus(side: side, value: residual)
            }
        }
        battleScreen?.bonusShown = true
    }

    @MainActor
    private func playBattleBonus(
        side: Int, value: Int,
        attribute: ChessmanAttribute? = nil
    ) async {
        // 서포트 빛이 사라진 뒤 +@가 올라오면서
        // 합계에 바로 더해진다. 빛과 숫자 사이에
        // 멈춤을 두지 않는다(battle-death.mp4:
        // +3이 합계로 올라가며 15 -> 18).
        battleScreen?.bonusSide = side
        battleScreen?.bonusValue = value
        battleScreen?.bonusAttribute = attribute
        battleScreen?.bonusStartedAt = Date()
        // 양수만 원본 소리 2133이 확정이다. 시작 틱
        // 1이라 한 틱 뒤에 낸다.
        if value > 0 {
            let generation = playbackGeneration
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 33_000_000)
                guard !skipRequested,
                      generation == playbackGeneration
                else { return }
                store.audio.playSoundID(2133)
            }
        }
        let current = side == 0
            ? (battleScreen?.attackCountUp ?? 0)
            : (battleScreen?.defenseCountUp ?? 0)
        // +@ 자체가 올라오는 숫자라 작은 숫자를 또 띄우지
        // 않는다. 큰 합계는 +@가 닿는 시점에 바뀐다.
        // 지력 지원값은 파티 멤버 지력에 따라 달라진다.
        // 사용자 영상(살라딘 파티): 셰라자드 +3이 06
        // 아래에서 올라와 닿은 뒤 09로 바뀌고, 바로
        // 버몬트 자세가 시작돼 +2가 올라와 11이 된다.
        // +@가 보이기 시작해 합계가 바뀌기까지 약
        // 17틱이고, 다음 지원자까지 멈춤이 없다.
        // battle-death.mp4 +3(15 -> 18)도 같은 간격이다.
        await countUpBattleTotal(
            side: side, to: Int(current.rounded()) + value,
            risingValue: nil, duration: 17.0 / 30.0)
        battleScreen?.bonusStartedAt = nil
        battleScreen?.bonusSide = nil
        battleScreen?.bonusValue = nil
        battleScreen?.bonusAttribute = nil
    }

    // 작은 합계 숫자가 아래에서 올라와 큰 합계에 닿기까지
    // 걸리는 시간(원본 속도 기준). 사용자 영상에서 작은
    // 13이 00 아래에 나타나 올라와 사라진 뒤 큰 숫자가
    // 13으로 바뀌기까지 약 0.5초다.
    static let battleTotalRiseDuration = 0.5

    // 합계 숫자 연출. 큰 숫자를 한 번에 바꾸지 않는다.
    // 작은 숫자(처음 합계면 합계 자체, 이후 보정이면
    // 부호 붙은 차액)가 합계 아래에서 올라와 큰 숫자에
    // 닿은 뒤에야 큰 합계가 새 값으로 바뀐다. 양쪽
    // 진영 모두 같은 순서다. risingValue가 nil이면
    // 지력 지원 +@처럼 올라오는 숫자를 따로 보여주는
    // 단계라 작은 숫자를 중복해 띄우지 않는다.
    @MainActor
    private func countUpBattleTotal(
        side: Int, to total: Int,
        risingValue: Int?? = nil,
        duration: Double = battleTotalRiseDuration
    ) async {
        let current = Int((side == 0
            ? (battleScreen?.attackCountUp ?? 0)
            : (battleScreen?.defenseCountUp ?? 0)).rounded())
        let rising: Int?
        if let risingValue {
            rising = risingValue
        } else if current == 0 {
            rising = total
        } else {
            rising = total - current
        }
        if let rising, rising != 0 {
            if side == 0 {
                battleScreen?.attackRisingTotal = rising
                battleScreen?.attackRisingStartedAt = Date()
            } else {
                battleScreen?.defenseRisingTotal = rising
                battleScreen?.defenseRisingStartedAt = Date()
            }
        }
        await wait(duration)
        // 건너뛰어도 최종 합계는 확정하고 올라오던 작은
        // 숫자는 지운다.
        if side == 0 {
            battleScreen?.attackCountUp = Double(total)
            battleScreen?.attackRisingTotal = nil
            battleScreen?.attackRisingStartedAt = nil
        } else {
            battleScreen?.defenseCountUp = Double(total)
            battleScreen?.defenseRisingTotal = nil
            battleScreen?.defenseRisingStartedAt = nil
        }
    }

    // MVE 노드 방향값(0~5) -> 말 방향. 방향값은 도착 칸으로
    // 들어오는 이동 방향과 전수 일치한다(25개 맵, 도착 델타
    // 대조). 한 칸 이동은 화면에서 항상 옆으로 크게 움직이는
    // 대각선(중심 간격 (104,40.5))이라, 참고 영상에서도
    // 체스맨은 위/앞을 본 채 옆으로 미끄러지지 않고 이동
    // 방향 쪽 옆을 보고 걷는다(사용자 확인). 그래서 왼쪽
    // 계열은 옆 왼쪽(1), 오른쪽 계열은 옆 오른쪽(3, 거울상),
    // 곧장 아래로 오는 방향값 3만 앞(2)으로 둔다.
    // 스프라이트는 뒤/옆/앞 세 방향뿐이라 오른쪽은 거울상이다.
    static func facing(nodeDirection: Int) -> Int? {
        switch nodeDirection {
        case 0: return 0  // 위-왼쪽/위: 뒤
        case 1: return 4  // 위-오른쪽: 뒤 거울상
        case 2: return 3  // 오른쪽/아래-오른쪽: 옆 오른쪽
        case 3: return 2  // 아래: 앞
        case 4: return 5  // 아래-왼쪽: 앞 거울상
        case 5: return 1  // 왼쪽/위-왼쪽: 옆 왼쪽
        default: return nil  // 12 더미, 13 시작
        }
    }

    // 화면 이동 벡터 -> 방향. 옆으로 이동하면 옆을 보고
    // 걷는다. 가로 이동이 세로보다 크거나 같으면 옆 슬롯
    // (오른쪽은 거울상), 곧장 위/아래로만 움직일 때만
    // 뒤/앞 슬롯을 쓴다.
    static func facing(dx: CGFloat, dy: CGFloat) -> Int {
        // 옆으로 이동하면 옆모습, 위로 이동하면 뒷모습,
        // 아래로 이동하면 앞모습이다. 육각 한 칸의 대각선
        // (104,40.5)은 옆 이동이고, 곧장 위/아래(0,81)만
        // 뒤/앞이다.
        if abs(dx) > abs(dy) {
            return dx >= 0 ? 3 : 1
        }
        if dy < 0 {
            return dx > 0 ? 4 : 0
        }
        return dx < 0 ? 5 : 2
    }

    // 노드 방향값으로 정한 말 방향. 없으면 nil이다.
    private func nodeFacing(_ ref: NodeRef) -> Int? {
        guard nodeDirections.indices.contains(ref.route),
              nodeDirections[ref.route].indices.contains(ref.index)
        else { return nil }
        return Self.facing(
            nodeDirection: nodeDirections[ref.route][ref.index])
    }

    @MainActor
    private func playMove(_ presentation: PresentationEvent) async {
        guard let graph, let unitID = presentation.unitID,
              let from = presentation.from, let to = presentation.to
        else { return }
        let key = PawnKey(player: presentation.player, unitID: unitID)
        let fromNode = graph.node(from)
        let toNode = graph.node(to)
        // 같은 좌표 합류 구간(전 맵 51개)은 사라질 이유가
        // 없다. 방향도 바꾸지 않고 표시 위치만 즉시 바꾼다.
        if fromNode.x == toNode.x, fromNode.y == toNode.y,
           presentation.kind == .move
            || presentation.kind == .retreat {
            displayPositions[key] = to
            return
        }
        let fromCenter = MapData.center(x: fromNode.x, y: fromNode.y)
        let toCenter = MapData.center(x: toNode.x, y: toNode.y)
        // 방향은 실제 화면 이동 벡터로 정한다. 노드 방향값은
        // 위/위-왼쪽처럼 서로 다른 벡터를 같은 값으로 묶어,
        // 이동 중에 쓰면 같은 방향인데 모습이 바뀌어 불안정해
        // 보인다. 이 방향은 이동 구간에서만 쓰고, 멈추면
        // 정면을 바라본다.
        let moveDX = toCenter.x - fromCenter.x
        let moveDY = toCenter.y - fromCenter.y
        pawnFacings[key] = Self.facing(dx: moveDX, dy: moveDY)
        // 제로 정지 기본 자세는 마지막 가로 방향을 따른다.
        // 가로로 걸은 이동에서만 갱신하고 세로 이동·워프·
        // 시작 귀환·끊긴 발판 페이드에서는 유지한다(237-1).
        recordWalkedHorizontalDirection(presentation)
        displayPositions[key] = from
        // 원작 이동: 이어진 말판은 연속으로 걷고, 말판이
        // 끊긴 구간에서만 출발 중심에서 사라져 다음 말판
        // 중심에 나타난다. 끊김 판정은 원본 MVE 노드
        // 좌표로 계산한 화면 중심 거리다. 도달 가능
        // 이동 간선(다음 노드/분기/합류) 전수 대조에서
        // 이어진 말판 중심 거리는 81px 또는 약 112px뿐이고,
        // 그다음은 약 160px 이상이다. 특히 격자 델타
        // (1,-1)/(-1,1)인 동서 이동은 방향값이 2/5로
        // 정상 방향이지만 중심이 208px 떨어져 타일
        // 너비 145px 사이에 63px 빈틈이 생긴다.
        // 방향값 12만 보면 이 동서 구간 411개를 놓쳐
        // 빈 땅을 그대로 걸어간다(2026-12-22 실기기
        // 영상·로그: 맵 197 시작 칸에서 상자 칸, 더미
        // 칸에서 다음 더미 칸으로 이동). 방향값 12는
        // 더미 연결 노드를 합친 구간의 안전망으로 남긴다.
        // 전진은 도착 방향값, 후퇴는 거슬러 나가는
        // 출발 노드의 방향값만 본다.
        func directionValue(_ ref: NodeRef) -> Int? {
            guard nodeDirections.indices.contains(ref.route),
                  nodeDirections[ref.route].indices
                      .contains(ref.index)
            else { return nil }
            return nodeDirections[ref.route][ref.index]
        }
        let stepDistance = Double(hypot(
            toCenter.x - fromCenter.x,
            toCenter.y - fromCenter.y))
        // 이어진 말판 최대 중심 거리(약 112px)와 끊긴
        // 구간 최소 중심 거리(약 160px) 사이를 기준으로
        // 삼는다. 동서 208px 구간도 끊긴 발판이다.
        let disconnectedStep = stepDistance > 150
        // 구체가 있는 연결 더미(연결종류 12)로는
        // 걸어 들어가고(전진), 구체에서 걸어 나온다
        // (후퇴). 동서 208px 진입 18개도 거리만으로
        // 페이드하면 구체 앞에서 사라졌다 구체 안에
        // 나타나 다시 사라지므로, 이 진입/퇴장 구간은
        // 끊긴 구간으로 보지 않는다. 구체에서 방향값
        // 12 도착 노드로 가는 구간과 그 역방향은
        // 도착/출발 노드가 연결종류 12가 아니라서
        // 그대로 구체 중심 페이드가 된다.
        let sphereEntry = presentation.kind == .move
            && toNode.linkType == 12
            && toNode.tile == .dummy
            && hasTeleportSphere(toNode)
        let sphereExit = presentation.kind == .retreat
            && fromNode.linkType == 12
            && fromNode.tile == .dummy
            && hasTeleportSphere(fromNode)
        let isGap: Bool
        switch presentation.kind {
        case .move:
            isGap = !sphereEntry
                && (disconnectedStep
                    || directionValue(to) == 12)
        case .retreat:
            isGap = !sphereExit
                && (disconnectedStep
                    || directionValue(from) == 12)
        default:
            isGap = false
        }
        let duration: Double
        let bigFade: Bool
        switch presentation.kind {
        case .warp:
            // 원본 워프는 사라짐/카메라 팬/나타남까지
            // 약 3.5초다. 라벨 캡슐은 띄우지 않는다.
            duration = 3.5; bigFade = true
        case .returnToStart:
            duration = 2.2; bigFade = true
        case .retreat:
            duration = isGap
                ? min(1.0, max(0.85, 0.82 + stepDistance / 1800))
                : 0.28
            bigFade = false
        default:
            // 끊긴 구간은 끝자락 걷기가 없어 사라짐·
            // 카메라·나타남만 약 1초다.
            duration = isGap
                ? min(1.1, max(0.95, 0.88 + stepDistance / 1600))
                : 0.42
            bigFade = false
        }
        let followOffset = followTarget(for: toCenter)
        let targetOffset = followOffset ?? offset
        // 연속 칸 이동은 이전 구간 종료 시각에 바로 이어
        // 시작한다. 구간 사이 빈틈에서 투명도가 튀지 않는다.
        // 다만 끊긴 구간은 페이드인이 끝나 완전히
        // 불투명해진 뒤 정지 구간을 먼저 거친다. 다음
        // 걷기는 그 정지가 끝난 뒤에만 시작한다.
        let now = Date()
        let start = max(now, nextMoveStart ?? now)
        let end = start.addingTimeInterval(duration * playbackSpeed)
        let holdEnd = isGap
            ? end.addingTimeInterval(
                MoveSegment.gapFadeInHold * playbackSpeed)
            : end
        nextMoveStart = holdEnd
        segmentCameraUserDelta = .zero
        activeSegment = MoveSegment(
            key: key, from: fromCenter, to: toCenter,
            start: start, duration: duration * playbackSpeed,
            fade: isGap, bigFade: bigFade, toRef: to,
            fromOffset: offset, toOffset: targetOffset,
            followsTarget: followOffset != nil)
        if isGap,
           let shown = presentationEngine ?? engine,
           shown.players.indices.contains(presentation.player),
           shown.players[presentation.player].units
               .first(where: { $0.id == unitID })?
               .members.contains(where: { $0.id == 514 })
               == true {
            // 제로 dash 효과음. 구간이 미래 시작이면
            // 그 시각에 맞춰 재생한다.
            let generation = playbackGeneration
            let delay = max(0, start.timeIntervalSinceNow)
            Task { @MainActor in
                if delay > 0.01 {
                    try? await Task.sleep(nanoseconds:
                        UInt64(delay * 1_000_000_000))
                }
                guard !skipRequested,
                      generation == playbackGeneration
                else { return }
                store.audio.playSoundID(318)
            }
        }
        if presentation.kind == .warp
            || presentation.kind == .returnToStart {
            // 역방향 워프 소리 2142는 나타나는 시점이다.
            let generation = playbackGeneration
            let delay = duration * playbackSpeed * 0.75
            Task { @MainActor in
                try? await Task.sleep(nanoseconds:
                    UInt64(delay * 1_000_000_000))
                guard !skipRequested,
                      generation == playbackGeneration
                else { return }
                store.audio.playSoundID(2142)
            }
        }
        await waitUntil(end)
        displayPositions[key] = to
        // 굴린 주사위는 전투 진입까지 ROLL 위에 남는다.
        // 전투 화면이 열릴 때 지운다.
        // 246-1: 구간 중 팬한 양을 끝 오프셋에 남긴다.
        foldSegmentCameraUserDelta()
        if isGap {
            // activeSegment를 유지한 채 기다리면 진행도 1,
            // 불투명도 1인 채 다음 발판 중심에서 제자리
            // 발 동작을 계속한다. 이 정지가 끝나기
            // 전에는 다음 이동 구간을 재생하지 않는다.
            await waitUntil(holdEnd)
            // 정지 구간 중 팬한 양도 접어 넣는다(246-1).
            foldSegmentCameraUserDelta()
        }
        activeSegment = nil
    }

    // 보드 카드/타일 강조 효과 OBS. 코드 호출형 효과 중
    // 그림으로 대응이 확인되는 것(대응 추정, ID/틱 원본).
    private static func boardHighlightEffectID(
        label: String) -> Int {
        if label.contains("상자")
            || label.contains("획득") { return 1147 }
        if label.contains("비둘기") { return 1155 }
        if label.contains("클로버")
            || label.contains("4리프") { return 1142 }
        if label.contains("저주") { return 1149 }
        if label.contains("워프")
            || label.contains("텔레포트") { return 1127 }
        if label.contains("운석")
            || label.contains("아마게돈")
            || label.contains("아마겟돈") { return 1121 }
        if label.contains("3칸") { return 1131 }
        if label.contains("4칸") { return 1176 }
        if label.contains("창") { return 1160 }
        return 1118
    }

    // 어빌리티/승리 강조 슬롯(15/16, 없으면 14)의
    // 종류 1 소리 이벤트를 연출 시간에 비례해
    // 재생한다. 슬롯 소리를 버리면 시라노 마법
    // 동작 309~313 효과음 1878이 제단·보드 어디서도
    // 안 나온다(2026-12-25 실기기 지적). 원본 슬롯
    // 15 소리는 시라노뿐이고, 슬롯 16 소리는 승리
    // 음성 25종이다. 자식 효과 OBS 안 소리도
    // 시작 틱 기준으로 합친다.
    private func playHighlightSlotSounds(
        _ presentation: PresentationEvent, duration: Double
    ) {
        guard presentation.kind == .ability
                || presentation.kind == .win,
              let shown = presentationEngine ?? engine,
              shown.players.indices.contains(
                presentation.player)
        else { return }
        let player = shown.players[presentation.player]
        let unit = player.units.first {
            $0.id == presentation.unitID
        } ?? player.activeUnit
        let preferred = presentation.kind == .ability
            ? 15 : 16
        func slotSounds(
            _ member: Chessman
        ) -> (slot: Int, sounds: [(tick: Int, soundID: Int)],
              totalTicks: Int)? {
            let animations = store.chessmanAnimations(member)
            for slot in [preferred, 14]
            where animations.indices.contains(slot)
                && animations[slot].isUsable {
                var sounds = animations[slot].sounds.map {
                    (tick: $0.start, soundID: $0.soundID)
                }
                for effect in animations[slot].effects {
                    let child = store.effectAnimations(
                        effectID: effect.effectID)
                    guard child.indices.contains(
                        effect.variant) else { continue }
                    sounds += child[effect.variant].sounds
                        .map {
                            (tick: effect.start + $0.start,
                             soundID: $0.soundID)
                        }
                }
                return (slot, sounds,
                        animations[slot].totalTicks)
            }
            return nil
        }
        // 발동 멤버는 어빌리티 이름이 라벨과 같은
        // 멤버, 없으면 슬롯 소리가 있는 멤버, 그래도
        // 없으면 리더다.
        let member = unit.members.first {
            $0.ability?.displayName == presentation.label
        } ?? unit.members.first {
            !(slotSounds($0)?.sounds.isEmpty ?? true)
        } ?? unit.leader
        guard let found = slotSounds(member),
              found.totalTicks > 0 else { return }
        for sound in found.sounds.sorted(
            by: { $0.tick < $1.tick }) {
            let delay = Double(sound.tick)
                / Double(found.totalTicks)
                * duration * playbackSpeed
            if delay <= 0.01 {
                store.audio.playSoundID(sound.soundID)
            } else {
                let generation = playbackGeneration
                Task { @MainActor in
                    try? await Task.sleep(
                        nanoseconds: UInt64(
                            delay * 1_000_000_000))
                    guard !skipRequested,
                          generation == playbackGeneration
                    else { return }
                    store.audio.playSoundID(sound.soundID)
                }
            }
        }
    }

    @MainActor
    private func playHighlight(_ presentation: PresentationEvent) async {
        // 전투 시작: BATTLE 화면으로 전환한다. 합계는 00부터다.
        if presentation.kind == .battle {
            ensureBattleScreen(presentation: presentation)
            if var battle = battleScreen {
                battle.attackTotal = nil
                battle.defenseTotal = nil
                battle.attackCountUp = 0
                battle.defenseCountUp = 0
                battle.attackRisingTotal = nil
                battle.defenseRisingTotal = nil
                battle.attackRisingStartedAt = nil
                battle.defenseRisingStartedAt = nil
                battle.resultText = nil
                battle.deathSide = nil
                battle.bonusStartedAt = nil
                battle.bonusSide = nil
                battle.bonusValue = nil
                battle.bonusShown = false
                battle.glowMemberID = nil
                battle.resultWinSide = nil
                battle.bannerText = nil
                if battle.attackDice.isEmpty {
                    battle.attackDice = Array(
                        repeating: 1,
                        count: estimatedBattleDiceCount(
                            battle, side: 0))
                }
                if battle.defenseDice.isEmpty {
                    battle.defenseDice = Array(
                        repeating: 1,
                        count: estimatedBattleDiceCount(
                            battle, side: 1))
                }
                battleScreen = battle
            }
            bannerText = nil
            // 원본 전투 진입은 즉시 전환이다.
            await wait(0.05)
            return
        }
        // 전투 중 카드: BATTLE 화면 안에서 보여준다.
        if presentation.kind == .card, battleScreen != nil {
            battleScreen?.bannerText = presentation.label
            syncBattleTotalsFromPhase()
            await wait(0.55)
            battleScreen?.bannerText = nil
            return
        }
        // 합류가 확정되는 순간 표시 스냅샷의 말 구성을
        // 최종 엔진에 맞춘다. 행동 전 스냅샷을 그대로 두면
        // 합류 뒤 남은 이동에서 후보 말만 움직이고 흡수된
        // 말이 합류 칸에 남아 다음 행동에야 파티가 함께
        // 움직이는 것처럼 보인다(2026-12-23 실기기 로그:
        // 얀지슈카가 흑태자와 합류한 뒤 남은 이동에서
        // 흑태자만 분기 칸으로 이동).
        if presentation.kind == .join,
           let snapshot = presentationSnapshot,
           let engine {
            // 237-3: 후보 제로 방향을 활성 말 키로 잇는다.
            transferPawnLastHorizontalAfterJoin(
                presentation, snapshot: snapshot)
            presentationSnapshot = snapshot
                .presentationSnapshotAfterJoin(final: engine)
        }
        guard let graph, let to = presentation.to else { return }
        let node = graph.node(to)
        let center = MapData.center(x: node.x, y: node.y)
        // 클로버(OBS 1142)는 발밑에서 최대 177px,
        // 자식 반짝임(1138)은 207px까지 솟는다. 말을
        // 보드 중심에 두면 카메라 배율 1.25에서 위가
        // 화면 밖으로 잘리므로(2026-12-27 실기기 지적),
        // 클로버 연출 때만 말 위 55px 지점을 중심으로
        // 잡아 말을 아래쪽에 두고 전체가 보이게 한다.
        let highlightLabel = presentation.label ?? ""
        let isCloverHighlight = highlightLabel.contains("클로버")
            || highlightLabel.contains("4리프")
        let cameraCenter = isCloverHighlight
            ? CGPoint(x: center.x, y: center.y - 55)
            : center
        // 강조 지점이 화면 밖이면 카메라를 부드럽게 옮긴다.
        if let target = followTarget(for: cameraCenter) {
            let segment = MoveSegment(
                key: PawnKey(player: -1, unitID: -1),
                from: center, to: center, start: Date(),
                duration: 0.35 * playbackSpeed,
                fromOffset: offset, toOffset: target)
            segmentCameraUserDelta = .zero
            activeSegment = segment
            await wait(0.35)
            foldSegmentCameraUserDelta()
            activeSegment = nil
        }
        let duration: Double = {
            switch presentation.kind {
            case .win: return 1.6
            // OBS 1118이 66틱(2.2초)이라 중간에 끊지 않는다.
            case .ability: return 2.2
            case .joinPrompt, .join, .decline, .branch: return 0.15
            default:
                // 감옥/DOA 원본 창은 0.45초 번쩍임으로
                // 끝나지 않게 1초 보여준다.
                let label = presentation.label ?? ""
                if label.contains("감옥")
                    || label.contains("DOA")
                    || label.contains("사느냐") {
                    return 1.0
                }
                // 카드/타일 효과는 원본 OBS 틱을 끝까지
                // 재생한다. 0.45초(13틱)로 자르면 비둘기
                // 1155(77틱)·상자 1147(63틱)·저주
                // 1149(76틱)처럼 긴 효과가 중간에 끊겨
                // 이미지가 깨져 보인다.
                if presentation.kind == .card
                    || presentation.kind == .tile {
                    let effectID = Self
                        .boardHighlightEffectID(label: label)
                    let animation = store
                        .effectAnimations(effectID: effectID)
                        .first
                    var ticks = animation?.totalTicks ?? 0
                    // 자식 효과가 부모보다 늦게 끝나면
                    // 그 끝까지 재생한다(상자 1147->1148은
                    // 틱 9+92=101에 끝난다).
                    if let animation {
                        for child in animation.effects {
                            ticks = max(
                                ticks,
                                child.start + child.duration)
                        }
                    }
                    // 워프는 순방향+역방향 각 28틱이다.
                    if effectID == 1127 { ticks = max(ticks, 56) }
                    if ticks > 0 {
                        return max(0.45, Double(ticks) / 30)
                    }
                }
                return 0.45
            }
        }()
        bannerText = [.joinPrompt, .join, .decline, .branch]
            .contains(presentation.kind)
            ? nil : presentation.label
        // 2135는 홀짝저주 자세 슬롯 9~11 자식 효과
        // 1114의 소리다. 신의저주 타일(1149 소리 2146)/
        // 저주 카드와 겹치지 않게 홀수/짝수저주
        // 어빌리티 강조 때만 낸다(43회차).
        if presentation.kind == .ability,
           let label = presentation.label,
           label.contains("홀수저주")
               || label.contains("짝수저주") {
            store.audio.playSoundID(2135)
        }
        playHighlightSlotSounds(
            presentation, duration: duration)
        highlight = HighlightState(
            center: center,
            kind: presentation.kind,
            start: Date(),
            duration: duration * playbackSpeed,
            player: presentation.player,
            unitID: presentation.unitID ?? -1)
        await wait(duration)
        highlight = nil
        bannerText = nil
    }

    // MARK: BATTLE 화면

    private func isAwaitingBattle(_ engine: GameEngine) -> Bool {
        if case .awaitingBattle = engine.phase { return true }
        return false
    }

    // 엔진 전투 단계에서 BATTLE 화면 상태를 만든다. 호출 시점은
    // 전투 연출 단계에 도착했을 때와, 연출 없이 전투 중 상태로
    // 진입했을 때뿐이다.
    private func makeBattleScreenFromPhase() -> BattleScreenState? {
        guard let engine,
              case .awaitingBattle(_, let context) = engine.phase
        else { return nil }
        var battle = BattleScreenState(context: context)
        if battle.attackDice.isEmpty {
            battle.attackDice = Array(
                repeating: 1,
                count: estimatedBattleDiceCount(battle, side: 0))
        }
        if battle.defenseDice.isEmpty {
            battle.defenseDice = Array(
                repeating: 1,
                count: estimatedBattleDiceCount(battle, side: 1))
        }
        return battle
    }

    // 지금 보여줄 BATTLE 화면. 엔진은 주사위 숫자가 정해지는
    // 순간 만나는 지점까지 이미 진행한 상태라, 연출 재생 중에
    // 엔진 단계만 보고 화면을 파생하면 체스맨이 걸어가는
    // 도중에 전투 화면이 먼저 나온다. 그래서 연출 중에는
    // 전투 단계에 도착해 명시적으로 연 화면(battleScreen)만
    // 보여주고, 파생은 이어하기/스냅샷으로 전투 중 진입한
    // 경우처럼 연출이 없을 때만 한다.
    private var effectiveBattleScreen: BattleScreenState? {
        if let battleScreen { return battleScreen }
        guard !isAnimating else { return nil }
        return makeBattleScreenFromPhase()
    }

    // 전투 연출 단계에 도착했을 때 BATTLE 화면을 연다. 이동
    // 연출이 만나는 칸까지 재생된 뒤에만 호출된다.
    private func ensureBattleScreen(
        presentation: PresentationEvent? = nil) {
        diceOverlay = nil
        if let presentation,
           let fromEvent = BattleScreenState(
               presentation: presentation) {
            // 연출 구간 상대가 지금 화면과 다르면 그
            // 구간의 상대로 교체한다. 최종 엔진 단계는
            // 마지막 전투라 앞 전투에 쓰면 안 된다.
            if battleScreen?.matches(presentation) != true {
                battleScreen = fromEvent
                battleAbilityPlayerID = engine.flatMap {
                    initialBattleAbilityPlayerID(
                        engine: $0, attacker: fromEvent.attacker,
                        defender: fromEvent.defenderPlayer,
                        stage: .preRoll,
                        decisionPlayer: fromEvent.attacker)
                }
            }
            return
        }
        if battleScreen == nil {
            battleScreen = makeBattleScreenFromPhase()
            if let engine,
               case .awaitingBattle(let player, let context)
                   = engine.phase {
                battleAbilityPlayerID =
                    initialBattleAbilityPlayerID(
                        engine: engine, attacker: context.attacker,
                        defender: context.defenderPlayer,
                        stage: context.stage,
                        decisionPlayer: player)
            }
        }
    }

    private func battleUnit(_ battle: BattleScreenState,
                            side: Int) -> UnitState? {
        guard let engine else { return nil }
        if side == 0 {
            return engine.players[battle.attacker].units
                .first { $0.id == battle.attackerUnitID }
        }
        guard let defender = battle.defenderPlayer else { return nil }
        return engine.players[defender].units
            .first { $0.id == battle.defenderUnitID }
    }

    // 전투 앞자리 참가자 번호. 공격 측은 members[0],
    // 방어 측은 2인 이상일 때 members[1]이다. 예: 살라딘
    // 선발·데미안 후발 파티가 상대 턴에 덮쳐져 방어
    // 쪽이 되면 보드와 반대로 데미안이 앞자리(VS 쪽),
    // 살라딘이 뒤자리다. 엔진 방어 주사위/지력 지원
    // 규칙과 같은 번호를 화면 자리에도 쓴다.
    private func battleParticipantIndex(
        side: Int, memberCount: Int
    ) -> Int {
        side == 1 && memberCount > 1 ? 1 : 0
    }

    private func battleParticipant(
        _ battle: BattleScreenState, side: Int
    ) -> Chessman? {
        guard let unit = battleUnit(battle, side: side) else {
            return nil
        }
        let index = battleParticipantIndex(
            side: side, memberCount: unit.members.count)
        return unit.members.indices.contains(index)
            ? unit.members[index] : unit.members.first
    }

    private func estimatedBattleDiceCount(
        _ battle: BattleScreenState, side: Int
    ) -> Int {
        if side == 1, battle.defenderPlayer == nil {
            // keeperDefenseDice는 아마게돈 반감까지
            // 반영한 유효 개수다.
            return max(0, battle.keeperDefenseDice)
        }
        guard let unit = battleUnit(battle, side: side),
              let engine,
              let player = side == 0
                ? battle.attacker : battle.defenderPlayer
        else {
            return 1
        }
        // 원시 공/방 개수가 아니라 아마게돈 반감·등급
        // 효과·고정 주사위까지 반영한 유효 개수로
        // 자리표시를 만든다. 원시 개수로 만들면 롤을
        // 눌렀을 때 주사위가 갑자기 줄어든다
        // (2026-12-27 실기기 제로 4개 -> 2개).
        return max(0, engine.placeholderBattleDiceCount(
            player: player, unit: unit, attacking: side == 0))
    }

    // 왼쪽이 선공, 오른쪽이 후공이다. 덮친 쪽(공격 측)은
    // 항상 왼쪽 side 0, 방어 측은 오른쪽 side 1에 배치되므로
    // 위치 기준과 공격/방어 기준이 같다. 내 캐릭터가 오른쪽
    // 방어 측이어도 왼쪽 빛·공격·주사위·합계가 먼저 나오고,
    // 지력 지원 순서도 같은 기준을 쓴다.
    private func battleFirstSide(_ battle: BattleScreenState) -> Int {
        0
    }

    // 공격 소리 목록(틱, 소리 ID). 공격 슬롯 12 직접
    // 소리와, 슬롯 12가 스폰하는 효과 OBS 안의 종류 1
    // 소리 이벤트를 시작 틱 기준으로 합친다. 체스맨과
    // 배치 몬스터 모두 같은 경로라 효과음이 전부
    // 연결된다. 원본 대조: 1096->2118, 1098->2120,
    // 1101->2122, 1225->2175, 1228->2181, 1238->2184,
    // 1273->2179, 슬라임 직접 2158, 고렘 직접 2159.
    private func battleAttackSounds(
        _ battle: BattleScreenState, side: Int
    ) -> [(tick: Int, soundID: Int)] {
        let animations: [SpriteAnimation]
        if let participant = battleParticipant(
            battle, side: side) {
            animations = store.chessmanAnimations(participant)
        } else if side == 1, let objectID = battle.keeperObjectID {
            animations = store.effectAnimations(effectID: objectID)
        } else {
            return []
        }
        guard animations.indices.contains(12) else { return [] }
        var out: [(tick: Int, soundID: Int)] = animations[12]
            .sounds.map { ($0.start, $0.soundID) }
        for step in animations[12].effects {
            let effectAnimations = store.effectAnimations(
                effectID: step.effectID)
            // 없는 변이(바루스 1098 변이2)는 변이 0
            // 소리로 대신 재생하지 않는다(42회차).
            guard effectAnimations.indices
                .contains(step.variant)
            else { continue }
            let slot = step.variant
            for sound in effectAnimations[slot].sounds {
                out.append((step.start + sound.start,
                            sound.soundID))
            }
        }
        return out.sorted { $0.tick < $1.tick }
    }

    private func playBattleAttackSound(side: Int) {
        guard let battle = battleScreen else { return }
        let sounds = battleAttackSounds(battle, side: side)
        if sounds.isEmpty {
            // 원본 소리 이벤트가 없는 특수 데이터만
            // 속성 기반 추정으로 폴백한다.
            if let participant = battleParticipant(
                battle, side: side) {
                store.audio.playAttack(
                    attribute: participant.attribute,
                    seed: participant.id)
            } else {
                store.audio.playAttack(attribute: nil, seed: 7)
            }
            return
        }
        for sound in sounds {
            let delay = Double(sound.tick) / 30.0
                * playbackSpeed
                / battleAttackSpeed(battle, side: side)
            if delay <= 0.01 {
                store.audio.playSoundID(sound.soundID)
            } else {
                let generation = playbackGeneration
                Task { @MainActor in
                    try? await Task.sleep(
                        nanoseconds: UInt64(delay * 1_000_000_000))
                    guard !skipRequested,
                          generation == playbackGeneration,
                          battleScreen != nil else { return }
                    store.audio.playSoundID(sound.soundID)
                }
            }
        }
    }

    private func syncBattleTotalsFromPhase() {
        guard let engine,
              case .awaitingBattle(_, let context) = engine.phase,
              context.stage == .response
        else { return }
        battleScreen?.attackTotal = context.attackTotal
        battleScreen?.defenseTotal = context.defenseTotal
        if battleScreen?.bonusShown == true {
            battleScreen?.attackCountUp
                = Double(context.attackTotal)
            battleScreen?.defenseCountUp
                = Double(context.defenseTotal)
        } else {
            battleScreen?.attackCountUp = Double(
                context.attackRolls.reduce(0, +))
            battleScreen?.defenseCountUp = Double(
                context.defenseRolls.reduce(0, +))
        }
        battleScreen?.attackDice = context.attackRolls
        battleScreen?.defenseDice = context.defenseRolls
    }

    // 전투가 끝나는 행동의 새 이벤트에서 최종 합계와 결과 문구를
    // 캡처한다. 판정 자체는 엔진이 이미 끝낸 상태다.
    private func captureBattleOutcome(newEvents: [GameEvent],
                                      battleEnded: Bool) {
        guard battleEnded,
              battleScreen != nil || effectiveBattleScreen != nil
        else { return }
        pendingBattleTotals = nil
        pendingBattleResult = nil
        // 다음 전투 시작 뒤 결과까지 거꾸로 찾으면 앞
        // 전투 화면에 다음 전투 결과가 붙는다. 앞 구간에
        // 결과가 있으면 그 구간만 본다.
        let beforeNextBattle = Array(newEvents.prefix {
            $0.presentation?.kind != .battle
        })
        let hasOutcome = beforeNextBattle.contains {
            Self.parseBattleTotals($0.text) != nil
                || $0.text.contains("격파")
                || $0.text.contains("전투 무효화")
                || $0.text.contains("자폭으로 양쪽 모두")
        }
        let source = hasOutcome ? beforeNextBattle : newEvents
        for event in source.reversed() {
            let text = event.text
            if pendingBattleTotals == nil,
               let totals = Self.parseBattleTotals(text) {
                pendingBattleTotals = totals
            }
            if pendingBattleResult == nil {
                if text.contains("자폭으로 양쪽 모두") {
                    pendingBattleResult = "자폭! 양쪽 모두 시작 지점으로"
                } else if text.contains("전투 무효화") {
                    pendingBattleResult = "전투 무효화"
                } else if text.contains("격파") {
                    pendingBattleResult = text
                }
            }
            if pendingBattleTotals != nil,
               pendingBattleResult != nil { break }
        }
    }

    static func parseBattleTotals(_ text: String) -> (Int, Int)? {
        // "(12 vs 9)" 또는 "합 12 vs ... 합 9" 형태를 찾는다.
        let patterns = [
            "\\((\\d+) vs (\\d+)\\)",
            "합 (\\d+) vs .* 합 (\\d+)",
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(
                pattern: pattern),
                  let match = regex.firstMatch(
                    in: text,
                    range: NSRange(text.startIndex..., in: text)),
                  let first = Range(match.range(at: 1), in: text),
                  let second = Range(match.range(at: 2), in: text),
                  let a = Int(text[first]), let b = Int(text[second])
            else { continue }
            return (a, b)
        }
        return nil
    }

    // 합계 비교 -> 진 쪽 죽는 연출 -> BATTLE 화면 닫기.
    // 후진/귀환은 그다음 보드에서 재생된다. 차이만큼 후퇴하고,
    // 차이 7 이상이면 시작 지점으로 돌아간다(기존 규칙).
    @MainActor
    private func showBattleResultThenClose(
        closeAfter: Bool = true) async {
        guard var battle = battleScreen else { return }
        if let totals = pendingBattleTotals {
            battle.attackTotal = totals.0
            battle.defenseTotal = totals.1
            if !battle.bonusShown {
                // 표시 합계는 주사위 눈 합에서 시작해 지력
                // 지원 단계에서 최종 합계로 올라간다.
                battle.attackCountUp = Double(
                    battle.attackDice.reduce(0, +))
                battle.defenseCountUp = Double(
                    battle.defenseDice.reduce(0, +))
            }
        }
        battleScreen = battle
        // 지력 지원 +@는 양쪽 주사위 합 뒤에 이미 보여줬다
        // (playBattleSupport). 대응 카드로 합계가 바뀐
        // 경우만 최종 합계까지 다시 카운트업한다. 아직
        // 못 보여준 전투(이어하기 등)는 여기서 같은 순서로
        // 지원 파티원 빛과 +@를 재생한다.
        if battle.bonusShown {
            if let attackTotal = battleScreen?.attackTotal,
               Int((battleScreen?.attackCountUp ?? 0).rounded())
                   != attackTotal {
                await countUpBattleTotal(side: 0, to: attackTotal)
            }
            if let defenseTotal = battleScreen?.defenseTotal,
               Int((battleScreen?.defenseCountUp ?? 0).rounded())
                   != defenseTotal {
                await countUpBattleTotal(
                    side: 1, to: defenseTotal)
            }
        } else {
            await playBattleSupport(
                firstSide: battleFirstSide(battle))
        }
        battle = battleScreen ?? battle
        let attack = battle.attackTotal ?? 0
        let defense = battle.defenseTotal ?? 0
        let special = pendingBattleResult
        if let special, special.contains("무효화") {
            battle.resultText = special
            battleScreen = battle
            await wait(0.7)
        } else if let special, special.contains("자폭") {
            battle.resultText = special
            battle.deathSide = battleFirstSide(battle)
            battle.deathStartedAt = Date()
            battleScreen = battle
            store.audio.play(.battle)
            await wait(0.9)
        } else if attack != defense {
            let loserSide = attack > defense ? 1 : 0
            let diff = abs(attack - defense)
            // WIN/LOSE 글자와 진 쪽 흰 빛 섬광/무릎 꿇은
            // 자세가 동시에 나온다(원본 참고 영상).
            battle.resultWinSide = 1 - loserSide
            battle.deathSide = loserSide
            battle.deathStartedAt = Date()
            // "키퍼 ○○ 격파" 같은 결과 글씨는 화면에
            // 띄우지 않는다(2026-12-22 사용자 지시).
            // 원본 전투 화면도 WIN/LOSE 그림과 죽는
            // 연출만 있고 중앙 결과 문구가 없다.
            // special 자체는 아래 격파 키퍼 제거 판정에
            // 그대로 쓰므로 지우지 않는다. 격파일 때
            // 차이 설명으로 대체하지도 않는다.
            battle.resultText =
                special?.contains("격파") == true
                ? nil
                : (special
                    ?? (diff >= 7
                        ? "차이 \(diff) · 시작 지점으로"
                        : "차이 \(diff)만큼 후퇴"))
            battleScreen = battle
            store.audio.play(.lose)
            // 제로 승리 포즈 r22_06~07(엄지척)이 시작되는
            // 20틱에 승리 소리 319를 낸다. 포즈는
            // deathStartedAt부터 슬롯 14를 재생하므로
            // 같은 기준에 맞춘다(2026-12-29 사용자 지시).
            // 슬롯 14·16 소리 레코드도 같은 틱이다.
            if let winSide = battle.resultWinSide,
               let winUnit = battleUnit(
                battle, side: winSide),
               winUnit.members.contains(where: {
                   $0.id == 514
               }) {
                let generation = playbackGeneration
                let delay = 20.0 / 30.0 * playbackSpeed
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds:
                        UInt64(delay * 1_000_000_000))
                    guard !skipRequested,
                          generation == playbackGeneration,
                          battleScreen?.resultWinSide
                              == battle.resultWinSide
                    else { return }
                    store.audio.playSoundID(319)
                }
            }
            // video4: 구체 시작 후 약 0.24~0.32초에 진
            // 파티가 사라지고 구체 잔광만 남는다(41회차).
            await wait(0.28)
            battleScreen?.vanishedSide = loserSide
            await wait(1.57)
        } else {
            // 흑태자/철가면/데미안 동점은 특수 대사를
            // 길게 보여주고 재대결한다(원본 Dice.dll).
            let specialNames = ["흑태자", "철가면", "데미안"]
            let members = [0, 1].flatMap {
                battleUnit(battle, side: $0)?.members ?? []
            }
            if let member = members.first(where: { member in
                specialNames.contains { member.name.contains($0) }
            }) {
                battle.resultText = special
                    ?? "\(member.name): 이렇게 싸우다간 승부가 "
                    + "안 나겠소, 어빌리티를 쓰지 않고 "
                    + "상대해 드리지요"
                battleScreen = battle
                await wait(1.6)
            } else {
                battle.resultText = special ?? "동점! 다시 굴리기"
                battleScreen = battle
                await wait(0.7)
            }
        }
        if closeAfter {
            // 결과/죽는 연출을 다 보여준 뒤부터 보드에서도
            // 격파된 키퍼를 뺀다. 행동 전 스냅샷을 그대로
            // 쓰면 뒤이은 타일 이동 때 죽은 몬스터가 다시
            // 나타나 그 앞을 지나가는 것처럼 보인다.
            if let keeperID = battle.keeperID,
               special?.contains("격파") == true
                || special?.contains("자폭") == true
                || (attack > defense
                    && special?.contains("무효화") != true) {
                defeatedKeeperIDsDuringPlayback.insert(keeperID)
            }
            battleScreen = nil
            battleAbilityPlayerID = nil
            store.audio.cancelQueuedCues()
            selectedBattleCardID = nil
        } else {
            // 동점 재대결: 같은 BATTLE 화면에서 다시
            // 굴리므로 대사만 지우고 화면은 유지한다.
            battleScreen?.resultText = nil
            battleScreen?.resultWinSide = nil
            battleScreen?.deathSide = nil
            battleScreen?.deathStartedAt = nil
            battleScreen?.vanishedSide = nil
        }
        pendingBattleTotals = nil
        pendingBattleResult = nil
    }

    private func syncBattleScreenAfterPlayback() {
        guard let engine else {
            battleScreen = nil
            battleAbilityPlayerID = nil
            return
        }
        if isAwaitingBattle(engine) {
            ensureBattleScreen()
            battleScreen?.attackingSide = nil
            battleScreen?.rollingSide = nil
            battleScreen?.rollingStartedAt = nil
            battleScreen?.rollingDieIndex = nil
            battleScreen?.glowSide = nil
            battleScreen?.glowStartedAt = nil
            battleScreen?.rollPressed = false
            syncBattleTotalsFromPhase()
        } else if battleScreen != nil {
            // 건너뛰기 등으로 결과 단계를 못 본 경우 바로 닫는다.
            battleScreen = nil
            battleAbilityPlayerID = nil
            selectedBattleCardID = nil
            pendingBattleTotals = nil
            pendingBattleResult = nil
        }
    }

    // BATTLE 화면 ROLL. 고른 카드가 있으면 그 카드를 내고,
    // 없으면 카드 없이 진행한다. 컴퓨터 차례는 자동으로
    // 눌린 것처럼 진행된다(runComputerTurns).
    private func battleRollPressed() {
        guard !isAnimating, canDecide, let engine,
              case .awaitingBattle(let player, let context)
                  = engine.phase,
              player == localPlayerID
        else { return }
        // 사람끼리 전투면 누른 순간 ABILITY 칸이 누른 사람
        // 체스맨으로 바뀐다. 상대 차례가 됐다는 이유만으로는
        // 바뀌지 않는다.
        // 방어 측이 후공 ROLL을 누르는 순간 ABILITY 칸이
        // 방어 측 체스맨으로 바뀐다.
        if initialBattleAbilityPlayerID(
            engine: engine, attacker: context.attacker,
            defender: context.defenderPlayer,
            stage: context.stage, decisionPlayer: player) != nil {
            battleAbilityPlayerID = player
        }
        battleScreen?.rollPressed = true
        let cardID = selectedBattleCardID
        selectedBattleCardID = nil
        if let cardID,
           engine.battleCards(player: player)
               .contains(where: { $0.id == cardID }) {
            apply(.battleCard(cardID: cardID))
        } else {
            apply(.passBattle)
        }
    }

    private func battleSideName(_ battle: BattleScreenState,
                                side: Int) -> String {
        guard let engine else { return "" }
        if side == 0 {
            return engine.players[battle.attacker].displayName
        }
        if let defender = battle.defenderPlayer {
            return engine.players[defender].displayName
        }
        return battle.keeperName ?? "몬스터"
    }

    private func battleStatusText(_ battle: BattleScreenState,
                                  engine: GameEngine) -> String {
        if let result = battle.resultText { return result }
        if let banner = battle.bannerText { return banner }
        if let side = battle.attackingSide {
            return "\(battleSideName(battle, side: side)) 공격!"
        }
        if let side = battle.rollingSide {
            return "\(battleSideName(battle, side: side)) 주사위"
        }
        if case .awaitingBattle(let player, let context)
            = engine.phase {
            if player == localPlayerID, canDecide, !isAnimating {
                let cards = engine.battleCards(player: player)
                if context.stage == .preRoll
                    || context.stage == .defenderRoll {
                    // 공격 측은 선공, 방어 측은 왼쪽 공개 뒤
                    // 후공이다. 양쪽 다 카드 선택+ROLL 한 번이다.
                    return cards.isEmpty
                        ? "ROLL을 눌러"
                        : "카드를 고르고 ROLL을 눌러"
                }
                return cards.isEmpty
                    ? "ROLL을 눌러 결과 보기"
                    : "카드를 고르고 ROLL을 눌러"
            }
            return "\(engine.players[player].displayName) 차례"
        }
        return ""
    }

    // 사진 구도: 보드 위에 어둡게 덮고 BATTLE 글자, 양쪽 합계,
    // 대좌 위 체스맨, VS, 양쪽 주사위, 왼쪽 카드 손패, 아래 ROLL.
    // 세로 위치는 원본 800x600에서 상단 바 30을 뺀 보드
    // 기준이다. BATTLE 중심 55(stage 85), 합계 중심
    // 110(stage 140), 체스맨/대좌 원점 239(stage 269),
    // 주사위 윗변 305, ROLL 중심 384(stage 414,
    // eventRoll1.spr 앵커 -41,-16, 원점 stage 약 405).
    @ViewBuilder
    private func battleScreenView(_ battle: BattleScreenState,
                                  engine: GameEngine,
                                  boardSize: CGSize) -> some View {
        TimelineView(.animation(
            minimumInterval: fastFrameInterval)) {
            timeline in
            let now = timeline.date
            let entryElapsed = now.timeIntervalSince(
                battle.enteredAt)
            // 스마트폰은 상단 바 1.25배·하단 패널 세로
            // 1.1배라 보드 높이가 418에서 395.3으로
            // 줄어든다. 원본 전투 좌표를 그대로 쓰면
            // 2줄 주사위 아래쪽(원본 y 402)과 전투
            // ROLL(중심 y 384)이 하단 패널 뒤로
            // 잘린다(2026-12-24 실기기 사진).
            // 체스맨·대좌·주사위 크기는 그대로 두고
            // 스마트폰에서만 머리글/아래 연출/ROLL을
            // 나눠 위로 올린다. 폰 전투 ROLL 이미지는
            // 태블릿과 같은 96x56(배율 1)으로 줄인다
            // (2026-12-31 폰 사진: 1.25배 ROLL이 VS 쪽
            // 주사위에 닿아 보였다). 태블릿은 보드 높이
            // 418에 ROLL 아래변 412라 여백이 6뿐이라
            // (2026-12-31 아이패드 사진) ROLL과 그 위
            // 주사위만 14 올려 아래변 398, 여백 20을
            // 둔다. 태블릿에서는 ROLL 위 큰 주사위가
            // VS에 닿아(2026-12-31 아이패드 사진)
            // BATTLE·양쪽 합계는 16, 대좌·체스맨·
            // 양쪽 주사위 등 아래 연출은 20 올려
            // VS와 주사위 사이에 간격을 둔다.
            // 아이폰은 상단 속성 판 밑 방패 장식이
            // BATTLE에 닿아(2027-01-01 실기기 #318)
            // 요소별로 나눠 조정한다. BATTLE·양쪽
            // 합계 머리글은 -14→+4로 18 내려 BATTLE
            // 윗변 y 38이라 방패 아랫변(y 32.5)과
            // 5.5 벌어진다. 체스맨·대좌·양쪽 주사위
            // 아래 연출은 -29→-23으로 6 더 내린다
            // (2줄 주사위 아래변 379). VS는 대좌와
            // 한 장인 winBattle.spr #1에서 가운데
            // 조각(x 142~213)만 잘라 -37로 둬 지금보다
            // 8 올린다(VS 아래변 y 265.5). ROLL과
            // ROLL 위 주사위는 6 올려 ROLL -27(중심
            // y 357, 아래변 385라 대화창까지 여백
            // 약 10.3), 주사위 -37(중심 y 304, 윗변
            // 281이라 VS와 간격 15.5)이다. WIN/LOSE는
            // 머리글을 따라 내려 합계와의 원래 간격을
            // 지킨다. 태블릿도 상단 방패 장식(아랫변
            // 보드 y 25)에 BATTLE 윗변(y 18)이 닿아
            // (2027-01-01 태블릿 사진) 머리글을 -16에서
            // 0으로 내려 윗변 y 34로 장식과 9 벌어지게
            // 한다. 아래 연출·VS·ROLL은 그대로다.
            let battleHeaderYOffset: CGFloat =
                phoneUIScale > 1 ? 4 : 0
            let battleLowerYOffset: CGFloat =
                phoneUIScale > 1 ? -23 : -20
            let battleVsYOffset: CGFloat =
                phoneUIScale > 1 ? -37 : -20
            let battleRollYOffset: CGFloat =
                phoneUIScale > 1 ? -27 : -14
            let battleRollDieYOffset: CGFloat =
                phoneUIScale > 1 ? -37 : -14
            // WIN/LOSE는 머리글을 따라가 합계와의
            // 원래 간격(58)을 지킨다.
            let battleResultYOffset: CGFloat =
                battleHeaderYOffset
            ZStack {
                // 배경 탭 건너뛰기는 두지 않는다. ROLL 탭이 배경
                // 탭으로 함께 인식되면 빛/공격/주사위 연출이
                // 시작하자마자 건너뛰어진다.
                // 첫 프레임(약 0.08초)은 어둡게 덮지 않는다.
                Color.black.opacity(
                    entryElapsed < 0.08 ? 0 : 0.25)
                // 대좌 + VS (winBattle.spr #1). 없으면 그려서 대체.
                // 원본 winBattle.spr #1(355x113)을 원본
                // 크기로 그린다. 양쪽 대좌 중심은
                // 스프라이트 중심에서 ±107.5px라 체스맨
                // 위치(±108)와 맞고, 적이랑 발판 위치가
                // 똑같아진다. 중심 y 292는 원본 원점
                // stage y 269에서 도출했다
                // (battleDiceGridCenterY 주석 참고).
                // 아이폰만 VS를 대좌와 따로 움직인다:
                // VS 글자 픽셀은 프레임 x 142~213,
                // y 31~66이라 왼쪽 대좌(x 0~141)·VS
                // (x 142~213)·오른쪽 대좌(x 214~354)
                // 세 조각으로 잘라 VS만 battleVsYOffset,
                // 대좌는 battleLowerYOffset에 둔다.
                if store.uiFrame(entry: "IMG/winBattle.spr",
                                 frame: 1) == nil {
                    ZStack {
                        HStack(spacing: 130) {
                            battlePedestalFallback
                            battlePedestalFallback
                        }
                        Text("VS")
                            .font(.system(size: 44, weight: .heavy,
                                          design: .rounded))
                            .foregroundStyle(.red)
                            .shadow(color: .black, radius: 3)
                    }
                    .position(x: boardSize.width / 2,
                              y: 292 + battleLowerYOffset)
                } else if phoneUIScale > 1 {
                    DiceResourceImage(
                        entry: "IMG/winBattle.spr", frame: 1,
                        crop: CGRect(x: 0, y: 0,
                                     width: 142, height: 113))
                        .frame(width: 142, height: 113)
                        .position(x: boardSize.width / 2 - 106.5,
                                  y: 292 + battleLowerYOffset)
                    DiceResourceImage(
                        entry: "IMG/winBattle.spr", frame: 1,
                        crop: CGRect(x: 214, y: 0,
                                     width: 141, height: 113))
                        .frame(width: 141, height: 113)
                        .position(x: boardSize.width / 2 + 107,
                                  y: 292 + battleLowerYOffset)
                    DiceResourceImage(
                        entry: "IMG/winBattle.spr", frame: 1,
                        crop: CGRect(x: 142, y: 0,
                                     width: 72, height: 113))
                        .frame(width: 72, height: 113)
                        .position(x: boardSize.width / 2 + 0.5,
                                  y: 292 + battleVsYOffset)
                } else {
                    DiceResourceImage(entry: "IMG/winBattle.spr",
                                      frame: 1)
                        .scaledToFit()
                        .frame(width: 355, height: 113)
                        .position(x: boardSize.width / 2,
                                  y: 292 + battleLowerYOffset)
                }
                // BATTLE 글자 (winBattle.spr #0)
                ZStack {
                    if store.uiFrame(entry: "IMG/winBattle.spr",
                                     frame: 0) == nil {
                        Text("BATTLE")
                            .font(.system(size: 44, weight: .heavy,
                                          design: .rounded))
                            .foregroundStyle(.yellow)
                            .shadow(color: .red, radius: 4)
                    }
                    DiceResourceImage(entry: "IMG/winBattle.spr",
                                      frame: 0)
                        .scaledToFit()
                        .frame(width: 222, height: 42)
                }
                .position(x: boardSize.width / 2,
                          y: 55 + battleHeaderYOffset)
                // 양쪽 합계. 작은 숫자가 아래에서 올라와
                // 큰 숫자에 닿은 뒤에야 큰 합계가 바뀐다.
                // 올라오는 숫자는 큰 숫자 뒤에 그려 닿으면
                // 가려져 합쳐진 것처럼 보인다.
                // 지력 지원 +@도 큰 합계 뒤에 그린다.
                // 합계 아래에서 올라와 닿으면 큰 숫자에
                // 가려져 합쳐진 것처럼 보이고, 그 순간
                // 큰 합계가 바뀐다(사용자 영상 +3 -> 09,
                // +2 -> 11).
                battleBonusView(battle, side: 0, now: now)
                    .position(x: boardSize.width / 2 - 125,
                           y: 110 + battleHeaderYOffset)
                battleBonusView(battle, side: 1, now: now)
                    .position(x: boardSize.width / 2 + 125,
                           y: 110 + battleHeaderYOffset)
                battleTotalView(battle, side: 0, now: now)
                    .position(x: boardSize.width / 2 - 125,
                           y: 110 + battleHeaderYOffset)
                battleTotalView(battle, side: 1, now: now)
                    .position(x: boardSize.width / 2 + 125,
                           y: 110 + battleHeaderYOffset)
                // 속성 보정 ±2 체인(1194/1196/1195).
                battleAttributeBonusView(battle, now: now)
                    .position(x: boardSize.width / 2,
                          y: 210 + battleHeaderYOffset)
                // WIN/LOSE 글자는 합계 아래, 캐릭 머리 위에
                // 뜬다(참고 사진 battle-win-lose.png).
                // 체스맨보다 뒤에 그려 몸에 가려지지 않고,
                // 앞 메인 캐릭 머리 위치에 맞춘다. 자원은
                // 원본 OBS 1167 #23 WIN / #24 LOSE다.
                if let winSide = battle.resultWinSide {
                    battleResultLabel(win: true)
                        .position(
                            x: boardSize.width / 2
                                + (winSide == 0 ? -108 : 108),
                            y: 168 + battleResultYOffset)
                    battleResultLabel(win: false)
                        .position(
                            x: boardSize.width / 2
                                + (winSide == 0 ? 108 : -108),
                            y: 168 + battleResultYOffset)
                }
                // 대좌 위 체스맨 (파티 전원 발판 안에 모임)
                battleChessmen(battle, side: 0, now: now)
                    .position(x: boardSize.width / 2 - 108,
                          y: 247 + battleLowerYOffset)
                battleChessmen(battle, side: 1, now: now)
                    .position(x: boardSize.width / 2 + 108,
                          y: 247 + battleLowerYOffset)
                // 진 쪽 흰 빛 섬광(효과 OBS 1112 변이 1).
                if let deathSide = battle.deathSide {
                    battleDeathFlashView(battle, side: deathSide,
                                         now: now)
                        .position(
                            x: boardSize.width / 2
                                + (deathSide == 0 ? -108 : 108),
                            y: 247 + battleLowerYOffset)
                }
                // 공격 직전 빛은 대좌/체스맨 위 최상위에 그린다.
                // 체스맨 컨테이너 안에 두면 대좌/VS에 가려 안
                // 보였다(빌드 #28 피드백).
                if let glowSide = battle.glowSide {
                    battleGlowView(battle, side: glowSide, now: now)
                        .position(
                            x: boardSize.width / 2
                                + (glowSide == 0 ? -108 : 108),
                            y: 247 + battleLowerYOffset)
                }
                // 공격 이펙트 펑: 공격 모션 중에 효과 OBS가
                // 캐릭터 앞에서 터진다(video3/battle-dice.mp4
                // 무기 끝 불꽃). 빛 단계와 분리한다.
                if let attackingSide = battle.attackingSide {
                    battleAttackEffectView(
                        battle, side: attackingSide, now: now)
                        .position(
                            x: boardSize.width / 2
                                + (attackingSide == 0 ? -108 : 108),
                            y: 247 + battleLowerYOffset)
                }
                // 양쪽 주사위. 첫 줄 윗변(y 305)이
                // 원본 주사위 흰 면 윗변(보드 y 약 310)에
                // 맞고 발판 아래에 밀착한다.
                diceGrid(battle.attackDice,
                         rollingProgress: battleRollingProgress(
                            battle, side: 0, now: now),
                         rollingIndex: battle.rollingSide == 0
                            ? battle.rollingDieIndex : nil)
                    .position(
                        x: boardSize.width / 2 - 125,
                        y: Self.battleDiceGridCenterY(
                            count: battle.attackDice.count)
                            + battleLowerYOffset)
                diceGrid(battle.defenseDice,
                         rollingProgress: battleRollingProgress(
                            battle, side: 1, now: now),
                         rollingIndex: battle.rollingSide == 1
                            ? battle.rollingDieIndex : nil)
                    .position(
                        x: boardSize.width / 2 + 125,
                        y: Self.battleDiceGridCenterY(
                            count: battle.defenseDice.count)
                            + battleLowerYOffset)
                // 왼쪽 카드 손패
                // 지력 지원 때 속성 아이콘은 띄우지 않는다.
                // 사용자 영상과 video4 같은 구간, battle-death
                // +3 구간 모두 지원자 자세/빛 뒤에 +@만
                // 합계 아래에서 올라온다.
                // 원본 전투 화면에는 중앙 상태 문구가 없다.
                // 특수 대사/카드 배너만 잠깐 보여준다.
                // 원본에 없는 "차이 N만큼 후퇴" 설명은
                // 띄우지 않는다. 특수 대사/배너만 보여준다.
                if let text = (battle.resultText.flatMap {
                        $0.contains("후퇴")
                            || $0.contains("격파") ? nil : $0
                    } ?? battle.bannerText) {
                    // 배너는 세 줄·축소로 끝까지
                    // 보여준다(206회차 20번).
                    Text(text)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black, radius: 3)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.center)
                        .frame(width: 560)
                        .position(x: boardSize.width / 2,
                              y: 205 + battleLowerYOffset)
                }
                // 아래 ROLL
                battleRollButton(battle, engine: engine)
                    .position(x: boardSize.width / 2,
                          y: 384 + battleRollYOffset)
                // 전투 ROLL 위 주사위. 원본 영상(video4)과
                // battle-roll-big-dice.png: ROLL을 누르기
                // 전에는 옆 주사위와 같은 크기로 분홍 ROLL
                // 위에 돌아가고, ROLL을 누르면 사라진다.
                // 빛/공격/양쪽 주사위 연출 중에도 다시
                // 나타나지 않는다. 다음 ROLL을 기다리는
                // 단계(awaitingBattle)에서만 다시 보인다.
                // 그림은 원본 OBS 1171 슬롯 12다.
                // ROLL 버튼보다 뒤에 그려 주사위가 앞으로
                // 나온다(빌드 #49: 주사위가 ROLL 뒤에 가려짐).
                if entryElapsed >= 0.08,
                   !battle.rollPressed,
                   isAwaitingBattle(engine),
                   battle.resultWinSide == nil,
                   battle.attackingSide == nil,
                   battle.glowSide == nil,
                   battle.rollingSide == nil {
                    let size = Self.battleDiceSize(
                        count: max(battle.attackDice.count,
                                   battle.defenseDice.count))
                    let rollProgress = Double(Int(now
                        .timeIntervalSinceReferenceDate
                        * 30) % 32) / 32
                    // 원본 영상에서는 첫 등장부터 최종
                    // 높이에 나타난다(48회차 정정). 낙하
                    // 구간 없이 제자리에서 돌아간다.
                    DieView(value: 1, size: size,
                            rollProgress: rollProgress,
                            battleRoll: true)
                        .position(
                            x: boardSize.width / 2,
                            y: 341 + battleRollDieYOffset)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: boardSize.width, height: boardSize.height)
            .clipped()
        }
    }

    // 큰 합계와 그 아래에서 올라오는 작은 숫자.
    // 작은 숫자는 합계 아래 40px에서 시작해 큰 숫자
    // 자리까지 올라가고, 큰 숫자 뒤에 그려 닿으면
    // 가려진다. 큰 합계 값 자체는 countUpBattleTotal이
    // 상승이 끝난 뒤에 바꾼다.
    @ViewBuilder
    private func battleTotalView(
        _ battle: BattleScreenState, side: Int, now: Date
    ) -> some View {
        let value = Int((side == 0
            ? battle.attackCountUp
            : battle.defenseCountUp).rounded())
        let rising = side == 0
            ? battle.attackRisingTotal
            : battle.defenseRisingTotal
        let started = side == 0
            ? battle.attackRisingStartedAt
            : battle.defenseRisingStartedAt
        ZStack {
            if let rising, let started {
                let progress = min(1, max(0,
                    now.timeIntervalSince(started)
                    / max(0.1, Self.battleTotalRiseDuration
                          * playbackSpeed)))
                Group {
                    if value == 0, rising > 0 {
                        OriginalSmallBattleNumber(value: rising)
                    } else {
                        OriginalBonusNumber(value: rising)
                    }
                }
                .offset(y: 40 * (1 - progress))
                .opacity(1)
            }
            battleTotal(value)
        }
    }

    // 속성 보정 ±2: 1194 속성 그림 + 1196 +2/-2 +
    // 1195 봉인. 앵커 원점을 합계 아래에 둔다.
    @ViewBuilder
    private func battleAttributeBonusView(
        _ battle: BattleScreenState, now: Date
    ) -> some View {
        if let side = battle.attributeBonusSide,
           let started = battle.attributeBonusStartedAt {
            let tick = Int(now.timeIntervalSince(started) * 30)
            let attribute = battle.attributeBonusAttribute
            let slot = attribute.rawValue * 2
                + (battle.attributeBonusValue < 0 ? 1 : 0)
            let animations = store.effectAnimations(
                effectID: 1194)
            let frame = animations.indices.contains(slot)
                ? (animations[slot].frameIndex(
                    atTick: min(29, tick), loop: false)
                   ?? attribute.rawValue)
                : attribute.rawValue
            ZStack {
                if tick >= 1, tick < 13 {
                    let sealAnimations = store
                        .effectAnimations(effectID: 1195)
                    let sealFrame = sealAnimations.first?
                        .frameIndex(atTick: tick - 1,
                                    loop: false) ?? 0
                    OriginalOBSImage(objectID: 1195,
                                     frame: sealFrame,
                                     useAnchor: true)
                }
                AttributeBonusImage(frame: frame)
                OriginalOBSImage(
                    objectID: 1196,
                    frame: battle.attributeBonusValue > 0
                        ? 0 : 1,
                    useAnchor: true)
            }
            .offset(x: side == 0 ? -125 : 125, y: -60)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func battleBonusView(_ battle: BattleScreenState,
                                 side: Int, now: Date) -> some View {
        let bonus = battle.bonusSide == side
            ? (battle.bonusValue ?? 0) : 0
        if bonus != 0, let started = battle.bonusStartedAt {
            let progress = min(1, max(0,
                now.timeIntervalSince(started)
                / max(0.1, (17.0 / 30.0) * playbackSpeed)))
            // 지력 지원 +@는 금색 OBS 1133이 아니라
            // 합계와 같은 빨간 테두리 흰 숫자 OBS 1167
            // 작은 숫자다(사용자 영상 +3/+2, battle-death
            // +3). 합계 아래 40px에서 시작해 큰 숫자
            // 뒤로 올라가 닿으면 가려진다.
            OriginalBonusNumber(value: bonus)
                .offset(y: 40 * (1 - progress))
                .opacity(1)
        }
    }

    private func battleResultLabel(win: Bool) -> some View {
        // 원본 OBS 1167 #23 WIN / #24 LOSE
        OriginalOBSImage(objectID: 1167, frame: win ? 23 : 24)
    }

    // 전투 이펙트는 전부 원본 OBS 자원만 쓴다. 직접 그린
    // 원/광선/번짐은 원본과 달라 쓰지 않는다. 자원이 없으면
    // 아무것도 그리지 않는다.
    // 발밑 원점은 원본 전투 원점에 맞춘다.
    // winBattle.spr #0 앵커(-112,-205)와 video4
    // 프레임 대조로 원점은 stage 약 (398,269),
    // 보드 기준 y 239다. #1 대좌(355x113, 앵커
    // -180,-4)는 중심 y 292에 두면 윗변 235.5이고,
    // 원본 픽셀 대조로 상판은 프레임 y 5~45(뒤쪽
    // 녹색 테두리 5~10, 돌바닥 11~37, 앞쪽 녹색
    // 테두리 38~45)라 보드 y 240.5~280.5,
    // 가운데는 y 260.5다. video4 전투 프레임
    // (640x480, 대좌 윗변 약 y 212)에서도 발밑은
    // 상판 가운데 약 y 232에 닿는다.
    // 체스맨 컨테이너(중심 y 247, 높이 170) 안
    // 발밑 원점 y 88은 보드 y 250이다. 슬롯 1
    // 프레임 발밑(불투명 픽셀 아래변, 중앙값 원점
    // +10)은 보드 y 약 260으로 상판 가운데에
    // 닿는다. 기존 y 84(발 보드 y 약 256)는
    // 가운데보다 위에 서 있었다(사용자 지적).
    // 파티 메인은 +2라 앞쪽, 서포트는 -2/-4라
    // 뒤쪽에 서서 평균이 가운데에 온다.
    private var battleFoot: CGPoint { CGPoint(x: 110, y: 88) }

    // 파티 멤버 자리(battle-party-three-original.png,
    // video4 전투, battle-death 2명 파티): 2명·3명 모두
    // 전원이 같은 발판 위에 가까이 모여 선다. 메인은
    // VS 쪽 앞, 서포트는 바깥쪽·약간 뒤이며 발밑 높이는
    // 거의 같다. 기존 서포트 -30/-78, y -10은 세 번째
    // 멤버가 발판 밖 일렬로 나가고 뒤로 떠 보였다.
    // 발밑은 전부 대좌 윗면(battleFoot) 기준이다.
    private func battleMemberOffset(
        _ battle: BattleScreenState, side: Int,
        member: Chessman
    ) -> CGPoint {
        guard let unit = battleUnit(battle, side: side),
              unit.members.count > 1 else { return .zero }
        // 방어 쪽은 members[1](데미안)이 앞자리다.
        let participant = battleParticipantIndex(
            side: side, memberCount: unit.members.count)
        let inward: CGFloat = side == 0 ? 1 : -1
        let supports = unit.members.enumerated()
            .filter { $0.offset != participant }
            .map(\.element)
        if unit.members[participant].id == member.id {
            // 2명은 ±18, 3명은 메인을 VS 쪽으로 조금 더
            // 보내 서포트 둘까지 발판 안에 모은다.
            let x: CGFloat = supports.count > 1 ? 28 : 18
            return CGPoint(x: x * inward, y: 2)
        }
        let order = supports.firstIndex {
            $0.id == member.id
        } ?? 0
        // 2명: 서포트 -18. 3명: -2, -32로 간격 30씩
        // 겹치게 모아 가장 바깥 멤버도 발판 안에 둔다.
        let x: CGFloat = supports.count > 1
            ? -2 - 30 * CGFloat(order) : -18
        return CGPoint(x: x * inward,
                       y: -2 - 2 * CGFloat(order))
    }
    private var battleSpriteScale: CGFloat { 1.0 }

    // 참가자(또는 배치 몬스터) 공격 슬롯 12의 종류 2 효과
    // 레코드 전부. 시작 틱/길이/변이/dx/dy를 원본 그대로 쓴다.
    private func battleEffectSteps(
        _ battle: BattleScreenState, side: Int,
        member: Chessman? = nil
    ) -> [SpriteAnimation.EffectStep] {
        let animations: [SpriteAnimation]
        if let member {
            animations = store.chessmanAnimations(member)
        } else if let participant = battleParticipant(
            battle, side: side) {
            animations = store.chessmanAnimations(participant)
        } else if side == 1, let objectID = battle.keeperObjectID {
            animations = store.effectAnimations(effectID: objectID)
        } else {
            return []
        }
        guard animations.indices.contains(12) else { return [] }
        return animations[12].effects
    }

    // 제로(CHR 514) 공격은 슬롯 12 총 34틱을 지금보다
    // 1.75배 빠르게 재생한다(2026-12-27 사용자 지시).
    // 프레임 최소 1틱으로는 32프레임을 19.4틱에 넣을 수
    // 없어 OBS 틱은 그대로 두고 재생 시간·프레임 틱·
    // 소리 지연을 함께 압축한다. 실효 길이는 약 0.65초다.
    private func battleAttackSpeed(
        _ battle: BattleScreenState, side: Int
    ) -> Double {
        battleParticipant(battle, side: side)?.id == 514
            ? 1.75 : 1
    }

    private func battleAttackTotalTicks(
        _ battle: BattleScreenState, side: Int
    ) -> Int {
        let animations: [SpriteAnimation]
        if let participant = battleParticipant(battle, side: side) {
            animations = store.chessmanAnimations(participant)
        } else if side == 1, let objectID = battle.keeperObjectID {
            animations = store.effectAnimations(effectID: objectID)
        } else {
            return 27
        }
        guard animations.indices.contains(12),
              animations[12].totalTicks > 0
        else { return 27 }
        return animations[12].totalTicks
    }

    // 효과 스폰 레코드에서 그림이 실제로 보이는 길이.
    // 레코드 길이는 효과 안 소리 길이까지 포함하는
    // 경우가 있어(1253 변이 2: 레코드 90틱, 그림 총
    // 20틱, 소리 2190 길이 90틱) 그림 총 틱과 레코드
    // 길이 중 짧은 쪽까지만 보인다. 슬롯 12 효과
    // 레코드 141건 전수 대조에서 레코드 끝이 부모
    // 총 틱을 넘는 21건 중 9건이 이런 경우였고,
    // 나머지 12건은 그림 끝도 부모보다 늦어 연장이
    // 그대로 유지된다.
    private func battleEffectVisualDuration(
        _ step: SpriteAnimation.EffectStep
    ) -> Int {
        let animations = store.effectAnimations(
            effectID: step.effectID)
        guard animations.indices.contains(step.variant),
              animations[step.variant].totalTicks > 0
        else { return step.duration }
        return min(
            step.duration,
            animations[step.variant].totalTicks)
    }

    // 전투 롤 빛은 슬롯 13 선행 연출의 효과 레코드다.
    // 포즈 프레임은 battleFrameIndex/keeperFrameIndex가
    // 같은 단계에서 슬롯 13으로 재생한다. 전수 대조:
    // 슬롯 13이 있는 체스맨 115명 중 88명에 효과가
    // 붙어 있고, 87명은 1099(시작 3틱/길이 10틱)이며
    // 살라딘(CHR 87, OBS 1070)만 1124 변이 0이
    // 시작 3틱/길이 50틱, 포즈는 프레임 33 유지다.
    // dx/dy는 캐릭터마다 다르다. 1099 프레임은
    // 어두운 방사 가운데 가로 렌즈 빛이라 가산 합성하면
    // 참고 영상의 작은 반짝임만 남는다. 슬롯 14의
    // 1118은 어빌리티/승리 포즈용이라 전투 빛이 아니다.
    private func battleGlowStep(
        _ battle: BattleScreenState, side: Int,
        memberID: Int? = nil
    ) -> SpriteAnimation.EffectStep? {
        let animations: [SpriteAnimation]
        if let memberID,
           let member = battleUnit(battle, side: side)?
               .members.first(where: { $0.id == memberID }) {
            animations = store.chessmanAnimations(member)
        } else if let participant = battleParticipant(
            battle, side: side) {
            animations = store.chessmanAnimations(participant)
        } else if side == 1, let objectID = battle.keeperObjectID {
            animations = store.effectAnimations(effectID: objectID)
        } else {
            return nil
        }
        guard animations.indices.contains(13) else { return nil }
        return animations[13].effects.first
    }

    // 빛 단계 시간(초). 효과만 끝나면 끊지 않고
    // 슬롯 13 전체를 재생한다. 전형 슬롯 13은 총
    // 24틱인데 효과 1099는 3~13틱이라, 효과 끝에서
    // 끊으면 지원자 자세가 중간에 사라진다. 사용자
    // 영상 버몬트는 검 든 슬롯 13 자세를 약 36틱
    // (그 캐릭터 슬롯 13 총 틱) 유지한 뒤 +2가
    // 올라온다. 레코드가 없으면 전형값 24틱을 쓴다.
    private func battleGlowRawDuration(
        _ battle: BattleScreenState, side: Int,
        memberID: Int? = nil
    ) -> Double {
        let animations: [SpriteAnimation]
        if let memberID,
           let member = battleUnit(battle, side: side)?
               .members.first(where: { $0.id == memberID }) {
            animations = store.chessmanAnimations(member)
        } else if let participant = battleParticipant(
            battle, side: side) {
            animations = store.chessmanAnimations(participant)
        } else if side == 1, let objectID = battle.keeperObjectID {
            animations = store.effectAnimations(effectID: objectID)
        } else {
            animations = []
        }
        let slotTicks = animations.indices.contains(13)
            ? animations[13].totalTicks : 0
        let step = battleGlowStep(
            battle, side: side, memberID: memberID)
        // 효과 레코드 길이는 소리 길이까지 포함할 수
        // 있어 그림 총 틱까지만 기다린다(1250과 같은
        // 규칙. 1092 슬롯 13은 레코드 끝 32틱, 그림
        // 끝 25틱이다).
        let effectTicks = step.map {
            $0.start + battleEffectVisualDuration($0)
        } ?? 0
        // 레코드가 있으면 원본 틱 그대로다. 24틱 하한은
        // 레코드가 없을 때 전형값으로만 쓴다(43회차).
        let ticks = max(slotTicks, effectTicks)
        return Double(ticks > 0 ? ticks : 24) / 30.0
    }

    // 빛 소리도 원본 효과 OBS 안 종류 1 소리
    // 이벤트다. 1099 변이 1은 시작 1틱에
    // SND/2121이 붙어 있는데, 기존에는 빛 단계에서
    // 아무 소리도 틀지 않았다(빌드 #43 피드백:
    // 롤 누를 때 빛 소리가 안 나온다). 슬롯 13
    // 직접 소리가 있으면 함께 튼다.
    private func playBattleGlowSound(
        _ battle: BattleScreenState, side: Int,
        memberID: Int? = nil
    ) {
        guard let step = battleGlowStep(
            battle, side: side, memberID: memberID)
        else { return }
        var sounds: [(tick: Int, soundID: Int)] = []
        let animations: [SpriteAnimation]
        if let memberID,
           let member = battleUnit(battle, side: side)?
               .members.first(where: { $0.id == memberID }) {
            animations = store.chessmanAnimations(member)
        } else if let participant = battleParticipant(
            battle, side: side) {
            animations = store.chessmanAnimations(participant)
        } else if side == 1, let objectID = battle.keeperObjectID {
            animations = store.effectAnimations(effectID: objectID)
        } else {
            animations = []
        }
        if animations.indices.contains(13) {
            sounds += animations[13].sounds.map {
                ($0.start, $0.soundID)
            }
        }
        let effectAnimations = store.effectAnimations(
            effectID: step.effectID)
        if effectAnimations.indices.contains(step.variant) {
            let slot = step.variant
            sounds += effectAnimations[slot].sounds.map {
                (step.start + $0.start, $0.soundID)
            }
        }
        for sound in sounds.sorted(by: { $0.tick < $1.tick }) {
            let delay = Double(sound.tick) / 30.0
                * playbackSpeed
            if delay <= 0.01 {
                store.audio.playSoundID(sound.soundID)
            } else {
                let generation = playbackGeneration
                Task { @MainActor in
                    try? await Task.sleep(
                        nanoseconds: UInt64(
                            delay * 1_000_000_000))
                    guard !skipRequested,
                          generation == playbackGeneration,
                          battleScreen != nil else { return }
                    store.audio.playSoundID(sound.soundID)
                }
            }
        }
    }

    // 빛 위치 보정. 포즈는 슬롯 13으로 함께 재생하지만
    // dx/dy를 그대로 얹으면 일부 캐릭은 중심이 얼굴/
    // 머리 위에 온다(전수 대조, CHR 119명 중 슬롯 13
    // 효과 88명). 효과 그림 1099와 시작/길이 틱은 원본
    // 그대로 두고 중심만 원본 프레임 경계에서 도출한다.
    // 세로: 중심을 슬롯 13/슬롯 1 윗변+24(가슴)~+40
    // (허리) 구간에 둔다. 한쪽 윗변만 쓰면 란/케이트
    // 호크/롤랑은 머리 위에 남고, 슬롯 1만 쓰면
    // 흑태자(dy -61)가 얼굴로 복귀한다. +24는 참고
    // 영상(battle-light.mp4, 크리스티앙2) 빛 중심이
    // 몸 앞 목~가슴 높이라는 측정에서 온 근사다.
    // 가로: 슬롯 13 포즈 방향을 따라 dx 부호가 양수인
    // 27명은 빛이 등 뒤에 뜨므로, 표시 자세(왼쪽을 보는)
    // 앞방향으로 통일한다. 앞쪽 경계까지만 밀면 몸에
    // 붙어 빛나므로(2026-12-27 사진 살라딘2(C): 원본
    // dx/dy -25/-58, 프레임 32x82 앵커 -18/-75, 현재
    // 중심 -25/-51, 노랑 표시점은 화면 배율 0.645로
    // 환산해 발밑 기준 약 -51/-50) 앞방향 최소 50px
    // 까지 내보낸다. 원본 |dx|나 앞쪽 경계가 더 크면
    // 그 값을 유지하므로 살라딘 1124(dx -67, 보정 후
    // dy -44)와 큰 dx 캐릭은 기존 위치 그대로다.
    // 철가면(CHR 91, OBS 1074)만 예외다. 슬롯 13
    // 프레임 33(82x70, 앵커 -42/-60)은 칼이 오른쪽을
    // 향해 칼끝 불투명 픽셀이 발밑 기준 (39,-8),
    // (39,-7)이라 중심을 칼끝 (39,-8)에 둔다. 부호를
    // 뒤집지 않아야 거울상인 왼쪽 진영에서도 표시된
    // 칼끝과 함께 뒤집힌다. 기존식은 dx를 -30으로
    // 뒤집어 칼 반대쪽 망토 끝에 빛을 뒀다.
    private func battleGlowAdjustedStep(
        _ battle: BattleScreenState, side: Int,
        memberID: Int? = nil
    ) -> SpriteAnimation.EffectStep? {
        guard let step = battleGlowStep(
            battle, side: side, memberID: memberID)
        else { return nil }
        let animations: [SpriteAnimation]
        let member: Chessman?
        if let memberID,
           let found = battleUnit(battle, side: side)?
               .members.first(where: { $0.id == memberID }) {
            member = found
            animations = store.chessmanAnimations(found)
        } else if let participant = battleParticipant(
            battle, side: side) {
            member = participant
            animations = store.chessmanAnimations(participant)
        } else if side == 1, let objectID = battle.keeperObjectID {
            member = nil
            animations = store.effectAnimations(effectID: objectID)
        } else {
            return step
        }
        func frame(slot: Int) -> SpriteFrame? {
            guard animations.indices.contains(slot),
                  let first = animations[slot].steps.first
            else { return nil }
            if let member {
                return store.chessmanFrame(
                    member, frameIndex: first.frame)
            }
            if let objectID = battle.keeperObjectID {
                return store.objectFrame(
                    objectID: objectID, sprite: first.sprite,
                    frameIndex: first.frame)
            }
            return nil
        }
        guard let poseFrame = frame(slot: 13) else { return step }
        let displayFrame = frame(slot: 1) ?? poseFrame
        let floorDY = max(poseFrame.anchorY, displayFrame.anchorY) + 24
        let frontEdge = max(0, -displayFrame.anchorX)
        // 철가면 칼끝 x는 슬롯 13 프레임 오른쪽 끝이다.
        let isIronMask = member?.id == 91
        let adjustedDX = isIronMask
            ? poseFrame.anchorX + poseFrame.width - 1
            : -max(abs(step.dx), frontEdge, 50)
        let adjustedDY = isIronMask
            ? -8
            : min(max(step.dy, floorDY), floorDY + 16)
        guard adjustedDX != step.dx || adjustedDY != step.dy
        else { return step }
        return SpriteAnimation.EffectStep(
            start: step.start, duration: step.duration,
            effectID: step.effectID, variant: step.variant,
            dx: adjustedDX, dy: adjustedDY)
    }

    // 패배 섬광도 슬롯 7(없으면 6/8)에 붙은 원본 효과
    // 레코드(1112 변이 1)의 dx/dy를 그대로 쓴다.
    private func battleDeathStep(
        _ battle: BattleScreenState, side: Int,
        member: Chessman? = nil
    ) -> SpriteAnimation.EffectStep? {
        let animations: [SpriteAnimation]
        if let member {
            animations = store.chessmanAnimations(member)
        } else if let participant = battleParticipant(
            battle, side: side) {
            animations = store.chessmanAnimations(participant)
        } else if side == 1, let objectID = battle.keeperObjectID {
            animations = store.effectAnimations(effectID: objectID)
        } else {
            return nil
        }
        for slot in [7, 6, 8]
        where animations.indices.contains(slot) {
            if let step = animations[slot].effects.first {
                return step
            }
        }
        return nil
    }

    // 효과 OBS 프레임 하나를 발밑 원점 + 원본 dx/dy에,
    // 프레임 앵커를 적용해 원본 배율로 그린다. 왼쪽 진영은
    // 캐릭터와 같은 기준으로 거울상이다.
    // 재귀 호출(효과가 다시 스폰하는 효과)이라 불투명
    // 타입으로는 추론할 수 없어 AnyView로 지운다.
    private func battleEffectImage(
        step: SpriteAnimation.EffectStep, localTick: Int,
        side: Int, offset: CGPoint = .zero,
        scaleOverride: CGFloat? = nil, depth: Int = 0
    ) -> AnyView {
        let effectAnimations = store.effectAnimations(
            effectID: step.effectID)
        // 없는 변이는 변이 0 그림으로 대신하지 않는다.
        guard effectAnimations.indices.contains(step.variant),
              effectAnimations[step.variant].isUsable
        else { return AnyView(EmptyView()) }
        let slot = step.variant
        let frame: SpriteFrame? = {
            if effectAnimations.indices.contains(slot),
               effectAnimations[slot].isUsable,
               let frameStep = effectAnimations[slot].step(
                   atTick: localTick, loop: false) {
                return store.objectFrame(
                    objectID: step.effectID,
                    sprite: frameStep.sprite,
                    frameIndex: frameStep.frame)
            }
            return nil
        }()
        guard let frame else { return AnyView(EmptyView()) }
        let scale = scaleOverride ?? battleSpriteScale
            let width = CGFloat(frame.width) * scale
            let height = CGFloat(frame.height) * scale
            let foot = CGPoint(x: battleFoot.x + offset.x,
                               y: battleFoot.y + offset.y)
            let origin = CGPoint(
                x: foot.x + CGFloat(step.dx) * scale,
                y: foot.y + CGFloat(step.dy) * scale)
            let centerX = origin.x
                + CGFloat(frame.anchorX) * scale + width / 2
            let centerY = origin.y
                + CGFloat(frame.anchorY) * scale + height / 2
        return AnyView(Group {
            Image(uiImage: frame.image)
                .resizable()
                .interpolation(.none)
                .frame(width: width, height: height)
                // 효과 OBS 프레임은 검은 배경 위에 밝은
                // 부분만 빛나도록 만든 그림이다(1099의
                // 어두운 방사, 1277의 검은 구체). 그대로
                // 얹으면 검은 덩어리가 보여 원본과 완전히
                // 달라진다. 가산 합성으로 검은 부분은
                // 투명하게, 밝은 부분만 빛나게 한다.
                .blendMode(.plusLighter)
                .scaleEffect(x: side == 0 ? -1 : 1, y: 1)
                .position(
                    x: side == 0
                        ? 2 * foot.x - centerX : centerX,
                    y: centerY)
                .allowsHitTesting(false)
            // 효과 OBS가 다시 스폰하는 효과(예: 1245->1248)도
            // 한 단계에서 끊지 않고 이어 그린다.
            if depth < 2,
               effectAnimations.indices.contains(slot) {
                ForEach(Array(effectAnimations[slot].effects.enumerated()),
                        id: \.offset) { _, child in
                    if localTick >= child.start,
                       localTick < child.start + child.duration {
                        battleEffectImage(
                            step: child,
                            localTick: localTick - child.start,
                            side: side, offset: offset,
                            scaleOverride: scaleOverride,
                            depth: depth + 1)
                    }
                }
            }
        })
    }

    @ViewBuilder
    private func battleDeathFlashView(
        _ battle: BattleScreenState, side: Int, now: Date
    ) -> some View {
        // 구체는 멤버별 원본 레코드 시작/길이 틱 그대로
        // 재생한다(41회차). 15틱은 0.5초, 30/31틱은
        // 약 1.0초이며 서포트 고유 dx/dy도 반영된다.
        if let started = battle.deathStartedAt {
            let elapsedTicks = Int(
                now.timeIntervalSince(started)
                    / max(0.01, playbackSpeed) * 30.0)
            ZStack {
                let members = battleUnit(
                    battle, side: side)?.members ?? []
                if members.isEmpty {
                    if let step = battleDeathStep(
                        battle, side: side) {
                        let local = elapsedTicks - step.start
                        if local >= 0, local < step.duration {
                            battleEffectImage(
                                step: step, localTick: local,
                                side: side, offset: .zero)
                        }
                    }
                } else {
                    ForEach(members, id: \.id) { member in
                        if let step = battleDeathStep(
                            battle, side: side, member: member) {
                            let local = elapsedTicks - step.start
                            if local >= 0,
                               local < step.duration {
                                battleEffectImage(
                                    step: step, localTick: local,
                                    side: side,
                                    offset: battleMemberOffset(
                                        battle, side: side,
                                        member: member))
                            }
                        }
                    }
                }
            }
            .frame(width: 220, height: 170)
            .allowsHitTesting(false)
        }
    }

    private var battlePedestalFallback: some View {
        // 대좌 자원이 없으면 그려서 대체하지 않는다.
        Color.clear.frame(width: 200, height: 54)
    }

    private func battleRollingProgress(
        _ battle: BattleScreenState, side: Int, now: Date
    ) -> Double? {
        guard battle.rollingSide == side,
              let started = battle.rollingStartedAt
        else { return nil }
        // 확정 간격 단위 경과 사이클 수. 1에서 자르지
        // 않아야 아직 확정되지 않은 주사위가 계속 돈다.
        // CPU 연출 배속과 무관하게 원본 0.96초 간격으로
        // 돌아야 한다.
        return max(0, now.timeIntervalSince(started) / 0.96)
    }

    @ViewBuilder
    private func battleChessmen(_ battle: BattleScreenState,
                                side: Int, now: Date) -> some View {
        let unit = battle.vanishedSide == side
            ? nil : battleUnit(battle, side: side)
        ZStack {
            if let unit {
                // 참가자는 VS 쪽, 지원 멤버는 바깥쪽에
                // 나란히 세운다. 발밑은 전부 대좌 윗면에
                // 맞춘다(battleMemberOffset).
                // 서포트를 먼저, 앞 메인을 나중에 그려
                // 메인이 앞에 선다.
                ForEach(Array(unit.members.enumerated()
                        .sorted {
                            battleMemberOffset(
                                battle, side: side,
                                member: $0.element).y
                                < battleMemberOffset(
                                    battle, side: side,
                                    member: $1.element).y
                        }),
                        id: \.offset) { _, member in
                    let isParticipant = battleParticipant(
                        battle, side: side)?.id == member.id
                    let offset = battleMemberOffset(
                        battle, side: side, member: member)
                    battleChessmanSprite(
                        battle, side: side, member: member,
                        isParticipant: isParticipant, now: now)
                        .offset(x: offset.x, y: offset.y)
                }
            } else {
                // 말판 몬스터(배치 몬스터/소환 키퍼): DMO
                // 오브젝트 스프라이트를 대좌 윗면에 세운다.
                if battle.vanishedSide != side,
                   let objectID = battle.keeperObjectID,
                   let frame = store.objectFrame(
                       objectID: objectID,
                       frameIndex: keeperFrameIndex(
                           battle, objectID: objectID,
                           now: now)) {
                    let scale = battleSpriteScale
                    let width = CGFloat(frame.width) * scale
                    let height = CGFloat(frame.height) * scale
                    let centerX = battleFoot.x
                        + CGFloat(frame.anchorX) * scale + width / 2
                    let centerY = battleFoot.y
                        + CGFloat(frame.anchorY) * scale + height / 2
                    Image(uiImage: frame.image)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: width, height: height)
                        .position(x: centerX, y: centerY)
                }
                // 원본 전투 화면에는 몬스터 이름표가 없다.
            }
        }
        .frame(width: 220, height: 170)
    }

    // 빛 진행도 0~1. 공격 연출이 시작되면 빛 단계는 끝난다.
    private func battleGlowProgress(
        _ battle: BattleScreenState, side: Int, now: Date
    ) -> Double? {
        guard battle.glowSide == side,
              let started = battle.glowStartedAt
        else { return nil }
        return min(1, max(0, now.timeIntervalSince(started)
                          / max(0.1, battle.glowDuration)))
    }

    @ViewBuilder
    private func battleGlowView(_ battle: BattleScreenState,
                                side: Int, now: Date) -> some View {
        let glowMember = battle.glowMemberID.flatMap { id in
            battleUnit(battle, side: side)?.members
                .first { $0.id == id }
        }
        if let progress = battleGlowProgress(battle, side: side,
                                             now: now),
           let step = battleGlowAdjustedStep(
               battle, side: side,
               memberID: battle.glowMemberID) {
            // 슬롯 13 효과 레코드를 시작 틱부터 길이만큼
            // 재생한다. 포즈 프레임도 같은 틱으로 슬롯 13을
            // 재생하므로 효과만 먼저 나온 것처럼 보이지
            // 않는다. 가산
            // 합성이라 어두운 방사는 사라지고 가로 렌즈
            // 빛만 캐릭터 앞에 남는다(참고 영상 대조).
            // 단계 전체는 슬롯 13 총 틱이지만 효과는
            // 원본 시작/길이 틱에만 재생한다. 진행도를
            // 효과 길이에 비례시키면 효과가 늘어난다.
            let elapsedTicks = progress * battle.glowDuration
                / max(0.01, playbackSpeed) * 30.0
            let localTick = Int(elapsedTicks) - step.start
            if localTick >= 0, localTick < step.duration {
                let offset = (glowMember
                    ?? battleParticipant(battle, side: side))
                    .map {
                        battleMemberOffset(
                            battle, side: side, member: $0)
                    } ?? .zero
                // 서포트도 메인과 같은 배율로 서므로
                // 빛도 같은 배율로 그린다.
                ZStack {
                    battleEffectImage(
                        step: step,
                        localTick: localTick,
                        side: side, offset: offset)
                }
                .frame(width: 220, height: 170)
                .allowsHitTesting(false)
            }
        }
    }

    // 공격 모션 중 이펙트 펑. 공격 슬롯 12의 종류 2 효과
    // 레코드를 전부, 원본 시작 틱/dx/dy 그대로 재생한다.
    // 길이는 그림 총 틱까지만이다. 레코드 길이를 그대로
    // 쓰면 그림이 끝난 뒤 마지막 프레임이 얼어붙어 남는다
    // (1250 효과 1253 변이 2). 첫 레코드만 쓰거나 그린
    // 원을 겹치면 원본과 달라진다.
    @ViewBuilder
    private func battleAttackEffectView(
        _ battle: BattleScreenState, side: Int, now: Date
    ) -> some View {
        if let started = battle.attackStartedAt {
            // 본체와 같은 경과 틱 기준이다(43회차).
            let tick = Int(now.timeIntervalSince(started)
                / max(0.01, playbackSpeed) * 30.0
                * battleAttackSpeed(battle, side: side))
            ZStack {
                ForEach(
                    Array(battleEffectSteps(battle, side: side)
                        .enumerated()),
                    id: \.offset) { _, step in
                    if tick >= step.start,
                       tick < step.start
                           + battleEffectVisualDuration(step) {
                        battleEffectImage(
                            step: step,
                            localTick: tick - step.start,
                            side: side,
                            offset: battleParticipant(
                                battle, side: side)
                                .map {
                                    battleMemberOffset(
                                        battle, side: side,
                                        member: $0)
                                } ?? .zero)
                    }
                }
            }
            .frame(width: 220, height: 170)
            .allowsHitTesting(false)
        }
    }

    private func battleDeathProgress(
        _ battle: BattleScreenState, side: Int, now: Date
    ) -> Double {
        guard battle.deathSide == side,
              let started = battle.deathStartedAt
        else { return 0 }
        return min(1, max(0, now.timeIntervalSince(started)
                          / max(0.1, 0.9 * playbackSpeed)))
    }

    // 죽는 연출(원본 참고 영상): 뒤로 넘어지거나 사라지지
    // 않는다. 흰 빛 섬광 뒤 무릎 꿇은 자세(슬롯 7)로
    // 멈춰 서 있고, WIN/LOSE와 함께 보여준 뒤 보드로
    // 돌아간다. 회전/가라앉음/페이드는 쓰지 않는다.
    private func battleDeathRotation(
        _ battle: BattleScreenState, side: Int, now: Date
    ) -> Double { 0 }

    private func battleDeathOpacity(
        _ battle: BattleScreenState, side: Int, now: Date
    ) -> Double { 1 }

    private func battleDeathSink(
        _ battle: BattleScreenState, side: Int, now: Date
    ) -> CGFloat { 0 }

    // 배치 몬스터 전투 프레임. 공격 중이면 공격 슬롯 12,
    // 죽는 연출이면 슬롯 7, 평소에는 옆 대기 슬롯 1이다.
    private func keeperFrameIndex(
        _ battle: BattleScreenState, objectID: Int, now: Date
    ) -> Int {
        let animations = store.effectAnimations(
            effectID: objectID)
        let tick = Int(now.timeIntervalSinceReferenceDate * 30)
        // 빛 단계에서는 효과만 얹지 않고 슬롯 13 포즈를
        // 효과와 같은 틱으로 함께 재생한다(선행 연출).
        if battle.glowSide == 1, battle.glowMemberID == nil,
           animations.indices.contains(13),
           animations[13].isUsable,
           let progress = battleGlowProgress(
               battle, side: 1, now: now) {
            let at = Int(progress * battle.glowDuration
                         / max(0.01, playbackSpeed) * 30.0)
            if let frame = animations[13].frameIndex(
                atTick: at, loop: false) {
                return frame
            }
        }
        if battle.deathSide == 1 {
            for slot in [7, 6, 8]
            where animations.indices.contains(slot)
                && animations[slot].isUsable {
                if let frame = animations[slot].frameIndex(
                    atTick: tick, loop: true) {
                    return frame
                }
            }
        }
        // WIN한 몬스터도 앞모습(대기 앞 슬롯 2)으로
        // 돌아선다(video4 46.5~48.4초 WIN 구간).
        if battle.resultWinSide == 1 {
            for slot in [2, 5, 1, 4, 0, 3]
            where animations.indices.contains(slot)
                && animations[slot].isUsable {
                if let frame = animations[slot].frameIndex(
                    atTick: tick, loop: true) {
                    return frame
                }
            }
        }
        if battle.attackingSide == 1,
           animations.indices.contains(12),
           animations[12].isUsable,
           let started = battle.attackStartedAt {
            let at = min(
                animations[12].totalTicks - 1,
                Int(now.timeIntervalSince(started)
                    / max(0.01, playbackSpeed) * 30.0))
            if let frame = animations[12].frameIndex(
                atTick: at, loop: false) {
                return frame
            }
        }
        for slot in [1, 2, 0, 4, 5, 3]
        where animations.indices.contains(slot)
            && animations[slot].isUsable {
            if let frame = animations[slot].frameIndex(
                atTick: tick, loop: true) {
                return frame
            }
        }
        return 0
    }

    @ViewBuilder
    private func battleChessmanSprite(
        _ battle: BattleScreenState, side: Int,
        member: Chessman, isParticipant: Bool, now: Date
    ) -> some View {
        let frameIndex = battleFrameIndex(
            battle, side: side, member: member,
            isParticipant: isParticipant, now: now)
        if let frame = store.chessmanFrame(
            member, frameIndex: frameIndex) {
            // 프레임 높이에 맞춰 늘이면 공격/대기 전환마다
            // 크기가 튄다. 원본 OBS 고정 배율로 그리고 발밑
            // 원점을 대좌 윗면(battleFoot)에 맞춘다. 캐릭이
            // 발판 아래에 있던 원인이다(빌드 #37 피드백).
            // 원본은 서포트도 메인과 크기 차이가
            // 뚜렷하지 않다. 전원 같은 배율로 그린다.
            let scale = battleSpriteScale
            let width = CGFloat(frame.width) * scale
            let height = CGFloat(frame.height) * scale
            let foot = battleFoot
            let centerX = foot.x + CGFloat(frame.anchorX) * scale
                + width / 2
            let centerY = foot.y + CGFloat(frame.anchorY) * scale
                + height / 2
            // 원본 옆 대기 슬롯 1과 공격 슬롯 12는 왼쪽을 보는
            // 방향이다(샘플 렌더링 대조, 공격 프레임은 앵커가
            // 오른쪽에 있어 동작이 왼쪽으로 뻗는다). 그래서
            // 왼쪽 진영만 거울상으로 뒤집어 오른쪽을 보게 하고,
            // 오른쪽 진영은 원본 그대로 왼쪽을 본다. 양쪽이
            // 서로 마주 본다(빌드 #26 피드백: 뒤돌아 보고 있었다).
            // WIN 앞모습(슬롯 2)은 거울상으로 뒤집지 않는다.
            // 제로 win은 왼쪽 기준이라 왼쪽 진영에서만
            // 뒤집어 오른쪽(VS 쪽)을 보게 한다.
            let flip = side == 0
                && (battle.resultWinSide != side
                    || member.id == 514)
            Image(uiImage: frame.image)
                .resizable()
                .interpolation(.none)
                .frame(width: width, height: height)
                .scaleEffect(x: flip ? -1 : 1, y: 1)
                .rotationEffect(
                    .degrees(isParticipant
                             ? battleDeathRotation(
                                battle, side: side, now: now) : 0),
                    anchor: .bottom)
                .opacity(isParticipant
                         ? battleDeathOpacity(
                            battle, side: side, now: now) : 1)
                .offset(y: isParticipant
                        ? battleDeathSink(battle, side: side,
                                          now: now) : 0)
                .position(x: flip ? 2 * foot.x - centerX : centerX,
                          y: centerY)
        }
    }

    private func battleFrameIndex(
        _ battle: BattleScreenState, side: Int,
        member: Chessman, isParticipant: Bool, now: Date
    ) -> Int {
        let animations = store.chessmanAnimations(member)
        guard !animations.isEmpty else {
            let count = store.chessmanFrameCount(member)
            guard count > 0 else { return 0 }
            let tick = Int(now.timeIntervalSinceReferenceDate * 30)
            return (tick / 3) % count
        }
        // 진 쪽은 무릎 꿇은 자세 슬롯 7(옆, 없으면 6/8).
        // 슬롯 6~8은 높이가 낮아진 자세에 효과 1112가
        // 붙어 있어 패배 자세로 본다(SPRITE_DATA.md).
        if battle.deathSide == side { // 진 파티 전원 무릎 꿇기(video4 46.5~48.4초)
            for slot in [7, 6, 8]
            where animations.indices.contains(slot)
                && animations[slot].isUsable {
                let tick = Int(battleDeathProgress(
                    battle, side: side, now: now)
                    * Double(max(1,
                        animations[slot].totalTicks - 1)))
                if let frame = animations[slot].frameIndex(
                    atTick: tick, loop: false) {
                    return frame
                }
            }
        }
        // WIN한 쪽 체스맨 전원은 앞모습(대기 앞
        // 슬롯 2)으로 돌아선다. WIN/LOSE 글자와 같은
        // 순간(resultWinSide 설정)부터 결과 표시가
        // 끝날 때까지 유지된다(video4 46.5~48.4초,
        // battle-death 결과 구간). 슬롯 2가 없으면
        // 이동 앞 슬롯 5, 그다음 옆 대기로 떨어진다.
        if battle.resultWinSide == side {
            // 제로(CHR 514)는 win 7장이 슬롯 14에 있어
            // 전투 승리 때 그 포즈를 처음부터 재생하고
            // 마지막 프레임을 유지한다(2026-12-27 사용자
            // 지정: win은 전투 승리 포즈). 다른 체스맨은
            // 원본 영상대로 앞 대기로 돌아선다.
            if member.id == 514,
               animations.indices.contains(14),
               animations[14].isUsable {
                let started = battle.deathStartedAt ?? now
                let at = Int(now.timeIntervalSince(started)
                    / max(0.01, playbackSpeed) * 30.0)
                if let frame = animations[14].frameIndex(
                    atTick: at, loop: false) {
                    return frame
                }
            }
            let tick = Int(now.timeIntervalSinceReferenceDate * 30)
                + member.id * 3
            for slot in [2, 5, 1, 4, 0, 3]
            where animations.indices.contains(slot)
                && animations[slot].isUsable {
                if let frame = animations[slot].frameIndex(
                    atTick: tick, loop: true) {
                    return frame
                }
            }
        }
        // 빛 단계에서는 슬롯 13 포즈를 효과와 같은 틱으로
        // 함께 재생한다. 참가자뿐 아니라 지력 서포트도
        // 같은 경로다. 효과만 대기 자세 위에 얹으면
        // 살라딘 1124(50틱)가 공격 이펙트만 먼저 나온
        // 것처럼 보이고, 포즈 프레임 33에서 공격 슬롯
        // 12(프레임 33에서 시작)로 이어져야 한 동작이다.
        let isGlowTarget = battle.glowSide == side
            && (battle.glowMemberID == member.id
                || (battle.glowMemberID == nil
                    && isParticipant))
        if isGlowTarget,
           animations.indices.contains(13),
           animations[13].isUsable,
           let progress = battleGlowProgress(
               battle, side: side, now: now) {
            let at = Int(progress * battle.glowDuration
                         / max(0.01, playbackSpeed) * 30.0)
            if let frame = animations[13].frameIndex(
                atTick: at, loop: false) {
                return frame
            }
        }
        // 공격 중이면 공격 슬롯 12를 연출 시간에 비례 재생,
        // 평소에는 옆 대기 슬롯 1이다. 둘 다 원본은 왼쪽을
        // 보므로 왼쪽 진영만 거울상으로 뒤집는다(위 flip).
        if isParticipant, battle.attackingSide == side,
           animations.indices.contains(12),
           animations[12].isUsable,
           let started = battle.attackStartedAt {
            let at = min(
                animations[12].totalTicks - 1,
                Int(now.timeIntervalSince(started)
                    / max(0.01, playbackSpeed) * 30.0
                    * (member.id == 514 ? 1.75 : 1)))
            if let frame = animations[12].frameIndex(
                atTick: at, loop: false) {
                return frame
            }
        }
        let tick = Int(now.timeIntervalSinceReferenceDate * 30)
            + member.id * 3
        for slot in [1, 2, 0, 4, 5, 3]
        where animations.indices.contains(slot)
            && animations[slot].isUsable {
            if let frame = animations[slot].frameIndex(
                atTick: tick, loop: true) {
                return frame
            }
        }
        return 0
    }

    @ViewBuilder
    private func battleCardHand(_ battle: BattleScreenState,
                                engine: GameEngine) -> some View {
        let cards = engine.players[localPlayerID].cards
        let usableIDs: Set<Int> = {
            guard !isAnimating, canDecide,
                  case .awaitingBattle(let player, _) = engine.phase,
                  player == localPlayerID
            else { return [] }
            return Set(engine.battleCards(player: player).map(\.id))
        }()
        if !cards.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(cards.prefix(5).enumerated()),
                        id: \.offset) { index, card in
                    let usable = usableIDs.contains(card.id)
                    Button {
                        if usable {
                            let already = selectedBattleCardID
                                == card.id
                                && selectedBattleCardIndex == index
                            selectedBattleCardID = already
                                ? nil : card.id
                            selectedBattleCardIndex = already
                                ? nil : index
                        }
                    } label: {
                        Group {
                            if let frame = store.cardFrame(id: card.id, frame: 1) {
                                Image(uiImage: frame.image)
                                    .resizable()
                                    .interpolation(
                                        frame.decodedPixelScale > 1
                                            ? .high : .none)
                                    .scaledToFit()
                            } else {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(.white)
                            }
                        }
                        .frame(width: 57, height: 70)
                        .saturation(usable ? 1 : 0.25)
                        .opacity(usable ? 1 : 0.55)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(
                                    selectedBattleCardID == card.id
                                        && selectedBattleCardIndex
                                            == index
                                        ? DiceTheme.pink : .clear,
                                    lineWidth: 3))
                        .overlay(alignment: .topTrailing) {
                            if usable {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(DiceTheme.pink)
                                    .background(Circle().fill(.white))
                            }
                        }
                        .offset(y: CGFloat(index) * -20)
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .disabled(!usable)
                    .accessibilityLabel(
                        "\(card.name), \(card.effectDescription), \(usable ? "사용 가능" : "지금 사용 불가")")
                    .accessibilityHint(usable
                        ? "눌러 선택한 뒤 ROLL을 누르면 사용한다"
                        : "전투에서 지금 낼 수 없는 카드야")
                    .accessibilityAddTraits(
                        selectedBattleCardID == card.id
                            && selectedBattleCardIndex == index
                            ? .isSelected : [])
                }
            }
            .scaleEffect(phoneUIScale, anchor: .topLeading)
        }
    }

    // 전투 ROLL 버튼. 방어 측 카드 선택은 후공 ROLL
    // (defenderRoll)에 붙어 있어 "카드 없이 확인" 같은
    // 확인 단계가 없다. CPU가 덮치면 플레이어 입력 없이
    // 왼쪽 선공이 자동으로 재생된다(2026-12-22 실기기).
    @ViewBuilder
    private func battleRollButton(_ battle: BattleScreenState,
                                  engine: GameEngine) -> some View {
        let canRoll: Bool = {
            guard !isAnimating, canDecide,
                  case .awaitingBattle(let player, _) = engine.phase
            else { return false }
            return player == localPlayerID
        }()
        Button {
            if canRoll {
                battleRollPressed()
            }
        } label: {
            // 원본 전투 ROLL(eventRoll1.spr)은 눌렀을 때와
            // 비활성 때 모두 색이 그대로다. 눌림 축소도,
            // 투명도 감소도, 기본 버튼 스타일의 눌림 흐림도
            // 적용하지 않는다. 입력만 막는다.
            // 폰에서도 태블릿과 같은 96x56으로 그린다
            // (phoneUIScale 확대 없음, 맵 ROLL은 그대로).
            RollButtonImage(
                kind: .battle,
                animated: canRoll && !reduceMotion,
                frameInterval: rollBannerFrameInterval)
        }
        .buttonStyle(UndimmedButtonStyle())
        .hoverEffect(.highlight)
        .allowsHitTesting(canRoll)
        .accessibilityLabel("전투 주사위 굴리기")
        .accessibilityHint(canRoll
            ? "전투 주사위를 굴린다"
            : "지금은 굴릴 수 없어")
    }

    // MARK: 카메라 (원작 줌인 + 현재 말 중심)
    //
    // 기본은 전체 맵이 아니라 원작 사진 배율(1.25)로 줌인해
    // 현재 말을 화면 중심에 둔다. 이동 연출마다 목적지 칸을
    // 중심으로 따라가고, 분기/합류/전투 결정 지점에서도 해당
    // 말이 중심에 온다.
    // 사용자가 팬/줌해 둘러보는 동안만 따라가기를 멈추고,
    // 손을 떼면 고정을 다시 켜 다음 이동/차례부터 현재
    // 말을 따라간다. 전체 보기를 고른 경우만 유지한다.
    // 미니맵/돋보기 탭으로 전체 보기와 오간다.

    private func cameraOffset(for center: CGPoint,
                              scaleValue: CGFloat) -> CGSize {
        guard let mapData else { return .zero }
        let bounds = boardBounds(mapData)
        let boardCenter = CGPoint(x: bounds.midX, y: bounds.midY)
        // 중심에 둘 때 보드 가장자리 너머로 너무 벗어나지 않게
        // 오프셋을 보드 크기의 절반 정도로 제한한다.
        let limitX = bounds.width * scaleValue / 2 + 120
        let limitY = bounds.height * scaleValue / 2 + 90
        return CGSize(
            width: min(max(-(center.x - boardCenter.x) * scaleValue,
                           -limitX), limitX),
            height: min(max(-(center.y - boardCenter.y) * scaleValue,
                            -limitY), limitY))
    }

    private func focusCamera(on center: CGPoint,
                             resetScale: Bool,
                             animated: Bool) {
        // 246-2: 애니메이션 시작값은 목표값이 아니라
        // 지금 표시되는 보간값이다. 제스처가 중간에
        // 시작돼도 이 값에서 이어받는다.
        let now = Date()
        let fromOffset = displayedCameraOffset(now: now)
        let fromScale = displayedCameraScale(now: now)
        let finalScale = resetScale
            ? max(fitScale, defaultCameraScale)
            : (cameraAnimationStartedAt != nil
                ? cameraAnimationToScale : scale)
        let target = cameraOffset(
            for: center, scaleValue: finalScale)
        if animated {
            cameraAnimationStartedAt = now
            cameraAnimationFromOffset = fromOffset
            cameraAnimationToOffset = target
            cameraAnimationFromScale = fromScale
            cameraAnimationToScale = finalScale
            withAnimation(.easeInOut(duration: 0.35)) {
                offset = target
                scale = finalScale
            }
        } else {
            cameraAnimationStartedAt = nil
            offset = target
            scale = finalScale
        }
        dragStart = fromOffset
        scaleStart = fromScale
    }

    // 지금 결정/차례의 말 중심 좌표.
    private func currentPawnCenter() -> CGPoint? {
        guard let engine, let graph else { return nil }
        func center(player: Int, unitID: Int?) -> CGPoint? {
            guard engine.players.indices.contains(player) else {
                return nil
            }
            let units = engine.players[player].units
            let unit = unitID.flatMap { id in
                units.first { $0.id == id }
            } ?? engine.players[player].activeUnit
            let node = graph.node(unit.position)
            return MapData.center(x: node.x, y: node.y)
        }
        switch engine.phase {
        case .awaitingBranch(let player, let unit, _, _):
            guard engine.players[player].units.indices.contains(unit)
            else { return center(player: player, unitID: nil) }
            return center(
                player: player,
                unitID: engine.players[player].units[unit].id)
        case .awaitingJoin(let player, let prompt):
            return center(player: player,
                          unitID: prompt.activeUnitID)
        case .awaitingBattle(_, let context):
            return center(player: context.attacker,
                          unitID: context.attackerUnitID)
        case .awaitingRoll(let player):
            if player == localPlayerID,
               engine.players[player].units.indices
                   .contains(selectedUnit) {
                return center(
                    player: player,
                    unitID: engine.players[player]
                        .units[selectedUnit].id)
            }
            return center(player: player, unitID: nil)
        case .finished(let winner):
            return center(player: winner, unitID: nil)
        }
    }

    private func focusCurrentPawn(resetScale: Bool,
                                  animated: Bool) {
        guard let center = currentPawnCenter() else { return }
        focusCamera(on: center, resetScale: resetScale,
                    animated: animated)
    }

    private func showOverview() {
        guard let mapData else { return }
        overviewMode = true
        followSuspended = true
        // 246-2: 전체 보기 애니메이션도 표시값에서 시작한다.
        let now = Date()
        let fromOffset = displayedCameraOffset(now: now)
        let fromScale = displayedCameraScale(now: now)
        cameraAnimationStartedAt = now
        cameraAnimationFromOffset = fromOffset
        cameraAnimationToOffset = .zero
        cameraAnimationFromScale = fromScale
        cameraAnimationToScale = fitScale
        withAnimation(.easeInOut(duration: 0.35)) {
            scale = fitScale
            offset = .zero
        }
        scaleStart = fromScale
        dragStart = fromOffset
        _ = mapData
    }

    private func toggleOverview() {
        if overviewMode {
            overviewMode = false
            followSuspended = false
            focusCurrentPawn(resetScale: true, animated: true)
        } else {
            showOverview()
        }
    }

    // 연출이 끝난 뒤 카메라 정책 적용.
    private func updateCameraAfterPlayback() {
        guard let engine else { return }
        let playerKey = engine.currentPlayer.map(String.init)
            ?? "winner\(engine.winner ?? -1)"
        let turnKey = "\(engine.turn)-\(playerKey)"
        if turnKey != lastCameraTurnKey {
            // 새 차례: 사용자 팬/줌/전체 보기를 풀고 기본
            // 배율로 현재 말을 중심으로 돌아온다.
            lastCameraTurnKey = turnKey
            // 차례마다 배율을 리셋하지 않는다(원본에 없음).
            // 드래그로 둘러본 상태는 새 차례에 풀어 현재
            // 말에 다시 고정한다. 전체 보기는 유지한다.
            if !overviewMode {
                followSuspended = false
                focusCurrentPawn(resetScale: false, animated: true)
            }
            return
        }
        // 같은 차례의 결정 지점(분기/합류/전투)에서는 해당
        // 말이 화면 중심에 있게 한다. 사용자가 직접 팬/줌한
        // 상태(followSuspended)나 전체 보기에서는 건드리지
        // 않는다.
        switch engine.phase {
        case .awaitingBranch, .awaitingJoin, .awaitingBattle:
            if !followSuspended, !overviewMode {
                focusCurrentPawn(resetScale: false, animated: true)
            }
        default:
            break
        }
    }

    // 이동/강조 연출이 따라갈 목표 오프셋. 사용자가 팬/줌했거나
    // 전체 보기 중이면 따라가지 않는다.
    private func followTarget(for center: CGPoint) -> CGSize? {
        guard !followSuspended, !overviewMode else { return nil }
        // 원본은 말을 중심에 두고 연속으로 팬한다.
        return cameraOffset(for: center, scaleValue: scale)
    }

    private func legacyDefenderPreRollAction(
        _ engine: GameEngine
    ) -> GameAction? {
        guard case .awaitingBattle(let player, let context)
                = engine.phase,
              context.stage == .preRoll,
              player != context.attacker
        else { return nil }
        return .passBattle
    }

    private func runComputerTurns() async {
        // 방 대전에서는 호스트만 컴퓨터를 굴려 전파한다.
        guard !isRoomGame || room.isHost else { return }
        if let entry = boardEntryStartedAt {
            let remaining = 3.2 - Date().timeIntervalSince(entry)
            if remaining > 0 {
                try? await Task.sleep(nanoseconds:
                    UInt64(remaining * 1_000_000_000))
            }
        }
        // 연출 재생 중에는 멈추고, 끝나면 task가 다시 돌아 이어간다.
        // 구버전 저장에서 방어 측 카드 결정(preRoll)에 멈춰
        // 있으면 플레이어 확인 없이 자동으로 왼쪽 선공을
        // 재생한다. 방어 측 카드는 후공 ROLL에서 낼 수 있다.
        while !isAnimating, let current = engine,
              let player = current.currentPlayer,
              let action = legacyDefenderPreRollAction(current)
                ?? (current.players[player].kind == .computer
                    ? current.computerAction() : nil) {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled || isAnimating { return }
            let before = engine?.nextEventID ?? 0
            apply(action)
            if isAnimating { return }
            if (engine?.nextEventID ?? 0) == before { return }
        }
    }

    // 246-2/246-3: 제스처 시작 시 표시값으로 시작값을
    // 맞추고, 종료·취소 어느 쪽이든 같은 정리 경로를 탄다.
    private func beginCameraDragIfNeeded() {
        guard !cameraDragInProgress else { return }
        cameraDragInProgress = true
        let now = Date()
        let displayedOffset = displayedCameraOffset(now: now)
        let displayedScale = displayedCameraScale(now: now)
        cameraAnimationStartedAt = nil
        offset = displayedOffset
        scale = displayedScale
        dragStart = displayedOffset
        if !cameraPinchInProgress {
            scaleStart = displayedScale
        }
    }

    private func beginCameraPinchIfNeeded() {
        guard !cameraPinchInProgress else { return }
        cameraPinchInProgress = true
        let now = Date()
        let displayedOffset = displayedCameraOffset(now: now)
        let displayedScale = displayedCameraScale(now: now)
        cameraAnimationStartedAt = nil
        offset = displayedOffset
        scale = displayedScale
        scaleStart = displayedScale
        if !cameraDragInProgress {
            dragStart = displayedOffset
        }
    }

    private func endCameraGestureIfIdle() {
        if !cameraDragInProgress, !cameraPinchInProgress,
           !minimapDragInProgress {
            // 둘러보기가 끝나면 고정만 다시 켠다. 화면은
            // 그대로 두고 다음 이동/차례부터 말을 따라간다.
            followSuspended = false
        }
    }

    private func finishCameraDragGesture() {
        guard cameraDragInProgress else { return }
        cameraDragInProgress = false
        dragStart = displayedCameraOffset(now: Date())
        endCameraGestureIfIdle()
    }

    private func finishCameraPinchGesture() {
        guard cameraPinchInProgress else { return }
        cameraPinchInProgress = false
        scaleStart = displayedCameraScale(now: Date())
        if !cameraDragInProgress {
            dragStart = displayedCameraOffset(now: Date())
        }
        endCameraGestureIfIdle()
    }

    private func finishMinimapDragGesture() {
        guard minimapDragInProgress else { return }
        minimapDragInProgress = false
        dragStart = displayedCameraOffset(now: Date())
        endCameraGestureIfIdle()
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .updating($cameraDragGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                beginCameraDragIfNeeded()
                hasAdjustedView = true
                followSuspended = true
                overviewMode = false
                var next = CGSize(
                    width: dragStart.width + value.translation.width,
                    height: dragStart.height + value.translation.height)
                if let mapData {
                    let bounds = boardBounds(mapData)
                    let limitX = bounds.width * scale / 2 + 160
                    let limitY = bounds.height * scale / 2 + 120
                    next.width = min(max(next.width, -limitX),
                                     limitX)
                    next.height = min(max(next.height, -limitY),
                                      limitY)
                }
                offset = next
                // 246-1: 구간 중 팬은 보간값과의 차이로
                // 들고 있어 화면에 바로 반영되고 구간 끝
                // 오프셋에도 남는다.
                if let interpolated =
                    segmentInterpolatedOffset(now: Date()) {
                    segmentCameraUserDelta = CGSize(
                        width: next.width - interpolated.width,
                        height: next.height - interpolated.height)
                }
            }
            .onEnded { _ in
                finishCameraDragGesture()
            }
    }

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .updating($cameraPinchGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                beginCameraPinchIfNeeded()
                hasAdjustedView = true
                followSuspended = true
                overviewMode = false
                let newScale = min(max(scaleStart * value,
                                       min(fitScale, 0.2)), 3)
                // 246-1: 구간 중 핀치하면 목표 오프셋을
                // 새 배율로 다시 계산한다. 지금 표시 위치는
                // 시작 오프셋을 역산해 그대로 유지한다.
                if var segment = activeSegment,
                   segment.followsTarget, newScale != scale {
                    let now = Date()
                    let eased = segment.cameraProgress(
                        progress: segment.progress(at: now))
                    let oldInterpolated =
                        segmentInterpolatedOffset(now: now)
                        ?? offset
                    let newTarget = cameraOffset(
                        for: segment.to, scaleValue: newScale)
                    if eased < 0.999 {
                        segment.fromOffset = CGSize(
                            width: (oldInterpolated.width
                                - newTarget.width * eased)
                                / (1 - eased),
                            height: (oldInterpolated.height
                                - newTarget.height * eased)
                                / (1 - eased))
                    } else {
                        segment.fromOffset = oldInterpolated
                    }
                    segment.toOffset = newTarget
                    activeSegment = segment
                }
                scale = newScale
            }
            .onEnded { _ in
                finishCameraPinchGesture()
            }
    }

    private func resumeGame(slot: Int, graph: RouteGraph) {
        let summary = SaveStore.load(slot: slot)
        guard var snapshot = summary.snapshot else {
            loadError = summary.errorMessage
                ?? "이어할 저장이 없어"
            return
        }
        var usedBackup = summary.errorMessage != nil
        func check(
            _ candidate: GameSaveSnapshot
        ) -> String? {
            if candidate.mapID != info.id {
                return "이 슬롯은 다른 맵의 저장이야"
            }
            // 맵 이름·저장 시각 대조(130회차 3번).
            if candidate.mapName != info.name {
                return "저장된 맵 이름이 지금 맵과 달라"
            }
            let now = Date()
            if candidate.savedAt
                < Date(timeIntervalSince1970: 1_577_836_800)
                || candidate.savedAt
                    > now.addingTimeInterval(86_400) {
                return "저장 시각이 올바르지 않아"
            }
            // 빈 카탈로그는 세이브 손상과 구분한다
            // (130회차 4번).
            if store.chessmen().isEmpty {
                return "체스맨 카탈로그를 불러오지 못했어"
            }
            if store.cardPool().count != 21 {
                return "카드 풀이 21종이 아니야"
            }
            // 배치 몬스터 기준을 못 만들면 거부한다
            // (133회차 8번).
            guard let placed = store.placedMonsterKeepers(
                mapID: candidate.mapID) else {
                return "배치 몬스터 기준을 만들지 못했어"
            }
            // 지문이 달라도 그래프·체스맨·카드가 맞으면
            // 경고 후 이어한다(126회차 7번).
            return candidate.validationError(
                currentGraph: graph,
                chessmanCatalog: store.chessmen(),
                cardCatalog: store.cardPool(),
                placedKeepers: placed)
        }
        if let error = check(snapshot) {
            // 본 세이브 검증 실패 시에도 백업을 시도한다.
            if let backup = SaveStore.loadBackup(slot: slot),
               check(backup) == nil {
                snapshot = backup
                usedBackup = true
            } else {
                loadError = error
                return
            }
        }
        // 구세이브 successMask nil 복원(59회차 2번).
        // players가 private(set)이라 직접 못 채우므로
        // JSON 왕복으로 members의 빠진 마스크만 카탈로그
        // 값으로 넣는다. 왕복 뒤 체크섬(RNG 포함)과
        // 검증이 그대로일 때만 채택하고, 아니면 원본을 쓴다.
        func restoringSuccessMasks(
            _ candidate: GameSaveSnapshot
        ) -> GameSaveSnapshot {
            let catalog = Dictionary(
                store.chessmen().compactMap { chessman in
                    chessman.successMask.map {
                        (chessman.id, $0)
                    }
                },
                uniquingKeysWith: { first, _ in first })
            func hasMissingMask(
                _ target: GameSaveSnapshot
            ) -> Bool {
                target.engine.players.contains {
                    $0.roster.contains {
                        $0.successMask == nil
                            && catalog[$0.id] != nil
                    }
                }
            }
            guard hasMissingMask(candidate),
                  let data = try? JSONEncoder()
                      .encode(candidate),
                  var root = (try? JSONSerialization
                      .jsonObject(with: data))
                      as? [String: Any],
                  var engineObject = root["engine"]
                      as? [String: Any],
                  var players = engineObject["players"]
                      as? [[String: Any]]
            else { return candidate }
            for playerIndex in players.indices {
                guard var units = players[playerIndex]["units"]
                        as? [[String: Any]] else { continue }
                for unitIndex in units.indices {
                    guard var members =
                            units[unitIndex]["members"]
                            as? [[String: Any]]
                    else { continue }
                    for memberIndex in members.indices
                    where members[memberIndex]["successMask"]
                            == nil
                        || members[memberIndex]["successMask"]
                            is NSNull {
                        if let id = (members[memberIndex]["id"]
                                        as? NSNumber)?.intValue,
                           let mask = catalog[id] {
                            members[memberIndex]["successMask"]
                                = mask
                        }
                    }
                    units[unitIndex]["members"] = members
                }
                players[playerIndex]["units"] = units
            }
            engineObject["players"] = players
            root["engine"] = engineObject
            guard let patchedData = try? JSONSerialization
                      .data(withJSONObject: root),
                  var patched = try? JSONDecoder().decode(
                      GameSaveSnapshot.self, from: patchedData)
            else { return candidate }
            patched.savedAt = candidate.savedAt
            patched.elapsedSeconds = candidate.elapsedSeconds
            guard patched.engine.syncChecksum
                    == candidate.engine.syncChecksum,
                  check(patched) == nil,
                  !hasMissingMask(patched)
            else { return candidate }
            return patched
        }
        snapshot = restoringSuccessMasks(snapshot)
        // 249-1: 저장 당시 제로 방향을 복원한다.
        // 구버전 저장은 nil이라 오른쪽 기본이다.
        pawnLastHorizontalIsLeft = validatedZeroFacing(
            snapshot.zeroLastHorizontalIsLeft,
            engine: snapshot.engine)
        transferredJoinCandidateKeys = []
        // 238-1: 저장 당시 보드곡을 복원한다. 구버전
        // 저장은 nil이라 다음 재생 때 새로 고른다.
        // 보드 진입 BGM 분기는 load 뒤에 돌므로 여기서
        // 넣으면 그 재생부터 적용된다.
        store.audio.restoreBoardBGMEntry(
            snapshot.boardBGMEntry)
        // 238-2: 슬롯 확정 배정을 복원한다. 구버전
        // 저장은 nil이라 전역 설정 폴백이다.
        snapshotAvatarIndices = snapshot.avatarIndices.map {
            Array($0.prefix(snapshot.engine.players.count))
        }
        snapshotAvatarBaseIndex = snapshot.avatarBaseIndex
        engine = snapshot.engine
        saveSlot = slot
        lastBudget = snapshot.budget
        lastPlayerCount = snapshot.engine.players.count
        lastHumanCount = max(1, snapshot.engine.players
            .filter { $0.kind == .human }.count)
        lastHumanRosters = snapshot.engine.players
            .filter { $0.kind == .human }.map(\.roster)
        lastRoster = lastHumanRosters.first ?? []
        // 245-1: 이어한 셋업도 마지막 프리셋으로 남겨
        // 파티 바꾸기에서 같은 구성이 열린다.
        OfflineSetupPreset.save(
            rosterIDs: lastHumanRosters.map { $0.map(\.id) },
            budget: lastBudget,
            playerCount: lastPlayerCount,
            humanCount: lastHumanCount, slot: slot)
        lastHumanPlayerID = snapshot.engine.currentPlayer.flatMap {
            snapshot.engine.players.indices.contains($0)
                && snapshot.engine.players[$0].kind == .human
                ? $0 : nil
        } ?? 0
        // 선택 말은 저장된 활성 말로 맞춘다
        // (129회차 4번).
        let activePlayer = snapshot.engine.currentPlayer
            .flatMap {
                snapshot.engine.players.indices.contains($0)
                    ? $0 : nil
            } ?? lastHumanPlayerID
        selectedUnit = snapshot.engine.players.indices
            .contains(activePlayer)
            ? min(max(0, snapshot.engine.players[activePlayer]
                .activeUnitIndex),
                  max(0, snapshot.engine.players[activePlayer]
                      .units.count - 1))
            : 0
        battleAbilityPlayerID = nil
        syncDisplayPositions()
        markBoardEntry(skipEntry: true,
                       elapsedSeconds: snapshot.elapsedSeconds)
        winOverlayStartedAt = nil
        winOverlayWinner = nil
        if usedBackup {
            let message = summary.errorMessage
                ?? "저장이 깨져 백업으로 불러왔어"
            GameLogStore.record(
                "이어하기 백업 사용: 슬롯 \(slot) \(message)")
            saveError = message
        } else if !snapshot.archiveFingerprint.isEmpty,
                  let current = store.archive?.fingerprint,
                  snapshot.archiveFingerprint != current {
            // 지문 불일치 경고(126회차 7번).
            saveError = "저장할 때와 dice.pak이 달라. "
                + "맵·체스맨·카드가 맞아 이어했어."
            GameLogStore.record(
                "이어하기 지문 불일치 경고: 슬롯 \(slot)")
        }
        GameLogStore.record(
            "이어하기 시작: 슬롯 \(slot) 맵 id=\(info.id) "
                + "턴 \(snapshot.engine.turn)")
        recordLogSnapshot("이어하기 시작 슬롯 \(slot)")
        finishPlaybackSideEffects()
    }

    private func startRoomGame(setup: RoomGameSetup,
                               graph: RouteGraph) {
        let byID = Dictionary(uniqueKeysWithValues:
            store.chessmen().map { ($0.id, $0) })
        let parties = setup.parties.map { ids in
            ids.compactMap { byID[$0] }
        }
        guard parties.count == setup.parties.count,
              zip(parties, setup.parties).allSatisfy({ pair in
                  pair.0.count == pair.1.count && !pair.0.isEmpty
              }),
              setup.names.count == parties.count
        else {
            loadError = "상대 파티 체스맨을 지금 dice.pak에서 찾을 수 없어. 같은 dice.pak인지 확인해줘."
            return
        }
        lastBudget = setup.budget
        lastPlayerCount = parties.count
        lastRoster = parties[localPlayerID]
        selectedUnit = 0
        pawnLastHorizontalIsLeft = [:]
        transferredJoinCandidateKeys = []
        battleAbilityPlayerID = nil
        // 양쪽 엔진이 완전히 같아야 체크섬이 맞으므로 사람 둘 다
        // .human으로 두고, 조작 권한은 localPlayerID로 가른다.
        engine = GameEngine(
            graph: graph,
            playerKinds: parties.indices.map {
                $0 < setup.humanCount ? .human : .computer
            },
            parties: parties,
            cardPool: store.cardPool(),
            seed: setup.seed,
            playerNames: setup.names,
            mapKeepers: mapData.map {
                mapMonsterKeepers(graph: graph, data: $0)
            } ?? [],
            teamAssignments: setup.teamAssignments)
        syncDisplayPositions()
        markBoardEntry()
        // 방 게임도 시작 시점에 보드곡을 새로 랜덤으로
        // 골라 끝날 때까지 유지한다(기기마다 다를 수 있다).
        store.audio.playBoardBGMForNewGame()
        winOverlayStartedAt = nil
        winOverlayWinner = nil
        GameLogStore.record(
            "방 게임 시작: 인원 \(parties.count) "
                + "사람 \(setup.humanCount) budget=\(setup.budget) "
                + "localPlayer=\(localPlayerID) "
                + "파티=\(parties.map { $0.map(\.name) })")
        recordLogSnapshot("방 게임 시작")
        announcedTurnKey = ""
        finishPlaybackSideEffects()
    }

    private func load(size: CGSize, wide: Bool) {
        do {
            let data = try store.mapData(for: info)
            mapData = data
            let loadedGraph = try store.routeGraph(for: info, map: data)
            graph = loadedGraph
            nodeDirections = store.routeDirections(for: info)
            GameLogStore.record(
                "맵 불러옴: id=\(info.id) name=\(info.name) "
                    + "크기 \(data.width)x\(data.height) "
                    + "경로 \(loadedGraph.routes.count)개 "
                    + "오브젝트 \(data.objects.count)개")
            setupInitialCamera(data, size: size, wide: wide)
            if let roomSetup {
                startRoomGame(setup: roomSetup, graph: loadedGraph)
            } else if let resumeSlot {
                resumeGame(slot: resumeSlot, graph: loadedGraph)
            }
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    // 전체 보기 배율을 계산하고, 기본 카메라는 원작 사진
    // 배율로 줌인해 시작 칸을 중심으로 둔다. 게임이 시작되면
    // finishPlaybackSideEffects가 현재 말 중심으로 맞춘다.
    private func setupInitialCamera(_ data: MapData,
                                    size: CGSize, wide: Bool) {
        let bounds = boardBounds(data)
        let availableHeight = wide ? max(120, size.height - 8)
            : max(200, size.height - 190)
        let availableWidth = max(200, size.width - (wide ? 208 : 0))
        guard bounds.width > 0, bounds.height > 0, size.width > 0
        else { return }
        fitScale = min(availableWidth / bounds.width,
                       availableHeight / bounds.height)
        scale = max(fitScale, defaultCameraScale)
        scaleStart = scale
        overviewMode = false
        followSuspended = false
        segmentCameraUserDelta = .zero
        cameraAnimationStartedAt = nil
        cameraDragInProgress = false
        cameraPinchInProgress = false
        minimapDragInProgress = false
        hasAdjustedView = false
        lastCameraTurnKey = ""
        if let graph {
            let node = graph.node(graph.start)
            offset = cameraOffset(
                for: MapData.center(x: node.x, y: node.y),
                scaleValue: scale)
        } else {
            offset = .zero
        }
        dragStart = offset
    }

    private func boardBounds(_ data: MapData) -> CGRect {
        var rect = CGRect.null
        for y in 0..<data.height {
            for x in 0..<data.width where !data.cells[y * data.width + x].isEmpty {
                let center = MapData.center(x: x, y: y)
                rect = rect.union(CGRect(
                    x: center.x - 82, y: center.y - 84, width: 164, height: 140))
            }
        }
        return rect
    }

    // 지금 보여줄 체스맨 프레임과 거울상 여부.
    // 슬롯: 0~2 대기 뒤/옆/앞, 3~5 이동 뒤/옆/앞, 12 공격,
    // 방향은 여섯 방향(뒤/옆/앞 + 거울상)으로 나눈다.
    // 14 어빌리티/승리. 틱은 1/30초로 추정한다(프레임 길이
    // 3틱=0.1초). 근거와 미확정은 SPRITE_DATA.md 참고.
    private func pawnFrameSelection(
        leader: Chessman, key: PawnKey, isMoving: Bool,
        isFading: Bool = false,
        // 제로 dash 구간 구분. nil이면 dash가 아니고,
        // false는 출발(dash_44~48), true는 도착
        // (dash_46~48)이다. dashProgress는 출발이면
        // 구간 안 진행도 0~1, 도착이면 도착 구간
        // 길이를 1로 본 경과 비율이라 정지 구간까지
        // 이어지면 1을 넘어 반복 횟수를 센다
        // (2026-12-29 사용자 지시).
        dashArrival: Bool? = nil,
        dashProgress: Double = 0, now: Date,
        walkTime: Double? = nil, defaultFacing: Int = 2,
        unit: UnitState? = nil
    ) -> (frame: Int, sprite: Int, flip: Bool,
          effects: [SpriteAnimation.EffectStep],
          effectTick: Int) {
        // 이동할 때만 방향에 따른 좌우·앞·뒤 모습을 보이고,
        // 평소에는 정면을 바라본다(2026-12-21 사용자 지시).
        // 파티 멤버 전원, 저주 상태 자세도 같은 기준이다.
        let facing = isMoving
            ? (pawnFacings[key] ?? defaultFacing) : 2
        // 0 뒤, 1 옆, 2 앞 슬롯으로 접고 오른쪽 계열만 뒤집는다.
        let direction: Int
        let flip: Bool
        switch facing {
        case 3: direction = 1; flip = true    // 옆 오른쪽
        case 4: direction = 0; flip = true    // 뒤 오른쪽
        case 5: direction = 2; flip = true    // 앞 왼쪽
        default: direction = facing; flip = false
        }
        // 제로만 정지 기본 자세가 마지막 가로 방향을 따른다.
        // 기본 자세 그림이 오른쪽을 보므로 왼쪽이면 거울상이다.
        // 전투·승리·어빌리티 강조와 dash는 기존 flip을 그대로
        // 써서 이 예외를 적용하지 않는다(2026-12-28 사용자 지시).
        let idleFlip = !isMoving && leader.id == 514
            && (pawnLastHorizontalIsLeft[key] ?? false)
            ? true : flip
        let animations = store.chessmanAnimations(leader)
        // 제로(CHR 514)는 끊긴 발판에서 사라지고 다음
        // 발판에서 나타날 때 dash 슬롯 17을 쓴다
        // (2026-12-27 사용자 지정). 소리 318은 구간
        // 시작 때 재생한다. 출발은 dash_44~48 전부를
        // 한 번, 도착은 dash_46~48만 도착 발판에서
        // 반복 재생한다. 슬롯 17은 5장 각 2틱이라
        // 출발 틱 0~9, 도착 틱 4~9를 순환한다
        // (2026-12-29 사용자 지시). 도착 반복은
        // 나타남 구간과 그 뒤 정지 구간까지 이어지고,
        // 다음 이동이 시작되면 구간이 끝나 멈춘다.
        if isFading, leader.id == 514,
           animations.indices.contains(17),
           animations[17].isUsable {
            let dashTick: Int
            if dashArrival == true {
                dashTick = 4 + Int(max(0, dashProgress) * 6) % 6
            } else {
                let progress = min(1, max(0, dashProgress))
                dashTick = min(9, Int(progress * 10))
            }
            if let step = animations[17].step(
                atTick: dashTick, loop: false) {
                return (step.frame, step.sprite, flip,
                        animations[17].effects, dashTick)
            }
        }
        // 말마다 위상을 어긋나게 해 일제히 움직이지 않게 한다.
        let tick = Int(now.timeIntervalSinceReferenceDate * 30)
            + key.player * 7 + key.unitID * 3
        if let highlight, highlight.player == key.player,
           highlight.unitID == key.unitID {
            let slot: Int?
            switch highlight.kind {
            case .battle: slot = 12
            case .ability:
                // 슬롯 15 복합 동작, 없으면 14.
                slot = animations.indices.contains(15)
                    && animations[15].isUsable ? 15 : 14
            case .win:
                // 슬롯 16 긴 동작(음성 소리 포함), 없으면 14.
                slot = animations.indices.contains(16)
                    && animations[16].isUsable ? 16 : 14
            default: slot = nil
            }
            if let slot, animations.indices.contains(slot),
               animations[slot].isUsable {
                // 연출 시간 안에 전체 동작이 보이게 비례 재생한다.
                let raw = highlight.duration > 0
                    ? min(1, max(0, now.timeIntervalSince(
                        highlight.start) / highlight.duration))
                    : 1
                let at = Int(raw
                    * Double(animations[slot].totalTicks - 1))
                if let step = animations[slot].step(
                    atTick: at, loop: false) {
                    // 스프라이트 번호를 버리면 크리스티앙2
                    // 승리 후반부 빈 스프라이트 구간에
                    // 엉뚱한 프레임이 대신 나온다.
                    return (step.frame, step.sprite, flip,
                            animations[slot].effects, at)
                }
            }
        }
        guard !animations.isEmpty else {
            // 테이블을 못 읽으면 전체 프레임을 순서대로 순환한다.
            let count = store.chessmanFrameCount(leader)
            guard count > 0 else { return (0, 0, idleFlip, [], 0) }
            return ((tick / 3) % count, 0, idleFlip, [], 0)
        }
        // 같은 방향 슬롯만 쓴다. 다른 방향으로 폴백하면
        // 이동 중에 앞/옆/뒤 모습이 갑자기 바뀐다.
        // 저주/상태이상 중에는 슬롯 9~11 상태 자세
        // (36틱 + 효과 1114)를 쓴다. 없으면 대기 폴백.
        let cursed = unit?.effects.contains {
            $0.kind == .oddCurse || $0.kind == .evenCurse
        } ?? false
        let candidates = cursed && !isMoving
            ? [9 + direction, direction, 3 + direction]
            : isMoving
            ? [3 + direction, direction]
            : [direction, 3 + direction]
        for slot in candidates
        where animations.indices.contains(slot)
            && animations[slot].isUsable {
            // 걷기 프레임은 구간 시작 절대 시각 기준으로
            // 이어진다. 칸마다 진행도 0으로 되돌리면 다리
            // 동작이 칸 경계에서 튄다.
            let atTick: Int
            if isMoving, let walkTime {
                atTick = Int(walkTime * 30)
                    + key.player * 7 + key.unitID * 3
            } else if !isMoving, slot == 3 + direction {
                // 신세대 35명은 뒷모습 대기 슬롯 0이 비고
                // 이동 슬롯 3만 있다. 정지 중 이동 동작을
                // 반복하지 않게 첫 프레임에 고정한다.
                atTick = 0
            } else {
                atTick = tick
            }
            if let step = animations[slot].step(
                atTick: atTick, loop: true) {
                // 효과 스폰이 부모 슬롯보다 길면(저주
                // 1114 61틱 > 슬롯 36틱) 효과 끝까지
                // 주기로 재생한다(42회차).
                let effectEnd = animations[slot].effects
                    .map { $0.start + $0.duration }.max() ?? 0
                let total = max(
                    1, animations[slot].totalTicks, effectEnd)
                let local = ((atTick % total) + total) % total
                return (step.frame, step.sprite, idleFlip,
                        animations[slot].effects, local)
            }
        }
        for animation in animations where animation.isUsable {
            if let step = animation.step(
                atTick: tick, loop: true) {
                let total = max(1, animation.totalTicks)
                let local = ((tick % total) + total) % total
                return (step.frame, step.sprite, idleFlip,
                        animation.effects, local)
            }
        }
        return (0, 0, idleFlip, [], 0)
    }

    // 카메라 따라가기는 이동 구간과 같은 진행도로
    // 보간한다. 미니맵 시야 틀도 같은 값을 쓴다.
    // 구간 보간값만(사용자 팬 델타 제외).
    private func segmentInterpolatedOffset(
        now: Date) -> CGSize? {
        guard let segment = activeSegment else { return nil }
        let raw = segment.progress(at: now)
        let eased = segment.cameraProgress(progress: raw)
        return CGSize(
            width: segment.fromOffset.width
                + (segment.toOffset.width
                   - segment.fromOffset.width) * eased,
            height: segment.fromOffset.height
                + (segment.toOffset.height
                   - segment.fromOffset.height) * eased)
    }

    private func liveCameraOffset(now: Date) -> CGSize {
        guard let interpolated =
            segmentInterpolatedOffset(now: now)
        else { return displayedCameraOffset(now: now) }
        // 246-1: 구간 중 사용자 팬을 보간값에 더한다.
        return CGSize(
            width: interpolated.width
                + segmentCameraUserDelta.width,
            height: interpolated.height
                + segmentCameraUserDelta.height)
    }

    // 구간이 끝날 때 팬 델타를 최종 오프셋에 접어 넣는다.
    private func foldSegmentCameraUserDelta() {
        guard let segment = activeSegment else {
            segmentCameraUserDelta = .zero
            return
        }
        offset = CGSize(
            width: segment.toOffset.width
                + segmentCameraUserDelta.width,
            height: segment.toOffset.height
                + segmentCameraUserDelta.height)
        dragStart = offset
        segmentCameraUserDelta = .zero
    }

    // 246-2: 지금 화면에 표시되는 카메라 오프셋/배율.
    // 구간 보간, focus/전체 보기 애니메이션 보간 순이다.
    private func displayedCameraOffset(now: Date) -> CGSize {
        if activeSegment != nil {
            return liveCameraOffset(now: now)
        }
        guard let started = cameraAnimationStartedAt
        else { return offset }
        let progress = min(
            1, max(0, now.timeIntervalSince(started) / 0.35))
        guard progress < 1 else { return offset }
        let eased = CGFloat(
            progress * progress * (3 - 2 * progress))
        return CGSize(
            width: cameraAnimationFromOffset.width
                + (cameraAnimationToOffset.width
                   - cameraAnimationFromOffset.width) * eased,
            height: cameraAnimationFromOffset.height
                + (cameraAnimationToOffset.height
                   - cameraAnimationFromOffset.height) * eased)
    }

    private func displayedCameraScale(now: Date) -> CGFloat {
        guard let started = cameraAnimationStartedAt
        else { return scale }
        let progress = min(
            1, max(0, now.timeIntervalSince(started) / 0.35))
        guard progress < 1 else { return scale }
        let eased = CGFloat(
            progress * progress * (3 - 2 * progress))
        return cameraAnimationFromScale
            + (cameraAnimationToScale
               - cameraAnimationFromScale) * eased
    }

    private func draw(_ data: MapData, in context: inout GraphicsContext,
                      size: CGSize, now: Date) {
        context.withCGContext { $0.interpolationQuality = .none }
        let bounds = boardBounds(data)
        let boardCenter = CGPoint(x: bounds.midX, y: bounds.midY)
        let effectiveOffset = liveCameraOffset(now: now)
        let centerY = layoutWide ? size.height / 2
            : max(200, size.height - 190) / 2
        // 화면에 보이는 보드 영역. 밖의 타일/오브젝트/말은
        // 그리지 않는다. 전체 맵을 60fps로 다시 그리면
        // 프레임이 떨어져 이동이 깜빡여 보인다.
        // 246-2: 애니메이션 중에는 표시 배율로 그린다.
        let displayedScale = displayedCameraScale(now: now)
        let safeScale = max(displayedScale, 0.01)
        let visibleRect = CGRect(
            x: boardCenter.x
                - (size.width / 2 + effectiveOffset.width)
                    / safeScale,
            y: boardCenter.y
                - (centerY + effectiveOffset.height) / safeScale,
            width: size.width / safeScale,
            height: size.height / safeScale)
            .insetBy(dx: -200, dy: -200)
        context.translateBy(x: size.width / 2 + effectiveOffset.width,
                            y: centerY + effectiveOffset.height)
        context.scaleBy(x: displayedScale, y: displayedScale)
        context.translateBy(x: -boardCenter.x, y: -boardCenter.y)

        // 지형 배경: 새 배경(BG/*.jpg)이 배정되면 비율을
        // 유지한 채 보이는 보드 영역을 덮어 깔고(화면
        // 고정 배경), 원본 마을이면 원작 bgtile.bmp를
        // 반복해 깐다. 구버전 pak이라 새 배경이 없으면
        // 원본 반복으로 폴백한다.
        let backgroundEntry = BoardBackgroundSetting.entry(
            choice: boardBackground, category: info.category,
            mapID: info.id)
        var drewBackdrop = false
        if let backgroundEntry,
           let backdrop = store.uiImage(entry: backgroundEntry),
           backdrop.size.width > 0, backdrop.size.height > 0 {
            // aspect-fill: 짧은 쪽을 영역에 맞추고 긴 쪽은
            // 가운데 기준으로 잘라 비율이 달라도 빈틈없이
            // 깔린다. 늘려서 찌그러뜨리지 않는다.
            // 스마트폰 와이드는 위아래가, 태블릿 4:3은
            // 양옆이 잘린다. 보이는 영역 기준이라
            // 카메라가 움직여도 배경은 화면에 고정된다.
            let area = visibleRect
            let imageAspect = backdrop.size.width
                / backdrop.size.height
            let areaAspect = area.width / area.height
            let drawSize: CGSize
            if imageAspect > areaAspect {
                drawSize = CGSize(
                    width: area.height * imageAspect,
                    height: area.height)
            } else {
                drawSize = CGSize(
                    width: area.width,
                    height: area.width / imageAspect)
            }
            let drawRect = CGRect(
                x: area.midX - drawSize.width / 2,
                y: area.midY - drawSize.height / 2,
                width: drawSize.width, height: drawSize.height)
            context.withCGContext {
                $0.interpolationQuality = .high
            }
            context.draw(Image(uiImage: backdrop), in: drawRect)
            context.withCGContext {
                $0.interpolationQuality = .none
            }
            drewBackdrop = true
        }
        if !drewBackdrop {
            // 원본 마을: 업스케일이 켜져 있으면 사용자가
            // 2x로 키운 BG/bgtile2x.png를 먼저 쓰고,
            // 없으면 원본을 런타임 2배 보정한다.
            let terrain2x = upscale2xEnabled
                ? store.uiImage(entry: "BG/bgtile2x.png") : nil
            let terrain = terrain2x ?? store.uiImage(
                entry: "IMG/bgtile.bmp")?.upscaled2x(
                    enabled: upscale2xEnabled)
            if let terrain {
                let tileW: CGFloat = 725
                let tileH: CGFloat = 485
                let area = bounds.insetBy(dx: -tileW, dy: -tileH)
                    .intersection(visibleRect.insetBy(
                        dx: -tileW, dy: -tileH))
                // 반복 시작점을 월드 원점에 고정한다. 보이는
                // 영역 기준으로 잡으면 카메라 이동 때 무늬가
                // 미끄러진다. 원본 지형은 어둡게 덮지 않는다.
                var ty = floor(area.minY / tileH) * tileH
                while ty < area.maxY {
                    var tx = floor(area.minX / tileW) * tileW
                    while tx < area.maxX {
                        context.withCGContext {
                            $0.interpolationQuality =
                                upscale2xEnabled ? .high : .none
                        }
                        context.draw(Image(uiImage: terrain),
                                     in: CGRect(x: tx, y: ty,
                                                width: tileW, height: tileH))
                        context.withCGContext {
                            $0.interpolationQuality = .none
                        }
                        tx += tileW
                    }
                    ty += tileH
                }
            }
        }

        // 타일(발판)은 바닥 레이어라 항상 말 아래에 그린다.
        // 오브젝트/몬스터만 말과 발밑 y 기준으로 깊이를 섞는다.
        // 타일을 같은 깊이 정렬에 넣으면 앞줄 발판이 이동 중인
        // 말 하반신을 가렸다 도착 순간 튀어나와 깜빡인다
        // (빌드 #49 실기기 피드백, 원본 영상은 타일이 항상
        // 말 아래다).
        struct Item {
            let depth: Int
            let x: Int
            let y: Int
            let frame: SpriteFrame
            var scale: CGFloat = 1
            var isTile: Bool = false
            // 맵 그림(타일·장식 오브젝트)만 2배 보정한다.
            // 배치 몬스터·소환 키퍼·왕폭탄은 보정하지 않는다.
            var isMap: Bool = false
        }
        // 격파된 배치 몬스터는 보드에서 사라진다. 엔진에
        // owner -1 키퍼로 남아 있는 칸만 그린다. 연출 중
        // 스냅샷은 행동 전 상태라, 결과 연출이 끝난 키퍼는
        // defeatedKeeperIDsDuringPlayback으로 따로 뺀다.
        let aliveMonsterCells: Set<String>? = (presentationEngine ?? engine).map {
            Set($0.keepers.filter {
                $0.owner == -1
                    && !defeatedKeeperIDsDuringPlayback.contains($0.id)
            }.compactMap {
                keeper -> String? in
                guard let graph,
                      graph.contains(keeper.position)
                else { return nil }
                let node = graph.node(keeper.position)
                return "\(node.x),\(node.y)"
            })
        }
        var tileItems: [Item] = []
        var objectItems: [Item] = []
        let tileFiles = Dictionary(
            data.tiles.map { ($0.name, $0.file) },
            uniquingKeysWith: { first, _ in first })
        for y in 0..<data.height {
            for x in 0..<data.width {
                guard visibleRect.contains(
                    MapData.center(x: x, y: y)) else { continue }
                let name = data.cells[y * data.width + x]
                guard !name.isEmpty,
                      let file = tileFiles[name],
                      let frame = store.tileFrame(file: file)
                else { continue }
                tileItems.append(Item(depth: x + y, x: x, y: y, frame: frame, isTile: true, isMap: true))
            }
        }
        for object in data.objects {
            guard visibleRect.contains(
                MapData.center(x: object.x, y: object.y))
            else { continue }
            if let aliveMonsterCells,
               store.chessman(id: object.value)?.category == 3,
               !aliveMonsterCells.contains(
                   "\(object.x),\(object.y)") {
                // 경로 노드 칸의 몬스터만 격파로 사라진다.
                // 노드 밖 배치 몬스터는 장식으로 남는다.
                let onRoute = graph?.routes.contains {
                    $0.contains {
                        $0.x == object.x && $0.y == object.y
                    }
                } ?? false
                if onRoute {
                    continue // 격파된 배치 몬스터
                }
            }
            // 전투 중에도 배치 몬스터는 말판 칸에 그대로
            // 남는다. 원본 사진에서 BATTLE 대좌 뒤 말판의
            // 몬스터가 함께 보인다(2026-12-22 사용자 사진).
            // 텔레포트 구체(OBS 1162)는 여기서 그리지 않는다.
            // 말보다 뒤에 반투명으로 겹쳐야 구체 안에 들어간
            // 모습이 된다(아래 두 번째 패스).
            if object.objectID == 1162 { continue }
            let frame: SpriteFrame?
            if store.chessman(id: object.value)?.category == 3 {
                // 배치 몬스터도 대기 애니메이션 슬롯 2를 재생한다.
                let animations = store.effectAnimations(effectID: object.objectID)
                let tick = Int(now.timeIntervalSinceReferenceDate * 30)
                    + object.x * 7 + object.y * 13
                let index = animations.indices.contains(2)
                    ? (animations[2].frameIndex(atTick: tick, loop: true) ?? 0) : 0
                frame = store.objectFrame(objectID: object.objectID, frameIndex: index)
            } else {
                frame = store.objectFrame(objectID: object.objectID)
            }
            guard let frame else { continue }
            objectItems.append(Item(
                depth: object.x + object.y,
                x: object.x, y: object.y, frame: frame,
                isMap: store.chessman(id: object.value)?.category != 3))
        }
        // 소환 키퍼와 왕폭탄도 오브젝트와 같은 깊이
        // 정렬에 넣는다. 말 뒤에 무조건 최상위로 그리면
        // 앞줄 말이 뒤줄 키퍼에 가려진다.
        if let engine = presentationEngine ?? engine, let graph {
            let tick = Int(now.timeIntervalSinceReferenceDate * 30)
            for keeper in engine.keepers
            where keeper.owner >= 0
                && !defeatedKeeperIDsDuringPlayback.contains(keeper.id) {
                guard graph.contains(keeper.position) else { continue }
                let node = graph.node(keeper.position)
                guard visibleRect.contains(
                    MapData.center(x: node.x, y: node.y))
                else { continue }
                let objectID = keeper.resolvedObjectID
                    ?? store.chessman(named: keeper.name)
                        .flatMap { Int($0.obsID) }
                guard let objectID else { continue }
                let animations = store.effectAnimations(
                    effectID: objectID)
                let index = animations.indices.contains(2)
                    ? (animations[2].frameIndex(
                        atTick: tick, loop: true) ?? 0) : 0
                guard let frame = store.objectFrame(
                    objectID: objectID, frameIndex: index)
                else { continue }
                objectItems.append(Item(
                    depth: node.x + node.y, x: node.x, y: node.y,
                    frame: frame))
            }
            for bomb in engine.bombs {
                guard graph.contains(bomb.position) else { continue }
                let node = graph.node(bomb.position)
                guard visibleRect.contains(
                    MapData.center(x: node.x, y: node.y))
                else { continue }
                // 폭발 직전에는 슬롯 1(14틱, 1152 스폰)을
                // 재생하고, 평소에는 슬롯 0 맥동이다.
                let bombAnimations = store.effectAnimations(
                    effectID: 1146)
                let exploding = (bannerText ?? "")
                    .contains("폭탄")
                let bombSlot = exploding ? 1 : 0
                // 폭발 슬롯 1은 강조 시작 기준 상대 틱으로
                // 재생하고 스프라이트 번호도 따른다.
                let bombTick = exploding
                    ? Int(now.timeIntervalSince(
                        highlight?.start ?? now) * 30)
                    : tick % 4
                let bombStep = bombAnimations.indices
                    .contains(bombSlot)
                    ? bombAnimations[bombSlot].step(
                        atTick: bombTick, loop: !exploding)
                    : nil
                guard let frame = store.objectFrame(
                    objectID: 1146,
                    sprite: bombStep?.sprite ?? bombSlot,
                    frameIndex: bombStep?.frame ?? 0)
                else { continue }
                objectItems.append(Item(
                    depth: node.x + node.y, x: node.x, y: node.y,
                    frame: frame))
            }
        }
        func drawItem(_ item: Item,
                      in context: inout GraphicsContext) {
            let center = MapData.center(x: item.x, y: item.y)
            // 연습 타일 0043.tis만 앵커가 (-320,-240)이라
            // 다른 타일과 같은 (-72,-48)로 맞춘다.
            // 오브젝트·키퍼·폭탄에는 적용하지 않는다.
            let anchorX = item.isTile
                && item.frame.anchorX < -100
                ? -72 : item.frame.anchorX
            let anchorY = item.isTile
                && item.frame.anchorY < -100
                ? -48 : item.frame.anchorY
            var rect = CGRect(
                x: center.x + CGFloat(anchorX) * item.scale,
                y: center.y + CGFloat(anchorY) * item.scale,
                width: CGFloat(item.frame.width) * item.scale,
                height: CGFloat(item.frame.height) * item.scale)
            if item.isTile && upscale2xEnabled {
                // 타일 경계 선 방지. 소수 배율에서 이웃
                // 타일과 맞닿는 가장자리 반투명 픽셀 사이로
                // 배경이 비쳐 선처럼 보이므로, 타일을
                // 사방 0.5만큼 넓혀 가장자리를 겹친다.
                // 육각 타일은 원래 서로 겹쳐 그려지고
                // 깊이순을 유지해 모양은 그대로다.
                rect = rect.insetBy(dx: -0.5, dy: -0.5)
            }
            if item.isMap && upscale2xEnabled {
                context.withCGContext {
                    $0.interpolationQuality = .high
                }
            }
            // 이미 2배 픽셀로 디코딩한 타일(TIS2X)은
            // 런타임 업스케일을 또 하지 않는다.
            let needsRuntimeUpscale = item.isMap
                && item.frame.decodedPixelScale < 2
            context.draw(
                Image(uiImage: needsRuntimeUpscale
                      ? item.frame.image.upscaled2x(
                            enabled: upscale2xEnabled)
                      : item.frame.image),
                in: rect)
            if item.isMap && upscale2xEnabled {
                context.withCGContext {
                    $0.interpolationQuality = .none
                }
            }
        }
        // 바닥 타일은 깊이순으로 전부 먼저 그린다. 타일끼리의
        // 육각 가장자리 겹침은 깊이순을 유지한다.
        for item in tileItems.sorted(by: { $0.depth < $1.depth }) {
            drawItem(item, in: &context)
        }
        // 오브젝트는 발밑 y가 말 발밑 y 이하인 것만 말보다
        // 먼저 그린다. 같은 칸 오브젝트는 말 뒤다.
        let sortedObjects = objectItems.sorted { $0.depth < $1.depth }
        var objectIndex = 0
        func drawObjects(upToFootY footY: CGFloat,
                         in context: inout GraphicsContext) {
            while objectIndex < sortedObjects.count,
                  CGFloat(sortedObjects[objectIndex].depth) * 40.5
                    <= footY {
                drawItem(sortedObjects[objectIndex], in: &context)
                objectIndex += 1
            }
        }

        // 강조 연출 그리기. 별모양 마법진(1118)은
        // 체스맨보다 먼저 그려 체스맨이 그 위에
        // 올라서게 하고, 나머지 효과는 말 뒤에 그린다.
        func drawHighlight(in context: inout GraphicsContext) {
            // 강조 연출은 원본 효과만 쓴다. 어빌리티/승리/카드/타일은
            // OBS 1118(슬롯 0, 66틱, 소리 2126), 능력치 변화는
            // OBS 1134 라벨을 겹친다. 직접 그린 링은 원본에 없다.
            if let highlight,
               [.ability, .win, .card, .tile].contains(highlight.kind) {
                let elapsed = now.timeIntervalSince(highlight.start)
                let tick = Int(elapsed * 30)
                // 코드 호출형 효과 OBS(종류2 스폰으로 안
                // 불리는 57개 중 타일/카드 대응이 그림으로
                // 확인되는 것). 대응은 추정, ID/틱은 원본이다.
                let effectID = Self.boardHighlightEffectID(
                    label: bannerText ?? "")
                // 효과 OBS가 스폰하는 자식 효과(비둘기
                // 1155->1156 반짝임, 상자 1147->1148,
                // 클로버 1142->1137/1138, 창 1160->1161)도
                // 시작 틱·길이·dx/dy 그대로 겹쳐 그린다.
                // 세로 원점: 별모양 마법진(1118)과
                // 클로버(1142)는 발밑 원점이다. 클로버는
                // 첫 프레임 밑변이 발밑 -6px에서 시작해
                // 최대 -177px까지 솟고, 자식 지면 링
                // 1137도 앵커가 발밑 중심(위 -53/아래
                // +52)이라, 몸 중심 기준 -60을 더하면
                // 전체가 60px 위로 밀려 화면 위로 잘린다
                // (2026-12-27 실기기 지적). 자식 1137/
                // 1138도 같은 원점을 물려받는다. 나머지
                // 효과는 기존 몸 중심 높이(-60) 그대로다.
                let highlightYOffset = (effectID == 1118
                    || effectID == 1142) ? 0 : -60
                var effectStack: [(id: Int, tick: Int,
                                   dx: Int, dy: Int,
                                   depth: Int)] = [
                    (effectID, tick, 0, 0, 0)]
                while let current = effectStack.popLast() {
                    let animations = store.effectAnimations(
                        effectID: current.id)
                    // 워프 후반부는 역방향 슬롯 1이다.
                    let useReverse = current.id == 1127
                        && highlight.duration > 0
                        && elapsed > highlight.duration / 2
                        && animations.indices.contains(1)
                        && animations[1].isUsable
                    // 역방향 슬롯은 후반부 시작을 0틱으로
                    // 다시 잡아 전반부부터 재생한다.
                    let localTick = useReverse
                        ? current.tick - 28 : current.tick
                    guard let animation = useReverse
                            ? animations[1] : animations.first,
                          animation.isUsable,
                          let step = animation.step(
                            atTick: localTick, loop: false)
                    else { continue }
                    if let frame = store.objectFrame(
                        objectID: current.id,
                        sprite: step.sprite,
                        frameIndex: step.frame) {
                        var effect = context
                        // 1118은 어두운 보라 후광이 불투명하게
                        // 들어 있는 빛 효과다. 원본 이벤트도
                        // 전투 빛 1099와 같은 종류 3 매개변수
                        // 9라, screen이 아니라 가산 합성해야
                        // 후광이 눌려 깨져 보이지 않는다.
                        // 비둘기·상자·클로버·저주·3칸 글자
                        // 같은 실물 그림은 일반 합성 그대로다.
                        if current.id == 1118 {
                            effect.blendMode = .plusLighter
                        }
                        effect.draw(
                            Image(uiImage: frame.image),
                            in: CGRect(
                                x: highlight.center.x
                                    + CGFloat(current.dx)
                                    + CGFloat(frame.anchorX),
                                y: highlight.center.y
                                    + CGFloat(highlightYOffset)
                                    + CGFloat(current.dy)
                                    + CGFloat(frame.anchorY),
                                width: CGFloat(frame.width),
                                height: CGFloat(frame.height)))
                    }
                    if current.depth < 2 {
                        for child in animation.effects
                        where localTick >= child.start
                            && localTick
                                < child.start + child.duration {
                            effectStack.append((
                                child.effectID,
                                localTick - child.start,
                                current.dx + child.dx,
                                current.dy + child.dy,
                                current.depth + 1))
                        }
                    }
                }
                // OBS 1134: 0 ATTACK DICE,1 ATTACK,2 MOVE DICE,
                // 3 MOVE,4 INT,5 DEFENSE DICE,6 DEFENSE (추정 대응)
                let label = bannerText ?? ""
                let statSlot: Int? = {
                    if label.contains("공격 주사위") { return 0 }
                    if label.contains("공격") { return 1 }
                    if label.contains("이동 주사위") { return 2 }
                    if label.contains("이동") { return 3 }
                    if label.contains("지력") { return 4 }
                    if label.contains("방어 주사위") { return 5 }
                    if label.contains("방어") { return 6 }
                    return nil
                }()
                if let statSlot {
                    let statAnimations = store.effectAnimations(effectID: 1134)
                    let statFrame = statAnimations.indices.contains(statSlot)
                        ? (statAnimations[statSlot].frameIndex(atTick: tick, loop: false) ?? 0) : 0
                    if let frame = store.objectFrame(
                        objectID: 1134, sprite: statSlot,
                        frameIndex: statFrame) {
                        context.draw(
                            Image(uiImage: frame.image),
                            in: CGRect(
                                x: highlight.center.x + CGFloat(frame.anchorX),
                                y: highlight.center.y - 110 + CGFloat(frame.anchorY),
                                width: CGFloat(frame.width),
                                height: CGFloat(frame.height)))
                    }
                }
            }
        }
        let highlightIsStar = highlight != nil
            && [.ability, .win, .card, .tile]
                .contains(highlight!.kind)
            && Self.boardHighlightEffectID(
                label: bannerText ?? "") == 1118
        if highlightIsStar {
            drawHighlight(in: &context)
        }

        // 플레이어 말 표시. 플레이어마다 다른 색 링과 번호 배지.
        // 합류한 파티는 멤버 전원을 나란히 그린다. 리더만
        // 그리면 파티 맺으면 둘이 안 움직이는 것처럼 보인다.
        if let engine = presentationEngine ?? engine, let graph {
            // 말 배치: 발밑 원점(프레임 앵커의 반대 지점)이
            // 타일 중심과 정확히 겹친다. 혼자 있는 말은 오프셋이
            // 없고, 같은 칸에 여럿이 있을 때만 중심을 기준으로
            // 대칭으로 편다. 이동 중인 말은 끊긴 구간에서
            // 출발 중심 제자리로 사라지고 다음 중심에 나타난다.
            struct PawnDraw {
                let key: PawnKey
                let playerID: Int
                let unit: UnitState
                let displayRef: NodeRef
                let center: CGPoint
                let opacity: CGFloat
                let scale: CGFloat
                let isMoving: Bool
                let isFading: Bool
                // 제로 dash 출발/도착 구분과 구간 진행도.
                let dashArrival: Bool?
                let dashProgress: Double
                let walkTime: Double?
                // 파티 멤버 간격 비율. 끊긴 구간에서도
                // 제자리라 간격을 줄이지 않는다.
                let memberSpread: CGFloat
                // 발밑 y. 이동 중 보간된 center에서 계산해
                // 깊이가 칸 경계에서 한 번에 바뀌지 않는다.
                let footY: CGFloat
            }
            var pawns: [PawnDraw] = []
            for player in engine.players {
                for unit in player.units {
                    let key = PawnKey(player: player.id, unitID: unit.id)
                    var displayRef = displayPositions[key] ?? unit.position
                    let node = graph.node(displayRef)
                    var center = MapData.center(x: node.x, y: node.y)
                    var opacity: CGFloat = 1
                    var pawnScale: CGFloat = 1
                    var isMoving = false
                    var isFading = false
                    var dashArrival: Bool? = nil
                    var dashProgress: Double = 0
                    var walkTime: Double? = nil
                    let memberSpread: CGFloat = 1
                    if let segment = activeSegment, segment.key == key {
                        isMoving = true
                        isFading = segment.fade
                        let raw = segment.progress(at: now)
                        // 끊긴 구간 페이드는 사라짐
                        // 0~0.30, 빈 구간 0.30~0.70,
                        // 나타남 0.70~1.0이다. 큰 페이드는
                        // 나타남이 0.75~1.0이다. 제로 dash는
                        // 출발 구간에서 44~48을 한 번, 도착
                        // 발판에서 46~48을 반복 재생한다.
                        // 도착 진행도는 구간 종료 뒤 정지
                        // 구간에서도 실제 경과 시간으로
                        // 이어져 1을 넘을 수 있다.
                        if segment.fade {
                            let arrivalStart =
                                segment.bigFade ? 0.75 : 0.70
                            if raw < 0.30 {
                                dashArrival = false
                                dashProgress =
                                    Double(raw) / 0.30
                            } else if Double(raw) >= arrivalStart {
                                dashArrival = true
                                let arrivalElapsed = max(
                                    0, now.timeIntervalSince(
                                        segment.start)
                                        - segment.duration
                                            * arrivalStart)
                                dashProgress = segment.duration > 0
                                    ? arrivalElapsed
                                        / (segment.duration
                                            * (1 - arrivalStart))
                                    : 0
                            } else {
                                dashArrival = true
                                dashProgress = 0
                            }
                        }
                        // 연속 걷기/끊긴 구간 페이드 이동 상태다.
                        let state = segment.moveState(
                            progress: raw)
                        center = state.center
                        opacity = state.opacity
                        // 출발 중심에서 서서히 사라지고 다음
                        // 발판에서 서서히 나타나는 동안에도
                        // 제자리 발 동작은 멈추지 않는다.
                        // 페이드인 뒤 정지 구간까지 걷기
                        // 위상을 실제 시각으로 이어간다.
                        let elapsed = max(
                            0, now.timeIntervalSince(
                                segment.start))
                        walkTime = segment.start
                            .timeIntervalSinceReferenceDate
                            + (segment.fade
                                ? elapsed
                                : Double(raw)
                                    * segment.duration)
                        if segment.fade, raw >= 0.30,
                           let toRef = segment.toRef {
                            // 나타남 구간 오프셋은 목적 칸 기준.
                            displayRef = toRef
                        }
                        // memberSpread는 1로 고정한다.
                        // 나타나는 동안에도 이동 방향 모습으로
                        // 제자리 발 동작을 하고, 모습이 다
                        // 나타난 뒤 정지가 끝나면 이동한다.
                        // 몬스터 칸에서는 비켜 지나가지 않는다.
                        // 그 칸에 도착해 전투로 멈춘다(엔진 조우
                        // 판정). 옆으로 비키는 연출은 뚫고
                        // 지나가는 것처럼 보여 뺐다.
                        // 워프/귀환 중 크기는 변하지 않는다.
                        pawnScale = 1
                    }
                    pawns.append(PawnDraw(
                        key: key, playerID: player.id, unit: unit,
                        displayRef: displayRef, center: center,
                        opacity: opacity, scale: pawnScale,
                        isMoving: isMoving, isFading: isFading,
                        dashArrival: dashArrival,
                        dashProgress: dashProgress,
                        walkTime: walkTime,
                        memberSpread: memberSpread,
                        footY: center.y))
                }
            }
            // 같은 칸 정지 말들의 중심 기준 오프셋. 이동 중인
            // 말은 세지 않으므로 도착/나타남 순간에만 오프셋이 생긴다.
            // 같은 말판 판정은 좌표 기준이다(합류 지점처럼
            // 경로가 달라도 같은 칸이면 함께 편다).
            var cellGroups: [String: [PawnKey]] = [:]
            func cellKey(_ ref: NodeRef) -> String {
                let n = graph.node(ref)
                return "\(n.x),\(n.y)"
            }
            for pawn in pawns where !pawn.isMoving {
                cellGroups[cellKey(pawn.displayRef), default: []]
                    .append(pawn.key)
            }
            func cellOffset(for pawn: PawnDraw) -> CGPoint {
                guard !pawn.isMoving,
                      let group = cellGroups[cellKey(pawn.displayRef)],
                      group.count > 1,
                      let index = group.firstIndex(of: pawn.key)
                else { return .zero }
                let columns = min(group.count, 4)
                let rows = (group.count + columns - 1) / columns
                let row = index / columns
                let column = index % columns
                let inRow = min(columns, group.count - row * columns)
                return CGPoint(
                    x: (CGFloat(column) - CGFloat(inRow - 1) / 2) * 34,
                    y: (CGFloat(row) - CGFloat(rows - 1) / 2) * 20)
            }
            // 밖의 말은 프레임 디코딩도 하지 않는다
            // (애니메이션 비용을 보이는 말로 제한).
            for pawn in pawns.sorted(by: {
                $0.footY + cellOffset(for: $0).y
                    < $1.footY + cellOffset(for: $1).y
            }) {
                drawObjects(
                    upToFootY: pawn.footY + cellOffset(for: pawn).y,
                    in: &context)
                // 전투 중에도 양쪽 체스맨은 말판 칸에 그대로
                // 남는다. 원본은 BATTLE 대좌가 말판 위에
                // 겹쳐 뜨고 뒤의 말판 체스맨·몬스터가 함께
                // 보인다(2026-12-22 사용자 원본 사진).
                // 보드 진입: 체스맨은 배너 소멸 전 약
                // 2.6초부터 배너 뒤에 보인다(video4).
                if let entry = boardEntryStartedAt {
                    let elapsed = now.timeIntervalSince(entry)
                    if elapsed < 2.6 { continue }
                }
                let offset = cellOffset(for: pawn)
                // 발밑 원점이 놓일 지점. 링 중심과 같다.
                let ground = CGPoint(x: pawn.center.x + offset.x,
                                     y: pawn.center.y + offset.y)
                guard visibleRect.contains(ground) else { continue }
                // 이동 페이드: 말/그림자/링/배지가 함께 옅어진다.
                var context = context
                context.opacity = Double(pawn.opacity)
                let foot = ground
                let shadowRect = CGRect(
                    x: ground.x - 30, y: ground.y - 10,
                    width: 60, height: 20)
                // 발밑 원판은 원본 OBS 1136이다. 색 순서는
                // 빨강/파랑/노랑/초록/분홍/청록/주황/보라,
                // 슬롯 0~7은 13틱 맥동이다. 자원이 없을
                // 때만 타원으로 폴백한다.
                let discAnimations = store.effectAnimations(effectID: 1136)
                let discSlot = pawn.playerID % 8
                // 현재 말만 맥동하고 나머지는 정지 프레임이다.
                let isCurrentPawn = engine.currentPlayer
                    == pawn.playerID
                    && engine.players[pawn.playerID]
                        .activeUnit.id == pawn.unit.id
                let discTick = Int(now.timeIntervalSinceReferenceDate * 30)
                    % 13 + pawn.playerID * 3
                let discFrameIndex = isCurrentPawn
                    ? (discAnimations.indices.contains(discSlot)
                        ? (discAnimations[discSlot].frameIndex(
                            atTick: discTick, loop: true) ?? 0) : 0)
                    : 4
                if let disc = store.objectFrame(
                    objectID: 1136, sprite: discSlot,
                    frameIndex: discFrameIndex) {
                    context.draw(
                        Image(uiImage: disc.image),
                        in: CGRect(
                            x: ground.x + CGFloat(disc.anchorX),
                            y: ground.y + CGFloat(disc.anchorY),
                            width: CGFloat(disc.width),
                            height: CGFloat(disc.height)))
                } else {
                    context.fill(
                        Path(ellipseIn: shadowRect),
                        with: .color(playerColor(pawn.playerID).opacity(0.85)))
                }
                // 파티 멤버는 순서대로 왼쪽에서 오른쪽으로
                // 선다(video4). 뒤 멤버부터 그려 앞 멤버가
                // 가려지지 않게 한다.
                let memberCount = pawn.unit.members.count
                // 보드 파티 슬롯(video4): 2인은 앞 멤버
                // 오른쪽 앞, 3인은 앞 멤버 가운데 앞.
                func memberOffset(_ index: Int) -> CGPoint {
                    switch (memberCount, index) {
                    case (2, 0): return CGPoint(x: 18, y: 0)
                    case (2, _): return CGPoint(x: -18, y: -8)
                    case (3, 0): return CGPoint(x: 0, y: 0)
                    case (3, 1): return CGPoint(x: -36, y: -8)
                    case (3, _): return CGPoint(x: 36, y: -8)
                    default: return .zero
                    }
                }
                for (memberIndex, member) in
                    pawn.unit.members.enumerated().reversed() {
                    let slot = memberOffset(memberIndex)
                    let memberFoot = CGPoint(
                        x: foot.x + slot.x * pawn.memberSpread,
                        y: foot.y + slot.y)
                    let selection = pawnFrameSelection(
                        leader: member, key: pawn.key,
                        isMoving: pawn.isMoving,
                        isFading: pawn.isFading,
                        dashArrival: pawn.dashArrival,
                        dashProgress: pawn.dashProgress,
                        now: now,
                        walkTime: pawn.walkTime,
                        defaultFacing: nodeFacing(
                            pawn.displayRef) ?? 2,
                        unit: pawn.unit)
                    let frame = store.chessmanFrame(
                        member,
                        step: SpriteAnimation.FrameStep(
                            start: 0, duration: 1,
                            frame: selection.frame,
                            sprite: selection.sprite))
                    // 빈 스프라이트 구간(크리스티앙2 승리
                    // 후반부)은 본체 없이 효과만 남는다.
                    if let frame {
                    // 원본 OBS 고정 배율로 그리고 앵커도 같은
                    // 배율을 적용해 발밑 원점이 memberFoot에
                    // 정확히 오게 한다. 파티일 때는 조금 줄여
                    // 타일(145px) 안에 나란히 들어간다.
                    // 합류 순간 크기가 튀지 않게 솔로/파티
                    // 같은 배율. 간격으로 타일 안에 모은다.
                    let spriteScale: CGFloat = pawn.scale
                    let height = CGFloat(frame.height)
                        * spriteScale
                    let width = CGFloat(frame.width)
                        * spriteScale
                    let rect = CGRect(
                        x: memberFoot.x
                            + CGFloat(frame.anchorX) * spriteScale,
                        y: memberFoot.y
                            + CGFloat(frame.anchorY) * spriteScale,
                        width: width, height: height)
                    if selection.flip {
                        var flipped = context
                        flipped.translateBy(
                            x: memberFoot.x * 2, y: 0)
                        flipped.scaleBy(x: -1, y: 1)
                        flipped.draw(
                            Image(uiImage: frame.image),
                            in: rect)
                    } else {
                        context.draw(
                            Image(uiImage: frame.image),
                            in: rect)
                    }
                    }
                    // 슬롯 자체 효과 OBS를 원본 시작 틱·
                    // 길이·dx/dy 그대로 겹쳐 그린다.
                    for effect in selection.effects
                    where selection.effectTick >= effect.start
                        && selection.effectTick
                            < effect.start + effect.duration {
                        let effectAnimations = store
                            .effectAnimations(
                                effectID: effect.effectID)
                        guard effectAnimations.indices
                            .contains(effect.variant),
                            effectAnimations[effect.variant]
                                .isUsable
                        else { continue }
                        let slot = effect.variant
                        guard effectAnimations.indices
                            .contains(slot),
                            let step = effectAnimations[slot]
                                .step(
                                    atTick: selection.effectTick
                                        - effect.start,
                                    loop: false),
                            let effectFrame = store.objectFrame(
                                objectID: effect.effectID,
                                sprite: step.sprite,
                                frameIndex: step.frame)
                        else { continue }
                        let dx = selection.flip
                            ? -effect.dx : effect.dx
                        // 거울상에서는 이미지와 앵커도 뒤집는다.
                        let effectX = selection.flip
                            ? memberFoot.x + CGFloat(dx)
                                - CGFloat(effectFrame.anchorX)
                                - CGFloat(effectFrame.width)
                            : memberFoot.x + CGFloat(dx)
                                + CGFloat(effectFrame.anchorX)
                        context.draw(
                            Image(uiImage: effectFrame.image),
                            in: CGRect(
                                x: effectX,
                                y: memberFoot.y
                                    + CGFloat(effect.dy)
                                    + CGFloat(effectFrame.anchorY),
                                width: CGFloat(effectFrame.width),
                                height: CGFloat(
                                    effectFrame.height)))
                    }
                }
            }
            drawObjects(upToFootY: .greatestFiniteMagnitude,
                        in: &context)
            if !highlightIsStar {
                drawHighlight(in: &context)
            }
            // 텔레포트 구체(원본 OBS 1162, DMO 게이트웨이
            // 197개): 31프레임 슬롯 0 애니메이션을 30틱/초로
            // 돌리고 반투명하게 말 위에 겹친다. 첫 프레임만
            // 불투명하게 그리면 검은 구체로 보이고, 원본
            // 영상(video4)처럼 투명 구체 안에 체스맨이
            // 들어가 사라졌다 다음 말판에서 나타나는 모습이
            // 안 된다. 워프 이동 자체는 bigFade가 담당한다.
            for object in data.objects
            where object.objectID == 1162 {
                let center = MapData.center(
                    x: object.x, y: object.y)
                guard visibleRect.contains(center)
                else { continue }
                let animations = store.effectAnimations(
                    effectID: 1162)
                let tick = Int(now
                    .timeIntervalSinceReferenceDate * 30)
                    + (object.x + object.y) * 5
                let frameIndex = animations.first?.isUsable
                    == true
                    ? (animations[0].frameIndex(
                        atTick: tick, loop: true) ?? 0)
                    : tick % 31
                guard let frame = store.objectFrame(
                    objectID: 1162, frameIndex: frameIndex)
                else { continue }
                var sphere = context
                sphere.opacity = 0.55
                sphere.draw(
                    Image(uiImage: frame.image),
                    in: CGRect(
                        x: center.x + CGFloat(frame.anchorX),
                        y: center.y + CGFloat(frame.anchorY),
                        width: CGFloat(frame.width),
                        height: CGFloat(frame.height)))
            }
            // 왕폭탄 폭발: 원본 OBS 1152(41틱, 소리 2148)
            if let highlight, highlight.kind == .tile,
               (bannerText ?? "").contains("폭탄") {
                // 1152는 1146 슬롯 1 틱 12에 스폰된다.
                let tick = Int(now.timeIntervalSince(highlight.start) * 30) - 12
                if tick >= 0, let frame = store.objectFrame(
                    objectID: 1152, frameIndex: min(40, tick)) {
                    let explosion = context
                    explosion.draw(
                        Image(uiImage: frame.image),
                        in: CGRect(
                            x: highlight.center.x + CGFloat(frame.anchorX),
                            y: highlight.center.y + CGFloat(frame.anchorY),
                            width: CGFloat(frame.width),
                            height: CGFloat(frame.height)))
                }
            }
        }
    }
}



// MARK: - 체스맨 선택 / 파티 구성


// 설정: 원본 Dice.ini musicOn/musicVolume/soundOn/soundVolume.
// 원본 Setup/Dialog4.gif 배경은 글자가 박혀 있어 새
// 조절 글자와 겹쳐 보이므로 쓰지 않는다
// (2027-01-01 사용자 지시로 배경 제거).
struct SettingsView: View {
    @ObservedObject var audio: SoundManager
    // 247-2: 배경 자동 미리보기 기준 맵. 보드는 현재
    // 맵, 맵 목록은 고른 분류의 대표 맵을 넘긴다.
    var currentMap: MapInfo? = nil
    @AppStorage(Upscale2xSetting.key)
    private var upscale2xEnabled = true
    @AppStorage(BoardBackgroundSetting.key)
    private var boardBackground = BoardBackgroundSetting.auto
    // 선택 배경 이름(209회차 20번).
    private var boardBackgroundName: String {
        switch boardBackground {
        case BoardBackgroundSetting.original: return "원본 마을"
        case BoardBackgroundSetting.village: return "마을"
        case BoardBackgroundSetting.forest: return "청록 숲"
        case BoardBackgroundSetting.cliff: return "보라 절벽"
        case BoardBackgroundSetting.ice: return "얼음 동굴"
        case BoardBackgroundSetting.cave: return "어두운 동굴"
        default: return "자동 (분류별)"
        }
    }
    // 자동 로그 파일을 공유한다. nil이면 로그 버튼을 숨긴다.
    var makeLogFile: (() throws -> URL)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var logFileURL: URL?
    @State private var showingLogShare = false
    @State private var logError: String?
    var body: some View {
        NavigationStack {
            ZStack {
                DiceTheme.deep.ignoresSafeArea()
                // 가로 화면·큰 글자에서 잘리지 않게
                // 스크롤한다(176회차 16번).
                ScrollView {
                VStack(spacing: 18) {
                    Toggle("2배 업스케일링",
                           isOn: $upscale2xEnabled)
                    Picker("맵 배경", selection: $boardBackground) {
                        Text("자동 (분류별)")
                            .tag(BoardBackgroundSetting.auto)
                        Text("원본 마을")
                            .tag(BoardBackgroundSetting.original)
                        Text("마을")
                            .tag(BoardBackgroundSetting.village)
                        Text("청록 숲")
                            .tag(BoardBackgroundSetting.forest)
                        Text("보라 절벽")
                            .tag(BoardBackgroundSetting.cliff)
                        Text("얼음 동굴")
                            .tag(BoardBackgroundSetting.ice)
                        Text("어두운 동굴")
                            .tag(BoardBackgroundSetting.cave)
                    }
                    .pickerStyle(.menu)
                    // 배경 미리보기(188회차 16번). 247-2:
                    // 자동은 현재 맵 분류·번호 기준 실제
                    // 배경으로 보인다. 247-3: 업스케일링
                    // 토글값을 미리보기 그림에 반영한다.
                    if let entry = BoardBackgroundSetting.entry(
                        choice: boardBackground,
                        category: currentMap?.category ?? 0,
                        mapID: currentMap?.id ?? 0) {
                        // 미리보기를 키우고 선택 이름을
                        // 읽어준다(209회차 20번).
                        DiceResourceImage(
                            entry: entry, upscale2x: true)
                            .scaledToFill()
                            .frame(height: 96)
                            .clipped()
                            .accessibilityLabel(
                                "맵 배경 미리보기, 선택: \(boardBackgroundName), 업스케일링 \(upscale2xEnabled ? "켜짐" : "꺼짐")")
                        Text("선택: \(boardBackgroundName) · 업스케일링 \(upscale2xEnabled ? "켜짐" : "꺼짐")")
                            // 배경 선택 이름을 키운다(219회차 16번).
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                    } else {
                        DiceResourceImage(
                            entry: "IMG/bgtile.bmp",
                            upscale2x: true)
                            .scaledToFill()
                            .frame(height: 96)
                            .clipped()
                            .accessibilityLabel(
                                "맵 배경 미리보기, 원본 마을, 업스케일링 \(upscale2xEnabled ? "켜짐" : "꺼짐")")
                        Text("원본 마을 타일 배경 · 업스케일링 \(upscale2xEnabled ? "켜짐" : "꺼짐")")
                            // 배경 안내를 키운다(220회차 16번).
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if boardBackground == BoardBackgroundSetting.auto {
                        // 자동 배경 설명을 키운다
                        // (208회차 22번). 247-2: 기준 맵을
                        // 적어 미리보기가 어느 맵 것인지
                        // 알 수 있게 한다.
                        Text(currentMap.map {
                            "자동은 맵 분류·번호마다 마을·숲·절벽·얼음·동굴 중 하나가 깔려. 미리보기는 \($0.name) 기준이야."
                        } ?? "자동은 맵 분류·번호마다 마을·숲·절벽·얼음·동굴 중 하나가 깔려. 맵에 들어가면 그 맵 기준 배경이 보여.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.9))
                            .multilineTextAlignment(.center)
                    }
                    Toggle("BGM", isOn: $audio.bgmEnabled)
                    HStack {
                        // 음악 볼륨 라벨 틀을 줄여 슬라이더를 넓힌다(228회차 22번).
                        Text("음악 볼륨 \(Int(min(10, max(0, audio.musicVolume.isFinite ? audio.musicVolume : 0))))")
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(width: 92, alignment: .leading)
                        Slider(value: $audio.musicVolume,
                               in: 0...10, step: 1)
                            .disabled(!audio.bgmEnabled)
                            .opacity(audio.bgmEnabled ? 1 : 0.4)
                            .accessibilityLabel("음악 볼륨")
                            .accessibilityValue("\(Int(min(10, max(0, audio.musicVolume.isFinite ? audio.musicVolume : 0)))) / 10")
                    }
                    Toggle("효과음", isOn: $audio.soundEnabled)
                    HStack {
                        // 효과음 볼륨 라벨 틀을 줄여 슬라이더를 넓힌다(230회차 19번).
                        Text("효과음 볼륨 \(Int(min(10, max(0, audio.soundVolume.isFinite ? audio.soundVolume : 0))))")
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(width: 92, alignment: .leading)
                        Slider(value: $audio.soundVolume,
                               in: 0...10, step: 1,
                               onEditingChanged: { editing in
                            // 247-1: 편집을 마치면 미리
                            // 듣기 효과음을 낸다. 꺼짐·
                            // 볼륨 0이면 무음을 존중한다.
                            if !editing, audio.soundEnabled,
                               audio.soundVolume > 0 {
                                audio.play(.dice)
                            }
                        })
                            .disabled(!audio.soundEnabled)
                            .opacity(audio.soundEnabled ? 1 : 0.4)
                            .accessibilityLabel("효과음 볼륨")
                            .accessibilityValue("\(Int(min(10, max(0, audio.soundVolume.isFinite ? audio.soundVolume : 0)))) / 10")
                    }
                    // 247-4: 기본값을 적어두고 한 번에
                    // 되돌릴 수 있게 한다.
                    Text("기본값: 업스케일링 켜짐 · 맵 배경 자동 · BGM 켜짐 볼륨 5 · 효과음 켜짐 볼륨 8")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                    Button("기본값으로 되돌리기") {
                        upscale2xEnabled = true
                        boardBackground =
                            BoardBackgroundSetting.auto
                        audio.bgmEnabled = true
                        audio.musicVolume = 5
                        audio.soundEnabled = true
                        audio.soundVolume = 8
                    }
                    .buttonStyle(.bordered)
                    if let makeLogFile {
                        Button("로그 파일 공유") {
                            do {
                                logFileURL = try makeLogFile()
                                showingLogShare = true
                            } catch {
                                logError =
                                    "로그 파일을 열지 못했어: "
                                    + error.localizedDescription
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        Text("게임을 켜면 자동으로 기록돼. 최대 10MB까지 남고, 이 버튼으로 공유할 수 있어. 채팅 내용과 플레이어 이름이 포함될 수 있으니 공유할 때 주의해.")
                            // 로그 공유 안내를 키운다(219회차 17번).
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(width: 312)
                .padding(20)
                .background(.black.opacity(0.45),
                            in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(.white)
                }
                .frame(maxWidth: 352)
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .sheet(isPresented: $showingLogShare) {
                if let logFileURL {
                    ActivityView(items: [logFileURL])
                }
            }
            .alert("로그 파일", isPresented: Binding(
                get: { logError != nil },
                set: { if !$0 { logError = nil } })) {
                Button("확인", role: .cancel) { logError = nil }
            } message: {
                Text(logError ?? "")
            }
        }
    }
}

struct AudioToggleButtons: View {
    @ObservedObject var audio: SoundManager

    var body: some View {
        Button {
            audio.soundEnabled.toggle()
        } label: {
            Image(systemName: audio.soundEnabled && audio.soundVolume > 0
                ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .frame(width: 24, height: 24)
                .hitArea(width: 24, height: 44,
                         layoutWidth: 24, layoutHeight: 24)
        }
        .accessibilityLabel("효과음")
        .accessibilityValue(!audio.soundEnabled ? "꺼짐" : (audio.soundVolume > 0 ? "켜짐" : "켜짐, 볼륨 0이라 무음"))
        Button {
            audio.bgmEnabled.toggle()
        } label: {
            Image(systemName: audio.bgmEnabled && audio.musicVolume > 0
                ? "music.note" : "music.note.slash")
                .frame(width: 24, height: 24)
                .hitArea(width: 24, height: 44,
                         layoutWidth: 24, layoutHeight: 24)
        }
        .accessibilityLabel("BGM")
        .accessibilityValue(!audio.bgmEnabled ? "꺼짐" : (audio.musicVolume > 0 ? "켜짐" : "켜짐, 볼륨 0이라 무음"))
    }
}

// MARK: - 카드 손패 / 어빌리티

struct CardHandView: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    let engine: GameEngine
    var player: Int = 0
    let unit: Int
    let onAction: (GameAction) -> Bool

    // 245-3: 이동 칸수·방향은 시트를 닫았다 열어도
    // 유지한다.
    @AppStorage("cardWingSteps") private var wingSteps = 6
    @AppStorage("cardFourSteps") private var fourSteps = 2
    @AppStorage("cardFourForward") private var fourForward = true
    @State private var failureMessage: String?

    // 후방 가능 칸수(50회차). 초과 선택을 막는다.
    private var backwardAvailable: Int {
        guard engine.players.indices.contains(player),
              engine.players[player].units.indices.contains(unit)
        else { return 0 }
        return engine.backwardStepsAvailable(
            unit: engine.players[player].units[unit])
    }

    // 표시 칸수와 실제 이동 칸수를 같게 한다
    // (176회차 19번). 후방 가능 칸이 모자라면 표시도 줄인다.
    private var effectiveFourSteps: Int {
        fourForward
            ? min(4, max(1, fourSteps))
            : min(fourSteps, max(1, backwardAvailable))
    }

    private var hasWingCard: Bool {
        engine.players[player].cards.contains {
            $0.effect == .wing
        }
    }

    private var hasFourStepCard: Bool {
        engine.players[player].cards.contains {
            $0.effect == .fourStep
        }
    }

    private func disabledReason(for card: CardKind) -> String? {
        guard !engine.canUseCard(
            player: player, card: card, unit: unit)
        else { return nil }
        if card.effect.isBattleOnly {
            return "전투 중에만 사용"
        }
        if engine.players[player].cardUsedThisTurn {
            return "이번 턴에 이미 카드를 썼어"
        }
        if engine.currentPlayer != player {
            return "자기 차례에만 낼 수 있어"
        }
        return "지금 위치·단계에서는 낼 수 없어"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("자기 턴에 한 장, 전투 중에도 한 장씩 낼 수 있어. 이동 카드는 그 턴의 이동을 대신해.")
                        // 카드 사용 안내를 키운다
                        // (219회차 18번, 224회차 22번).
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let failureMessage {
                        Text(failureMessage)
                            // 카드 실패 메시지를 키운다(219회차 19번).
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                    }
                    // 해당 이동 카드가 있을 때만 스테퍼를
                    // 보여준다(174회차 17번).
                    if hasWingCard {
                        Stepper("날개 이동 \(wingSteps)칸",
                                value: $wingSteps, in: 1...12)
                    }
                    if hasFourStepCard {
                        HStack {
                            Picker("방향", selection: $fourForward) {
                                Text("전방").tag(true)
                                Text("후방").tag(false)
                            }
                            .pickerStyle(.segmented)
                            // 방향 선택을 키운다(230회차 21번).
                            .controlSize(.large)
                            Stepper(
                                "\(effectiveFourSteps)칸",
                                value: Binding(
                                    get: { effectiveFourSteps },
                                    set: { fourSteps = $0 }),
                                in: 1...(fourForward
                                    ? 4
                                    : max(1, min(
                                        4, backwardAvailable))))
                        }
                        if !fourForward, backwardAvailable <= 0 {
                            Text("후방으로 갈 수 있는 칸이 없어")
                                // 후방 칸 없음 안내를 키운다(219회차 20번).
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        }
                    }
                }
                // 실패 메시지는 위쪽 한 곳에만 보여준다
                // (202회차 20번).
                Section(header: Text("소지 카드 \(engine.players[player].cards.count)장")) {
                    if engine.players[player].cards.isEmpty {
                        Text("카드가 없어").foregroundStyle(.secondary)
                    }
                    ForEach(Array(engine.players[player].cards.enumerated()),
                            id: \.offset) { _, card in
                        HStack(spacing: 12) {
                            if let frame = store.cardFrame(id: card.id, frame: 1) {
                                Image(uiImage: frame.image)
                                    .resizable()
                                    .interpolation(
                                        frame.decodedPixelScale > 1
                                            ? .high : .none)
                                    .frame(width: 57, height: 70)
                            } else {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.gray.opacity(0.25))
                                    .frame(width: 57, height: 70)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(card.name).font(.headline)
                                // 효과 설명·사용 불가 이유를
                                // 키운다(208회차 19번, 209회차 18번).
                                // 카드 효과 설명을 키운다(230회차 22번).
                                Text(card.effectDescription)
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                                if let reason = disabledReason(
                                    for: card) {
                                    Text(reason)
                                        // 카드 사용 불가 이유를 키운다(220회차 17번).
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            Button("사용") {
                                if onAction(.useCard(
                                    cardID: card.id, unit: unit,
                                    parameter: parameter(for: card))) {
                                    dismiss()
                                } else {
                                    // 실패 이유를 시트 안에
                                    // 남긴다(177회차 17번).
                                    failureMessage =
                                        "카드를 내지 못했어. "
                                        + "연결·차례 상태를 확인해줘."
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityLabel("\(card.name) 사용")
                            .disabled(!engine.canUseCard(
                                player: player, card: card, unit: unit))
                        }
                    }
                }
            }
            .navigationTitle("카드")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                // 245-3: 저장값 범위 검증.
                wingSteps = min(12, max(1, wingSteps))
                fourSteps = min(4, max(1, fourSteps))
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
        }
    }

    private func parameter(for card: CardKind) -> Int {
        switch card.effect {
        case .wing: return min(12, max(1, wingSteps))
        case .fourStep:
            return fourForward
                ? effectiveFourSteps
                : -effectiveFourSteps
        default: return 0
        }
    }
}

struct AbilityView: View {
    @Environment(\.dismiss) private var dismiss
    let engine: GameEngine
    var player: Int = 0
    let unit: Int
    let onAction: (GameAction) -> Bool

    // 245-3: 자유 이동 칸수는 시트를 닫았다 열어도
    // 유지한다. 음수는 후방이다.
    @AppStorage("abilityWarpSteps") private var warpSteps = 3
    @State private var failureMessage: String?

    private var backwardAvailable: Int {
        guard engine.players.indices.contains(player),
              engine.players[player].units.indices.contains(unit)
        else { return 0 }
        return engine.backwardStepsAvailable(
            unit: engine.players[player].units[unit])
    }

    // 선택 말 멤버 중 가장 먼 자유 이동 범위.
    // FreeWarp 4칸·ExWarp 6칸(176회차 18번).
    private var maxWarpForward: Int {
        if members.contains(where: {
            $0.ability == .exWarp
        }) {
            return 6
        }
        if members.contains(where: {
            $0.ability == .freeWarp
        }) {
            return 4
        }
        return 0
    }

    private var maxWarpBackward: Int {
        min(maxWarpForward, backwardAvailable)
    }

    // Stepper 범위. 줄 맨 앞의 ...는 뒤 공백이 없으면
    // 전위 연산자로 읽혀 파싱이 깨지므로(빌드 #194)
    // 한 줄 식으로 따로 둔다.
    private var warpStepRange: ClosedRange<Int> {
        (maxWarpBackward > 0 ? -maxWarpBackward : 1)...max(1, maxWarpForward)
    }

    // 표시 칸수와 실제 이동 칸수를 같게 한다.
    private var effectiveWarpSteps: Int {
        if warpSteps < 0 {
            // 후방 가능 칸이 없으면 전방 1칸으로 표시한다.
            guard maxWarpBackward > 0 else { return 1 }
            return -min(-warpSteps, maxWarpBackward)
        }
        return min(max(1, warpSteps), max(1, maxWarpForward))
    }

    private var members: [Chessman] {
        engine.players[player].units.indices.contains(unit)
            ? engine.players[player].units[unit].members : []
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("어빌리티 게이지 \(engine.players[player].abilityGauge)% · 100%에서 발동하면 0%가 돼.")
                        // 어빌리티 게이지 안내를 키운다(219회차 21번).
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let failureMessage {
                        Text(failureMessage)
                            // 어빌리티 실패 메시지를 키운다(219회차 22번).
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                    }
                    // FreeWarp 후방4~전방4, ExWarp 후방6~전방6
                    // (Dice.dll 목적지 선택). 음수는 후방이다.
                    // 범위는 멤버 능력과 후방 가능 칸까지로
                    // 좁혀 표시와 실제가 어긋나지 않게 한다.
                    if maxWarpForward > 0 {
                        Stepper(effectiveWarpSteps < 0
                                ? "자유 이동 후방 \(-effectiveWarpSteps)칸"
                                : "자유 이동 전방 \(effectiveWarpSteps)칸",
                                value: Binding(
                                    get: { effectiveWarpSteps },
                                    set: { value in
                                        // 0은 건너뛰어 후방 선택이
                                        // 막히지 않게 한다.
                                        warpSteps = value == 0
                                            ? (effectiveWarpSteps > 0
                                                ? -1 : 1)
                                            : value
                                    }),
                                in: warpStepRange)
                        if maxWarpBackward <= 0 {
                            Text("후방으로 갈 수 있는 칸이 없어 전방만 골라줘")
                                // 후방 칸 없음 안내를 키운다(222회차 16번).
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                        }
                    }
                }
                Section("선택한 말의 체스맨") {
                    ForEach(members) { member in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                // 멤버별 게이지를 행에 적고
                                // 설명·이유를 키운다(202회차 21번,
                                // 208회차 20번, 209회차 19번).
                                Text("\(member.name) · \(member.ability?.displayName ?? "없음") · 게이지 \(engine.players[player].gaugePercent(member: member))%")
                                    .font(.headline)
                                Text(member.ability?.effectDescription ?? "어빌리티 없음")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                if let reason = abilityDisabledReason(member) {
                                    Text(reason)
                                        // 어빌리티 사용 불가 이유를 키운다(220회차 18번).
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.orange)
                                }
                                if member.ability == .freeWarp
                                    || member.ability == .exWarp {
                                    // 발동 방향 안내를 키운다
                                    // (208회차 21번).
                                    Text("이 멤버는 \(parameter(for: member) < 0 ? "후방 \(-parameter(for: member))" : "전방 \(parameter(for: member))")칸으로 발동돼")
                                        .font(.caption.bold())
                                        .foregroundStyle(.primary)
                                }
                            }
                            Spacer()
                            Button("발동") {
                                // 막히면 이유를 시트 안에
                                // 남긴다(177회차 16번).
                                let value = parameter(for: member)
                                if member.ability == .freeWarp,
                                   !(-4...4).contains(value) {
                                    failureMessage =
                                        "FreeWarp는 후방 4칸~전방 4칸까지야."
                                    return
                                }
                                if member.ability == .exWarp,
                                   !(-6...6).contains(value) {
                                    failureMessage =
                                        "ExWarp는 후방 6칸~전방 6칸까지야."
                                    return
                                }
                                if value < 0,
                                   backwardAvailable <= 0 {
                                    failureMessage =
                                        "후방으로 갈 수 있는 칸이 없어."
                                    return
                                }
                                if onAction(.useAbility(
                                    memberID: member.id, unit: unit,
                                    parameter: value)) {
                                    dismiss()
                                } else {
                                    failureMessage =
                                        "어빌리티를 발동하지 못했어. "
                                        + "게이지·차례·연결 상태를 확인해줘."
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityLabel("\(member.name) \(member.ability?.displayName ?? "어빌리티") 발동")
                            .disabled(!engine.canUseAbility(
                                player: player, unit: unit, member: member))
                        }
                    }
                }
            }
            .navigationTitle("어빌리티")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                // 245-3: 저장값 범위 검증. 0은 전방
                // 기본값으로 되돌린다.
                warpSteps = min(6, max(-6, warpSteps))
                if warpSteps == 0 { warpSteps = 3 }
            }
            .toolbar(content: {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            })
        }
    }

    private func abilityDisabledReason(
        _ member: Chessman) -> String? {
        guard !engine.canUseAbility(
            player: player, unit: unit, member: member)
        else { return nil }
        if member.ability == nil { return "어빌리티가 없어" }
        if engine.currentPlayer != player {
            return "자기 차례에만 발동할 수 있어"
        }
        if engine.players[player].abilityUsedThisTurn == true {
            return "이번 턴에 이미 어빌리티를 썼어"
        }
        if !engine.players[player].gaugeFull(member: member) {
            return "이 멤버 게이지가 아직 안 찼어"
        }
        return "지금 위치·역할에서는 발동할 수 없어"
    }

    private func parameter(for member: Chessman) -> Int {
        // 표시값(effectiveWarpSteps) 그대로 발동한다.
        // 멤버별 상한만 다시 확인한다(176회차 18번).
        switch member.ability {
        case .freeWarp:
            return max(-4, min(4, effectiveWarpSteps))
        case .exWarp:
            return max(-6, min(6, effectiveWarpSteps))
        default: return 0
        }
    }
}

// MARK: - 방 화면 공통 표 (원작 방 사진 구도)
//
// 왼쪽 PLAYER/ROOM INFO, 오른쪽 CHESSMAN INFO 표를 방 로비와
// 컴퓨터 대전 파티 선택이 같은 배치/비율로 쓴다.

struct RoomTopBar: View {
    @EnvironmentObject private var store: ArchiveStore
    var status: String = ""
    var height: CGFloat = 50
    var onExit: () -> Void

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.35, green: 0.55, blue: 0.95),
                         DiceTheme.panel],
                startPoint: .top, endPoint: .bottom)
            HStack(spacing: 8) {
                ZStack(alignment: .leading) {
                    DiceResourceImage(
                        entry: "MainFrame/SnapLogo.gif",
                        chroma: .green, upscale2x: true)
                        .scaledToFit()
                    if store.uiImage(entry: "MainFrame/SnapLogo.gif")
                        == nil {
                        Text("4LEAF")
                            .font(.system(size: 30, weight: .heavy,
                                          design: .rounded).italic())
                            .foregroundStyle(.white)
                            .shadow(color: DiceTheme.panelDark,
                                    radius: 2)
                    }
                }
                .frame(width: 150, height: height - 4, alignment: .leading)
                Spacer()
                if !status.isEmpty {
                    // 상태 문구는 두 줄·축소로 끝까지
                    // 보여준다(204회차 18번, 211회차 18번).
                    Text(status)
                        // 상단 상태 글자를 키우고 덜 줄인다(216회차 18번).
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .multilineTextAlignment(.trailing)
                }
                Button(action: onExit) {
                    // OUT 글자·터치 높이를 키운다
                    // (211회차 19번).
                    Text("OUT")
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(.yellow)
                        .frame(width: 68, height: min(44, height - 2))
                        .contentShape(Rectangle().inset(by: -6))
                        .background(.black.opacity(0.65),
                                    in: RoundedRectangle(
                                        cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4)
                            .stroke(.yellow.opacity(0.8), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("나가기")
            }
            .padding(.horizontal, 8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
    }
}


// PLAYER 행 1P~8P 배지. 원본 대기실 완성 화면
// Gif/D1WaitRoom.gif(800x540)에 찍힌 색 배지를
// 행마다 잘라 쓴다. 배지는 x112~134, 행 y는
// 57+28*slot부터 14px 높이라 여유를 둔
// (108, 54+28*slot, 30x20) 칸을 자르고 어두운
// 남색 행 배경만 투명하게 만든다. 자원이 없으면
// 기존 avatar.spr 배지로 폴백한다.
struct PlayerBadgeImage: View {
    @EnvironmentObject private var store: ArchiveStore
    let slot: Int

    static func cropRect(slot: Int) -> CGRect {
        CGRect(x: 108, y: 54 + 28 * slot,
               width: 30, height: 20)
    }

    var body: some View {
        if store.uiImage(entry: "Gif/D1WaitRoom.gif",
                         crop: Self.cropRect(slot: slot),
                         chromaKey: .waitRoomBadge) != nil {
            DiceResourceImage(
                entry: "Gif/D1WaitRoom.gif",
                chroma: .waitRoomBadge,
                crop: Self.cropRect(slot: slot),
                upscale2x: true)
                .scaledToFit()
        } else {
            DiceResourceImage(entry: "IMG/avatar.spr",
                              frame: slot, upscale2x: true)
                .scaledToFit()
        }
    }
}

// ROOM INFO 작은 스테퍼. 시스템 Stepper는 행 높이
// 24보다 흰 박스가 커서 위아래 행을 덮었다
// (2026-12-29 실기기 사진). 알약과 같은 높이 24의
// -/+ 버튼 두 개로 직접 그린다.
struct RoomStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let label: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 4) {
            stepButton(systemName: "minus",
                       enabled: value > range.lowerBound) {
                value = max(range.lowerBound, value - 1)
            }
            .accessibilityLabel("\(label) 줄이기")
            stepButton(systemName: "plus",
                       enabled: value < range.upperBound) {
                value = min(range.upperBound, value + 1)
            }
            .accessibilityLabel("\(label) 늘리기")
        }
        .frame(height: 24)
        .opacity(isEnabled ? 1 : 0.45)
    }

    private func stepButton(
        systemName: String, enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 44, height: 24)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(DiceTheme.panelDark.opacity(0.85)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

// ROOM INFO 작은 세그먼트 선택. 시스템 segmented
// Picker의 흰 박스가 행 높이 24보다 커서 겹쳤다
// (2026-12-29 실기기 사진). 알약과 같은 높이 24로
// 직접 그린다.
struct RoomSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    let width: CGFloat
    let label: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()),
                    id: \.offset) { _, option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: 13.5,
                                      weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity,
                               maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(selection == option.value
                                      ? DiceTheme.pink
                                          // 흰 글자 대비
                                          // 4.5:1 이상
                                          // (250회차 3번).
                                          .opacity(0.65)
                                      : DiceTheme.panelDark
                                          .opacity(0.85)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "\(label) \(option.label)")
                .accessibilityAddTraits(
                    selection == option.value
                        ? .isSelected : [])
            }
        }
        .frame(width: width, height: 24)
        .opacity(isEnabled ? 1 : 0.45)
    }
}

struct RoomPanel<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 20, weight: .heavy,
                              design: .rounded).italic())
                .foregroundStyle(.white)
                .shadow(color: DiceTheme.accent, radius: 2)
                .shadow(color: .black, radius: 1)
                .padding(.leading, 4)
            content()
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(DiceTheme.panel))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(DiceTheme.panelLight.opacity(0.85),
                    lineWidth: 1.5))
        .clipped()
    }
}

// CHESSMAN INFO 표 크기. 태블릿 비율(stageWidth 950 이하)에서는
// 기존 고정 폭 421·행 높이 25를 그대로 쓰고, 스마트폰 와이드
// (약 1120)에서는 패널 안쪽 폭까지 표를 넓히고 행 높이도
// 30으로 키워 양옆 여백이 비지 않게 한다. 선택 파티 행은
// 오른쪽 ✕ 칸(24+간격 2)까지 합쳐 패널 안쪽 폭을 채우고,
// 위 목록 표도 그 전체 길이에 맞춰 ✕ 칸만큼 더 넓힌다
// (실기기 사진: 목록이 선택 파티 창보다 짧았다).
struct ChessmanTableLayout {
    var tableWidth: CGFloat = 421
    var rowHeight: CGFloat = 25

    var isWide: Bool { rowHeight > 25 }
    // 목록 표는 선택 파티 행 전체(표+간격 2+✕ 24)와 같은 길이.
    var listLayout: ChessmanTableLayout {
        var copy = self
        copy.tableWidth += 26
        return copy
    }
    var fontSize: CGFloat { 13 * rowHeight / 25 }
    var headerHeight: CGFloat { rowHeight * 0.8 }
    var columnWidths: [CGFloat] {
        // 소환 열을 줄여 어빌리티·이동 열을 넓힌다
        // (206회차 22번, 207회차 19번).
        let base: [CGFloat] = [133, 49, 97, 28, 24, 24, 24, 28]
        let scale = (tableWidth - 14) / 407
        return base.map { $0 * scale }
    }

    static func forStageWidth(
        _ stageWidth: CGFloat) -> ChessmanTableLayout {
        // 아이패드 mini 폭에서도 패널 안쪽을 채운다
        // (179회차 18번). 800에서는 기존 421과 같다.
        let panelWidth = max(463, stageWidth - 337)
        return ChessmanTableLayout(
            tableWidth: max(421, panelWidth - 16 - 26),
            rowHeight: stageWidth > 950 ? 30 : 25)
    }
}

// CHESSMAN INFO 표 한 줄: 이름/소환/어빌리티/이동/공격/방어/지력/아이콘.
struct ChessmanTableRow: View {
    @EnvironmentObject private var store: ArchiveStore
    let chessman: Chessman
    let abilityName: String
    var selected: Bool = false
    var leader: Bool = false
    var dimmed: Bool = false
    var layout: ChessmanTableLayout = ChessmanTableLayout()

    var body: some View {
        HStack(spacing: 2) {
            cell(width: layout.columnWidths[0], alignment: .leading) {
                HStack(spacing: 4) {
                    // 체스맨 초상(CHM2X 2x 우선)을 목록에서
                    // 바로 보여준다(47회차). 초상이 없는
                    // 체스맨은 빈 자리로 둔다.
                    Group {
                        if let portrait = store.chessmanPortrait(
                            chessman) {
                            Image(uiImage: portrait)
                                .resizable()
                                .interpolation(
                                    portrait.scale > 1
                                        ? .high : .none)
                                .scaledToFill()
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: 20 * layout.rowHeight / 25,
                           height: layout.rowHeight)
                    .clipped()
                    // 이름 앞 동그라미는 사용자 지시로
                    // 없앴다. 선택 표시는 행 분홍 테두리로 한다.
                    // 이름 최소 배율을 올린다(204회차 20번).
                    Text(leader ? "★ \(chessman.name)" : chessman.name)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.leading, 8)
            }
            cell(width: layout.columnWidths[1]) { Text("\(chessman.summonPoint)") }
            cell(width: layout.columnWidths[2]) {
                // 성공 눈과 게이지 최대치를 함께 보여준다
                // (200회차 17·18번).
                VStack(spacing: 0) {
                    // 어빌리티 이름·상세를 키운다
                    // (202회차 22번, 206회차 22번).
                    Text(abilityName).lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(abilityDetailText)
                        .font(.system(
                            size: 10.5 * layout.rowHeight / 25,
                            weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            cell(width: layout.columnWidths[3]) {
                // 삼각(4면체)/네모(6면체)를 구분한다
                // (200회차 16번).
                Text("\(chessman.moveDice)\(chessman.moveDiceSides == 6 ? "□" : "△")")
                    .font(.system(size: layout.fontSize,
                                  weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            cell(width: layout.columnWidths[4]) { Text("\(chessman.attackDice)") }
            cell(width: layout.columnWidths[5]) { Text("\(chessman.defenseDice)") }
            cell(width: layout.columnWidths[6]) { Text("\(chessman.intellect)") }
            cell(width: layout.columnWidths[7]) {
                // 마지막 열은 원본 속성 아이콘이다.
                AttributeIconImage(
                    row: chessman.attribute.rawValue,
                    fallbackUpscale2x: true,
                    scale: layout.rowHeight / 25)
            }
        }
        .font(.system(size: layout.fontSize, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: layout.tableWidth, height: layout.rowHeight)
        .opacity(dimmed ? 0.75 : 1)
        // 바깥쪽 밝은 테두리로 대비를 높인다(193회차 22번).
        .overlay(RoundedRectangle(cornerRadius: 5)
            .stroke(selected
                    ? Color(red: 1, green: 0.62, blue: 0.85)
                    : Color.clear,
                    lineWidth: 3.5))
        .overlay(RoundedRectangle(cornerRadius: 5)
            .stroke(selected ? DiceTheme.pink : Color.clear,
                    lineWidth: 2))
    }

    private var abilityDetailText: String {
        let mask = (chessman.successMask ?? 0) & 0x3F
        let eyes = (1...6).filter { mask & (1 << ($0 - 1)) != 0 }
        let eyeText = eyes.isEmpty
            ? "-" : eyes.map(String.init).joined(separator: "·")
        let cap = chessman.ability?.gaugeCap ?? 50
        return "눈 \(eyeText) · 게이지 \(cap)"
    }

    private var attributeIcon: String {
        switch chessman.attribute {
        case .sword: return "sword"
        case .wand: return "wand.and.stars"
        case .cup: return "cup.and.saucer"
        case .disk: return "circle.dotted"
        case .none: return "minus"
        }
    }

    @ViewBuilder
    private func cell<CellContent: View>(
        width: CGFloat,
        alignment: Alignment = .center,
        @ViewBuilder content: () -> CellContent
    ) -> some View {
        content()
            .frame(width: width, height: layout.rowHeight,
                   alignment: alignment)
            .background(RoundedRectangle(cornerRadius: 5)
                .fill(DiceTheme.panelDark.opacity(0.78)))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .stroke(DiceTheme.panelLight.opacity(0.35),
                        lineWidth: 1))
            .clipped()
    }
}

struct ChessmanTableHeader: View {
    @EnvironmentObject private var headerStore: ArchiveStore
    var layout: ChessmanTableLayout = ChessmanTableLayout()
    // 파티 선택에서만 열 제목을 눌러 정렬한다(189회차 22번).
    var activeSort: PartySelectionView.SortOrder? = nil
    var sortDescending: Bool = true
    var onSort: ((PartySelectionView.SortOrder) -> Void)? = nil

    var body: some View {
        HStack(spacing: 2) {
            header("이름", width: layout.columnWidths[0],
                   alignment: .leading, sort: .name)
            header("소환", width: layout.columnWidths[1],
                   sort: .summonPoint)
            header("어빌리티", width: layout.columnWidths[2],
                   sort: .ability)
            // 이동·공격·방어·지력 아이콘은 원본
            // stats.bmp(164x125) 첫 행 칸을 잘라 쓴다.
            // 칸은 x28부터 27px 간격, y4~32다.
            headerIcon(cropX: 28, fallback: "figure.walk",
                       label: "이동",
                       width: layout.columnWidths[3], sort: .move)
            headerIcon(cropX: 56, fallback: "sword",
                       label: "공격",
                       width: layout.columnWidths[4], sort: .attack)
            headerIcon(cropX: 83, fallback: "shield",
                       label: "방어",
                       width: layout.columnWidths[5], sort: .defense)
            headerIcon(cropX: 110, cropWidth: 26,
                       fallback: "brain.head.profile",
                       label: "지력",
                       width: layout.columnWidths[6],
                       sort: .intellect)
            header("속성", width: layout.columnWidths[7],
                   sort: .attribute)
        }
        .frame(width: layout.tableWidth,
               height: layout.headerHeight)
    }

    @ViewBuilder
    private func header(_ text: String, width: CGFloat,
                        alignment: Alignment = .center,
                        sort: PartySelectionView.SortOrder)
        -> some View {
        // 이름 머리는 초상이 아닌 이름 글자 위에 맞춘다
        // (196회차 22번).
        let leading: CGFloat = alignment == .leading
            ? 8 + 24 * layout.rowHeight / 25 : 0
        // 머리글을 덜 줄이고 터치 영역만 넓힌다
        // (202회차 19번, 207회차 20번).
        // 표 머리글을 더 키우고 덜 줄인다(225회차 18번).
        let label = Text(text)
            .font(.system(size: 13.5 * layout.rowHeight / 25,
                          weight: .bold))
            .foregroundStyle(activeSort == sort
                ? Color(red: 1, green: 0.62, blue: 0.85)
                : DiceTheme.accent)
            .lineLimit(1)
            .minimumScaleFactor(0.9)
            .frame(width: width - leading, height: layout.headerHeight,
                   alignment: alignment)
            .padding(.leading, leading)
            .contentShape(Rectangle().inset(by: -4))
        if let onSort {
            Button { onSort(sort) } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel("\(text) 기준 정렬")
                .accessibilityValue(activeSort == sort
                    ? (sortDescending ? "정렬 중, 내림차순"
                       : "정렬 중, 오름차순") : "")
        } else {
            label
        }
    }

    @ViewBuilder
    private func headerIcon(cropX: CGFloat,
                            cropWidth: CGFloat = 27,
                            fallback: String,
                            label: String,
                            width: CGFloat,
                            sort: PartySelectionView.SortOrder)
        -> some View {
        // 아이콘 머리도 터치 영역만 넓힌다
        // (202회차 19번).
        // 표 머리 아이콘을 키운다(225회차 19번).
        // 원본 stats.bmp 아이콘을 쓰고, 정렬 중이면
        // 분홍 바탕으로 표시한다. 자원이 없으면
        // 기존 SF 심볼로 폴백한다.
        // 지력 칸은 너비 26이라 게이지 x136에
        // 닿지 않는다(250회차 2번).
        let crop = CGRect(x: cropX, y: 4,
                          width: cropWidth, height: 28)
        let image = Group {
            if headerStore.uiImage(
                entry: "IMG/stats.bmp", crop: crop,
                chromaKey: .statsIcon) != nil {
                DiceResourceImage(
                    entry: "IMG/stats.bmp",
                    chroma: .statsIcon, crop: crop,
                    upscale2x: true)
                    .scaledToFit()
            } else {
                Image(systemName: fallback)
                    .font(.system(size: 14.5 * layout.rowHeight / 25,
                                  weight: .bold))
                    .foregroundStyle(activeSort == sort
                        ? Color(red: 1, green: 0.62,
                                blue: 0.85)
                        : .white.opacity(0.85))
            }
        }
        .frame(width: width, height: layout.headerHeight)
        .background(RoundedRectangle(cornerRadius: 5)
            .fill(activeSort == sort
                  ? DiceTheme.pink.opacity(0.4)
                  : Color.clear))
        .contentShape(Rectangle().inset(by: -4))
        if let onSort {
            Button { onSort(sort) } label: { image }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label) 기준 정렬")
                .accessibilityValue(activeSort == sort
                    ? (sortDescending ? "정렬 중, 내림차순"
                       : "정렬 중, 오름차순") : "")
        } else {
            image.accessibilityLabel(label)
        }
    }
}

// 선택 파티 행 4칸. 빈 칸도 사진처럼 표로 남긴다.
struct SelectedPartyRows: View {
    @EnvironmentObject private var store: ArchiveStore
    let roster: [Chessman]
    var onRemove: ((Chessman) -> Void)? = nil
    var onLeader: ((Chessman) -> Void)? = nil
    var layout: ChessmanTableLayout = ChessmanTableLayout()

    var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<PartyRules.maxRoster, id: \.self) { index in
                if index < roster.count {
                    let chessman = roster[index]
                    HStack(spacing: 2) {
                        Button {
                            onLeader?(chessman)
                        } label: {
                            ChessmanTableRow(
                                chessman: chessman,
                                abilityName: store.abilityNames()[
                                    chessman.abilityID] ?? "없음",
                                selected: true,
                                leader: index == 0,
                                layout: layout)
                        }
                        .buttonStyle(.plain)
                        .disabled(onLeader == nil)
                        .opacity(onLeader == nil ? 0.45 : 1)
                        .accessibilityLabel(
                            "\(chessman.name)\(index == 0 ? ", 리더" : "")\(index == roster.count - 1 ? ", 어빌리티 타일 판정자" : ""), 눌러서 리더로 지정")
                        Button {
                            onRemove?(chessman)
                        } label: {
                            Text("✕")
                                .font(.system(size: layout.fontSize,
                                              weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 24,
                                       height: layout.rowHeight)
                                // 터치 영역만 넓힌다
                                // (198회차 17번).
                                .contentShape(
                                    Rectangle().inset(by: -4))
                                .background(RoundedRectangle(
                                    cornerRadius: 5)
                                    .fill(DiceTheme.panelDark
                                        .opacity(0.78)))
                        }
                        .buttonStyle(.plain)
                        .disabled(onRemove == nil)
                        .opacity(onRemove == nil ? 0.35 : 1)
                        .accessibilityLabel(
                            "\(chessman.name) 파티에서 빼기")
                    }
                } else {
                    HStack(spacing: 2) {
                        ForEach(Array(layout.columnWidths
                                        .enumerated()),
                                id: \.offset) { _, width in
                            RoundedRectangle(cornerRadius: 5)
                                .fill(DiceTheme.panelDark.opacity(0.55))
                                .frame(width: width,
                                       height: layout.rowHeight)
                        }
                        Text("✕")
                            .font(.system(size: layout.fontSize,
                                          weight: .bold))
                            .foregroundStyle(.white.opacity(0.35))
                            .accessibilityHidden(true)
                            .frame(width: 24,
                                   height: layout.rowHeight)
                            .background(RoundedRectangle(cornerRadius: 5)
                                .fill(DiceTheme.panelDark.opacity(0.55)))
                    }
                }
            }
        }
    }
}

struct PartySelectionView: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    let initialRoster: [Chessman]
    var mapName: String = ""
    let initialBudget: Int
    let initialPlayerCount: Int
    let initialHumanCount: Int
    let initialSlot: Int
    var roomMode: Bool = false
    // 사람 파티 목록, 소환 제한, 전체 인원, 사람 수, 슬롯.
    let onStart: ([[Chessman]], Int, Int, Int, Int) -> Void

    @State private var budget: Int
    @State private var playerCount: Int
    @State private var humanCount: Int
    @State private var slot: Int
    // 한 기기 다인전: 사람마다 차례로 파티를 고른다.
    @State private var humanRosters: [[Chessman]] = []
    @State private var humanAvatars: [Int] = []
    @State private var selectingHuman = 0
    @State private var selected: [Chessman] = []
    @State private var searchText = ""
    @State private var sort: SortOrder = .summonPoint
    @State private var sortReversed = false
    // 이전 사람으로 돌아갔다 와도 고르던 파티가 남는다
    // (176회차 20번).
    @State private var draftRosters: [Int: [Chessman]] = [:]
    // OUT 취소 시 되돌릴 아바타 스냅샷(180회차 19번).
    @State private var avatarSnapshot: (Int, [Int], String)?
    @State private var partyStarted = false
    // 고를 수 있는 체스맨만 보기(199회차 19번),
    // 못 고르는 이유(191회차 17번), 인원 자동 조정 안내
    // (190회차 20번), OUT 확인(199회차 21번),
    // 검색 키보드 닫기(199회차 18번).
    @State private var onlySelectable = false
    // 245-1: 프리셋 복원이 끝난 뒤에만 변경을 다시
    // 저장한다(복원 도중 빈 파티로 덮지 않게).
    @State private var presetRestoreDone = false
    @State private var pickBlockReason = ""
    @State private var roomInfoNotice = ""
    @State private var showingExitConfirm = false
    @FocusState private var searchFocused: Bool
    // 화면 비율에 따라 넓어지는 설계 폭(800 이상).
    @State private var stageWidthValue: CGFloat =
        StageMetrics.designWidth
    private var stageWidth: CGFloat {
        max(StageMetrics.designWidth, stageWidthValue)
    }
    @AppStorage("avatarIndex") private var avatarIndex = 0
    @AppStorage("humanAvatarIndices")
    private var humanAvatarIndicesRaw = ""
    @AppStorage(Upscale2xSetting.key)
    private var upscale2xEnabled = true

    enum SortOrder: String, CaseIterable {
        case summonPoint = "소환"
        case attack = "공격"
        case defense = "방어"
        case intellect = "지력"
        case move = "이동"
        case ability = "어빌리티"
        case attribute = "속성"
        case name = "이름"
    }

    init(initialRoster: [Chessman], mapName: String = "",
         initialBudget: Int,
         initialPlayerCount: Int, initialHumanCount: Int = 1,
         initialSlot: Int,
         roomMode: Bool = false,
         onStart: @escaping ([[Chessman]], Int, Int, Int, Int) -> Void) {
        self.initialRoster = initialRoster
        self.mapName = mapName
        self.initialBudget = initialBudget
        self.initialPlayerCount = initialPlayerCount
        self.initialHumanCount = initialHumanCount
        self.initialSlot = initialSlot
        self.roomMode = roomMode
        self.onStart = onStart
        // 245-1: 오프라인이면 마지막 셋업 프리셋이
        // 초기값보다 먼저다. 방 모드는 호스트 설정을
        // 그대로 쓴다. 파티 복원은 카탈로그가 필요해
        // onAppear에서 한다.
        let preset = roomMode ? nil : OfflineSetupPreset.load()
        _budget = State(initialValue:
            preset?.budget ?? initialBudget)
        let humans = roomMode
            ? 1 : min(8, max(1,
                preset?.humanCount ?? initialHumanCount))
        _humanCount = State(initialValue: humans)
        _playerCount = State(initialValue:
            min(8, max(2, humans,
                preset?.playerCount ?? initialPlayerCount)))
        _slot = State(initialValue: min(SaveStore.slotCount,
            max(1, preset?.slot ?? initialSlot)))
        _selected = State(initialValue: initialRoster)
        // 245-2: 정렬·역방향·고를 수 있는 것만 보기는
        // 지난 선택을 이어받는다. 검색어는 지속하지 않는다.
        let defaults = UserDefaults.standard
        _sort = State(initialValue: SortOrder(
            rawValue: defaults.string(
                forKey: "chessmanSortOrder") ?? "")
            ?? .summonPoint)
        _sortReversed = State(initialValue:
            defaults.bool(forKey: "chessmanSortReversed"))
        _onlySelectable = State(initialValue:
            defaults.bool(forKey: "chessmanOnlySelectable"))
        let rawAvatars = (UserDefaults.standard.string(
            forKey: "humanAvatarIndices") ?? "")
            .split(separator: ",").compactMap { Int($0) }
        // 범위 밖·중복 저장값을 검증해 빈 번호로 바꾼다
        // (189회차 17번).
        let avatarCount = max(1, ArchiveStore.avatarEntries.count)
        var usedAvatars = Set<Int>()
        var savedAvatars: [Int] = []
        for raw in rawAvatars.prefix(8) {
            var value = raw
            if !(0..<avatarCount).contains(value)
                || usedAvatars.contains(value) {
                value = (0..<avatarCount).first {
                    !usedAvatars.contains($0)
                } ?? 0
            }
            usedAvatars.insert(value)
            savedAvatars.append(value)
        }
        _humanAvatars = State(initialValue: savedAvatars)
    }

    // 사람마다 기본 아바타를 다르게 준다(177회차 19번).
    // 앞사람이 쓴 번호는 건너뛴다.
    private func defaultAvatarIndex(for human: Int) -> Int {
        let count = max(1, ArchiveStore.avatarEntries.count)
        var used = Set(humanAvatars.prefix(human))
        if human > 0 {
            used.insert(avatarIndex)
        }
        var candidate = (avatarIndex + human) % count
        while used.contains(candidate),
              used.count < count {
            candidate = (candidate + 1) % count
        }
        return candidate
    }

    private var currentAvatarIndex: Int {
        if humanAvatars.indices.contains(selectingHuman) {
            return humanAvatars[selectingHuman]
        }
        return defaultAvatarIndex(for: selectingHuman)
    }

    // 뒷사람 기본 아바타까지 예약해 앞사람이 가져가지
    // 못하게 한다(199회차 20번).
    private var avatarOwners: [Int: Int] {
        var owners: [Int: Int] = [:]
        let count = max(1, ArchiveStore.avatarEntries.count)
        for human in 0..<humanCount where human != selectingHuman {
            if humanAvatars.indices.contains(human) {
                owners[humanAvatars[human]] = human
            } else {
                var candidate = (avatarIndex + human) % count
                var guardCount = 0
                while (owners[candidate] != nil
                       || candidate == currentAvatarIndex
                       || humanAvatars.contains(candidate)),
                      guardCount < count {
                    candidate = (candidate + 1) % count
                    guardCount += 1
                }
                if owners[candidate] == nil {
                    owners[candidate] = human
                }
            }
        }
        return owners
    }

    private var avatarsUsedByOthers: Set<Int> {
        Set(avatarOwners.keys)
    }

    private func setCurrentAvatar(_ index: Int) {
        // 다른 사람이 고른 아바타는 중복 선택하지 않는다
        // (180회차 22번).
        guard !avatarsUsedByOthers.contains(index) else { return }
        while humanAvatars.count <= selectingHuman {
            humanAvatars.append(
                defaultAvatarIndex(for: humanAvatars.count))
        }
        humanAvatars[selectingHuman] = index
        if selectingHuman == 0 {
            avatarIndex = index
        }
        humanAvatarIndicesRaw = humanAvatars
            .map(String.init).joined(separator: ",")
    }

    private var totalPoint: Int { PartyRules.totalSummonPoint(selected) }

    // 실제 정렬 방향(180회차 20번). 소환·공격·방어·지력·
    // 이동은 기본 내림차순, 어빌리티·속성·이름은 오름차순이다.
    private var sortIsDescending: Bool {
        let baseDescending: Bool
        switch sort {
        case .summonPoint, .attack, .defense, .intellect, .move:
            baseDescending = true
        case .ability, .attribute, .name:
            baseDescending = false
        }
        return sortReversed ? !baseDescending : baseDescending
    }

    private var slotSummary: SaveStore.SlotSummary {
        SaveStore.load(slot: slot)
    }

    private var effectiveBudget: Int {
        roomMode ? initialBudget : budget
    }
    private var isValid: Bool {
        PartyRules.isValid(roster: selected, budget: effectiveBudget)
    }

    private var visibleChessmen: [Chessman] {
        var list = store.chessmen()
        let trimmedSearch = searchText.trimmingCharacters(
            in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty {
            let query = trimmedSearch.lowercased()
            let abilityNames = store.abilityNames()
            // 이름·초성만이 아니라 어빌리티 이름으로도
            // 찾는다(175회차 18번).
            // 내부 공백·혼합 초성·속성명도 받는다
            // (189회차 18번).
            let compactQuery = query.filter { !$0.isWhitespace }
            list = list.filter { chessman in
                Self.matchesSearch(name: chessman.name,
                                   query: compactQuery)
                    || Self.compact(
                        abilityNames[chessman.abilityID] ?? "")
                        .contains(compactQuery)
                    || Self.compact(
                        chessman.ability?.displayName ?? "")
                        .contains(compactQuery)
                    || Self.attributeSearchNames(
                        chessman.attribute)
                        .contains { $0.contains(compactQuery) }
            }
        }
        if onlySelectable {
            list = list.filter {
                selected.contains($0) || canAdd($0)
            }
        }
        switch sort {
        case .summonPoint:
            list.sort { $0.summonPoint > $1.summonPoint }
        case .attack:
            list.sort { ($0.attackDice, $0.summonPoint) > ($1.attackDice, $1.summonPoint) }
        case .defense:
            list.sort { ($0.defenseDice, $0.summonPoint) > ($1.defenseDice, $1.summonPoint) }
        case .intellect:
            list.sort { ($0.intellect, $0.summonPoint) > ($1.intellect, $1.summonPoint) }
        case .move:
            list.sort { ($0.moveDice, $0.summonPoint) > ($1.moveDice, $1.summonPoint) }
        case .ability:
            let names = store.abilityNames()
            list.sort { (names[$0.abilityID] ?? "") < (names[$1.abilityID] ?? "") }
        case .attribute:
            list.sort { ($0.attribute.rawValue, -$0.summonPoint) < ($1.attribute.rawValue, -$1.summonPoint) }
        case .name:
            list.sort { $0.name < $1.name }
        }
        // 역순이어도 동률 순서는 유지한다(186회차 21번).
        // 배열을 통째로 뒤집지 않고 반대 비교로 다시 정렬하며,
        // Swift sort는 안정 정렬이라 동률 상대 순서가 남는다.
        if sortReversed {
            switch sort {
            case .summonPoint:
                list.sort { $0.summonPoint < $1.summonPoint }
            case .attack:
                list.sort { ($0.attackDice, $0.summonPoint) < ($1.attackDice, $1.summonPoint) }
            case .defense:
                list.sort { ($0.defenseDice, $0.summonPoint) < ($1.defenseDice, $1.summonPoint) }
            case .intellect:
                list.sort { ($0.intellect, $0.summonPoint) < ($1.intellect, $1.summonPoint) }
            case .move:
                list.sort { ($0.moveDice, $0.summonPoint) < ($1.moveDice, $1.summonPoint) }
            case .ability:
                let names = store.abilityNames()
                list.sort { (names[$0.abilityID] ?? "") > (names[$1.abilityID] ?? "") }
            case .attribute:
                list.sort { ($0.attribute.rawValue, -$0.summonPoint) > ($1.attribute.rawValue, -$1.summonPoint) }
            case .name:
                list.sort { $0.name > $1.name }
            }
        }
        return list
    }

    var body: some View {
        NavigationStack {
            // 컴퓨터 대전 파티 선택도 원작 방 화면 구도 그대로:
            // 상단 로고 바 / 왼쪽 PLAYER+ROOM INFO / 오른쪽
            // CHESSMAN INFO / START 자리 / 하단 채팅+접속자.
            FourLeafStage(designScaled: true,
                          onDesignWidth: { width in
                if abs(width - stageWidthValue) > 0.5 {
                    stageWidthValue = width
                }
            }) {
                partyStage
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var partyStage: some View {
        ZStack {
            // Gif/D1WaitRoom.gif는 PLAYER/CHESSMAN INFO/
            // ROOM INFO/START/CHAT 표가 이미 찍힌 완성
            // 화면(800x540)이라 배경으로 깔면 넓어진
            // 화면의 패널과 어긋나 뒤 표가 잔상으로
            // 비친다(빌드 #81 실기기). 배경은 단색으로
            // 두고 표는 패널이 직접 그린다.
            DiceTheme.deep
            VStack(spacing: 0) {
                // 와이드에서는 상단·START를 40으로 줄여 가운데
                // 패널에 20을 넘긴다. 목록에서 잘리던 다음 행
                // (살라딘)이 온전히 보이게 하기 위해서다.
                RoomTopBar(status: roomMode
                    ? "방 대전 파티"
                    : (humanCount > 1
                        ? "플레이어 \(selectingHuman + 1) 파티 선택"
                        : "컴퓨터 대전"),
                    height: ChessmanTableLayout
                        .forStageWidth(stageWidth).isWide ? 40 : 50) {
                    // 고르던 파티가 있으면 확인한다
                    // (199회차 21번).
                    if !selected.isEmpty || !humanRosters.isEmpty
                        || !draftRosters.isEmpty {
                        showingExitConfirm = true
                    } else {
                        exitPartySelection()
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 8) {
                        // PLAYER 행을 키울 높이를 ROOM INFO
                        // 에서 가져온다(204회차 21번, 210회차 21번).
                        playerPanel.frame(
                            height: ChessmanTableLayout
                                .forStageWidth(stageWidth).isWide
                                ? 197 : 186)
                        roomInfoPanel.frame(
                            height: ChessmanTableLayout
                                .forStageWidth(stageWidth).isWide
                                ? 215 : 205)
                    }
                    .frame(width: 317)
                    chessmanPanel
                        .frame(width: max(463, stageWidth - 337),
                               height: ChessmanTableLayout
                                   .forStageWidth(stageWidth).isWide
                                   ? 420 : 400)
                }
                .padding(.horizontal, 5)
                .frame(height: ChessmanTableLayout
                    .forStageWidth(stageWidth).isWide ? 420 : 400)
                startRow.frame(
                    height: ChessmanTableLayout
                        .forStageWidth(stageWidth).isWide ? 40 : 50)
                bottomRow.frame(height: 100)
            }
        }
        .frame(width: stageWidth,
               height: StageMetrics.designHeight)
        .clipped()
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear {
            if avatarSnapshot == nil {
                avatarSnapshot = (avatarIndex, humanAvatars,
                                  humanAvatarIndicesRaw)
            }
            restoreOfflinePresetRosters()
        }
        // 245-1: 셋업 변경을 프리셋에 바로 남긴다.
        // 맵 목록으로 나갔다 와도, 재시작해도 유지된다.
        .onChange(of: budget) { _ in persistOfflinePreset() }
        .onChange(of: playerCount) { _ in
            persistOfflinePreset()
        }
        .onChange(of: humanCount) { _ in
            persistOfflinePreset()
        }
        .onChange(of: slot) { _ in persistOfflinePreset() }
        .onChange(of: selected) { _ in
            persistOfflinePreset()
        }
        .onChange(of: humanRosters) { _ in
            persistOfflinePreset()
        }
        .onChange(of: draftRosters) { _ in
            persistOfflinePreset()
        }
        // 245-2: 정렬·역방향·필터 지속.
        .onChange(of: sort) { value in
            UserDefaults.standard.set(
                value.rawValue, forKey: "chessmanSortOrder")
        }
        .onChange(of: sortReversed) { value in
            UserDefaults.standard.set(
                value, forKey: "chessmanSortReversed")
        }
        .onChange(of: onlySelectable) { value in
            UserDefaults.standard.set(
                value, forKey: "chessmanOnlySelectable")
        }
        .confirmationDialog(
            "고르던 파티가 사라져. 나갈까?",
            isPresented: $showingExitConfirm,
            titleVisibility: .visible) {
            Button("나가기", role: .destructive) {
                exitPartySelection()
            }
            Button("계속 고르기", role: .cancel) {}
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("키보드 닫기") { searchFocused = false }
            }
        }
    }

    // 245-1: 프리셋 파티 ID를 지금 카탈로그로 되살린다.
    // pak이 바뀌어 없는 체스맨은 그 멤버만 뺀다.
    private func restoreOfflinePresetRosters() {
        guard !presetRestoreDone else { return }
        presetRestoreDone = true
        guard !roomMode,
              let preset = OfflineSetupPreset.load(),
              !preset.rosterIDs.isEmpty
        else { return }
        let byID = Dictionary(
            store.chessmen().map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        let rosters = preset.rosterIDs.map { ids in
            ids.compactMap { byID[$0] }
        }
        guard rosters.contains(where: { !$0.isEmpty })
        else { return }
        selected = rosters.first ?? []
        // 뒷사람 파티는 draft로 넣어 차례가 오면 열린다.
        draftRosters = Dictionary(
            uniqueKeysWithValues: rosters.enumerated()
                .dropFirst()
                .filter { $0.offset < humanCount }
                .map { ($0.offset, $0.element) })
    }

    // 245-1: 지금 셋업 전체를 프리셋으로 저장한다.
    // 앞사람 확정 파티 + 지금 고르는 파티 + 뒷사람
    // draft를 사람 순서대로 모은다. 아직 안 고른
    // 뒷사람은 프리셋에 있던 파티를 지우지 않는다.
    private func persistOfflinePreset() {
        guard !roomMode, presetRestoreDone else { return }
        let saved = OfflineSetupPreset.load()?.rosterIDs ?? []
        var rosterIDs: [[Int]] = []
        for human in 0..<humanCount {
            if human < humanRosters.count {
                rosterIDs.append(
                    humanRosters[human].map(\.id))
            } else if human == selectingHuman {
                rosterIDs.append(selected.map(\.id))
            } else if let draft = draftRosters[human] {
                rosterIDs.append(draft.map(\.id))
            } else if saved.indices.contains(human) {
                rosterIDs.append(saved[human])
            } else {
                rosterIDs.append([])
            }
        }
        OfflineSetupPreset.save(
            rosterIDs: rosterIDs, budget: budget,
            playerCount: playerCount,
            humanCount: humanCount, slot: slot)
    }

    private func exitPartySelection() {
        if !partyStarted, let avatarSnapshot {
            avatarIndex = avatarSnapshot.0
            humanAvatars = avatarSnapshot.1
            humanAvatarIndicesRaw = avatarSnapshot.2
        }
        dismiss()
    }

    private var playerPanel: some View {
        RoomPanel(title: "PLAYER") {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text("ID").frame(width: 132, alignment: .leading)
                    Text("소환").frame(width: 58)
                    Text("팀").frame(width: 104, alignment: .leading)
                    Spacer()
                }
                .padding(.horizontal, 6)
                // PLAYER 머리글을 키운다(213회차 21번).
                // PLAYER 머리글을 더 키운다(228회차 19번).
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(DiceTheme.accent)
                .frame(height: 15)
                ForEach(0..<8, id: \.self) { slot in
                    playerRow(slot: slot)
                }
            }
        }
    }

    @ViewBuilder
    private func playerRow(slot: Int) -> some View {
        let active = slot < playerCount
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
                            // 아바타 대체 글자를 키운다(222회차 18번).
                            .font(.system(size: 13.5, weight: .heavy))
                    }
                }
                .frame(width: 32, height: 16)
                Text(active
                     ? (slot < humanCount
                        ? (humanCount == 1
                            ? "주인공" : "플레이어\(slot + 1)")
                        : "컴퓨터\(slot - humanCount + 1)")
                     : "")
                    .lineLimit(1)
            }
            .frame(width: 132, alignment: .leading)
            Text(!active
                 ? ""
                 : (slot == selectingHuman
                    ? "\(totalPoint)"
                    : (slot < humanRosters.count
                       ? "\(PartyRules.totalSummonPoint(humanRosters[slot]))"
                       : (draftRosters[slot].map {
                           "\(PartyRules.totalSummonPoint($0))"
                       } ?? "-"))))
                .frame(width: 58)
            HStack {
                Text(active ? "나홀로" : "")
                Spacer()
            }
            .frame(width: 104)
            Spacer(minLength: 0)
        }
        // PLAYER 행 글자를 키운다(222회차 17번).
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .frame(height: 16)
        .background(RoundedRectangle(cornerRadius: 5)
            .fill(slot == selectingHuman && active
                  ? DiceTheme.pink.opacity(0.55)
                  : DiceTheme.panelDark
                      .opacity(active ? 0.78 : 0.45)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(active
            ? "\(slot < humanCount ? "플레이어 \(slot + 1)" : "컴퓨터 \(slot - humanCount + 1)")\(slot == selectingHuman ? ", 지금 파티 고르는 중" : "")"
            : "빈 슬롯 \(slot + 1)")
        .accessibilityAddTraits(
            slot == selectingHuman && active ? .isSelected : [])
    }

    private var roomInfoStatusIsWarning: Bool {
        !roomInfoNotice.isEmpty || selectingHuman > 0
            || slotSummary.snapshot != nil
            || slotSummary.errorMessage != nil
    }

    private var roomInfoStatusText: String {
        // 안내를 짧게 줄여 크게 보여준다(205회차 20번).
        let occupied = slotSummary.snapshot.map {
            "슬롯 \(slot) · \($0.mapName) \($0.engine.turn)턴 · 덮어씀"
        }
        if !roomInfoNotice.isEmpty {
            return roomInfoNotice
                + (occupied == nil ? "" : " · 슬롯 \(slot) 덮어씀")
        }
        if selectingHuman > 0 {
            return "인원·사람·제한·슬롯 \(slot) 고정 — 이전 사람에서 바꿔줘"
                + (occupied == nil ? "" : " · 덮어씀")
        }
        if let occupied { return occupied }
        if slotSummary.errorMessage != nil {
            return "슬롯 \(slot) 저장 파일을 읽을 수 없어"
        }
        return "슬롯 \(slot) 비어 있음"
    }

    private var roomInfoPanel: some View {
        RoomPanel(title: "ROOM INFO") {
            VStack(alignment: .leading, spacing: 1) {
                infoRow(label: "MAP") {
                    pill(roomMode ? "호스트 설정"
                         : (mapName.isEmpty
                            ? "선택한 맵" : mapName), width: 82)
                    pill(roomMode ? "방 대전"
                         : (humanCount > 1 ? "한 기기 대전" : "컴퓨터 대전"),
                         width: 118)
                }
                infoRow(label: "인원") {
                    pill("전체 \(playerCount)명", width: 82)
                    if !roomMode {
                        RoomStepper(value: $playerCount,
                                    range: 2...8,
                                    label: "전체 인원")
                            .accessibilityValue("\(playerCount)명")
                            .disabled(selectingHuman > 0)
                            .onChange(of: playerCount) { count in
                                if humanCount > count {
                                    humanCount = count
                                    roomInfoNotice =
                                        "사람 수도 \(count)명으로 줄였어"
                                }
                            }
                    }
                }
                if !roomMode {
                    infoRow(label: "사람") {
                        pill("사람 \(humanCount) · CPU \(playerCount - humanCount)",
                             width: 118)
                        RoomStepper(value: $humanCount,
                                    range: 1...8,
                                    label: "사람 수")
                            .accessibilityValue("\(humanCount)명")
                            .disabled(selectingHuman > 0)
                            .onChange(of: humanCount) { count in
                                if playerCount < count {
                                    playerCount = count
                                    roomInfoNotice =
                                        "전체 인원도 \(count)명으로 늘렸어"
                                }
                                if playerCount < 2 {
                                    playerCount = 2
                                }
                            }
                    }
                }
                infoRow(label: "스타일") {
                    pill("NORM.", width: 82)
                    if !roomMode {
                        RoomSegmented(
                            selection: $budget,
                            options: PartyRules.budgets.map {
                                (value: $0, label: "\($0)")
                            },
                            width: 118, label: "소환 제한")
                        .frame(width: 118)
                        // 소환 제한은 방 설정이라 선택 도중
                        // 바꾸지 못한다(41회차).
                        .disabled(selectingHuman > 0)
                    } else {
                        pill("소환 \(budget)", width: 118)
                    }
                }
                infoRow(label: "공개여부") {
                    pill(roomMode ? "공개" : "로컬", width: 82)
                    if !roomMode {
                        HStack(spacing: 4) {
                            // 슬롯 라벨을 키운다(212회차 18번).
                            // 슬롯 라벨을 더 키운다(230회차 20번).
                            Text("슬롯")
                                .font(.system(size: 14.5, weight: .bold))
                                .frame(width: 34, alignment: .leading)
                            RoomSegmented(
                                selection: $slot,
                                options: (1...SaveStore.slotCount)
                                    .map {
                                        (value: $0,
                                         label: "\($0)")
                                    },
                                width: 88, label: "저장 슬롯")
                            .frame(width: 88)
                            .disabled(selectingHuman > 0)
                            .onChange(of: slot) { _ in
                                roomInfoNotice = ""
                            }
                        }
                    }
                }
                if !roomMode {
                    // 슬롯 점유·고정 안내·자동 조정 안내를
                    // 한 줄로 보여준다(176회차 21번,
                    // 189회차 21번, 190회차 20번,
                    // 194회차 21번, 198회차 19번).
                    // 대비가 낮은 주황·secondary를 밝게
                    // 바꾼다(191회차 18번, 192회차 17번).
                    Text(roomInfoStatusText)
                        // 슬롯 상태 안내를 키우고 덜 줄인다
                        // (214회차 21번, 224회차 17번).
                        // 슬롯 상태 안내를 더 키운다(228회차 20번).
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(roomInfoStatusIsWarning
                            ? Color(red: 1, green: 0.72, blue: 0.35)
                            : .white.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.92)
                        .frame(height: 16, alignment: .leading)
                }
                HStack(spacing: 8) {
                    Spacer()
                    Button("다시만들기") {
                        // 검색어는 남기고 파티와 정렬만
                        // 되돌린다(189회차 20번, 198회차 18번).
                        selected = []
                        sort = .summonPoint
                        sortReversed = false
                        pickBlockReason = ""
                    }
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(DiceTheme.accent)
                    .buttonStyle(.plain)
                    Spacer()
                }
                .frame(height: 18)
            }
        }
    }

    @ViewBuilder
    private func infoRow<RowContent: View>(
        label: String,
        @ViewBuilder content: () -> RowContent
    ) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Circle().fill(DiceTheme.pink)
                    .frame(width: 7, height: 7)
                Text(label)
                    // ROOM INFO 행 라벨을 키운다(222회차 19번).
                    .font(.system(size: 14.5, weight: .heavy))
                    .foregroundStyle(DiceTheme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(width: 72, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
        // 내용 전체가 패널 안에 들어가게 행을 줄인다
        // (180회차 17번).
        .frame(height: 24)
    }

    private func pill(_ text: String, width: CGFloat) -> some View {
        // 알약 글자를 덜 줄인다(206회차 21번).
        Text(text)
            // ROOM INFO 알약 글자를 키우고 덜 줄인다(222회차 20번).
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(width: width, height: 24)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(DiceTheme.panelDark.opacity(0.85)))
    }

    private var chessmanPanel: some View {
        // 스마트폰 와이드에서는 표를 패널 안쪽 폭까지 넓히고
        // 행을 키워 양옆 여백을 없앤다. 목록 스크롤 높이는
        // 행 경계에 정확히 맞춰(와이드 6행 190, 태블릿 7행
        // 187) 다음 행이 반쯤 잘려 보이지 않게 한다. 늘어난
        // 높이는 상단·START를 줄여 가운데 패널에 넘긴 몫과
        // 간격·사용량 행을 줄인 몫으로 충당한다.
        let layout = ChessmanTableLayout.forStageWidth(stageWidth)
        return RoomPanel(title: "CHESSMAN INFO") {
            // 간격·사용량 행을 줄여 패널 여유를 만든다
            // (197회차 18번).
            VStack(alignment: .leading, spacing: 1) {
                ChessmanTableHeader(
                    layout: layout.listLayout,
                    activeSort: sort,
                    sortDescending: sortIsDescending,
                    onSort: { newSort in
                        // 같은 열은 방향 전환, 다른 열은
                        // 기본 방향으로 시작한다
                        // (189회차 22번, 194회차 17번).
                        if sort == newSort {
                            sortReversed.toggle()
                        } else {
                            sort = newSort
                            sortReversed = false
                        }
                    })
                ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        Color.clear.frame(height: 1)
                            .id("chessmanListTop")
                        if visibleChessmen.isEmpty {
                            Text(onlySelectable
                                 ? "지금 고를 수 있는 체스맨이 없어"
                                 : (searchText.isEmpty
                                    ? "고를 수 있는 체스맨이 없어"
                                    : "검색 결과가 없어. 이름·초성·어빌리티·속성 이름을 확인해줘"))
                                // 빈 목록 안내를 키운다(216회차 16번).
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(3)
                                .minimumScaleFactor(0.85)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        }
                        ForEach(visibleChessmen) { chessman in
                            Button {
                                // 못 고르는 행도 눌러 이유를
                                // 본다(191회차 17번).
                                if selected.contains(chessman)
                                    || canAdd(chessman) {
                                    pickBlockReason = ""
                                    toggle(chessman)
                                } else {
                                    pickBlockReason =
                                        pickBlockText(chessman)
                                }
                            } label: {
                                ChessmanTableRow(
                                    chessman: chessman,
                                    abilityName: abilityName(chessman),
                                    selected: selected.contains(chessman),
                                    leader: selected.first == chessman,
                                    dimmed: !selected.contains(chessman)
                                        && !canAdd(chessman),
                                    layout: layout.listLayout)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(
                                selected.contains(chessman)
                                    ? "눌러서 파티에서 빼기"
                                    : (canAdd(chessman)
                                       ? "눌러서 파티에 넣기"
                                       : pickBlockText(chessman)))
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .frame(height: layout.isWide ? 190 : 187)
                // 검색·정렬이 바뀌면 맨 위로 돌아간다
                // (189회차 19번).
                .onChange(of: searchText) { _ in
                    proxy.scrollTo("chessmanListTop",
                                   anchor: .top)
                }
                .onChange(of: sort) { _ in
                    proxy.scrollTo("chessmanListTop",
                                   anchor: .top)
                }
                .onChange(of: sortReversed) { _ in
                    proxy.scrollTo("chessmanListTop",
                                   anchor: .top)
                }
                .onChange(of: onlySelectable) { _ in
                    proxy.scrollTo("chessmanListTop",
                                   anchor: .top)
                }
                }
                HStack(spacing: 10) {
                    // 분홍·빨강 대비를 높인다(192회차 16번).
                    Text("사용량")
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundStyle(
                            Color(red: 1, green: 0.62, blue: 0.85))
                    Text("\(totalPoint)/\(effectiveBudget)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(
                            totalPoint > effectiveBudget
                                ? Color(red: 1, green: 0.65,
                                        blue: 0.65)
                                : Color.white)
                        .frame(width: 110, height: 24)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(DiceTheme.panelDark.opacity(0.9)))
                    if totalPoint > effectiveBudget {
                        // 초과·불가 이유를 키우고 우선
                        // 폭을 준다(205회차 21번, 208회차 17번).
                        Text("소환 제한 초과 · \(totalPoint - effectiveBudget) 줄여줘")
                            // 초과 이유를 키우고 덜 줄인다(215회차 22번).
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(
                                Color(red: 1, green: 0.65,
                                      blue: 0.65))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                    } else if !pickBlockReason.isEmpty {
                        Text(pickBlockReason)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(
                                Color(red: 1, green: 0.72,
                                      blue: 0.35))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                    }
                    Spacer(minLength: 0)
                    // 고를 수 있는 체스맨만 보기
                    // (199회차 19번).
                    Button {
                        onlySelectable.toggle()
                    } label: {
                        // 가능만은 켜짐을 글자로도 보이고
                        // 터치 영역을 넓힌다(202회차 18번,
                        // 212회차 22번).
                        Text(onlySelectable ? "✓ 가능만" : "가능만")
                            // 가능만 글자를 키운다(223회차 20번).
                            .font(.system(size: 14.5, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .foregroundStyle(onlySelectable
                                ? .black : .white)
                            .frame(width: 64, height: 24)
                            .background(RoundedRectangle(
                                cornerRadius: 8)
                                .fill(onlySelectable
                                    ? DiceTheme.accent
                                    : DiceTheme.panelDark
                                        .opacity(0.9)))
                            .contentShape(
                                Rectangle().inset(by: -6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("고를 수 있는 체스맨만 보기")
                    .accessibilityValue(onlySelectable ? "켜짐" : "꺼짐")
                    .accessibilityAddTraits(
                        onlySelectable ? .isSelected : [])
                }
                .frame(height: 26)
                SelectedPartyRows(
                    roster: selected,
                    onRemove: { toggle($0) },
                    onLeader: { makeLeader($0) },
                    layout: layout)
            }
        }
    }

    private var startRow: some View {
        HStack(spacing: 14) {
            Spacer()
            if selectingHuman > 0 {
                // 앞사람 파티로 돌아가 고칠 수 있다(41회차).
                // 검색어·정렬은 유지한다(195회차 17번).
                Button("이전 사람") {
                    draftRosters[selectingHuman] = selected
                    setCurrentAvatar(currentAvatarIndex)
                    selectingHuman -= 1
                    selected = humanRosters.removeLast()
                    pickBlockReason = ""
                    roomInfoNotice = ""
                }
                .font(.system(size: 20, weight: .heavy))
                .foregroundStyle(DiceTheme.accent)
                .frame(height: 40)
                .padding(.horizontal, 10)
                .contentShape(Rectangle().inset(by: -6))
                .buttonStyle(.plain)
            }
            // START가 막힌 이유를 적는다(190회차 21번).
            Text(isValid ? ""
                 : (selected.isEmpty
                    ? "체스맨을 골라줘"
                    : "소환 제한 초과"))
                // START 막힌 이유를 키우고 덜 줄인다(223회차 21번).
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(
                    Color(red: 1, green: 0.72, blue: 0.35))
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .frame(width: 150, alignment: .trailing)
            Button {
                guard isValid else { return }
                if selectingHuman + 1 < humanCount {
                    // 다음 사람이 자기 파티를 고른다.
                    // 플레이어끼리는 같은 체스맨을 중복
                    // 선택할 수 있다.
                    humanRosters.append(selected)
                    // 아바타를 확정해 뒷사람 기본값이
                    // 밀리지 않게 한다(199회차 20번).
                    setCurrentAvatar(currentAvatarIndex)
                    selectingHuman += 1
                    selected = draftRosters[selectingHuman] ?? []
                    pickBlockReason = ""
                    roomInfoNotice = ""
                } else {
                    // 전원 파티가 현재 예산을 만족할 때만
                    // 시작하고 화면을 닫는다(41회차).
                    let rosters = humanRosters + [selected]
                    guard rosters.allSatisfy({
                        PartyRules.isValid(
                            roster: $0, budget: effectiveBudget)
                    }) else { return }
                    if roomMode {
                        // 한 기기 다인전 아바타 목록을 방
                        // 확정으로 잘라내지 않는다(58회차).
                        if humanAvatars.indices.contains(0) {
                            avatarIndex = humanAvatars[0]
                        }
                    } else {
                        while humanAvatars.count < humanCount {
                            humanAvatars.append(
                                defaultAvatarIndex(
                                    for: humanAvatars.count))
                        }
                        humanAvatarIndicesRaw = Array(
                            humanAvatars.prefix(humanCount))
                            .map(String.init)
                            .joined(separator: ",")
                    }
                    partyStarted = true
                    // 245-1: 시작한 셋업을 마지막 프리셋으로.
                    if !roomMode {
                        OfflineSetupPreset.save(
                            rosterIDs: rosters.map {
                                $0.map(\.id)
                            },
                            budget: effectiveBudget,
                            playerCount: playerCount,
                            humanCount: humanCount,
                            slot: slot)
                    }
                    onStart(rosters,
                            effectiveBudget, playerCount,
                            humanCount, slot)
                    dismiss()
                }
            } label: {
                Text(selectingHuman + 1 < humanCount
                     ? "플레이어 \(selectingHuman + 2) 선택"
                     : "START")
                    .font(.system(size: ChessmanTableLayout.forStageWidth(stageWidth).isWide ? 28 : 34, weight: .heavy,
                                  design: .rounded).italic())
                    .foregroundStyle(DiceTheme.pink)
                    .shadow(color: .white, radius: 1)
                    .shadow(color: .black, radius: 2)
            }
            .buttonStyle(.plain)
            .disabled(!isValid)
            .opacity(isValid ? 1 : 0.4)
            Spacer()
        }
        .frame(width: stageWidth,
               height: ChessmanTableLayout
                   .forStageWidth(stageWidth).isWide ? 40 : 50)
    }

    // 하단 검색 박스와 내 아바타 박스는 같은 길이로
    // 반반 나눈다(2026-12-23 사용자 지시). 양쪽 여백
    // 4씩과 사이 간격 8을 뺀 나머지를 정확히 절반씩
    // 써서 아이폰 와이드·아이패드 4:3 모두 맞는다.
    private var bottomBoxWidth: CGFloat {
        (stageWidth - 16) / 2
    }

    private var bottomRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(selected.isEmpty
                     ? "플레이어 \(selectingHuman + 1) 체스맨을 골라줘. 첫 번째가 리더, 마지막이 어빌리티 타일 판정자야. 목록 행은 넣기·빼기, 선택 행은 리더 지정이야."
                     : "플레이어 \(selectingHuman + 1) 선택 \(selected.count)/\(PartyRules.maxRoster)명 · 리더 \(selected.first?.name ?? "") · 판정자 \(selected.last?.name ?? "") · \(selected.map(\.name).joined(separator: ", "))")
                    // 하단 안내는 세 줄까지 보여준다
                    // (202회차 17번).
                    // 하단 안내를 키우고 덜 줄인다(216회차 17번).
                    .font(.system(size: 14))
                    .foregroundStyle(.black)
                    .lineLimit(3)
                    .minimumScaleFactor(0.9)
                if !selected.isEmpty {
                    // 고른 체스맨 초상(CHM2X 2x 우선)을
                    // 원본 비율로 보여준다(47회차).
                    HStack(spacing: 6) {
                        ForEach(Array(selected.enumerated()),
                                id: \.element.id) { index, chessman in
                            Group {
                                if let portrait = store
                                    .chessmanPortrait(chessman) {
                                    Image(uiImage: portrait)
                                        .resizable()
                                        .interpolation(
                                            portrait.scale > 1
                                                ? .high : .none)
                                        .scaledToFit()
                                } else {
                                    Color.clear
                                }
                            }
                            .frame(width: 22, height: 26)
                            .clipped()
                            .overlay(alignment: .topLeading) {
                                if index == 0 {
                                    // 리더 별을 키운다
                                    // (212회차 19번).
                                    Text("★")
                                        .font(.system(size: 12,
                                                      weight: .bold))
                                        .foregroundStyle(.white)
                                        .shadow(color: .black,
                                                radius: 1)
                                }
                            }
                            .overlay(alignment: .bottomTrailing) {
                                if index == selected.count - 1 {
                                    // 판정 배지를 키운다
                                    // (210회차 22번).
                                    Text("판정")
                                        // 판정 배지를 더 키운다(214회차 22번).
                                        // 판정 배지를 또 키운다(226회차 16번).
                                        .font(.system(size: 11.5,
                                                      weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 3)
                                        .padding(.vertical, 1)
                                        .background(
                                            DiceTheme.pink,
                                            in: RoundedRectangle(
                                                cornerRadius: 2))
                                }
                            }
                            .accessibilityLabel(
                                "\(chessman.name)\(index == 0 ? ", 리더" : "")\(index == selected.count - 1 ? ", 어빌리티 타일 판정자" : "")")
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 26)
                }
                HStack(spacing: 6) {
                    // 검색 입력칸 글자를 키운다(231회차 21번).
                    TextField("이름·어빌리티 검색",
                              text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 15.5))
                        .foregroundStyle(.black)
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                        .focused($searchFocused)
                        .submitLabel(.search)
                    // 결과 개수를 보여준다(192회차 20번).
                    // 결과 개수를 키운다(212회차 20번).
                    // 검색 결과 개수를 더 키운다(225회차 21번).
                    Text("\(visibleChessmen.count)명")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 44)
                    // 지우기 자리를 항상 비워 폭이 튀지
                    // 않게 한다(194회차 16번). 아이콘은
                    // 흰 박스 위에서 보이게 어둡게 한다
                    // (193회차 19번).
                    Button {
                        searchText = ""
                    } label: {
                        // 검색 지우기 아이콘·터치 영역을 키운다(226회차 20번).
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(
                                Color(white: 0.35))
                            .frame(width: 36, height: 36)
                            .contentShape(
                                Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .opacity(searchText.isEmpty ? 0 : 1)
                    .disabled(searchText.isEmpty)
                    .accessibilityLabel("검색어 지우기")
                    .accessibilityHidden(searchText.isEmpty)
                    // 정렬 라벨을 보이게 한다(199회차 22번).
                    // 정렬 라벨을 키운다(211회차 20번).
                    Text("정렬")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.black)
                    Picker("정렬", selection: $sort) {
                        ForEach(SortOrder.allCases, id: \.self) {
                            Text($0.rawValue).tag($0)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 88)
                    // 정렬 선택을 키운다(225회차 22번, 231회차 22번).
                    .controlSize(.regular)
                    .foregroundStyle(.black)
                    .tint(.black)
                    .onChange(of: sort) { _ in
                        // 기준을 바꾸면 기본 방향으로
                        // 되돌린다(194회차 17번).
                        sortReversed = false
                    }
                    Button {
                        sortReversed.toggle()
                    } label: {
                        // 방향을 글자로도 보여준다
                        // (212회차 21번).
                        HStack(spacing: 2) {
                            Image(systemName: sortIsDescending
                                  ? "arrow.down" : "arrow.up")
                                .font(.system(size: 14, weight: .bold))
                            Text(sortIsDescending ? "내림" : "오름")
                                // 정렬 방향 글자를 키운다
                                // (213회차 22번, 223회차 22번).
                                .font(.system(size: 13.5, weight: .bold))
                        }
                        .foregroundStyle(.black)
                        .frame(width: 52, height: 36)
                        .contentShape(
                            Rectangle().inset(by: -4))
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("정렬 방향 전환")
                    .accessibilityValue(sortIsDescending ? "내림차순" : "오름차순")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(width: bottomBoxWidth,
                   height: 100, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .stroke(DiceTheme.panelLight, lineWidth: 1.5))
            VStack(alignment: .leading, spacing: 4) {
                Text((humanCount > 1
                     ? "플레이어 \(selectingHuman + 1) 아바타"
                     : "내 아바타")
                     + " · \(ArchiveStore.avatarEntries.count)종 중 \(currentAvatarIndex + 1)번")
                    // 제목은 한 줄로 묶는다(211회차 21번).
                    // 아바타 선택 제목을 키우고 덜 줄인다(225회차 20번).
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 6) {
                        ForEach(
                            Array(ArchiveStore.avatarEntries.indices),
                            id: \.self) { index in
                            Button {
                                // 눌러도 목록을 움직이지 않는다
                                // (198회차 20번).
                                setCurrentAvatar(index)
                            } label: {
                                Group {
                                    if let avatar = store.avatarImage(
                                        index: index) {
                                        Image(uiImage: avatar.upscaled2x(
                                                enabled: upscale2xEnabled))
                                            .resizable()
                                            .interpolation(
                                                upscale2xEnabled
                                                    ? .high : .none)
                                            .scaledToFit()
                                    } else {
                                        Rectangle()
                                            .fill(DiceTheme.panel)
                                    }
                                }
                                .frame(width: 50, height: 58)
                                .contentShape(
                                    Rectangle().inset(by: -3))
                                .clipped()
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(
                                            currentAvatarIndex == index
                                                ? DiceTheme.pink
                                                : Color.black
                                                    .opacity(0.25),
                                            lineWidth:
                                                currentAvatarIndex == index
                                                ? 3 : 1))
                            }
                            .buttonStyle(.plain)
                            .opacity(avatarsUsedByOthers.contains(index)
                                     ? 0.35 : 1)
                            .disabled(avatarsUsedByOthers.contains(index))
                            .accessibilityLabel(
                                avatarOwners[index].map {
                                    "아바타 \(index + 1), \(ArchiveStore.avatarEntries.count)종 중 \(index + 1)번째, 플레이어 \($0 + 1)이 선택함"
                                } ?? "아바타 \(index + 1), \(ArchiveStore.avatarEntries.count)종 중 \(index + 1)번째\(currentAvatarIndex == index ? ", 현재 선택" : "")")
                            .accessibilityAddTraits(
                                currentAvatarIndex == index
                                    ? .isSelected : [])
                            .id(index)
                        }
                    }
                }
                .onAppear {
                    // 선택된 아바타가 보이게 스크롤한다
                    // (174회차 22번).
                    proxy.scrollTo(currentAvatarIndex,
                                   anchor: .center)
                }
                .onChange(of: selectingHuman) { _ in
                    proxy.scrollTo(currentAvatarIndex,
                                   anchor: .center)
                }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(width: bottomBoxWidth, height: 100,
                   alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .stroke(DiceTheme.panelLight, lineWidth: 1.5))
        }
        .padding(.horizontal, 4)
        .frame(width: stageWidth, height: 100)
    }

    private static func compact(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    private static func attributeSearchNames(
        _ attribute: ChessmanAttribute) -> [String] {
        switch attribute {
        case .sword: return ["검", "sword", "소드"]
        case .wand: return ["완드", "wand", "지팡이"]
        case .cup: return ["컵", "cup"]
        case .disk: return ["디스크", "disk", "원반"]
        case .none: return ["없음", "none"]
        }
    }

    // 완성 글자와 초성이 섞인 검색어를 이름 부분 문자열과
    // 글자 단위로 대조한다(189회차 18번).
    private static func matchesSearch(name: String,
                                      query: String) -> Bool {
        let nameChars = Array(compact(name))
        let queryChars = Array(query)
        guard !queryChars.isEmpty else { return true }
        guard queryChars.count <= nameChars.count else {
            return false
        }
        let choseong: Set<Character> = [
            "ㄱ", "ㄲ", "ㄴ", "ㄷ", "ㄸ", "ㄹ", "ㅁ", "ㅂ",
            "ㅃ", "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅉ", "ㅊ", "ㅋ",
            "ㅌ", "ㅍ", "ㅎ"]
        for start in 0...(nameChars.count - queryChars.count) {
            var matched = true
            for offset in queryChars.indices {
                let queryChar = queryChars[offset]
                let nameChar = nameChars[start + offset]
                if choseong.contains(queryChar) {
                    if initials(of: String(nameChar))
                        != String(queryChar) {
                        matched = false
                        break
                    }
                } else if queryChar != nameChar {
                    matched = false
                    break
                }
            }
            if matched { return true }
        }
        return false
    }

    private static func initials(of name: String) -> String {
        let table: [Character] = [
            "ㄱ", "ㄲ", "ㄴ", "ㄷ", "ㄸ", "ㄹ", "ㅁ", "ㅂ",
            "ㅃ", "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅉ", "ㅊ", "ㅋ",
            "ㅌ", "ㅍ", "ㅎ"]
        var result = ""
        for scalar in name.unicodeScalars {
            let value = Int(scalar.value)
            if (0xAC00...0xD7A3).contains(value) {
                result.append(
                    table[(value - 0xAC00) / 588])
            } else {
                result.append(Character(scalar))
            }
        }
        return result
    }

    private func pickBlockText(_ chessman: Chessman) -> String {
        if selected.count >= PartyRules.maxRoster {
            return "\(chessman.name)은 못 골라 — 파티 \(PartyRules.maxRoster)명이 가득해"
        }
        return "\(chessman.name)은 못 골라 — 남은 소환 \(effectiveBudget - totalPoint), 필요 \(chessman.summonPoint)"
    }

    private func canAdd(_ chessman: Chessman) -> Bool {
        // 한 플레이어 파티 안 중복만 막는다. 다른
        // 플레이어가 고른 체스맨도 다시 고를 수 있다.
        !selected.contains(chessman)
            && selected.count < PartyRules.maxRoster
            && totalPoint + chessman.summonPoint <= effectiveBudget
    }

    private func abilityName(_ chessman: Chessman) -> String {
        store.abilityNames()[chessman.abilityID] ?? "없음"
    }

    private func toggle(_ chessman: Chessman) {
        if let index = selected.firstIndex(of: chessman) {
            selected.remove(at: index)
        } else if canAdd(chessman) {
            selected.append(chessman)
        }
    }

    private func makeLeader(_ chessman: Chessman) {
        selected.removeAll { $0 == chessman }
        selected.insert(chessman, at: 0)
    }
}


extension TileKind {
    var displayName: String {
        switch self {
        case .start: return "시작"
        case .goal: return "종료"
        case .dummy: return "더미"
        case .practice: return "연습"
        case .forward3: return "3칸전진"
        case .forward4: return "4칸전진"
        case .jail: return "감옥"
        case .randomOnce: return "랜덤"
        case .randomEvery: return "조커"
        case .box: return "상자"
        case .cup: return "컵"
        case .sword: return "검"
        case .wand: return "완드"
        case .disk: return "디스크"
        case .ability: return "어빌리티"
        case .soulPool: return "소울풀"
        case .blessing: return "신의축복"
        case .curse: return "신의저주"
        case .clover: return "4리프"
        case .misfortune: return "불운"
        case .doa: return "사느냐죽느냐"
        case .arena: return "싸움"
        case .warp1: return "워프1"
        case .warp3: return "워프3"
        case .warp4: return "워프4"
        case .unknown: return "알 수 없음"
        }
    }
}
