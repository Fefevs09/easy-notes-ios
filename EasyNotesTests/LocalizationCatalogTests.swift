import Foundation
import XCTest

final class LocalizationCatalogTests: XCTestCase {
    private let tableName = "AppStrings"
    private let minimumKeyCount = 320

    private let sameAsKeyWhitelist: Set<String> = [
        "Easy Notes",
        "Easy Notes App",
        "PDF",
        "Editorial Paper",
        "HEX",
        "OK",
        "⌘K",
        "Emoji",
        "Hexadecimal",
        "Interface",
        "dd MMM, HH:mm",
    ]

    private var appBundle: Bundle {
        let products = Bundle(for: LocalizationCatalogTests.self).bundleURL
            .deletingLastPathComponent()
        let appURL = products.appendingPathComponent("Easy Notes.app", isDirectory: true)
        guard let bundle = Bundle(url: appURL) else {
            XCTFail("Easy Notes.app not found next to test bundle at \(products.path)")
            return Bundle.main
        }
        return bundle
    }

    private func localizedBundle(locale: String) -> Bundle? {
        guard let path = appBundle.path(forResource: locale, ofType: "lproj") else {
            return nil
        }
        return Bundle(path: path)
    }

    private func loadSourceCatalogKeys() throws -> Set<String> {
        let catalogURL = try catalogURLInRepo()
        let data = try Data(contentsOf: catalogURL)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let strings = json?["strings"] as? [String: Any] else {
            throw NSError(domain: "LocalizationCatalogTests", code: 1)
        }
        return Set(strings.keys)
    }

    private func catalogURLInRepo() throws -> URL {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let catalog = repoRoot
            .appendingPathComponent("Easy Notes")
            .appendingPathComponent("AppStrings.xcstrings")
        guard FileManager.default.fileExists(atPath: catalog.path) else {
            throw NSError(domain: "LocalizationCatalogTests", code: 2)
        }
        return catalog
    }

    private func formatSpecifiers(in value: String) -> [String] {
        let escaped = value.replacingOccurrences(of: "%%", with: "")
        guard let regex = try? NSRegularExpression(pattern: "%[@lldf]+") else { return [] }
        let range = NSRange(escaped.startIndex..., in: escaped)
        return regex.matches(in: escaped, range: range).compactMap { match in
            Range(match.range, in: escaped).map { String(escaped[$0]) }
        }
    }

    private func containsPortugueseCopy(_ key: String) -> Bool {
        if key.range(
            of: #"[ÀàÂâÃãÁáÉéÍíÓóÚúÇçõêôü]"#,
            options: .regularExpression
        ) != nil {
            return true
        }
        let lower = key.lowercased()
        let markers = [
            " de ",
            " da ",
            " do ",
            " não ",
            " para ",
            " suas ",
            " seus ",
            " uma ",
            " novo ",
            " nova ",
            "nenhum",
            "nenhuma",
            "todas",
            "apagar",
            "salvar",
            "cancelar",
            "configura",
            "nota",
            "caderno",
            "pasta",
            "borracha",
            "caneta",
            "página",
            "págin",
            "exporta",
            "restaur",
            "excluir",
            "buscar",
            "atual",
            "boas-vindas",
            "começar",
            "tutorial",
            "lixeira",
            "orienta",
            "aparência",
            "geral",
            "sobre",
            "versão",
            "bem-vind",
        ]
        return markers.contains { lower.contains($0) }
    }

    private func pluralKeyPrefixes() throws -> Set<String> {
        let catalogURL = try catalogURLInRepo()
        let data = try Data(contentsOf: catalogURL)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let strings = json?["strings"] as? [String: Any] else { return [] }
        return Set(
            strings.compactMap { key, entry -> String? in
                guard let dict = entry as? [String: Any],
                      let locs = dict["localizations"] as? [String: Any],
                      let en = locs["en"] as? [String: Any],
                      en["variations"] != nil
                else { return nil }
                return key
            }
        )
    }

    private func localizedValue(forKey key: String, locale: String) -> String? {
        guard let localeBundle = localizedBundle(locale: locale) else { return nil }
        let value = localeBundle.localizedString(forKey: key, value: nil, table: tableName)
        guard value != key || sameAsKeyWhitelist.contains(key) else {
            return value.isEmpty ? nil : value
        }
        return value.isEmpty ? nil : value
    }

    func testEnglishTranslationsExistForEveryCatalogKey() throws {
        let keys = try loadSourceCatalogKeys()
        let pluralKeys = try pluralKeyPrefixes()
        XCTAssertGreaterThanOrEqual(keys.count, minimumKeyCount)

        guard let enBundle = localizedBundle(locale: "en") else {
            XCTFail("en.lproj missing from app bundle")
            return
        }

        for key in keys.sorted() {
            let value = enBundle.localizedString(forKey: key, value: nil, table: tableName)
            XCTAssertFalse(value.isEmpty, "Missing en value for key: \(key)")
            if sameAsKeyWhitelist.contains(key) {
                XCTAssertEqual(value, key, "Whitelisted key should stay identical: \(key)")
            } else if containsPortugueseCopy(key), !pluralKeys.contains(key) {
                XCTAssertNotEqual(value, key, "English should differ from Portuguese key: \(key)")
            }
        }
    }

    func testFormatSpecifierParityBetweenKeyAndEnglish() throws {
        let keys = try loadSourceCatalogKeys()
        let pluralKeys = try pluralKeyPrefixes()
        guard localizedBundle(locale: "en") != nil else {
            XCTFail("en.lproj missing from app bundle")
            return
        }

        for key in keys.sorted() {
            if pluralKeys.contains(key) {
                continue
            }
            guard let en = localizedValue(forKey: key, locale: "en") else {
                XCTFail("Missing en for \(key)")
                continue
            }
            let keySpecs = formatSpecifiers(in: key).sorted()
            let enSpecs = formatSpecifiers(in: en).sorted()
            XCTAssertEqual(
                enSpecs,
                keySpecs,
                "Format specifiers differ for key '\(key)' -> '\(en)'"
            )
        }
    }

    func testPluralEnglishVariationsKeepFormatSpecifiers() throws {
        let catalogURL = try catalogURLInRepo()
        let data = try Data(contentsOf: catalogURL)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let strings = json?["strings"] as? [String: Any] else {
            XCTFail("Invalid catalog json")
            return
        }

        for (key, entryAny) in strings {
            guard let entry = entryAny as? [String: Any],
                  let locs = entry["localizations"] as? [String: Any],
                  let en = locs["en"] as? [String: Any],
                  let variations = en["variations"] as? [String: Any],
                  let plural = variations["plural"] as? [String: Any]
            else { continue }

            let keySpecs = formatSpecifiers(in: key).sorted()
            for (_, formAny) in plural {
                guard let form = formAny as? [String: Any],
                      let unit = form["stringUnit"] as? [String: Any],
                      let value = unit["value"] as? String
                else { continue }
                XCTAssertEqual(
                    formatSpecifiers(in: value).sorted(),
                    keySpecs,
                    "Plural en mismatch for \(key): \(value)"
                )
            }
        }
    }
}