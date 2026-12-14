import Foundation
import Observation
import CryptoKit
import ZIPFoundation

enum AuditKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case income = "Надходження"
    case expense = "Витрата"
    case transfer = "Переказ"
    var id: String { rawValue }
}

struct AuditRow: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var date: Date
    var kind: AuditKind
    var category: String
    var amount: Double
    var currency: String
    var person: String
    var counterparty: String
    var document: String
    var status: String
    var note: String
    var account: String = ""
    var deleted: Bool = false

    var signedAmount: Double { kind == .income ? amount : kind == .expense ? -amount : 0 }
}

enum AuditorTab: String, CaseIterable, Identifiable {
    case overview = "Огляд"
    case operations = "Операції"
    case reports = "Звіти"
    case signals = "Сигнали"
    case settings = "Налаштування"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2.fill"
        case .operations: "arrow.left.arrow.right"
        case .reports: "chart.bar.xaxis"
        case .signals: "exclamationmark.triangle.fill"
        case .settings: "slider.horizontal.3"
        }
    }
}

struct AuditSignal: Identifiable {
    let id: String
    let title: String
    let detail: String
    let amount: Double
    let currency: String
    let severity: Severity
    let row: AuditRow

    enum Severity: String {
        case high = "Високий"
        case medium = "Перевірити"
        case info = "Інформація"
    }
}

@Observable
@MainActor
final class AuditStore {
    var rows: [AuditRow] = []
    var notice: String?
    var apiKeyConfigured = APIKeychain.read() != nil
    var isSyncing = false
    var apiProgress = ""
    var syncProgress = 0.0
    var hasResumableSync = false
    var endpointStatuses: [APIEndpointStatus] = []
    var lastSyncDate: Date?
    var snapshotDirectory: String?
    var bundledArchiveName: String?
    var apiSyncTask: Task<Void, Never>?
    var bundledSnapshotRows = 0
    private let storageKey = "roapp.audit.rows.v1"
    private let legacyDemoKey = "roapp.audit.isDemo"
    private let bundledSeedVersionKey = "roapp.audit.bundledSeedVersion"
    private let bundledSeedVersion = "2026-10-27-v1"

    init() {
        let defaults = UserDefaults.standard
        let hadLegacyDemoData = defaults.bool(forKey: legacyDemoKey)
        if hadLegacyDemoData {
            rows = []
            _ = persist()
        } else if let file = rowsFileURL(), let data = try? Data(contentsOf: file),
                  let decoded = try? JSONDecoder.audit.decode([AuditRow].self, from: data) {
            rows = decoded
        } else if let data = defaults.data(forKey: storageKey),
                  let decoded = try? JSONDecoder.audit.decode([AuditRow].self, from: data) {
            rows = decoded
            _ = persist()
        } else {
            rows = []
        }
        defaults.removeObject(forKey: legacyDemoKey)
        installBundledSnapshotArchive()
        mergeBundledSeedIfNeeded(defaults: defaults)
        hasResumableSync = ROAppAPIClient.incompleteSyncSummary() != nil
    }

    private func rowsFileURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ROAuditor", isDirectory: true)
            .appendingPathComponent("audit_rows.json")
    }

    private func installBundledSnapshotArchive() {
        let resourceName = "ROApp_Audit_2026-10-27_API_Snapshot"
        guard let source = Bundle.main.url(forResource: resourceName, withExtension: "zip"),
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let folder = documents.appendingPathComponent("RO Auditor", isDirectory: true)
        let destination = folder.appendingPathComponent("\(resourceName).zip")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.copyItem(at: source, to: destination)
            }
            bundledArchiveName = destination.lastPathComponent
        } catch {
            notice = "Не вдалося скопіювати вбудований API-архів у Files: \(error.localizedDescription)"
        }
    }

    private func mergeBundledSeedIfNeeded(defaults: UserDefaults) {
        guard let source = Bundle.main.url(forResource: "SeedAuditRows_2026-10-27", withExtension: "json"),
              let data = try? Data(contentsOf: source),
              let seedRows = try? JSONDecoder.audit.decode([AuditRow].self, from: data) else { return }
        bundledSnapshotRows = seedRows.count
        guard defaults.string(forKey: bundledSeedVersionKey) != bundledSeedVersion || rows.isEmpty else { return }
        var rowsByID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for row in seedRows { rowsByID[row.id] = row }
        rows = rowsByID.values.sorted { $0.date > $1.date }
        if persist() { defaults.set(bundledSeedVersion, forKey: bundledSeedVersionKey) }
    }

    var currencies: [String] { Array(Set(rows.map(\.currency))).sorted() }
    var activeRows: [AuditRow] { rows.filter { !$0.deleted } }

    func rows(in currency: String, includeDeleted: Bool = false) -> [AuditRow] {
        rows.filter { $0.currency == currency && (includeDeleted || !$0.deleted) }
    }

    func signals(in currency: String) -> [AuditSignal] {
        let visible = rows(in: currency)
        let calendar = Calendar.current
        var duplicateGroups: [String: [AuditRow]] = [:]
        for row in visible {
            let party = row.counterparty.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !party.isEmpty else { continue }
            let day = calendar.startOfDay(for: row.date).timeIntervalSince1970
            let key = "\(row.kind.rawValue)|\(day)|\(party)"
            duplicateGroups[key, default: []].append(row)
        }

        // Detect matching amounts in each small date/party group with a sliding
        // window. The former per-row full scan made dashboard rendering O(n²).
        var duplicateRowIDs = Set<String>()
        for group in duplicateGroups.values where group.count > 1 {
            let sorted = group.sorted {
                $0.amount == $1.amount ? $0.id < $1.id : $0.amount < $1.amount
            }
            var left = 0
            var right = 0
            var head = 0
            var maxIDDeque: [Int] = []
            for index in sorted.indices {
                while left < sorted.count && sorted[index].amount - sorted[left].amount >= 0.01 {
                    left += 1
                }
                while head < maxIDDeque.count && maxIDDeque[head] < left { head += 1 }
                while right < sorted.count && sorted[right].amount - sorted[index].amount < 0.01 {
                    while maxIDDeque.count > head,
                          sorted[maxIDDeque[maxIDDeque.count - 1]].id <= sorted[right].id {
                        maxIDDeque.removeLast()
                    }
                    maxIDDeque.append(right)
                    right += 1
                }
                if head < maxIDDeque.count, sorted[index].id < sorted[maxIDDeque[head]].id {
                    duplicateRowIDs.insert(sorted[index].id)
                }
                if head > 64 && head * 2 > maxIDDeque.count {
                    maxIDDeque.removeFirst(head)
                    head = 0
                }
            }
        }

        var result: [AuditSignal] = []
        for row in visible {
            if row.counterparty.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(.init(id: "party-\(row.id)", title: "Не вказано контрагента", detail: "\(row.category) · \(row.person)", amount: row.amount, currency: currency, severity: .medium, row: row))
            }
            if row.kind == .expense && row.document.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(.init(id: "doc-\(row.id)", title: "Немає прив’язки документа", detail: "\(row.category) · перевірте первинний документ", amount: row.amount, currency: currency, severity: .medium, row: row))
            }
            if row.amount >= 20_000 {
                result.append(.init(id: "large-\(row.id)", title: "Велика операція", detail: "Сума від 20 000 · потрібна звірка за документом", amount: row.amount, currency: currency, severity: .info, row: row))
            }
            if row.note.localizedCaseInsensitiveContains("дубл") || row.note.localizedCaseInsensitiveContains("повтор") || duplicateRowIDs.contains(row.id) {
                result.append(.init(id: "dup-\(row.id)", title: "Можливий повтор", detail: "Порівняйте дату, суму та ID пов’язаних записів", amount: row.amount, currency: currency, severity: .high, row: row))
            }
        }
        return result.sorted { rank($0.severity) < rank($1.severity) }
    }

    func importFiles(urls: [URL]) {
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                var imported: [AuditRow] = []
                var rejected = 0
                var failures: [String] = []
                for url in urls {
                    let access = url.startAccessingSecurityScopedResource()
                    let outcome: Result<CSVImporter.ParseResult, Error> = {
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        if url.pathExtension.lowercased() == "zip" {
                            do { return .success(try CSVImporter.parseSnapshotArchive(url)) }
                            catch { return .failure(error) }
                        }
                        guard let data = try? Data(contentsOf: url),
                              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                            return .failure(CSVImporter.ImportError.unreadableFile(url.lastPathComponent))
                        }
                        return .success(CSVImporter.parseDetailed(text))
                    }()
                    switch outcome {
                    case .success(let parsed): imported += parsed.rows; rejected += parsed.rejectedRows
                    case .failure(let error): failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                    }
                }
                return (imported, rejected, failures)
            }.value
            guard !result.0.isEmpty else {
                notice = result.2.isEmpty
                    ? "Не знайшов розпізнаних операцій. Перевірте заголовки CSV, дати в рядках або структуру ZIP-знімка."
                    : result.2.joined(separator: "\n")
                return
            }
            var unique: [String: AuditRow] = [:]
            for row in result.0 { unique[row.id] = row }
            rows = unique.values.sorted { $0.date > $1.date }
            lastSyncDate = nil
            endpointStatuses = []
            persist()
            let failureNote = result.2.isEmpty ? "" : " Не вдалося прочитати файли: \(result.2.joined(separator: "; "))."
            notice = "Завантажено операцій: \(rows.count). Відхилено некоректних рядків: \(result.1). Дані збережено на цьому iPhone.\(failureNote)"
        }
    }

    func exportURL(currency: String? = nil) -> URL? {
        let exportRows = rows.filter { currency == nil || $0.currency == currency }
        let header = "id,date,type,category,amount,currency,person,account,counterparty,document,status,note,deleted"
        let lines = exportRows.map { row in
            [row.id, row.date.formatted(.iso8601.year().month().day()), row.kind.rawValue, row.category,
             String(row.amount), row.currency, row.person, row.account, row.counterparty, row.document, row.status, row.note,
             row.deleted ? "true" : "false"].map(CSVImporter.escape).joined(separator: ",")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ROApp_Audit_\(Date.now.formatted(.iso8601.year().month().day())).csv")
        do {
            try ([header] + lines).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch { notice = "Не вдалося створити CSV."; return nil }
    }

    @discardableResult
    func persist() -> Bool {
        guard let url = rowsFileURL(), let data = try? JSONEncoder.audit.encode(rows) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            UserDefaults.standard.removeObject(forKey: storageKey)
            return true
        } catch {
            notice = "Не вдалося зберегти локальну базу операцій: \(error.localizedDescription)"
            return false
        }
    }

    func startROAppSync(fullArchive: Bool = false) {
        guard !isSyncing else { return }
        apiSyncTask = Task { await syncFromROApp(fullArchive: fullArchive) }
    }

    func cancelROAppSync() {
        apiSyncTask?.cancel()
    }

    private func rank(_ severity: AuditSignal.Severity) -> Int {
        switch severity { case .high: 0; case .medium: 1; case .info: 2 }
    }

}

extension JSONEncoder {
    static var audit: JSONEncoder { let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; return encoder }
}
extension JSONDecoder {
    static var audit: JSONDecoder { let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return decoder }
}

enum CSVImporter {
    enum ImportError: LocalizedError {
        case unreadableFile(String)
        case missingTransactions
        case oversizedEntry(String)
        case invalidArchive

        var errorDescription: String? {
            switch self {
            case .unreadableFile(let name): "Не вдалося прочитати файл «\(name)»."
            case .missingTransactions: "У ZIP не знайдено combined_json/finance_transactions.json зі знімком фінансових операцій RO App."
            case .oversizedEntry(let name): "Файл «\(name)» у ZIP завеликий для безпечного імпорту."
            case .invalidArchive: "Файл не є коректним ZIP-архівом."
            }
        }
    }

    struct ParseResult: Sendable {
        let rows: [AuditRow]
        let rejectedRows: Int
    }

    static func parseSnapshotArchive(_ url: URL) throws -> ParseResult {
        guard let archive = try? Archive(url: url, accessMode: .read) else { throw ImportError.invalidArchive }
        guard let transactions = try readEntry(suffix: "combined_json/finance_transactions.json", from: archive) else {
            throw ImportError.missingTransactions
        }
        let categories = try readEntry(suffix: "combined_json/finance_cashflow_categories.json", from: archive, maxBytes: 10_000_000)
        let employees = try readEntry(suffix: "combined_json/company_employees.json", from: archive, maxBytes: 10_000_000)
        let people = try readEntry(suffix: "combined_json/people.json", from: archive, maxBytes: 20_000_000)
        let organizations = try readEntry(suffix: "combined_json/organizations.json", from: archive, maxBytes: 10_000_000)
        return parseSnapshotTransactions(transactions, categoriesData: categories, employeesData: employees,
                                         peopleData: people, organizationsData: organizations)
    }

    private static func readEntry(suffix: String, from archive: Archive, maxBytes: Int64 = 80_000_000) throws -> Data? {
        guard let entry = archive.first(where: { $0.path.hasSuffix(suffix) }) else { return nil }
        guard entry.uncompressedSize >= 0, entry.uncompressedSize <= maxBytes else { throw ImportError.oversizedEntry(entry.path) }
        var data = Data()
        data.reserveCapacity(Int(entry.uncompressedSize))
        try archive.extract(entry, consumer: { chunk in data.append(chunk) })
        return data
    }

    private static func parseSnapshotTransactions(_ data: Data, categoriesData: Data?, employeesData: Data?,
                                                  peopleData: Data?, organizationsData: Data?) -> ParseResult {
        let records = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
            .flatMap { $0 as? [[String: Any]] }
            ?? (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
                .flatMap { ($0 as? [String: Any])?["data"] as? [[String: Any]] }
            ?? []
        let categoryRows = decodeRows(categoriesData)
        let employeeRows = decodeRows(employeesData)
        let contactRows = decodeRows(peopleData) + decodeRows(organizationsData)
        let categoryNames = Dictionary(categoryRows.compactMap { item -> (String, String)? in
            guard let id = snapshotString(item["id"]), let title = snapshotString(item["title"] ?? item["name"]),
                  !["__unset__", "unset"].contains(title.lowercased()) else { return nil }
            return (id, title)
        }, uniquingKeysWith: { first, _ in first })
        let employeeNames = nameIndex(employeeRows)
        let contactNames = nameIndex(contactRows)
        var rows: [AuditRow] = []
        var rejected = 0
        for item in records {
            guard let amount = parseAmount(snapshotString(item["amount"] ?? item["sum"] ?? item["value"] ?? item["total"]) ?? ""),
                  amount != 0,
                  let date = parseDate(snapshotString(item["date"] ?? item["created_at"] ?? item["transaction_date"] ?? item["payment_date"]) ?? "") else {
                rejected += 1
                continue
            }
            let flow = item["cashflow_item"] as? [String: Any]
            let flowTitle = snapshotString(flow?["title"] ?? flow?["name"])
            let direction = snapshotString(item["direction"] ?? item["type"] ?? item["transaction_type"]) ?? ""
            let description = snapshotString(item["description"] ?? item["comment"] ?? item["note"]) ?? ""
            let rawCategory = flowTitle
                ?? categoryNames[snapshotString(item["category_id"] ?? item["cashflow_category_id"] ?? item["cashflow_item_id"]) ?? ""]
                ?? snapshotString(item["category"] ?? item["type_title"])
                ?? ""
            let normalizedMovement = normalize([direction, snapshotString(flow?["type"] ?? flow?["direction"]) ?? "", rawCategory, description].joined(separator: " "))
            let fromID = snapshotString(item["from_account_id"] ?? item["source_account_id"])
            let toID = snapshotString(item["to_account_id"] ?? item["destination_account_id"])
            let transferFlag = snapshotBool(item["is_transfer"] ?? item["internal_transfer"])
            let isTransfer = transferFlag || (fromID != nil && toID != nil && fromID != toID) || isTransferText(normalizedMovement)
            let normalizedDirection = normalize(direction)
            let kind: AuditKind
            if isTransfer { kind = .transfer }
            else if ["income", "receipt", "надход", "дохід", "приход", "доход"].contains(where: { normalizedDirection.contains($0) }) { kind = .income }
            else { kind = .expense }
            let category = ["", "__unset__", "unset", "null", "none"].contains(rawCategory.lowercased())
                ? (isTransfer ? "Внутрішнє переміщення" : "Без категорії") : rawCategory
            let employeeID = snapshotString(item["employee_id"] ?? item["author_id"] ?? item["user_id"] ?? item["created_by_id"]) ?? ""
            let contactID = snapshotString(item["client_id"] ?? item["contact_id"] ?? item["organization_id"]) ?? ""
            let relatedDocument = item["related_document"] ?? item["document"] ?? item["order"]
            let status = snapshotString(item["status"] ?? item["status_title"]) ?? ""
            let id = snapshotString(item["id"]) ?? generatedID(fields: [String(describing: item)])
            let deleted = item["deleted_at"] != nil && !(item["deleted_at"] is NSNull)
                || snapshotBool(item["deleted"] ?? item["is_deleted"])
                || status.lowercased().contains("deleted") || status.lowercased().contains("видален")
            rows.append(.init(id: id, date: date, kind: kind, category: category, amount: abs(amount),
                              currency: (snapshotString(item["currency"] ?? item["currency_code"] ?? item["_account_currency"]) ?? "UAH").uppercased(),
                              person: snapshotString(item["employee_name"] ?? item["author"]) ?? employeeNames[employeeID] ?? "",
                              counterparty: snapshotString(item["counterparty"] ?? item["client_title"] ?? item["client"] ?? item["organization"]) ?? contactNames[contactID] ?? "",
                              document: snapshotString(relatedDocument) ?? "", status: status, note: description,
                              account: snapshotString(item["_account_title"] ?? item["account_title"] ?? item["account_name"]) ?? "", deleted: deleted))
        }
        return ParseResult(rows: rows, rejectedRows: rejected)
    }

    private static func decodeRows(_ data: Data?) -> [[String: Any]] {
        guard let data else { return [] }
        return (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [[String: Any]] ?? []
    }

    private static func nameIndex(_ records: [[String: Any]]) -> [String: String] {
        Dictionary(records.compactMap { item -> (String, String)? in
            guard let id = snapshotString(item["id"]) else { return nil }
            let name = snapshotString(item["title"] ?? item["name"])
                ?? [snapshotString(item["first_name"]), snapshotString(item["last_name"])].compactMap { $0 }.joined(separator: " ")
            return name.isEmpty ? nil : (id, name)
        }, uniquingKeysWith: { first, _ in first })
    }

    private static func snapshotString(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        if let object = value as? [String: Any] { return snapshotString(object["title"] ?? object["name"] ?? object["number"] ?? object["id"]) }
        return nil
    }

    private static func snapshotBool(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return ["1", "true", "yes", "так", "deleted"].contains(text.lowercased()) }
        return false
    }

    static func parse(_ text: String) -> [AuditRow] {
        parseDetailed(text).rows
    }

    static func parseDetailed(_ source: String) -> ParseResult {
        let text = source.hasPrefix("\u{feff}") ? String(source.dropFirst()) : source
        let delimiter = detectDelimiter(text)
        let records = parseRecords(text, delimiter: delimiter)
        guard let rawHeaders = records.first else { return ParseResult(rows: [], rejectedRows: 0) }
        let headers = rawHeaders.map(normalize)
        guard headers.contains(where: { ["amount", "сума", "сумма", "total", "amount value"].contains($0) }) else {
            return ParseResult(rows: [], rejectedRows: max(records.count - 1, 0))
        }
        let aliases: [String: [String]] = [
            "id": ["id", "transaction id", "номер", "№"],
            "date": ["date", "дата", "created at", "created", "transaction date", "payment date"],
            "type": ["type", "тип", "вид", "operation", "operation type", "напрям", "direction"],
            "category": ["category", "категорія", "категория", "стаття", "статья", "cashflow item", "cashflow item title"],
            "amount": ["amount", "сума", "сумма", "total", "amount value"],
            "currency": ["currency", "валюта", "валютa"],
            "person": ["person", "employee", "майстер", "працівник", "автор", "operator"],
            "account": ["account", "рахунок", "рахунок назва", "каса", "account title"],
            "counterparty": ["counterparty", "контрагент", "отримувач", "постачальник", "recipient", "client"],
            "document": ["document", "документ", "накладна", "order", "замовлення", "related document"],
            "status": ["status", "статус"],
            "note": ["note", "коментар", "опис", "description", "comment"],
            "deleted": ["deleted", "is deleted", "видалено", "видалений"]
        ]
        func field(_ fields: [String], _ key: String) -> String {
            guard let names = aliases[key], let index = headers.firstIndex(where: { names.contains($0) }), index < fields.count else { return "" }
            return fields[index].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var parsed: [AuditRow] = []
        var rejected = 0
        for fields in records.dropFirst() where fields.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            let rawAmount = field(fields, "amount")
            let dateText = field(fields, "date")
            guard let amount = parseAmount(rawAmount), amount != 0, let date = parseDate(dateText) else {
                rejected += 1
                continue
            }
            let typeText = field(fields, "type")
            let category = field(fields, "category")
            let note = field(fields, "note")
            let normalizedType = normalize(typeText)
            let movementText = normalize([typeText, category, note].joined(separator: " "))
            let kind: AuditKind
            if isTransferText(movementText) { kind = .transfer }
            else if ["income", "надходження", "дохід", "прихід", "доход"].contains(where: { normalizedType.contains($0) }) { kind = .income }
            else { kind = .expense }

            let id = field(fields, "id")
            let stableID = id.isEmpty ? generatedID(fields: fields) : id
            let status = field(fields, "status")
            let deletedText = normalize(field(fields, "deleted"))
            let normalizedStatus = normalize(status)
            let deleted = ["true", "1", "yes", "так", "deleted", "видалено", "видалений"].contains(deletedText)
                || normalizedStatus.contains("deleted") || normalizedStatus.contains("видален")
            let currency = field(fields, "currency")
            parsed.append(.init(id: stableID, date: date, kind: kind, category: category, amount: abs(amount),
                                currency: currency.isEmpty ? "UAH" : currency.uppercased(), person: field(fields, "person"),
                                counterparty: field(fields, "counterparty"), document: field(fields, "document"),
                                status: status, note: note, account: field(fields, "account"), deleted: deleted))
        }
        return ParseResult(rows: parsed, rejectedRows: rejected)
    }

    static func escape(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func parseDate(_ value: String) -> Date? {
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        let formats = ["yyyy-MM-dd", "dd.MM.yyyy", "dd/MM/yyyy", "yyyy-MM-dd HH:mm:ss", "dd.MM.yyyy HH:mm:ss", "dd/MM/yyyy HH:mm:ss"]
        for format in formats {
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.isLenient = false; formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    static func parseAmount(_ source: String) -> Double? {
        var value = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let parenthesized = value.hasPrefix("(") && value.hasSuffix(")")
        value = value.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
        value = value.replacingOccurrences(of: "−", with: "-")
        value = value.filter { $0.isNumber || $0 == "," || $0 == "." || $0 == "-" || $0 == "+" }
        guard !value.isEmpty else { return nil }
        let comma = value.lastIndex(of: ",")
        let dot = value.lastIndex(of: ".")
        var decimalSeparator: Character?
        if let comma, let dot { decimalSeparator = comma > dot ? "," : "." }
        else if comma != nil || dot != nil {
            let separator: Character = comma != nil ? "," : "."
            let occurrences = value.filter { $0 == separator }.count
            let fractionDigits = value.split(separator: separator, omittingEmptySubsequences: false).last?.count ?? 0
            if occurrences == 1 && (fractionDigits == 1 || fractionDigits == 2) { decimalSeparator = separator }
        }
        var normalized = ""
        for char in value {
            if char.isNumber || char == "-" || char == "+" { normalized.append(char) }
            else if char == decimalSeparator { normalized.append(".") }
        }
        guard var amount = Double(normalized), amount.isFinite else { return nil }
        if parenthesized { amount = -abs(amount) }
        return amount
    }

    private static func detectDelimiter(_ text: String) -> Character {
        var firstRecord = ""
        var quoted = false
        var iterator = text.makeIterator()
        while let char = iterator.next() {
            if char == "\"" { quoted.toggle() }
            if (char == "\n" || char == "\r") && !quoted { break }
            firstRecord.append(char)
        }
        func count(_ delimiter: Character) -> Int {
            var total = 0, insideQuotes = false
            for char in firstRecord {
                if char == "\"" { insideQuotes.toggle() }
                else if char == delimiter && !insideQuotes { total += 1 }
            }
            return total
        }
        return count(";") > count(",") ? ";" : ","
    }

    private static func parseRecords(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var fields: [String] = []
        var cell = ""
        var quoted = false
        var iterator = text.makeIterator()
        while let char = iterator.next() {
            if char == "\"" {
                if quoted {
                    var lookahead = iterator
                    if lookahead.next() == "\"" { _ = iterator.next(); cell.append("\"") }
                    else { quoted = false }
                } else if cell.isEmpty { quoted = true }
                else { cell.append(char) }
            } else if char == delimiter && !quoted {
                fields.append(cell); cell = ""
            } else if (char == "\n" || char == "\r") && !quoted {
                if char == "\r" { var lookahead = iterator; if lookahead.next() == "\n" { _ = iterator.next() } }
                fields.append(cell); cell = ""
                if fields.contains(where: { !$0.isEmpty }) { rows.append(fields) }
                fields = []
            } else { cell.append(char) }
        }
        fields.append(cell)
        if fields.contains(where: { !$0.isEmpty }) { rows.append(fields) }
        return rows
    }

    private static func isTransferText(_ value: String) -> Bool {
        ["transfer", "переказ", "перевод", "переміщ", "перемещ", "між рахунками", "между счетами", "between accounts"]
            .contains(where: { value.contains($0) })
    }

    private static func generatedID(fields: [String]) -> String {
        let source = fields.joined(separator: "\u{1f}")
        let hash = SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
        return "csv-\(hash.prefix(24))"
    }
}
