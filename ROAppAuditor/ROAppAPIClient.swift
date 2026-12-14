import Foundation
import Security
import CryptoKit

struct APIEndpointStatus: Identifiable, Codable {
    var id: String { name }
    let name: String
    let path: String
    var status: String
    var records: Int
    var requests: Int
    var error: String?
}

struct ROAppSyncResult {
    let rows: [AuditRow]
    let statuses: [APIEndpointStatus]
    let snapshotDirectory: URL
    let fetchedAt: Date
    let isComplete: Bool
}

enum APIKeychain {
    private static let service = "pro.apexautolab.roappauditor"
    private static let account = "roapp-api-key"

    static func read() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ key: String) throws {
        let data = Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            update.forEach { insert[$0.key] = $0.value }
            let addStatus = SecItemAdd(insert as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw APIKeyError.keychain(addStatus) }
        } else if status != errSecSuccess {
            throw APIKeyError.keychain(status)
        }
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum APIKeyError: LocalizedError {
    case keychain(OSStatus)
    case unauthorized
    case forbidden
    case noFinanceAccounts
    case localPersistence

    var errorDescription: String? {
        switch self {
        case .keychain(let status): "Не вдалося зберегти ключ у Keychain (код \(status))."
        case .unauthorized: "RO App відхилив ключ (HTTP 401). Перевірте ключ у RO App → Налаштування → API."
        case .forbidden: "Ключ розпізнано, але доступ до перевірочних даних заборонено (HTTP 403). Перевірте права співробітника."
        case .noFinanceAccounts: "Ключ працює, але API не повернув фінансових рахунків. Перевірте доступ до фінансів у RO App."
        case .localPersistence: "Не вдалося зберегти фінансові операції на цьому iPhone. Перевірте вільне місце; отримані сторінки залишилися для продовження."
        }
    }
}

private struct SyncCheckpointManifest: Codable {
    var startedAt = Date()
    var updatedAt = Date()
    var pageCounts: [String: Int] = [:]
    var recordCounts: [String: Int] = [:]
    var completedWork: Set<String> = []
    var endpointStatuses: [APIEndpointStatus] = []
    var totalRequests = 0
}

private final class SyncCheckpoint {
    let directory: URL
    let resumed: Bool
    private let manifestURL: URL
    private var manifest: SyncCheckpointManifest
    private let fileManager = FileManager.default

    private init(directory: URL, resumed: Bool, manifest: SyncCheckpointManifest) {
        self.directory = directory
        self.resumed = resumed
        self.manifest = manifest
        self.manifestURL = directory.appendingPathComponent("meta/sync_checkpoint.json")
    }

    static func open(directoryName: String = "ROApp_Audit_In_Progress") throws -> SyncCheckpoint {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let root = documents.appendingPathComponent("RO Auditor", isDirectory: true)
        let active = root.appendingPathComponent(directoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        if FileManager.default.fileExists(atPath: active.path) {
            let manifestURL = active.appendingPathComponent("meta/sync_checkpoint.json")
            if let data = try? Data(contentsOf: manifestURL),
               let manifest = try? JSONDecoder().decode(SyncCheckpointManifest.self, from: data) {
                return SyncCheckpoint(directory: active, resumed: true, manifest: manifest)
            }
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: manifestURL.path])
        }

        try FileManager.default.createDirectory(at: active, withIntermediateDirectories: true)
        let checkpoint = SyncCheckpoint(directory: active, resumed: false, manifest: SyncCheckpointManifest())
        try checkpoint.saveManifest()
        return checkpoint
    }

    static func incompleteSummary(directoryName: String = "ROApp_Audit_In_Progress") -> String? {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = documents.appendingPathComponent("RO Auditor/\(directoryName)/meta/sync_checkpoint.json")
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(SyncCheckpointManifest.self, from: data) else { return nil }
        let pages = state.pageCounts.values.reduce(0, +)
        return "Знайдено незавершене завантаження: \(pages) сторінок уже збережено. Повторний запуск продовжить його."
    }

    func isComplete(_ key: String) -> Bool { manifest.completedWork.contains(key) }
    func status(for key: String) -> APIEndpointStatus? { manifest.endpointStatuses.first { $0.name == key } }
    func savedRecordCount(name: String) -> Int { manifest.recordCounts[name] ?? 0 }
    func manifestPageCount(name: String) -> Int { manifest.pageCounts[name] ?? 0 }
    var endpointStatuses: [APIEndpointStatus] { manifest.endpointStatuses }
    var totalRequests: Int { manifest.totalRequests }

    func rawURL(_ relativePath: String) -> URL {
        relativePath.split(separator: "/").reduce(directory) { $0.appendingPathComponent(String($1)) }
    }

    func hasRawFile(_ relativePath: String) -> Bool { fileManager.fileExists(atPath: rawURL(relativePath).path) }

    func readRaw(_ relativePath: String) throws -> Data {
        try Data(contentsOf: rawURL(relativePath))
    }

    func saveRaw(_ relativePath: String, data: Data) throws {
        let url = rawURL(relativePath)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    func savedPageCount(name: String) -> Int {
        var count = 0
        while hasRawFile(pagePath(name: name, page: count + 1)) { count += 1 }
        return count
    }

    func pagePath(name: String, page: Int) -> String {
        "raw/\(name)/page_\(String(format: "%06d", page)).json"
    }

    func savePageProgress(name: String, page: Int, totalRecords: Int, requests: Int) throws {
        manifest.pageCounts[name] = max(manifest.pageCounts[name] ?? 0, page)
        manifest.recordCounts[name] = totalRecords
        manifest.totalRequests = requests
        try saveManifest()
    }

    func saveStatus(_ status: APIEndpointStatus, completed: Bool, requests: Int) throws {
        manifest.endpointStatuses.removeAll { $0.name == status.name }
        manifest.endpointStatuses.append(status)
        if completed { manifest.completedWork.insert(status.name) }
        else { manifest.completedWork.remove(status.name) }
        manifest.totalRequests = requests
        try saveManifest()
    }

    func updateRequestCount(_ requests: Int) throws {
        manifest.totalRequests = requests
        try saveManifest()
    }

    func finalize(completed: Bool, statuses: [APIEndpointStatus], requests: Int) throws -> URL {
        manifest.endpointStatuses = statuses
        manifest.totalRequests = requests
        try saveManifest()

        let statusRows: [[String: Any]] = statuses.map {
            ["name": $0.name, "path": $0.path, "status": $0.status, "records": $0.records,
             "requests": $0.requests, "error": $0.error ?? ""]
        }
        let metaDirectory = directory.appendingPathComponent("meta", isDirectory: true)
        try fileManager.createDirectory(at: metaDirectory, withIntermediateDirectories: true)
        try encode(statusRows).write(to: metaDirectory.appendingPathComponent("endpoint_status.json"), options: .atomic)
        let snapshotManifest: [String: Any] = [
            "created_at_utc": ISO8601DateFormatter().string(from: manifest.startedAt),
            "updated_at_utc": ISO8601DateFormatter().string(from: .now),
            "read_only": true, "api_key_saved": false, "api_base": "https://api.roapp.io/v2",
            "request_count": requests, "complete": completed,
            "endpoint_results": statusRows
        ]
        try encode(snapshotManifest).write(to: metaDirectory.appendingPathComponent("manifest.json"), options: .atomic)

        guard completed else { return directory }
        try writeHashManifest()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let root = directory.deletingLastPathComponent()
        var destination = root.appendingPathComponent("ROApp_Audit_\(formatter.string(from: manifest.startedAt))", isDirectory: true)
        var suffix = 2
        while fileManager.fileExists(atPath: destination.path) {
            destination = root.appendingPathComponent("ROApp_Audit_\(formatter.string(from: manifest.startedAt))_\(suffix)", isDirectory: true)
            suffix += 1
        }
        try fileManager.moveItem(at: directory, to: destination)
        return destination
    }

    private func writeHashManifest() throws {
        guard let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        var hashes: [[String: Any]] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.lastPathComponent != "sha256_manifest.json",
                  let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]), values.isRegularFile == true,
                  let data = try? Data(contentsOf: fileURL) else { continue }
            let relative = String(fileURL.path.dropFirst(directory.path.count + 1))
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            hashes.append(["file": relative, "sha256": digest, "size_bytes": data.count])
        }
        try encode(hashes).write(to: directory.appendingPathComponent("meta/sha256_manifest.json"), options: .atomic)
    }

    private func saveManifest() throws {
        manifest.updatedAt = .now
        try fileManager.createDirectory(at: manifestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(manifest).write(to: manifestURL, options: .atomic)
    }

    private func encode(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])) ?? Data("[]".utf8)
    }
}

@MainActor
final class ROAppAPIClient {
    private let baseURL = URL(string: "https://api.roapp.io/v2")!
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration)
    }()
    private var lastRequestAt: Date?
    private var statuses: [APIEndpointStatus] = []
    private var totalRequests = 0
    private var checkpoint: SyncCheckpoint?

    private struct Endpoint {
        let name: String
        let path: String
        let paginated: Bool
    }

    private struct PageResult {
        let records: [[String: Any]]
        let pages: Int
        let error: String?
        let complete: Bool
        let recordCount: Int
    }

    static func incompleteSyncSummary() -> String? { SyncCheckpoint.incompleteSummary() }
    static func incompleteFinanceSyncSummary() -> String? { SyncCheckpoint.incompleteSummary(directoryName: "ROApp_Finance_In_Progress") }
    var currentStatuses: [APIEndpointStatus] { statuses }
    var activeSnapshotDirectory: URL? { checkpoint?.directory }

    func sync(apiKey: String,
              fullArchive: Bool = false,
              progress: @escaping @MainActor (String, Double) -> Void,
              financeRowsDidUpdate: @escaping @MainActor ([AuditRow]) -> Bool) async throws -> ROAppSyncResult {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw APIKeyError.unauthorized }
        let checkpoint = try SyncCheckpoint.open(directoryName: fullArchive ? "ROApp_Audit_In_Progress" : "ROApp_Finance_In_Progress")
        self.checkpoint = checkpoint
        statuses = checkpoint.endpointStatuses
        totalRequests = checkpoint.totalRequests

        progress(checkpoint.resumed ? "Продовжую збережене завантаження…" : "Перевіряю ключ RO App…", 0.02)
        let auth = try await get(path: "/finance/cashflow-categories", key: key)
        if auth.status == 401 { throw APIKeyError.unauthorized }
        if auth.status == 403 {
            let fallback = try await get(path: "/orders", query: ["page": "1"], key: key)
            if fallback.status == 401 { throw APIKeyError.unauthorized }
            if fallback.status == 403 { throw APIKeyError.forbidden }
        }
        try checkpoint.saveRaw("raw/_auth_probe.json", data: auth.data)
        try checkpoint.updateRequestCount(totalRequests)

        let allEndpoints: [Endpoint] = [
            .init(name: "company", path: "/company", paginated: false),
            .init(name: "company_locations", path: "/company/locations", paginated: false),
            .init(name: "company_employees", path: "/company/employees", paginated: false),
            .init(name: "finance_cashflow_categories", path: "/finance/cashflow-categories", paginated: false),
            .init(name: "finance_accounts", path: "/finance/accounts", paginated: false),
            .init(name: "orders", path: "/orders", paginated: true),
            .init(name: "order_statuses", path: "/orders/statuses", paginated: false),
            .init(name: "order_types", path: "/orders/types", paginated: false),
            .init(name: "estimates", path: "/estimates", paginated: true),
            .init(name: "estimate_types", path: "/estimates/types", paginated: false),
            .init(name: "bookings", path: "/bookings", paginated: true),
            .init(name: "sales", path: "/sales", paginated: true),
            .init(name: "refunds", path: "/finance/refunds", paginated: true),
            .init(name: "invoices", path: "/invoices", paginated: true),
            .init(name: "people", path: "/contacts/people", paginated: true),
            .init(name: "people_custom_fields", path: "/contacts/people/custom-fields", paginated: false),
            .init(name: "organizations", path: "/contacts/organizations", paginated: true),
            .init(name: "organizations_custom_fields", path: "/contacts/organizations/custom-fields", paginated: false),
            .init(name: "products", path: "/catalog/products", paginated: true),
            .init(name: "product_categories", path: "/catalog/products/categories", paginated: false),
            .init(name: "services", path: "/catalog/services", paginated: true),
            .init(name: "service_categories", path: "/catalog/services/categories", paginated: false),
            .init(name: "bundles", path: "/catalog/bundles", paginated: true),
            .init(name: "leads_inquiries", path: "/inquiries", paginated: true)
        ]
        let financeEndpoints: [Endpoint] = [
            .init(name: "company_employees", path: "/company/employees", paginated: false),
            .init(name: "finance_cashflow_categories", path: "/finance/cashflow-categories", paginated: false),
            .init(name: "finance_accounts", path: "/finance/accounts", paginated: false)
        ]
        let endpoints = fullArchive ? allEndpoints : financeEndpoints
        let optionalSets: [(String, [String])] = fullArchive
            ? [("company_taxes", ["/company/taxes", "/taxes"]), ("company_legal_entities", ["/company/legal-entities", "/company/legal_entities"])]
            : []
        let retained = fullArchive
            ? Set(["company", "company_employees", "finance_cashflow_categories", "finance_accounts", "orders", "estimates", "sales", "refunds", "invoices", "people", "organizations"])
            : Set(["company_employees", "finance_cashflow_categories", "finance_accounts"])
        var datasets: [String: [[String: Any]]] = [:]
        var transactions: [[String: Any]] = []
        let financeAccountsIndex = endpoints.firstIndex { $0.name == "finance_accounts" } ?? 0

        for (index, endpoint) in endpoints.enumerated() {
            let start: Double
            let stageWidth: Double
            if index <= financeAccountsIndex {
                let count = Double(max(financeAccountsIndex + 1, 1))
                start = 0.04 + 0.18 * Double(index) / count
                stageWidth = 0.18 / count
            } else {
                let count = Double(max(endpoints.count - financeAccountsIndex - 1, 1))
                start = 0.60 + 0.14 * Double(index - financeAccountsIndex - 1) / count
                stageWidth = 0.14 / count
            }
            progress(checkpoint.isComplete(endpoint.name) ? "Відновлюю \(endpoint.name) зі збережених сторінок…" : "Завантажую \(endpoint.name)…", start)
            let records: [[String: Any]]
            if endpoint.paginated {
                let page = try await fetchPages(name: endpoint.name, path: endpoint.path, key: key, retainRecords: retained.contains(endpoint.name)) { message, fraction in
                    progress(message, start + stageWidth * fraction)
                }
                records = page.records
                let definitiveClientError = page.pages == 0 && isDefinitiveUnavailable(page.error)
                let status = APIEndpointStatus(name: endpoint.name, path: endpoint.path,
                                               status: page.complete ? "ok" : definitiveClientError ? "unavailable" : "partial",
                                               records: page.recordCount, requests: page.pages, error: page.error)
                try saveStatus(status, completed: page.complete || definitiveClientError, checkpoint: checkpoint)
            } else if checkpoint.isComplete(endpoint.name), checkpoint.hasRawFile("raw/\(safe(endpoint.name))/response.json") {
                let data = try checkpoint.readRaw("raw/\(safe(endpoint.name))/response.json")
                let object = await Self.decodeJSON(data)
                let savedStatus = checkpoint.status(for: endpoint.name)
                records = savedStatus?.status == "ok" ? extractRecords(object, allowObject: true) : []
                if let savedStatus { upsertStatus(savedStatus) }
            } else if endpoint.name == "finance_cashflow_categories", auth.status == 200 {
                try checkpoint.saveRaw("raw/\(safe(endpoint.name))/response.json", data: auth.data)
                records = extractRecords(auth.object, allowObject: true)
                let status = APIEndpointStatus(name: endpoint.name, path: endpoint.path, status: "ok", records: records.count, requests: 0, error: nil)
                try saveStatus(status, completed: true, checkpoint: checkpoint)
            } else {
                let response = try await get(path: endpoint.path, key: key)
                try checkpoint.saveRaw("raw/\(safe(endpoint.name))/response.json", data: response.data)
                records = response.status == 200 ? extractRecords(response.object, allowObject: true) : []
                let statusCode = response.status
                let status = APIEndpointStatus(name: endpoint.name, path: endpoint.path,
                                               status: statusCode == 200 ? "ok" : statusCode >= 500 || statusCode == 429 ? "partial" : "unavailable",
                                               records: records.count, requests: 1, error: statusCode == 200 ? nil : "HTTP \(statusCode)")
                try saveStatus(status, completed: statusCode < 500 && statusCode != 429, checkpoint: checkpoint)
            }
            if retained.contains(endpoint.name) { datasets[endpoint.name] = records }
            // Persist the financial result as soon as accounts arrive. The large
            // catalog and thousands of document detail requests run afterwards.
            if endpoint.name == "finance_accounts" {
                transactions = try await fetchFinanceTransactions(accounts: records, key: key) { text, fraction in
                    progress(text, 0.25 + 0.35 * fraction)
                }
                if records.isEmpty {
                    let status = APIEndpointStatus(name: "finance_transactions", path: "/finance/accounts/{id}/transactions", status: "unavailable", records: 0, requests: 0, error: "No accessible finance accounts")
                    try saveStatus(status, completed: true, checkpoint: checkpoint)
                }
                let earlyRows = transactions.compactMap { makeAuditRow($0, contacts: [:], employees: buildEmployeeNames(datasets["company_employees"] ?? []), categories: buildCategoryNames(datasets["finance_cashflow_categories"] ?? [])) }
                guard financeRowsDidUpdate(earlyRows) else { throw APIKeyError.localPersistence }
                progress("\(earlyRows.count) фінансових операцій уже збережено на iPhone. Продовжую завантаження решти даних…", 0.60)
            }
            progress("Завантажено \(endpoint.name)", start + stageWidth)
        }

        for (index, (name, paths)) in optionalSets.enumerated() {
            progress(checkpoint.isComplete(name) ? "Відновлюю \(name)…" : "Перевіряю додатковий набір \(name)…", 0.75 + 0.02 * Double(index) / Double(optionalSets.count))
            if checkpoint.isComplete(name), let status = checkpoint.status(for: name) {
                upsertStatus(status)
            } else {
                var found = false
                var lastError: String?
                var lastCode = 404
                var recordCount = 0
                var usedPath = paths.joined(separator: " | ")
                for path in paths {
                    let response = try await get(path: path, key: key)
                    try checkpoint.saveRaw("raw/\(safe(name))/candidate_\(safe(path)).json", data: response.data)
                    lastCode = response.status
                    if response.status == 200 {
                        let records = extractRecords(response.object)
                        datasets[name] = records
                        recordCount = records.count
                        usedPath = path
                        lastError = nil
                        found = true
                        break
                    }
                    lastError = "HTTP \(response.status)"
                    if response.status >= 500 || response.status == 429 { break }
                }
                let status = APIEndpointStatus(name: name, path: usedPath,
                                               status: found ? "ok" : lastCode >= 500 || lastCode == 429 ? "partial" : "unavailable",
                                               records: recordCount, requests: paths.count, error: lastError)
                try saveStatus(status, completed: found || (lastCode < 500 && lastCode != 429), checkpoint: checkpoint)
            }
            progress("Перевірено \(name)", 0.75 + 0.02 * Double(index + 1) / Double(optionalSets.count))
        }

        progress("Фінанси збережені; готую деталізацію звіту…", 0.78)
        let accounts = datasets["finance_accounts"] ?? []
        if accounts.isEmpty {
            let status = APIEndpointStatus(name: "finance_transactions", path: "/finance/accounts/{id}/transactions", status: "unavailable", records: 0, requests: 0, error: "No accessible finance accounts")
            try saveStatus(status, completed: true, checkpoint: checkpoint)
        }
        try checkpoint.saveRaw("combined_json/finance_transactions.json", data: jsonData(transactions))

        let contacts = (datasets["people"] ?? []) + (datasets["organizations"] ?? [])
        let contactNames = Dictionary(contacts.compactMap { item -> (String, String)? in
            guard let id = string(item["id"]) else { return nil }
            let name = string(item["title"]) ?? string(item["name"]) ?? [string(item["first_name"]), string(item["last_name"])].compactMap { $0 }.joined(separator: " ")
            return name.isEmpty ? nil : (id, name)
        }, uniquingKeysWith: { first, _ in first })
        let employeeNames = Dictionary((datasets["company_employees"] ?? []).compactMap { item -> (String, String)? in
            guard let id = string(item["id"]) else { return nil }
            let name = string(item["title"]) ?? string(item["name"]) ?? [string(item["first_name"]), string(item["last_name"])].compactMap { $0 }.joined(separator: " ")
            guard !name.isEmpty else { return nil }
            return (id, name)
        }, uniquingKeysWith: { first, _ in first })
        let categoryNames = Dictionary((datasets["finance_cashflow_categories"] ?? []).compactMap { item -> (String, String)? in
            guard let id = string(item["id"]), let title = string(item["title"]) ?? string(item["name"]) else { return nil }
            return (id, title)
        }, uniquingKeysWith: { first, _ in first })
        let rows = transactions.compactMap { makeAuditRow($0, contacts: contactNames, employees: employeeNames, categories: categoryNames) }
        guard financeRowsDidUpdate(rows) else { throw APIKeyError.localPersistence }
        progress("Фінансові операції вже збережені на iPhone. Довантажую деталі та каталог…", 0.80)

        let allChildTasks: [(String, [[String: Any]], String)] = [
            ("order_items", datasets["orders"] ?? [], "/orders/{id}/items"),
            ("estimate_items", datasets["estimates"] ?? [], "/estimates/{id}/items"),
            ("invoice_items", datasets["invoices"] ?? [], "/invoices/{id}/items"),
            ("sale_details", datasets["sales"] ?? [], "/sales/{id}"),
            ("refund_details", datasets["refunds"] ?? [], "/finance/refunds/{id}"),
            ("refund_items", datasets["refunds"] ?? [], "/finance/refunds/{id}/items")
        ]
        let childTasks = fullArchive ? allChildTasks : []
        for (index, task) in childTasks.enumerated() {
            let base = 0.82 + 0.16 * Double(index) / Double(childTasks.count)
            if checkpoint.isComplete(task.0), let status = checkpoint.status(for: task.0) {
                upsertStatus(status)
            } else {
                let status = try await pullChildren(name: task.0, parents: task.1, parentPath: task.2, key: key, checkpoint: checkpoint) { text, fraction in
                    progress(text, base + 0.16 * fraction / Double(childTasks.count))
                }
                try saveStatus(status, completed: status.status != "partial", checkpoint: checkpoint)
            }
            progress("Завершено \(task.0)", 0.82 + 0.16 * Double(index + 1) / Double(childTasks.count))
        }

        try checkpoint.saveRaw("combined_json/company.json", data: jsonData(datasets["company"] ?? []))
        try checkpoint.saveRaw("combined_json/finance_accounts.json", data: jsonData(accounts))
        let isComplete = !statuses.contains { $0.status == "partial" }
        let snapshot = try checkpoint.finalize(completed: isComplete, statuses: statuses, requests: totalRequests)
        progress(isComplete
                 ? (fullArchive ? "Готово: \(transactions.count) фінансових транзакцій. Повний архів збережено." : "Фінанси оновлено: \(transactions.count) транзакцій. Повний архів не перезавантажувався.")
                 : "Дані збережені частково. Наступний запуск продовжить із контрольної точки.", isComplete ? 1.0 : 0.99)
        return ROAppSyncResult(rows: rows, statuses: statuses, snapshotDirectory: snapshot, fetchedAt: .now, isComplete: isComplete)
    }

    private func fetchPages(name: String, path: String, key: String, retainRecords: Bool,
                            progress: (@MainActor (String, Double) -> Void)? = nil) async throws -> PageResult {
        guard let checkpoint else { throw URLError(.cannotWriteToFile) }
        var all: [[String: Any]] = []
        var pageCount = checkpoint.savedPageCount(name: safe(name))
        var totalRecordCount = checkpoint.savedRecordCount(name: safe(name))
        let manifestedPages = checkpoint.manifestPageCount(name: safe(name))
        var expectedPages: Int?
        var expectedCount: Int?

        if retainRecords && pageCount > 0 {
            for page in 1...pageCount {
                let data = try checkpoint.readRaw(checkpoint.pagePath(name: safe(name), page: page))
                let object = await Self.decodeJSON(data)
                let records = extractRecords(object)
                all.append(contentsOf: records)
                if page > manifestedPages { totalRecordCount += records.count }
            }
        } else if pageCount > manifestedPages {
            for page in (manifestedPages + 1)...pageCount {
                let data = try checkpoint.readRaw(checkpoint.pagePath(name: safe(name), page: page))
                let object = await Self.decodeJSON(data)
                totalRecordCount += extractRecords(object).count
            }
        }
        if pageCount > manifestedPages {
            try checkpoint.savePageProgress(name: safe(name), page: pageCount, totalRecords: totalRecordCount, requests: totalRequests)
        }

        if checkpoint.isComplete(name) {
            let saved = checkpoint.status(for: name)
            return PageResult(records: all, pages: pageCount, error: saved?.error,
                              complete: saved?.status == "ok", recordCount: totalRecordCount)
        }

        var error: String?
        var complete = false
        var page = pageCount + 1
        while page <= 100_000 {
            try Task.checkCancellation()
            let response = try await get(path: path, query: ["page": String(page)], key: key)
            if response.status != 200 {
                error = "HTTP \(response.status)"
                try checkpoint.saveRaw("raw/\(safe(name))/error_page_\(String(format: "%06d", page)).json", data: response.data)
                break
            }
            let relativePath = checkpoint.pagePath(name: safe(name), page: page)
            try checkpoint.saveRaw(relativePath, data: response.data)
            let records = extractRecords(response.object)
            if retainRecords { all.append(contentsOf: records) }
            pageCount = page
            totalRecordCount += records.count
            if expectedPages == nil { expectedPages = integer(nested(response.object, ["paging", "total_pages"])) ?? integer(value(response.object, keys: ["total_pages", "pages", "page_count", "totalPages"])) }
            if expectedCount == nil { expectedCount = integer(nested(response.object, ["paging", "count"])) ?? integer(value(response.object, keys: ["count", "total", "total_count", "totalCount"])) }
            try checkpoint.savePageProgress(name: safe(name), page: page, totalRecords: totalRecordCount, requests: totalRequests)
            let estimatedPages = expectedPages ?? expectedCount.map { max(1, Int(ceil(Double($0) / 50.0))) }
            let fraction = estimatedPages.map { min(Double(pageCount) / Double(max($0, 1)), 0.96) }
                ?? min(0.12 + 0.18 * Double(pageCount), 0.78)
            progress?("\(name) · сторінка \(pageCount)\(estimatedPages.map { " з \($0)" } ?? "") · \(totalRequests) запитів · збережено", fraction)
            if records.isEmpty || (expectedPages.map { page >= $0 } ?? false) || (expectedCount.map { totalRecordCount >= $0 } ?? false) || (expectedPages == nil && expectedCount == nil && records.count < 50) {
                complete = true
                break
            }
            page += 1
        }
        return PageResult(records: all, pages: pageCount, error: error, complete: complete, recordCount: totalRecordCount)
    }

    private func pullChildren(name: String, parents: [[String: Any]], parentPath: String, key: String,
                              checkpoint: SyncCheckpoint,
                              progress: @MainActor (String, Double) -> Void) async throws -> APIEndpointStatus {
        guard !parents.isEmpty else {
            return APIEndpointStatus(name: name, path: parentPath, status: "ok", records: 0, requests: 0, error: nil)
        }
        var count = 0
        var errors: [String] = []
        var requests = 0
        for (index, parent) in parents.enumerated() {
            try Task.checkCancellation()
            guard let id = string(parent["id"]), !id.isEmpty else { continue }
            let relativePath = "raw/\(safe(name))/\(safe(id)).json"
            if checkpoint.hasRawFile(relativePath) {
                if let data = try? checkpoint.readRaw(relativePath) {
                    let object = await Self.decodeJSON(data)
                    count += extractRecords(object).count
                }
                progress("\(name) · відновлено \(index + 1) з \(parents.count) · збережено", Double(index + 1) / Double(parents.count))
                continue
            }
            progress("\(name) · запис \(index + 1) з \(parents.count) · \(totalRequests) запитів", Double(index) / Double(parents.count))
            let path = parentPath.replacingOccurrences(of: "{id}", with: id)
            do {
                let response = try await get(path: path, key: key)
                requests += 1
                if response.status == 200 || response.status == 404 {
                    try checkpoint.saveRaw(relativePath, data: response.data)
                    try checkpoint.updateRequestCount(totalRequests)
                    if response.status == 200 { count += extractRecords(response.object).count }
                } else {
                    errors.append("\(id): HTTP \(response.status)")
                    if response.status == 401 || response.status == 403 { break }
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                errors.append("\(id): \(error.localizedDescription)")
            }
            progress("\(name) · готово \(index + 1) з \(parents.count) · \(totalRequests) запитів · збережено", Double(index + 1) / Double(parents.count))
        }
        let status = APIEndpointStatus(name: name, path: parentPath, status: errors.isEmpty ? "ok" : "partial",
                                       records: count, requests: requests, error: errors.isEmpty ? nil : errors.prefix(3).joined(separator: "; "))
        progress("Завантажено \(name): \(parents.count)/\(parents.count)", 1.0)
        return status
    }

    private func upsertStatus(_ status: APIEndpointStatus) {
        statuses.removeAll { $0.name == status.name }
        statuses.append(status)
    }

    private func fetchFinanceTransactions(accounts: [[String: Any]], key: String,
                                          progress: @escaping @MainActor (String, Double) -> Void) async throws -> [[String: Any]] {
        guard let checkpoint else { throw URLError(.cannotWriteToFile) }
        var transactions: [[String: Any]] = []
        for (index, account) in accounts.enumerated() {
            guard let accountID = string(account["id"]), !accountID.isEmpty else { continue }
            let workKey = "finance_transactions_account_\(accountID)"
            let accountStart = Double(index) / Double(max(accounts.count, 1))
            let accountWidth = 1.0 / Double(max(accounts.count, 1))
            let accountTitle = string(account["title"]) ?? string(account["name"]) ?? ""
            let path = "/finance/accounts/\(accountID)/transactions"
            progress(checkpoint.isComplete(workKey) ? "Відновлюю транзакції рахунку \(index + 1) з \(accounts.count)…" : "Завантажую транзакції рахунку \(index + 1) з \(accounts.count)…", accountStart)
            let page = try await fetchPages(name: workKey, path: path, key: key, retainRecords: true) { message, fraction in
                progress(message, accountStart + accountWidth * fraction)
            }
            transactions += page.records.map { record in
                var copy = record
                copy["_account_id"] = accountID
                copy["_account_title"] = accountTitle
                copy["_account_currency"] = string(account["currency"]) ?? string(account["currency_code"]) ?? "UAH"
                return copy
            }
            let unavailable = page.pages == 0 && isDefinitiveUnavailable(page.error)
            let status = APIEndpointStatus(name: workKey, path: path,
                                           status: page.complete ? "ok" : unavailable ? "unavailable" : "partial",
                                           records: page.recordCount, requests: page.pages, error: page.error)
            try saveStatus(status, completed: page.complete || unavailable, checkpoint: checkpoint)
        }
        try checkpoint.saveRaw("combined_json/finance_transactions.json", data: jsonData(transactions))
        return transactions
    }

    private func buildEmployeeNames(_ records: [[String: Any]]) -> [String: String] {
        Dictionary(records.compactMap { item -> (String, String)? in
            guard let id = string(item["id"]) else { return nil }
            let name = string(item["title"]) ?? string(item["name"]) ?? [string(item["first_name"]), string(item["last_name"])].compactMap { $0 }.joined(separator: " ")
            return name.isEmpty ? nil : (id, name)
        }, uniquingKeysWith: { first, _ in first })
    }

    private func buildCategoryNames(_ records: [[String: Any]]) -> [String: String] {
        Dictionary(records.compactMap { item -> (String, String)? in
            guard let id = string(item["id"]), let title = string(item["title"]) ?? string(item["name"]) else { return nil }
            return (id, title)
        }, uniquingKeysWith: { first, _ in first })
    }

    private func saveStatus(_ status: APIEndpointStatus, completed: Bool, checkpoint: SyncCheckpoint) throws {
        upsertStatus(status)
        try checkpoint.saveStatus(status, completed: completed, requests: totalRequests)
    }

    private func isDefinitiveUnavailable(_ error: String?) -> Bool {
        guard let error, error.hasPrefix("HTTP "), let code = Int(error.dropFirst(5)) else { return false }
        return [401, 403, 404, 405, 410, 422].contains(code)
    }

    private struct Response {
        let status: Int
        let object: Any
        let data: Data
    }

    private func get(path: String, query: [String: String] = [:], key: String) async throws -> Response {
        var lastError: Error?
        for attempt in 1...5 {
            try Task.checkCancellation()
            try await waitForRateLimit()
            var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
            components.path = "/v2" + path
            if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
            var request = URLRequest(url: components.url!)
            request.httpMethod = "GET"
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("ROApp-Auditor-iOS/1.0", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await session.data(for: request)
                totalRequests += 1
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                if (http.statusCode == 429 || http.statusCode >= 500) && attempt < 5 {
                    let retry = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? pow(2.0, Double(attempt))
                    try await Task.sleep(nanoseconds: UInt64(max(retry, 1) * 1_000_000_000))
                    continue
                }
                let object = await Self.decodeJSON(data)
                return Response(status: http.statusCode, object: object, data: data)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                lastError = error
                if attempt < 5 { try? await Task.sleep(nanoseconds: UInt64(min(pow(2.0, Double(attempt)), 20) * 1_000_000_000)); continue }
            }
        }
        throw lastError ?? URLError(.cannotConnectToHost)
    }

    private func waitForRateLimit() async throws {
        if let lastRequestAt {
            let elapsed = Date().timeIntervalSince(lastRequestAt)
            if elapsed < 0.4 { try await Task.sleep(nanoseconds: UInt64((0.4 - elapsed) * 1_000_000_000)) }
        }
        try Task.checkCancellation()
        lastRequestAt = .now
    }

    private nonisolated static func decodeJSON(_ data: Data) async -> Any {
        await Task.detached(priority: .utility) {
            (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
                ?? ["_raw_text": String(data: data, encoding: .utf8) ?? ""]
        }.value
    }

    private func makeAuditRow(_ source: [String: Any], contacts: [String: String], employees: [String: String], categories: [String: String]) -> AuditRow? {
        let amount = number(value(source, keys: ["amount", "sum", "value", "total", "amount_value"]))
        guard let amount else { return nil }
        let flow = nested(source, ["cashflow_item"])
        let rawDirection = string(value(source, keys: ["type", "transaction_type", "operation_type", "direction"])) ?? ""
        let flowType = string(value(flow, keys: ["type", "direction"])) ?? ""
        let flowTitle = string(value(flow, keys: ["title", "name"])) ?? string(flow) ?? ""
        let description = string(value(source, keys: ["description", "comment", "note", "title"])) ?? ""
        let transferFlag = bool(value(source, keys: ["is_transfer", "internal_transfer", "is_internal_transfer"]))
        let fromAccountID = string(value(source, keys: ["from_account_id", "source_account_id", "transfer_from_account_id"]))
            ?? string(value(nested(source, ["transfer"]), keys: ["from_account_id", "source_account_id", "from_id"]))
        let toAccountID = string(value(source, keys: ["to_account_id", "destination_account_id", "transfer_to_account_id"]))
            ?? string(value(nested(source, ["transfer"]), keys: ["to_account_id", "destination_account_id", "to_id"]))
        let normalizedTransferText = [rawDirection, flowType, flowTitle, description]
            .joined(separator: " ").lowercased().folding(options: [.diacriticInsensitive], locale: Locale(identifier: "uk_UA"))
        let hasTransferAccountPair = fromAccountID != nil && toAccountID != nil && fromAccountID != toAccountID
        let kind: AuditKind
        if transferFlag || hasTransferAccountPair || ["transfer", "переказ", "перевод", "переміщ", "перемещ", "між рахунками", "между счетами", "between accounts"]
            .contains(where: { normalizedTransferText.contains($0) }) { kind = .transfer }
        else {
            let rawType = rawDirection.lowercased()
            let articleType = flowType.lowercased()
            if ["income", "receipt", "надход", "дохід", "приход", "доход"].contains(where: { rawType.contains($0) }) { kind = .income }
            else if ["expense", "витрат", "расход"].contains(where: { rawType.contains($0) }) { kind = .expense }
            else if ["income", "receipt", "надход", "дохід", "приход", "доход"].contains(where: { articleType.contains($0) }) { kind = .income }
            else { kind = .expense }
        }
        let dateValue = value(source, keys: ["date", "created_at", "transaction_date", "payment_date", "datetime"])
        guard let date = parseDate(dateValue) else { return nil }
        let contactID = string(value(source, keys: ["client_id", "contact_id", "organization_id"])) ?? ""
        let counterparty = string(value(source, keys: ["counterparty", "client", "client_title", "organization", "supplier", "recipient", "contact"]))
            ?? string(value(nested(source, ["client"]), keys: ["title", "name"]))
            ?? string(value(nested(source, ["organization"]), keys: ["title", "name"]))
            ?? contacts[contactID] ?? ""
        let documentValue = value(source, keys: ["related_document", "document", "order", "invoice", "document_number"])
        let document = string(value(documentValue, keys: ["number", "title", "id"])) ?? string(documentValue) ?? ""
        let cashflowTitle = flowTitle
        let categoryID = string(value(source, keys: ["category_id", "cashflow_category_id"])) ?? ""
        let rawCategory = cashflowTitle.isEmpty ? (categories[categoryID] ?? string(value(source, keys: ["category", "type_title", "transaction_type_title"])) ?? "") : cashflowTitle
        let categoryIsMissing = ["", "__unset__", "unset", "null", "none"].contains(rawCategory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        let category = categoryIsMissing ? (kind == .transfer ? "Внутрішнє переміщення" : "Без категорії") : rawCategory
        let currency = (string(value(source, keys: ["currency", "currency_code"])) ?? string(value(nested(source, ["account"]), keys: ["currency", "currency_code"])) ?? string(source["_account_currency"]) ?? "UAH").uppercased()
        let employeeID = string(value(source, keys: ["employee_id", "author_id", "user_id", "created_by_id"])) ?? ""
        let employee = string(value(nested(source, ["employee"]), keys: ["title", "name"]))
            ?? string(value(source, keys: ["employee_name", "author", "user", "employee_title"]))
            ?? employees[employeeID] ?? ""
        let account = string(source["_account_title"]) ?? string(value(source, keys: ["account_title", "account_name"])) ?? ""
        let note = description
        let status = string(value(source, keys: ["status", "status_title"])) ?? ""
        let deletedAt = value(source, keys: ["deleted_at"])
        let deleted = deletedAt != nil || bool(value(source, keys: ["deleted", "is_deleted", "isDeleted"])) || status.localizedCaseInsensitiveContains("deleted") || status.localizedCaseInsensitiveContains("видален")
        let id = string(source["id"]) ?? UUID().uuidString
        return AuditRow(id: id, date: date, kind: kind, category: category, amount: abs(amount), currency: currency, person: employee, counterparty: counterparty, document: document, status: deleted && status.isEmpty ? "Видалено" : status, note: note, account: account, deleted: deleted)
    }

    private func extractRecords(_ object: Any, allowObject: Bool = false) -> [[String: Any]] {
        if let array = object as? [[String: Any]] { return array }
        guard let dict = object as? [String: Any] else { return [] }
        for key in ["data", "items", "results", "records"] {
            if let value = dict[key] as? [[String: Any]] { return value }
            if let single = dict[key] as? [String: Any] { return [single] }
        }
        if allowObject && !dict.isEmpty { return [dict] }
        return []
    }

    private func nested(_ object: Any?, _ keys: [String]) -> Any? {
        var current = object
        for key in keys { current = value(current, keys: [key]) }
        return current
    }

    private func value(_ object: Any?, keys: [String]) -> Any? {
        guard let dict = object as? [String: Any] else { return object }
        for key in keys { if let value = dict[key], !(value is NSNull) { return value } }
        var normalized: [String: Any] = [:]
        for (key, value) in dict { normalized[key.lowercased().replacingOccurrences(of: "_", with: "")] = value }
        for key in keys {
            let normalizedKey = key.lowercased().replacingOccurrences(of: "_", with: "")
            if let value = normalized[normalizedKey], !(value is NSNull) { return value }
        }
        return nil
    }

    private func string(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        if let dict = value as? [String: Any] { return string(dict["title"]) ?? string(dict["name"]) ?? string(dict["number"]) ?? string(dict["id"]) }
        return nil
    }

    private func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let dict = value as? [String: Any] { return number(dict["amount"] ?? dict["value"] ?? dict["sum"]) }
        guard let text = value as? String else { return nil }
        return CSVImporter.parseAmount(text)
    }

    private func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) }
        return nil
    }

    private func bool(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return ["1", "true", "yes", "deleted"].contains(text.lowercased()) }
        return false
    }

    private func parseDate(_ value: Any?) -> Date? {
        if let numeric = value as? NSNumber, numeric.doubleValue > 1_000_000_000 { return Date(timeIntervalSince1970: numeric.doubleValue) }
        guard let value = string(value) else { return nil }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd", "dd.MM.yyyy", "dd/MM/yyyy"] {
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    private func safe(_ value: String) -> String { value.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }.reduce(into: "") { $0.append($1) } }
    private func jsonData(_ value: Any) -> Data { (try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])) ?? Data("[]".utf8) }
}

@MainActor
extension AuditStore {
    func saveAPIKey(_ key: String) {
        do {
            guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { notice = "Вставте API-ключ RO App."; return }
            try APIKeychain.save(key)
            apiKeyConfigured = true
            notice = "Ключ збережено в Keychain цього iPhone."
        } catch { notice = error.localizedDescription }
    }

    func removeAPIKey() {
        APIKeychain.delete()
        apiKeyConfigured = false
        notice = "API-ключ видалено з цього iPhone."
    }

    func syncFromROApp(fullArchive: Bool = false) async {
        guard !isSyncing else { return }
        guard let key = APIKeychain.read(), !key.isEmpty else { notice = "Спочатку збережіть API-ключ RO App у налаштуваннях."; return }
        let apiClient = ROAppAPIClient()
        isSyncing = true
        let resumable = fullArchive ? ROAppAPIClient.incompleteSyncSummary() != nil : ROAppAPIClient.incompleteFinanceSyncSummary() != nil
        apiProgress = resumable ? "Продовжую з останньої збереженої сторінки…" : "Готую з’єднання…"
        syncProgress = 0.0
        defer {
            isSyncing = false
            apiSyncTask = nil
            hasResumableSync = ROAppAPIClient.incompleteSyncSummary() != nil
        }
        do {
            let result = try await apiClient.sync(apiKey: key, fullArchive: fullArchive, progress: { [weak self] text, fraction in
                self?.apiProgress = text
                self?.syncProgress = min(max(fraction, self?.syncProgress ?? 0), 1)
            }, financeRowsDidUpdate: { [weak self] freshRows in
                guard let self else { return false }
                guard !freshRows.isEmpty else { return true }
                var byID = Dictionary(self.rows.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
                for row in freshRows { byID[row.id] = row }
                self.rows = byID.values.sorted { $0.date > $1.date }
                return self.persist()
            })
            endpointStatuses = result.statuses
            snapshotDirectory = result.snapshotDirectory.lastPathComponent
            hasResumableSync = fullArchive && !result.isComplete
            let financeAvailable = result.statuses.contains { $0.name.hasPrefix("finance_transactions_account_") && $0.status == "ok" }
            if result.isComplete {
                if !result.rows.isEmpty || financeAvailable { rows = result.rows }
                if financeAvailable { lastSyncDate = result.fetchedAt }
                persist()
                notice = result.isComplete
                    ? (fullArchive
                       ? "Повний архів API завантажено. Фінансові операції збережені; знімок у Files → На моєму iPhone → RO Auditor → \(snapshotDirectory ?? "")."
                       : "Фінанси оновлено. Великий каталог і деталізації архіву повторно не завантажувалися.")
                    : "Завантаження ще триває. Отримані дані збережені; повторний запуск продовжить його."
            } else {
                notice = "Завантаження завершилося частково. Фінансові операції вже збережені; повторне натискання продовжить незавершені набори без повторного завантаження готових сторінок."
            }
        } catch {
            endpointStatuses = apiClient.currentStatuses
            if let directory = apiClient.activeSnapshotDirectory { snapshotDirectory = directory.lastPathComponent }
            let explanation = error.localizedDescription
            notice = Task.isCancelled
                ? "Синхронізацію зупинено. Уже отримані сторінки залишилися збережені; наступний запуск продовжить завантаження."
                : "Синхронізація перервалася: \(explanation) Уже отримані сторінки збережені — запусти синхронізацію ще раз, щоб продовжити."
        }
    }
}
