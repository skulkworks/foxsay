import Foundation

/// Codes come from the TZF headers. Pack names alone omit dialects and writing systems.
struct TinyASRPack: Sendable {
    let name: String
    let codes: [String]
    let file: TinyASRFile
    let expandedBytes: Int64

    // Keep using the unpacked file from the original three-language download.
    static let original = TinyASRPack(
        name: "en-ru-uk", codes: ["en", "ru", "uk"],
        file: TinyASRFile(name: "en-ru-uk.tzf", bytes: 38_257_705,
            sha256: "78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69",
            gzipBytes: 33_400_935),
        expandedBytes: 38_257_705
    )

    // Other packs stay compressed on disk so the stored files can be checked
    // directly against Hugging Face's published LFS SHA-256 values.
    private static func pack(_ name: String, _ codes: [String], _ size: Int64,
                             _ expanded: Int64, _ digest: String) -> Self {
        Self(name: name, codes: codes,
             file: TinyASRFile(name: name + ".tzf.gz", bytes: size, sha256: digest),
             expandedBytes: expanded)
    }

    // TelegramMessenger/TinyASR at the revision pinned in TinyASRPack.source.
    // Prefer en-ru-uk for English and the dedicated Persian and Bengali packs
    // for a new download. A compatible pack on disk takes precedence.
    static let all: [Self] = [
        .original,
        pack("am", ["am"], 36_730_123, 41_182_851,
             "51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827"),
        pack("ar", ["ar", "ar-EG", "ar-Levantine", "ar-Gulf", "ar-IQ", "ar-MA", "ar-DZ", "ar-TN", "ar-LY", "ar-SD", "ar-YE", "ar-MR"], 31_288_180, 47_732_701,
             "ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3"),
        pack("be", ["be"], 36_771_925, 41_182_431,
             "550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744"),
        pack("bg-sr-hr-bs-sl-mk", ["bg", "sr", "sr_latn", "hr", "bs", "sl", "mk"], 36_792_910, 41_178_617,
             "5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189"),
        pack("bn", ["bn"], 35_834_382, 40_115_488,
             "acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791"),
        pack("el", ["el"], 35_845_004, 40_113_843,
             "d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361"),
        pack("en-es-it-pt", ["en", "es", "it", "pt"], 32_201_841, 36_923_569,
             "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20"),
        pack("en-km", ["en", "km"], 30_127_841, 34_618_350,
             "3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590"),
        pack("fa", ["fa"], 35_815_690, 40_114_515,
             "88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f"),
        pack("fr-de", ["fr", "de"], 32_274_593, 37_013_290,
             "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226"),
        pack("gu-bn-pa-si-or-as", ["gu", "bn", "pa", "si", "or", "as"], 38_290_793, 42_788_832,
             "5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d"),
        pack("he", ["he"], 37_799_563, 42_249_722,
             "dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365"),
        pack("hi-mr-ur", ["hi", "hi-Deva", "mr", "mr-Deva", "ur"], 31_845_582, 42_916_681,
             "e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed"),
        pack("hu-fi-et", ["hu", "fi", "et"], 37_774_766, 42_240_304,
             "1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353"),
        pack("id-ms", ["id", "ms"], 31_307_736, 37_020_915,
             "5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac"),
        pack("ja", ["ja", "ja-Hira", "ja-Kana"], 38_764_152, 43_302_166,
             "a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7"),
        pack("ka-hy", ["ka", "hy"], 36_813_389, 41_183_471,
             "28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b"),
        pack("kk-ky", ["kk", "ky"], 37_766_858, 42_249_763,
             "9af0bc3bb49824d7c5e02a9f81118b19d5d8984af75479a8ab18e8e0ccc7bd12"),
        pack("ko", ["ko"], 37_771_646, 42_241_406,
             "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0"),
        pack("ku", ["ku-Kurmanji", "ku-Sorani"], 36_787_158, 41_178_347,
             "142e1985f19571e75761fecd7d40d27d67f6c21090e4245cdebbb28205b08ae8"),
        pack("lt-lv", ["lt", "lv"], 36_807_639, 41_175_992,
             "908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991"),
        pack("mn", ["mn"], 36_715_471, 41_184_009,
             "4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295"),
        pack("my", ["my"], 35_838_550, 40_117_529,
             "d0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce"),
        pack("nl-sv-no-da-is-af", ["nl", "sv", "no-Bokmål", "no-Nynorsk", "da", "is", "af"], 38_278_216, 42_774_575,
             "f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234"),
        pack("pl-cs-sk", ["pl", "cs", "sk"], 31_813_763, 39_697_123,
             "66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd"),
        pack("ro-sq", ["ro", "sq"], 36_809_390, 41_175_750,
             "3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91"),
        pack("ta-te-kn-ml", ["ta", "te", "kn", "ml"], 38_749_394, 43_324_246,
             "650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853"),
        pack("tg", ["tg"], 36_742_394, 41_182_427,
             "362f72d70df36b7c7dfeb78b440165d2c3035468dcb39eed0997aa371ebe2f69"),
        pack("th-lo", ["th", "lo"], 36_804_870, 41_183_271,
             "0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8"),
        pack("tk", ["tk"], 36_778_359, 41_178_490,
             "17c8a03f92f6a80f3d20536fea81b685b8fe801f7b2226c767cf0f27fb27c967"),
        pack("tr-az", ["tr", "az"], 31_313_496, 37_020_527,
             "8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78"),
        pack("tt-ba", ["tt", "ba"], 37_754_681, 42_248_672,
             "3417ec872ce7cd9fff0935534a01d788d05b66d5c3e1b6c84f2b46d020442052"),
        pack("uz", ["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"], 34_192_838, 39_151_265,
             "28593eb4d94907077162a508c3953913e25ee1ae7e1c49888812e86e4a955546"),
        pack("vi", ["vi"], 36_794_068, 41_179_177,
             "57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe"),
        pack("yue", ["yue"], 39_728_127, 44_359_429,
             "8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e"),
        pack("zh", ["zh-Hans", "zh-Hant"], 37_248_428, 49_852_403,
             "533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59"),
        pack("en-fa", ["en", "fa"], 30_111_631, 34_619_127,
             "026ec5da9f9eede7619f2c18e1fe2766a389dd6368f998572d2edc7cb9e36411"),
    ]

    /// TinyASRSwift reads the weights during initialization. Keep the unpacked
    /// scratch file only for that call, including when the native loader throws.
    func withModelURL<T>(in directory: URL, load: (URL) throws -> T) throws -> T {
        let url = directory.appending(component: file.name)
        guard file.name.hasSuffix(".gz") else { return try load(url) }
        let temporary = URL.temporaryDirectory.appending(component: UUID().uuidString + ".tzf")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try TinyASRFile.decompress(url, to: temporary, expectedBytes: expandedBytes)
        return try load(temporary)
    }
}

struct TinyASRLanguage: Identifiable, Hashable, Sendable {
    let id: String
    static let defaultsKey = "tinyASRLanguage"
    static let russian = Self(id: "ru")
    static let all = Set(TinyASRPack.all.flatMap(\.codes)).map(Self.init)
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

    private init(id: String) { self.id = id }

    static let english = Self(id: "en")

    static func saved(in defaults: UserDefaults = .standard,
                      preferred: [String] = Locale.preferredLanguages) -> Self {
        let code = defaults.string(forKey: defaultsKey)
        return all.first { $0.id == code } ?? initial(for: preferred)
    }

    /// Start on the Mac's own language, so the setup assistant's Download
    /// button fetches a pack the person can dictate in.
    private static func initial(for preferred: [String]) -> Self {
        for identifier in preferred {
            let locale = Locale.Language(identifier: identifier)
            guard let code = locale.languageCode?.identifier else { continue }
            if code == "nb" || code == "no" { return Self(id: "no-Bokmål") }
            if code == "nn" { return Self(id: "no-Nynorsk") }
            let script = locale.script?.identifier ?? ""
            let candidates = ["\(code)-\(script)", "\(code)_\(script.lowercased())", code]
            if let match = candidates.lazy.compactMap({ id in all.first { $0.id == id } }).first
                ?? all.first(where: { $0.baseCode == code }) {
                return match
            }
        }
        return .english
    }

    func pack(in directory: URL) -> TinyASRPack {
        // Only codes from the catalog can be constructed. Check sizes here
        // for the picker; the engine verifies the digest off the main thread.
        let matches = TinyASRPack.all.filter { $0.codes.contains(id) }
        return matches.first { $0.file.hasExpectedSize(in: directory) } ?? matches[0]
    }

    private var baseCode: String { String(id.prefix { $0 != "-" && $0 != "_" }) }

    private static let variants = [
        "ar": "Standard", "ar-EG": "Egyptian", "ar-Levantine": "Levantine",
        "ar-Gulf": "Gulf", "ar-IQ": "Iraqi", "ar-MA": "Moroccan", "ar-DZ": "Algerian",
        "ar-TN": "Tunisian", "ar-LY": "Libyan", "ar-SD": "Sudanese", "ar-YE": "Yemeni",
        "ar-MR": "Mauritanian", "hi-Deva": "Devanagari", "mr-Deva": "Devanagari",
        "ja-Hira": "Hiragana", "ja-Kana": "Katakana", "ku-Kurmanji": "Kurmanji",
        "ku-Sorani": "Sorani", "no-Bokmål": "Bokmål", "no-Nynorsk": "Nynorsk",
        "sr": "Cyrillic", "sr_latn": "Latin", "uz-Latn": "Latin", "uz-Cyrl": "Cyrillic",
        "uz-Latin-Russian": "Latin + Russian", "zh-Hans": "Simplified", "zh-Hant": "Traditional",
    ]

    var title: String {
        let name = Locale(identifier: "en").localizedString(forLanguageCode: baseCode) ?? baseCode
        if let variant = Self.variants[id] { return "\(name) (\(variant))" }
        return name
    }

    var nativeName: String {
        Locale(identifier: baseCode).localizedString(forLanguageCode: baseCode) ?? baseCode
    }

    // macOS may display "Bangla" where the upstream catalog says "Bengali".
    private static let aliases = ["bn": "Bengali Bangla", "fa": "Farsi Persian", "zh": "Mandarin Chinese"]

    static func search(_ text: String) -> [Self] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return all }
        // A code such as "en" also appears inside many unrelated language names.
        var matches = all.filter { $0.matches(query) }
        if let index = matches.firstIndex(where: { $0.id.caseInsensitiveCompare(query) == .orderedSame }) {
            let exact = matches.remove(at: index)
            matches.insert(exact, at: 0)
        }
        return matches
    }

    private func matches(_ query: String) -> Bool {
        let localized = Locale.current.localizedString(forLanguageCode: baseCode) ?? ""
        return [title, nativeName, localized, id, Self.aliases[baseCode] ?? ""]
            .contains { $0.localizedStandardContains(query) }
    }
}
