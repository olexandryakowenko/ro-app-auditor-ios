import SwiftUI
import Charts
import UniformTypeIdentifiers
import UIKit

private enum AuditStyle {
    static let bg = Color(red: 0.08, green: 0.13, blue: 0.20)
    static let canvas = adaptive(dark: (0.055, 0.082, 0.125), light: (0.91, 0.93, 0.955))
    static let panel = adaptive(dark: (0.105, 0.145, 0.205), light: (1.0, 1.0, 1.0))
    static let raised = adaptive(dark: (0.145, 0.19, 0.265), light: (0.965, 0.975, 0.99))
    static let accent = adaptive(dark: (0.46, 0.80, 1.0), light: (0.20, 0.56, 0.92))
    static let blue = adaptive(dark: (0.56, 0.70, 0.98), light: (0.20, 0.44, 0.82))
    static let amber = adaptive(dark: (0.92, 0.72, 0.40), light: (0.64, 0.44, 0.11))
    static let red = adaptive(dark: (0.94, 0.52, 0.55), light: (0.76, 0.27, 0.31))
    static let muted = adaptive(dark: (0.68, 0.75, 0.84), light: (0.40, 0.47, 0.56))
    static let separator = adaptive(dark: (0.75, 0.82, 0.90, 0.10), light: (0.15, 0.22, 0.30, 0.10))
    static let grid = adaptive(dark: (0.75, 0.82, 0.90, 0.10), light: (0.15, 0.22, 0.30, 0.08))
    static let shadow = adaptive(dark: (0.0, 0.0, 0.0, 0.18), light: (0.10, 0.19, 0.30, 0.07))

    private static func adaptive(dark: (Double, Double, Double), light: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: value.0, green: value.1, blue: value.2, alpha: 1)
        })
    }

    private static func adaptive(dark: (Double, Double, Double, Double), light: (Double, Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: value.0, green: value.1, blue: value.2, alpha: value.3)
        })
    }
}

struct ContentView: View {
    @Environment(AuditStore.self) private var store
    @State private var selectedTab: AuditorTab = .overview
    @State private var selectedCurrency = "UAH"
    @State private var showImporter = false
    @State private var shareItem: ShareItem?
    @State private var selectedRow: AuditRow?
    @State private var showNotice = false
    @AppStorage("roauditor.colorMode") private var colorMode = "system"

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if store.isSyncing {
                SyncProgressBanner(message: store.apiProgress, progress: store.syncProgress, onCancel: store.cancelROAppSync)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedTab {
                    case .overview: DashboardScreen(currency: selectedCurrency, onOpenOperations: { selectedTab = .operations }, onShowSignals: { selectedTab = .signals }, onImportData: { showImporter = true }, onSync: { if store.apiKeyConfigured { store.startROAppSync() } else { selectedTab = .settings } })
                    case .operations: OperationsScreen(currency: selectedCurrency, onSelect: { selectedRow = $0 })
                    case .reports: ReportsScreen(currency: selectedCurrency, onSelect: { selectedRow = $0 }, onExportPDF: { shareItem = ShareItem(url: $0) })
                    case .signals: SignalsScreen(currency: selectedCurrency, onSelect: { selectedRow = $0 })
                    case .settings: SettingsScreen(onImport: { showImporter = true }, onExport: { shareItem = store.exportURL().map { ShareItem(url: $0) } })
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 28)
            }
            tabBar
        }
        .background(AuditStyle.canvas.ignoresSafeArea())
        .preferredColorScheme(colorMode == "light" ? .light : colorMode == "dark" ? .dark : nil)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: store.isSyncing)
        .onChange(of: store.currencies) { _, currencies in
            if !currencies.contains(selectedCurrency), let first = currencies.first { selectedCurrency = first }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.commaSeparatedText, .plainText, .zip], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { store.importFiles(urls: urls) }
            else if case let .failure(error) = result { store.notice = "Імпорт не виконано: \(error.localizedDescription)" }
        }
        .sheet(item: $selectedRow) { row in TransactionDetailSheet(row: row) }
        .sheet(item: $shareItem) { item in ActivitySheet(items: [item.url]) }
        .onChange(of: store.notice) { _, value in showNotice = value != nil }
        .alert("RO-APP Auditor", isPresented: $showNotice) {
            Button("Гаразд") { store.notice = nil }
        } message: {
            Text(store.notice ?? "")
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            ZStack {
                Image("BrandMark").resizable().scaledToFill()
            }
            .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: AuditStyle.shadow, radius: 7, y: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text("RO / AUDIT").font(.system(size: 15, weight: .heavy, design: .rounded)).tracking(1.1)
                HStack(spacing: 5) {
                    Circle().fill(store.isSyncing ? AuditStyle.blue : store.rows.isEmpty ? AuditStyle.muted : AuditStyle.accent).frame(width: 6, height: 6)
                    Text(store.isSyncing ? "СИНХРОНІЗУЄТЬСЯ" : store.lastSyncDate.map { "API · \($0.formatted(date: .omitted, time: .shortened))" } ?? (store.rows.isEmpty ? "ДАНІ ЩЕ НЕ ЗАВАНТАЖЕНО" : "ЛОКАЛЬНИЙ ЗВІТ"))
                        .font(.system(size: 9, weight: .semibold)).tracking(0.35).foregroundStyle(AuditStyle.muted).lineLimit(1)
                }
            }
            Spacer()
            Button {
                if store.apiKeyConfigured { store.startROAppSync() }
                else { selectedTab = .settings }
            } label: {
                Group {
                    if store.isSyncing { ProgressView().tint(AuditStyle.blue) }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .bold)) }
                }
                .foregroundStyle(store.apiKeyConfigured ? AuditStyle.accent : AuditStyle.muted)
                .frame(width: 39, height: 39).background(AuditStyle.panel, in: Circle())
                .overlay(Circle().stroke(AuditStyle.separator, lineWidth: 1))
            }
            .buttonStyle(.plain).disabled(store.isSyncing)
            .accessibilityLabel(store.apiKeyConfigured ? "Синхронізувати RO App" : "Налаштувати підключення RO App")
            Menu {
                ForEach(store.currencies, id: \.self) { currency in
                    Button(currency) { selectedCurrency = currency }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(selectedCurrency).font(.system(size: 12, weight: .bold, design: .rounded))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(AuditStyle.accent)
                .padding(.horizontal, 13).padding(.vertical, 10)
                .background(AuditStyle.panel, in: Capsule()).overlay(Capsule().stroke(AuditStyle.separator, lineWidth: 1))
            }
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 12)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(AuditorTab.allCases) { tab in
                Button { withAnimation(.easeOut(duration: 0.18)) { selectedTab = tab } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon).font(.system(size: 15, weight: .semibold))
                            .frame(width: 36, height: 27)
                            .background(selectedTab == tab ? AuditStyle.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Text(tab.rawValue).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(selectedTab == tab ? AuditStyle.accent : AuditStyle.muted)
                    .frame(maxWidth: .infinity).frame(height: 62)
                    .contentShape(Rectangle())
                    .scaleEffect(selectedTab == tab ? 1 : 0.98)
                }
                .buttonStyle(.plain)
            }
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
        .padding(.horizontal, 8).padding(.top, 5)
        .background(AuditStyle.panel.overlay(alignment: .top) { Rectangle().fill(AuditStyle.separator).frame(height: 1) }.ignoresSafeArea(edges: .bottom))
    }
}

private struct DashboardScreen: View {
    @Environment(AuditStore.self) private var store
    let currency: String
    let onOpenOperations: () -> Void
    let onShowSignals: () -> Void
    let onImportData: () -> Void
    let onSync: () -> Void

    private var rows: [AuditRow] { store.rows(in: currency) }
    private var income: Double { rows.filter { $0.kind == .income }.reduce(0) { $0 + $1.amount } }
    private var expense: Double { rows.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amount } }
    private var net: Double { income - expense }
    private var signals: [AuditSignal] { store.signals(in: currency) }
    private var reportingDate: Date { rows.map(\.date).max() ?? .now }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if rows.isEmpty {
                ScreenHeading(kicker: "RO AUDITOR", title: "Почнемо зі звіту", subtitle: "Підключіть RO App або імпортуйте CSV. Після цього тут з’являться графіки, фільтри й сигнали.")
                EmptyDataCard(onImport: onImportData, onSync: onSync, apiAvailable: store.apiKeyConfigured)
            } else {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("ФІНАНСОВИЙ ОГЛЯД").font(.system(size: 10, weight: .bold)).tracking(1.5).foregroundStyle(AuditStyle.muted)
                    Text(reportingDate.formatted(.dateTime.month(.wide).year()).capitalized).font(.system(size: 25, weight: .bold, design: .rounded))
                }
                Spacer()
                Text("ТІЛЬКИ ЧИТАННЯ").font(.system(size: 8, weight: .heavy)).tracking(0.8).foregroundStyle(AuditStyle.accent).padding(.horizontal, 9).padding(.vertical, 7).background(AuditStyle.accent.opacity(0.10), in: Capsule())
            }

            HStack(spacing: 10) {
                MetricCard(title: "НАДІЙШЛО", value: money(income, currency), icon: "arrow.down.left", tint: AuditStyle.accent, note: "за період")
                MetricCard(title: "ВИТРАТИ", value: money(expense, currency), icon: "arrow.up.right", tint: AuditStyle.amber, note: "за період")
            }
            HStack(spacing: 11) {
                Image(systemName: net >= 0 ? "waveform.path.ecg" : "arrow.down.right")
                    .foregroundStyle(net >= 0 ? AuditStyle.blue : AuditStyle.red)
                VStack(alignment: .leading, spacing: 3) {
                    Text("ЧИСТИЙ РУХ КОШТІВ").font(.system(size: 9, weight: .bold)).tracking(1).foregroundStyle(AuditStyle.muted)
                    Text(money(net, currency)).font(.system(size: 23, weight: .bold, design: .rounded)).foregroundStyle(net >= 0 ? Color.primary : AuditStyle.red)
                }
                Spacer()
                Text("\(rows.count) записів").font(.system(size: 10, weight: .medium)).foregroundStyle(AuditStyle.muted)
            }
            .padding(16).background(AuditStyle.panel, in: RoundedRectangle(cornerRadius: 18))

            CardSection(title: "РУХ КОШТІВ", subtitle: "Щоденна динаміка за місяць звіту", actionTitle: "Операції", action: onOpenOperations) {
                Chart {
                    ForEach(chartPoints, id: \.day) { item in
                        BarMark(x: .value("День", item.day), y: .value("Сума", item.income), width: .fixed(4))
                            .foregroundStyle(AuditStyle.accent.gradient).position(by: .value("Тип", "Надходження"))
                        BarMark(x: .value("День", item.day), y: .value("Сума", item.expense), width: .fixed(4))
                            .foregroundStyle(AuditStyle.blue.opacity(0.9).gradient).position(by: .value("Тип", "Витрати"))
                    }
                }
                .chartLegend(.hidden)
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { value in AxisValueLabel().foregroundStyle(AuditStyle.muted) } }
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(AuditStyle.grid); AxisValueLabel().foregroundStyle(AuditStyle.muted) } }
                .frame(height: 142)
                HStack(spacing: 14) {
                    LegendDot(color: AuditStyle.accent, label: "Надходження")
                    LegendDot(color: AuditStyle.blue, label: "Витрати")
                }
            }

            CardSection(title: "ПОТРЕБУЄ УВАГИ", subtitle: "Сигнали спрямовують на ручну звірку", actionTitle: "Усі сигнали", action: onShowSignals) {
                if signals.isEmpty {
                    Text("Сигналів за цим фільтром немає.").font(.system(size: 13)).foregroundStyle(AuditStyle.muted).padding(.vertical, 4)
                } else {
                    ForEach(Array(signals.prefix(3))) { signal in SignalRow(signal: signal) { onShowSignals() } }
                }
                Text("Сигнал — це підказка для перевірки, не висновок про порушення.")
                    .font(.system(size: 10)).foregroundStyle(AuditStyle.muted).padding(.top, 2)
            }

            CardSection(title: "ОСТАННІ ОПЕРАЦІЇ", subtitle: "Відкрийте запис для деталей", actionTitle: "Відкрити реєстр", action: onOpenOperations) {
                ForEach(rows.sorted { $0.date > $1.date }.prefix(4)) { row in
                    Button { onOpenOperations() } label: { OperationRow(row: row) }.buttonStyle(.plain)
                }
            }
            }
        }
    }

    private var chartPoints: [DayFlow] {
        let calendar = Calendar.current
        let daysInMonth = calendar.range(of: .day, in: .month, for: reportingDate)?.count ?? 31
        let monthInterval = calendar.dateInterval(of: .month, for: reportingDate)
        let monthRows = rows.filter { row in
            guard let monthInterval else { return calendar.isDate(row.date, equalTo: reportingDate, toGranularity: .month) }
            return monthInterval.contains(row.date)
        }
        return (1...daysInMonth).map { day in
            let subset = monthRows.filter { calendar.component(.day, from: $0.date) == day }
            return DayFlow(day: day, income: subset.filter { $0.kind == .income }.reduce(0) { $0 + $1.amount }, expense: subset.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amount })
        }
    }
}

private struct OperationsScreen: View {
    @Environment(AuditStore.self) private var store
    let currency: String
    let onSelect: (AuditRow) -> Void
    @State private var search = ""
    @State private var filter = "Усі"
    @State private var personFilter = "Усі автори"
    @State private var accountFilter = "Усі рахунки"
    @State private var partyFilter = "Усі контрагенти"
    @State private var dateFilter = "Усі дати"
    @State private var fromDate = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var toDate = Date.now
    @State private var minAmount = ""
    @State private var maxAmount = ""

    private let filters = ["Усі", "Надходження", "Витрати", "Перекази", "Без документа", "Видалені"]
    private let dateFilters = ["Усі дати", "Сьогодні", "7 днів", "30 днів", "Цей місяць", "Довільний період"]
    private var allRows: [AuditRow] { store.rows(in: currency, includeDeleted: true) }
    private var people: [String] {
        let values = Set(allRows.map(\.person))
        return ["Усі автори"] + (values.contains("") ? [""] : []) + values.filter { !$0.isEmpty }.sorted()
    }
    private var accounts: [String] {
        let values = Set(allRows.map(\.account).filter { !$0.isEmpty }).sorted()
        return ["Усі рахунки"] + values
    }
    private var parties: [String] {
        let values = Set(allRows.map(\.counterparty))
        return ["Усі контрагенти"] + (values.contains("") ? [""] : []) + values.filter { !$0.isEmpty }.sorted()
    }

    private var filtered: [AuditRow] {
        allRows.filter { row in
            let text = [row.id, row.category, row.person, row.counterparty, row.document, row.note, row.account].joined(separator: " ")
            let queryMatch = search.isEmpty || text.localizedCaseInsensitiveContains(search)
            let personMatch = personFilter == "Усі автори" || row.person == personFilter
            let accountMatch = accountFilter == "Усі рахунки" || row.account == accountFilter
            let partyMatch = partyFilter == "Усі контрагенти" || row.counterparty == partyFilter
            let dateMatch = matchesSelectedDate(row.date)
            let minimum = Double(minAmount.replacingOccurrences(of: ",", with: ".")) ?? 0
            let maximum = Double(maxAmount.replacingOccurrences(of: ",", with: ".")) ?? .infinity
            let amountMatch = row.amount >= minimum && row.amount <= maximum
            let kindMatch: Bool
            switch filter {
            case "Надходження": kindMatch = row.kind == .income && !row.deleted
            case "Витрати": kindMatch = row.kind == .expense && !row.deleted
            case "Перекази": kindMatch = row.kind == .transfer && !row.deleted
            case "Без документа": kindMatch = row.document.isEmpty && !row.deleted
            case "Видалені": kindMatch = row.deleted
            default: kindMatch = true
            }
            return queryMatch && personMatch && accountMatch && partyMatch && dateMatch && amountMatch && kindMatch
        }.sorted { $0.date > $1.date }
    }

    private func matchesSelectedDate(_ date: Date) -> Bool {
        let calendar = Calendar.current
        switch dateFilter {
        case "Сьогодні": return calendar.isDateInToday(date)
        case "7 днів":
            let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: .now)) ?? .now
            return date >= start && date < (calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now)) ?? .now)
        case "30 днів":
            let start = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: .now)) ?? .now
            return date >= start && date < (calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now)) ?? .now)
        case "Цей місяць": return calendar.isDate(date, equalTo: .now, toGranularity: .month)
        case "Довільний період":
            let lower = calendar.startOfDay(for: min(fromDate, toDate))
            let upperDay = calendar.startOfDay(for: max(fromDate, toDate))
            let upper = calendar.date(byAdding: .day, value: 1, to: upperDay) ?? upperDay
            return date >= lower && date < upper
        default: return true
        }
    }

    private var hasActiveFilters: Bool {
        filter != "Усі" || dateFilter != "Усі дати" || personFilter != "Усі автори"
            || accountFilter != "Усі рахунки" || partyFilter != "Усі контрагенти"
            || !search.isEmpty || !minAmount.isEmpty || !maxAmount.isEmpty
    }

    private func clearFilters() {
        search = ""
        filter = "Усі"
        personFilter = "Усі автори"
        accountFilter = "Усі рахунки"
        partyFilter = "Усі контрагенти"
        dateFilter = "Усі дати"
        minAmount = ""
        maxAmount = ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeading(kicker: "РЕЄСТР", title: "Операції", subtitle: "Знайдіть потрібний запис за датою, рахунком, автором, контрагентом або сумою.")
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(AuditStyle.muted)
                TextField("Пошук за ID, категорією чи коментарем", text: $search).font(.system(size: 14)).autocorrectionDisabled()
                if !search.isEmpty {
                    Button { withAnimation(.spring(response: 0.3)) { search = "" } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(AuditStyle.muted) }
                        .buttonStyle(.plain)
                }
            }
            .padding(14).background(AuditStyle.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AuditStyle.separator, lineWidth: 1))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(filters, id: \.self) { item in
                        FilterChip(title: item, selected: filter == item) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { filter = item }
                        }
                    }
                }.padding(.vertical, 1)
            }
            CardSection(title: "ФІЛЬТРИ", subtitle: "Комбінуйте період, рахунок, автора, контрагента та суму", actionTitle: hasActiveFilters ? "Скинути" : nil, action: clearFilters) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 9) {
                    FilterMenu(title: dateFilter, icon: "calendar", selected: dateFilter != "Усі дати") {
                        ForEach(dateFilters, id: \.self) { value in Button(value) { dateFilter = value } }
                    }
                    FilterMenu(title: personFilter.isEmpty ? "Без автора" : personFilter, icon: "person", selected: personFilter != "Усі автори") {
                        ForEach(people, id: \.self) { value in Button(value.isEmpty ? "Без автора" : value) { personFilter = value } }
                    }
                    FilterMenu(title: accountFilter, icon: "building.columns", selected: accountFilter != "Усі рахунки") {
                        ForEach(accounts, id: \.self) { value in Button(value) { accountFilter = value } }
                    }
                    FilterMenu(title: partyFilter.isEmpty ? "Без контрагента" : partyFilter, icon: "person.2", selected: partyFilter != "Усі контрагенти") {
                        ForEach(parties, id: \.self) { value in Button(value.isEmpty ? "Без контрагента" : value) { partyFilter = value } }
                    }
                }
                if dateFilter == "Довільний період" {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("ВІД").font(.system(size: 9, weight: .bold)).foregroundStyle(AuditStyle.muted)
                            DatePicker("Від", selection: $fromDate, displayedComponents: .date).labelsHidden().datePickerStyle(.compact)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("ДО").font(.system(size: 9, weight: .bold)).foregroundStyle(AuditStyle.muted)
                            DatePicker("До", selection: $toDate, displayedComponents: .date).labelsHidden().datePickerStyle(.compact)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10).background(AuditStyle.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                HStack(spacing: 9) {
                    TextField("Сума від", text: $minAmount).keyboardType(.decimalPad).textFieldStyle(.plain)
                    Text("—").foregroundStyle(AuditStyle.muted)
                    TextField("Сума до", text: $maxAmount).keyboardType(.decimalPad).textFieldStyle(.plain)
                }
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .padding(12).background(AuditStyle.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            HStack {
                Text("Знайдено \(filtered.count) із \(allRows.count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(AuditStyle.muted)
                Spacer()
                Text(currency).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(AuditStyle.blue).padding(.horizontal, 10).padding(.vertical, 6).background(AuditStyle.blue.opacity(0.10), in: Capsule())
            }
            CardContainer {
                if filtered.isEmpty {
                    EmptyState(icon: "doc.text.magnifyingglass", title: "Нічого не знайдено", note: hasActiveFilters ? "Скиньте фільтри або змініть період пошуку." : "Операції з’являться після імпорту чи синхронізації.")
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { row in
                            Button { onSelect(row) } label: { OperationRow(row: row) }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

private struct FilterMenu<Content: View>: View {
    let title: String
    let icon: String
    let selected: Bool
    let content: Content

    init(title: String, icon: String, selected: Bool, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.selected = selected
        self.content = content()
    }

    var body: some View {
        Menu { content } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(selected ? AuditStyle.blue : AuditStyle.muted)
                Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(AuditStyle.muted)
            }
            .foregroundStyle(selected ? AuditStyle.blue : Color.primary)
            .padding(.horizontal, 11).padding(.vertical, 11)
            .background(selected ? AuditStyle.blue.opacity(0.09) : AuditStyle.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? AuditStyle.blue.opacity(0.24) : AuditStyle.separator, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .contentTransition(.opacity)
    }
}

private struct ReportsScreen: View {
    @Environment(AuditStore.self) private var store
    let currency: String
    let onSelect: (AuditRow) -> Void
    let onExportPDF: (URL) -> Void
    @State private var report = "Місяць"
    @State private var reportMonth = Date.now
    @State private var selectedHeatDate: Date?
    @State private var userPickedReportMonth = false
    private let reports = ["Місяць", "Тиждень", "Теплова карта", "Постачальники", "Зарплата", "Календар", "Видалені", "Рекомендації"]
    private var rows: [AuditRow] { store.rows(in: currency, includeDeleted: report == "Видалені") }
    private var scopedRows: [AuditRow] { rows.filter { isInSelectedPeriod($0.date) } }
    private var selectedReportInterval: DateInterval {
        let component: Calendar.Component = report == "Тиждень" ? .weekOfYear : .month
        let calendar = Calendar.current
        return calendar.dateInterval(of: component, for: reportMonth)
            ?? DateInterval(start: calendar.startOfDay(for: reportMonth), duration: 86_400)
    }
    private var selectedPeriodTitle: String {
        if report != "Тиждень" { return reportMonth.formatted(.dateTime.month(.wide).year()).capitalized }
        let start = selectedReportInterval.start
        let end = selectedReportInterval.end.addingTimeInterval(-1)
        return "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated).year()))"
    }

    private func isInSelectedPeriod(_ date: Date) -> Bool {
        date >= selectedReportInterval.start && date < selectedReportInterval.end
    }

    private func adoptLatestMonthIfNeeded() {
        guard !userPickedReportMonth, let latest = store.rows(in: currency, includeDeleted: true).map(\.date).max() else { return }
        reportMonth = latest
    }

    private func shiftReportMonth(_ offset: Int) {
        let component: Calendar.Component = report == "Тиждень" ? .day : .month
        let amount = report == "Тиждень" ? offset * 7 : offset
        guard let value = Calendar.current.date(byAdding: component, value: amount, to: reportMonth) else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            reportMonth = value
            selectedHeatDate = nil
            userPickedReportMonth = true
        }
    }

    private func exportPDF() {
        let reportRows = report == "Видалені" ? scopedRows.filter(\.deleted) : scopedRows.filter { !$0.deleted }
        guard !reportRows.isEmpty else { store.notice = "У вибраному періоді немає записів для PDF-звіту."; return }
        do {
            let signals = report == "Видалені" ? [] : store.signals(in: currency).filter { isInSelectedPeriod($0.row.date) }
            let url = try PDFReportBuilder.create(rows: reportRows, signals: signals, currency: currency, periodStart: selectedReportInterval.start, periodEnd: selectedReportInterval.end)
            onExportPDF(url)
        } catch {
            store.notice = "Не вдалося сформувати PDF: \(error.localizedDescription)"
        }
    }

    private func dayFlows(for rows: [AuditRow], month: Date, weekly: Bool) -> [DayFlow] {
        let calendar = Calendar.current
        let dates: [Date]
        if weekly {
            guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: month)?.start else { return [] }
            dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        } else {
            guard let monthStart = calendar.dateInterval(of: .month, for: month)?.start,
                  let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
            dates = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: monthStart) }
        }
        return dates.enumerated().map { index, date in
            let daily = rows.filter { calendar.isDate($0.date, inSameDayAs: date) }
            return DayFlow(day: weekly ? index + 1 : calendar.component(.day, from: date),
                           income: daily.filter { $0.kind == .income }.reduce(0) { $0 + $1.amount },
                           expense: daily.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amount })
        }
    }

    private func calendarCells(for month: Date) -> [Date?] {
        let calendar = Calendar.current
        guard let start = calendar.dateInterval(of: .month, for: month)?.start,
              let days = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let mondayOffset = (calendar.component(.weekday, from: start) + 5) % 7
        let cellCount = ((mondayOffset + days + 6) / 7) * 7
        return (0..<cellCount).map { index in
            let day = index - mondayOffset + 1
            guard (1...days).contains(day) else { return nil }
            return calendar.date(byAdding: .day, value: day - 1, to: start)
        }
    }

    private var activityHeatmap: some View {
        let calendar = Calendar.current
        let monthInterval = calendar.dateInterval(of: .month, for: reportMonth)
        let monthRows = store.rows(in: currency).filter { row in monthInterval?.contains(row.date) ?? false }
        let grouped = Dictionary(grouping: monthRows, by: { calendar.startOfDay(for: $0.date) })
        let highestCount = max(grouped.values.map(\.count).max() ?? 1, 1)
        let cells = calendarCells(for: reportMonth)
        let selectedRows = selectedHeatDate.map { date in monthRows.filter { calendar.isDate($0.date, inSameDayAs: date) }.sorted { $0.date > $1.date } } ?? []

        return VStack(spacing: 14) {
            CardSection(title: "АКТИВНІСТЬ ЗА ДЕНЬ", subtitle: "Колір показує кількість операцій · \(currency)", actionTitle: nil, action: {}) {
                HStack(spacing: 0) {
                    ForEach(["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Нд"], id: \.self) { day in
                        Text(day).font(.system(size: 10, weight: .semibold)).foregroundStyle(AuditStyle.muted).frame(maxWidth: .infinity)
                    }
                }.padding(.bottom, 4)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach(cells.indices, id: \.self) { index in
                        if let date = cells[index] {
                            let count = grouped[calendar.startOfDay(for: date)]?.count ?? 0
                            HeatmapDayCell(date: date, count: count, peak: highestCount, selected: selectedHeatDate.map { calendar.isDate($0, inSameDayAs: date) } ?? false) {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.75)) { selectedHeatDate = date }
                            }
                        } else {
                            Color.clear.frame(height: 46)
                        }
                    }
                }
                HStack(spacing: 7) {
                    Text("Менше").font(.system(size: 9, weight: .medium)).foregroundStyle(AuditStyle.muted)
                    ForEach(0..<5, id: \.self) { step in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(step == 0 ? AuditStyle.raised : AuditStyle.accent.opacity(0.18 + 0.18 * Double(step)))
                            .frame(width: 16, height: 12)
                    }
                    Text("Більше").font(.system(size: 9, weight: .medium)).foregroundStyle(AuditStyle.muted)
                    Spacer()
                    Text("\(monthRows.count) операцій").font(.system(size: 10, weight: .semibold)).foregroundStyle(AuditStyle.blue)
                }.padding(.top, 5)
            }
            if let selectedHeatDate {
                CardSection(title: selectedHeatDate.formatted(date: .complete, time: .omitted).capitalized,
                            subtitle: "\(selectedRows.count) операцій цього дня", actionTitle: nil, action: {}) {
                    if selectedRows.isEmpty {
                        Text("Операцій цього дня немає.").font(.system(size: 12)).foregroundStyle(AuditStyle.muted).padding(.vertical, 4)
                    } else {
                        let dayIncome = selectedRows.filter { $0.kind == .income }.reduce(0) { $0 + $1.amount }
                        let dayExpense = selectedRows.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amount }
                        HStack(spacing: 8) {
                            MetricCard(title: "НАДІЙШЛО", value: money(dayIncome, currency), icon: "arrow.down.left", tint: AuditStyle.accent, note: "за день")
                            MetricCard(title: "ВИТРАЧЕНО", value: money(dayExpense, currency), icon: "arrow.up.right", tint: AuditStyle.red, note: "за день")
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(selectedRows) { row in Button { onSelect(row) } label: { OperationRow(row: row) }.buttonStyle(.plain) }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else if monthRows.isEmpty {
                EmptyState(icon: "calendar", title: "У цьому місяці записів немає", note: "Змініть місяць або синхронізуйте дані з RO App.")
            } else {
                Text("Торкніться дня, щоб відкрити операції та підсумок.").font(.system(size: 11, weight: .medium)).foregroundStyle(AuditStyle.muted).frame(maxWidth: .infinity).padding(.vertical, 2)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeading(kicker: "АНАЛІТИКА", title: "Звіти", subtitle: "Тиждень · місяць · постачальники · зарплата · видалені · рекомендації.")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(reports, id: \.self) { item in FilterChip(title: item, selected: report == item) { withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { report = item } } } }
                    .padding(.vertical, 1)
            }
            HStack(spacing: 10) {
                Button { shiftReportMonth(-1) } label: { Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold)).frame(width: 38, height: 38).background(AuditStyle.panel, in: Circle()) }
                    .buttonStyle(.plain)
                VStack(spacing: 2) {
                    Text(selectedPeriodTitle).font(.system(size: 15, weight: .bold, design: .rounded))
                    DatePicker("Дата звіту", selection: Binding(get: { reportMonth }, set: { value in reportMonth = value; userPickedReportMonth = true; selectedHeatDate = nil }), displayedComponents: .date)
                        .labelsHidden().datePickerStyle(.compact).tint(AuditStyle.blue)
                }.frame(maxWidth: .infinity)
                Button { shiftReportMonth(1) } label: { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).frame(width: 38, height: 38).background(AuditStyle.panel, in: Circle()) }
                    .buttonStyle(.plain)
            }
            .padding(8).background(AuditStyle.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Button(action: exportPDF) { Label("Сформувати PDF-звіт", systemImage: "doc.richtext") }
                .buttonStyle(SecondaryButtonStyle()).disabled(scopedRows.isEmpty)
            reportBody
        }
        .onAppear { adoptLatestMonthIfNeeded() }
        .onChange(of: store.rows.map(\.date).max()) { _, _ in adoptLatestMonthIfNeeded() }
    }

    @ViewBuilder private var reportBody: some View {
        switch report {
        case "Теплова карта": activityHeatmap
        case "Постачальники": supplierReport
        case "Зарплата": payrollReport
        case "Календар": paymentCalendar
        case "Видалені": deletedReport
        case "Рекомендації": recommendations
        default: flowReport
        }
    }

    private var flowReport: some View {
        let calendar = Calendar.current
        let periodRows = scopedRows
        let income = periodRows.filter { $0.kind == .income && !$0.deleted }.reduce(0) { $0 + $1.amount }
        let expense = periodRows.filter { $0.kind == .expense && !$0.deleted }.reduce(0) { $0 + $1.amount }
        let grouped = Dictionary(grouping: periodRows.filter { $0.kind == .expense && !$0.deleted }, by: \.category).mapValues { $0.reduce(0) { $0 + $1.amount } }.sorted { $0.value > $1.value }
        let slices = grouped.prefix(6).map { ReportSlice(name: $0.key.isEmpty ? "Без категорії" : $0.key, amount: $0.value) }
        return VStack(spacing: 14) {
            HStack(spacing: 10) {
                MetricCard(title: "НАДІЙШЛО", value: money(income, currency), icon: "arrow.down.left", tint: AuditStyle.accent, note: report)
                MetricCard(title: "ВИТРАЧЕНО", value: money(expense, currency), icon: "arrow.up.right", tint: AuditStyle.amber, note: report)
            }
            CardSection(title: "СТРУКТУРА ВИТРАТ", subtitle: "Групування за категоріями", actionTitle: nil, action: {}) {
                if grouped.isEmpty { EmptyState(icon: "chart.pie", title: "Немає даних", note: "Завантажте CSV, щоб зібрати звіт.") }
                else {
                    Chart {
                        ForEach(slices) { item in
                            SectorMark(angle: .value("Сума", item.amount), innerRadius: .ratio(0.62), angularInset: 2)
                                .foregroundStyle(by: .value("Категорія", item.name))
                        }
                    }
                    .chartLegend(position: .bottom, spacing: 10)
                    .chartForegroundStyleScale(range: [AuditStyle.accent, AuditStyle.blue, AuditStyle.red, AuditStyle.amber, Color.purple, Color.cyan])
                    .frame(height: 210)
                }
                ForEach(grouped.indices, id: \.self) { index in
                    let item = grouped[index]
                    CategoryAmountRow(name: item.key, amount: item.value, total: expense, currency: currency)
                }
            }
            CardSection(title: "ДИНАМІКА ПО ДНЯХ", subtitle: "Надходження та витрати · \(selectedPeriodTitle)", actionTitle: nil, action: {}) {
                let points = dayFlows(for: periodRows, month: reportMonth, weekly: report == "Тиждень")
                if points.allSatisfy({ $0.income == 0 && $0.expense == 0 }) {
                    EmptyState(icon: "chart.bar.xaxis", title: "За цей період операцій немає", note: "Виберіть інший місяць або тиждень.")
                } else {
                    Chart {
                        ForEach(points) { item in
                            BarMark(x: .value("День", item.day), y: .value("Надходження", item.income), width: .fixed(report == "Тиждень" ? 12 : 6))
                                .foregroundStyle(AuditStyle.accent.gradient).position(by: .value("Тип", "Надходження"))
                            BarMark(x: .value("День", item.day), y: .value("Витрати", item.expense), width: .fixed(report == "Тиждень" ? 12 : 6))
                                .foregroundStyle(AuditStyle.red.opacity(0.86).gradient).position(by: .value("Тип", "Витрати"))
                        }
                    }
                    .chartLegend(.hidden)
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: report == "Тиждень" ? 7 : 6)) { _ in AxisValueLabel().foregroundStyle(AuditStyle.muted) } }
                    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in AxisGridLine().foregroundStyle(AuditStyle.grid); AxisValueLabel().foregroundStyle(AuditStyle.muted) } }
                    .frame(height: 220)
                    HStack(spacing: 14) { LegendDot(color: AuditStyle.accent, label: "Надходження"); LegendDot(color: AuditStyle.red, label: "Витрати") }
                }
            }
            CardSection(title: "ПІДСУМОК ПЕРІОДУ", subtitle: "Вибраний формат звіту: \(report.lowercased())", actionTitle: nil, action: {}) {
                SummaryLine(name: "Надходження", value: income, currency: currency, tint: AuditStyle.accent)
                SummaryLine(name: "Витрати", value: expense, currency: currency, tint: AuditStyle.amber)
                SummaryLine(name: "Чистий рух", value: income - expense, currency: currency, tint: AuditStyle.blue)
                Text("Валютні підсумки показуються окремо; конвертація не застосовується без курсу на дату операції.").font(.system(size: 10)).foregroundStyle(AuditStyle.muted).padding(.top, 4)
            }
        }
    }

    private var supplierReport: some View {
        let supplierRows = scopedRows.filter { $0.kind == .expense && !$0.deleted && !$0.counterparty.isEmpty }
        let grouped = Dictionary(grouping: supplierRows, by: \.counterparty).map { ($0.key, $0.value.reduce(0) { $0 + $1.amount }, $0.value.count) }.sorted { $0.1 > $1.1 }
        return CardSection(title: "ВЗАЄМОРОЗРАХУНКИ", subtitle: "Витрати за контрагентами · \(currency)", actionTitle: nil, action: {}) {
            if grouped.isEmpty { EmptyState(icon: "building.2", title: "Немає постачальників", note: "Дані з’являться після імпорту операцій.") }
            ForEach(grouped.indices, id: \.self) { index in
                let item = grouped[index]
                let name = item.0, amount = item.1, count = item.2
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 9).fill(AuditStyle.blue.opacity(0.16)).frame(width: 36, height: 36).overlay(Image(systemName: "shippingbox.fill").foregroundStyle(AuditStyle.blue).font(.system(size: 14)))
                    VStack(alignment: .leading, spacing: 3) { Text(name).font(.system(size: 13, weight: .semibold)); Text("\(count) операцій у вибраному періоді").font(.system(size: 10)).foregroundStyle(AuditStyle.muted) }
                    Spacer(); Text(money(amount, currency)).font(.system(size: 12, weight: .bold, design: .rounded))
                }.padding(.vertical, 5)
            }
        }
    }

    private var payrollReport: some View {
        let payroll = scopedRows.filter { $0.category.localizedCaseInsensitiveContains("зарп") || $0.category.localizedCaseInsensitiveContains("payroll") }
        let total = payroll.reduce(0) { $0 + $1.amount }
        let grouped = Dictionary(grouping: payroll, by: \.person).mapValues { $0.reduce(0) { $0 + $1.amount } }.sorted { $0.value > $1.value }
        return VStack(spacing: 14) {
            MetricCard(title: "ЗАРПЛАТНІ ОПЕРАЦІЇ", value: money(total, currency), icon: "person.2.fill", tint: Color.purple, note: "\(payroll.count) записів")
            CardSection(title: "ЗАРПЛАТА Й БОРГ", subtitle: "Фактичні операції згідно з імпортом", actionTitle: nil, action: {}) {
                if grouped.isEmpty { EmptyState(icon: "person.2", title: "Немає зарплатних рядків", note: "Імпортуйте CSV з полем категорії або зарплатним тегом.") }
                ForEach(grouped.indices, id: \.self) { index in
                    let item = grouped[index]
                    SummaryLine(name: item.key.isEmpty ? "Без імені" : item.key, value: item.value, currency: currency, tint: Color.purple)
                }
                Text("Звіт показує платежі, а не нарахування. Звірте борг із зарплатною відомістю.").font(.system(size: 10)).foregroundStyle(AuditStyle.muted)
            }
        }
    }

    private var deletedReport: some View {
        let deleted = scopedRows.filter(\.deleted).sorted { $0.date > $1.date }
        return CardSection(title: "ВИДАЛЕНІ ЗАПИСИ", subtitle: "Показано лише якщо CSV містить відповідний статус", actionTitle: nil, action: {}) {
            if deleted.isEmpty { EmptyState(icon: "trash", title: "Видалених записів не знайдено", note: "Підключіть CSV, що містить видалені записи.") }
            ForEach(deleted) { row in Button { onSelect(row) } label: { OperationRow(row: row) }.buttonStyle(.plain) }
        }
    }

    private var paymentCalendar: some View {
        let scheduled = scopedRows.filter { !$0.deleted && ($0.status.localizedCaseInsensitiveContains("заплан") || $0.status.localizedCaseInsensitiveContains("до сплати") || $0.status.localizedCaseInsensitiveContains("pending")) }.sorted { $0.date < $1.date }
        return CardSection(title: "КАЛЕНДАР ПЛАТЕЖІВ", subtitle: "Майбутні обов’язкові дати з імпортованих записів", actionTitle: nil, action: {}) {
            if scheduled.isEmpty { EmptyState(icon: "calendar", title: "Планових платежів немає", note: "CSV має містити заплановані записи й статус «Заплановано» або «До сплати».") }
            ForEach(scheduled) { row in Button { onSelect(row) } label: { OperationRow(row: row) }.buttonStyle(.plain) }
            Text("Календар відображає тільки рядки, передані у звіті. Він не створює й не змінює платежі у RO App.").font(.system(size: 10)).foregroundStyle(AuditStyle.muted)
        }
    }

    private var recommendations: some View {
        let signals = store.signals(in: currency).filter { isInSelectedPeriod($0.row.date) }
        return CardSection(title: "РЕКОМЕНДАЦІЇ ДО ЗВІРКИ", subtitle: "Автоматичні правила за доступними полями", actionTitle: nil, action: {}) {
            if signals.isEmpty { EmptyState(icon: "checkmark.shield", title: "Нових підказок немає", note: "Це не підтвердження повноти первинних документів.") }
            LazyVStack(spacing: 8) {
                ForEach(signals) { signal in SignalRow(signal: signal) { onSelect(signal.row) } }
            }
            Text("Правило не встановлює порушення. Потрібно звірити первинні документи, оплату та контекст операції.").font(.system(size: 10)).foregroundStyle(AuditStyle.muted)
        }
    }
}

private struct SignalsScreen: View {
    @Environment(AuditStore.self) private var store
    let currency: String
    let onSelect: (AuditRow) -> Void
    var body: some View {
        let signals = store.signals(in: currency)
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeading(kicker: "РУЧНА ПЕРЕВІРКА", title: "Сигнали", subtitle: "Перевірте першоджерело й пов’язані записи перед висновками.")
            HStack(spacing: 9) {
                SignalCountCard(value: "\(signals.filter { $0.severity == .high }.count)", title: "Повтор", color: AuditStyle.red)
                SignalCountCard(value: "\(signals.filter { $0.severity == .medium }.count)", title: "Без даних", color: AuditStyle.amber)
                SignalCountCard(value: "\(signals.filter { $0.severity == .info }.count)", title: "Поріг суми", color: AuditStyle.blue)
            }
            CardSection(title: "УСІ СИГНАЛИ", subtitle: "\(signals.count) причин · записи можуть перетинатися", actionTitle: nil, action: {}) {
                if signals.isEmpty { EmptyState(icon: "checkmark.shield", title: "Усе спокійно", note: "За вибраною валютою сигналів не знайдено.") }
                LazyVStack(spacing: 8) {
                    ForEach(signals) { signal in SignalRow(signal: signal) { onSelect(signal.row) } }
                }
                Text("Сигнали визначають черговість ручної перевірки. Вони не доводять помилку або порушення.").font(.system(size: 10)).foregroundStyle(AuditStyle.muted)
            }
        }
    }
}

private struct SettingsScreen: View {
    @Environment(AuditStore.self) private var store
    let onImport: () -> Void
    let onExport: () -> Void
    @State private var apiKey = ""
    @State private var showRemoveConfirmation = false
    @AppStorage("roauditor.colorMode") private var colorMode = "system"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeading(kicker: "ДЖЕРЕЛО ДАНИХ", title: "Налаштування", subtitle: "Імпорт, експорт і приватність звіту.")
            CardSection(title: "ВИГЛЯД ЗАСТОСУНКУ", subtitle: "Тема застосовується одразу й зберігається на цьому iPhone.", actionTitle: nil, action: {}) {
                Picker("Тема", selection: $colorMode) {
                    Text("Як у системі").tag("system")
                    Text("Світла").tag("light")
                    Text("Темна").tag("dark")
                }
                .pickerStyle(.segmented)
            }
            CardSection(title: "ОФЛАЙН-ДАНІ", subtitle: "Імпорт або синхронізація RO App.", actionTitle: nil, action: {}) {
                if store.bundledSnapshotRows > 0 {
                    HStack(spacing: 8) {
                        Image(systemName: "shippingbox.and.arrow.backward.fill").foregroundStyle(AuditStyle.accent)
                        Text("\(store.bundledSnapshotRows.formatted()) фінансових записів уже додано до реєстру.").font(.system(size: 11, weight: .semibold))
                    }
                    Text("Вбудований знімок містить дані станом на 27 жовтня 2026 року. Оновіть їх через API або імпортуйте свіжий файл.")
                        .font(.system(size: 10)).foregroundStyle(AuditStyle.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Вбудованої бази немає. Імпортуйте CSV або ZIP-знімок RO App чи налаштуйте синхронізацію через API.")
                        .font(.system(size: 10)).foregroundStyle(AuditStyle.muted).fixedSize(horizontal: false, vertical: true)
                }
                if let archive = store.bundledArchiveName {
                    Text("ZIP у Files → На моєму iPhone → RO Auditor → \(archive)")
                        .font(.system(size: 9, design: .monospaced)).foregroundStyle(AuditStyle.muted).textSelection(.enabled)
                }
            }
            CardSection(title: "ПІДКЛЮЧЕННЯ RO APP API", subtitle: "Public API v2 · зчитування даних (GET)", actionTitle: nil, action: {}) {
                SecureField("API-ключ зі сторінки RO App → Налаштування → API", text: $apiKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().font(.system(size: 11))
                    .padding(12).background(AuditStyle.raised, in: RoundedRectangle(cornerRadius: 10))
                Button {
                    store.saveAPIKey(apiKey)
                    apiKey = ""
                } label: { Label("Зберегти ключ у Keychain", systemImage: "key.fill") }.buttonStyle(PrimaryButtonStyle())
                HStack(spacing: 6) {
                    Image(systemName: store.apiKeyConfigured ? "checkmark.shield.fill" : "lock.fill").foregroundStyle(store.apiKeyConfigured ? AuditStyle.accent : AuditStyle.muted)
                    Text(store.apiKeyConfigured ? "Ключ збережено в Keychain цього пристрою." : "Ключ ще не налаштовано.").font(.system(size: 10)).foregroundStyle(AuditStyle.muted)
                }
                Button {
                    store.startROAppSync()
                } label: {
                    HStack { if store.isSyncing { ProgressView().tint(AuditStyle.bg) }; Text(store.isSyncing ? "Оновлення…" : (ROAppAPIClient.incompleteFinanceSyncSummary() == nil ? "Оновити фінанси" : "Продовжити оновлення фінансів")); Spacer(); Image(systemName: "arrow.clockwise") }
                }.buttonStyle(PrimaryButtonStyle()).disabled(store.isSyncing || !store.apiKeyConfigured)
                Text("Звичайне оновлення завантажує фінансові операції та довідники, пропускаючи великі каталоги й тисячі записів деталізації.")
                    .font(.system(size: 10)).foregroundStyle(AuditStyle.muted).fixedSize(horizontal: false, vertical: true)
                Button {
                    store.startROAppSync(fullArchive: true)
                } label: {
                    Label(store.isSyncing ? "Повне завантаження…" : store.hasResumableSync ? "Продовжити повний архів" : "Завантажити повний архів API", systemImage: store.hasResumableSync ? "arrow.uturn.forward" : "archivebox")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(SecondaryButtonStyle()).disabled(store.isSyncing || !store.apiKeyConfigured)
                if let summary = ROAppAPIClient.incompleteFinanceSyncSummary() {
                    Text(summary).font(.system(size: 10)).foregroundStyle(AuditStyle.blue).fixedSize(horizontal: false, vertical: true)
                }
                if store.hasResumableSync { Text(ROAppAPIClient.incompleteSyncSummary() ?? "Незавершені сторінки збережені на iPhone й відновляться під час наступної синхронізації.").font(.system(size: 10)).foregroundStyle(AuditStyle.blue).fixedSize(horizontal: false, vertical: true) }
                if let lastSync = store.lastSyncDate { Text("Остання синхронізація: \(lastSync.formatted(date: .long, time: .shortened))").font(.system(size: 10)).foregroundStyle(AuditStyle.muted) }
                if let folder = store.snapshotDirectory { Text("Сирий знімок: На моєму iPhone → RO Auditor → \(folder)").font(.system(size: 9, design: .monospaced)).foregroundStyle(AuditStyle.muted).textSelection(.enabled) }
                if !store.endpointStatuses.isEmpty {
                    DisclosureGroup("Статус API наборів (\(store.endpointStatuses.count))") {
                        ForEach(store.endpointStatuses) { endpoint in
                            HStack(alignment: .top, spacing: 8) {
                                Circle().fill(endpoint.status == "ok" ? AuditStyle.accent : endpoint.status == "partial" ? AuditStyle.amber : AuditStyle.red).frame(width: 6, height: 6).padding(.top, 4)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(endpoint.name).font(.system(size: 9, weight: .semibold))
                                    Text("\(endpoint.status) · \(endpoint.records) записів · \(endpoint.requests) запитів\(endpoint.error.map { " · \($0)" } ?? "")").font(.system(size: 8)).foregroundStyle(AuditStyle.muted).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }.padding(.vertical, 3)
                        }
                    }.font(.system(size: 10, weight: .semibold)).tint(AuditStyle.accent)
                }
                if store.apiKeyConfigured {
                    Button(role: .destructive) { showRemoveConfirmation = true } label: { Label("Видалити API-ключ із пристрою", systemImage: "key.slash") }.buttonStyle(SecondaryButtonStyle())
                }
                Text("Застосунок надсилає API-ключ лише як Bearer-токен до api.roapp.io. Ключ зберігається в Keychain і не додається до знімка даних.").font(.system(size: 10)).foregroundStyle(AuditStyle.muted)
                Text("Доступні дані залежать від тарифу та прав співробітника в RO App. Щоб бачити видалені транзакції, ключ має належати співробітнику з відповідним правом перегляду.").font(.system(size: 10)).foregroundStyle(AuditStyle.muted)
            }
            .confirmationDialog("Видалити API-ключ?", isPresented: $showRemoveConfirmation, titleVisibility: .visible) {
                Button("Видалити ключ", role: .destructive) { store.removeAPIKey() }
                Button("Скасувати", role: .cancel) { }
            } message: { Text("Після цього синхронізація вимагатиме повторного введення ключа.") }
            CardSection(title: "ДАНІ З RO APP", subtitle: "Завантажте CSV або ZIP-знімок через Files", actionTitle: nil, action: {}) {
                Button(action: onImport) { Label("Імпортувати CSV або ZIP", systemImage: "square.and.arrow.down") }.buttonStyle(PrimaryButtonStyle())
                Text("Можна вибрати кілька файлів за один раз. ZIP-знімок має містити combined_json/finance_transactions.json. Новий імпорт замінює поточний набір операцій.").font(.system(size: 11)).foregroundStyle(AuditStyle.muted)
                Button(action: onExport) { Label("Поділитися реєстром CSV", systemImage: "square.and.arrow.up") }.buttonStyle(SecondaryButtonStyle())
            }
            CardSection(title: "ПРИВАТНІСТЬ", subtitle: "Контроль над копією на телефоні", actionTitle: nil, action: {}) {
                BulletLine(icon: "iphone", text: "Імпортовані записи зберігаються локально на iPhone.")
                BulletLine(icon: "lock.fill", text: "У цьому проєкті немає сервера, аналітичного SDK або вбудованого API-ключа.")
                BulletLine(icon: "eye", text: "Звіт не надсилає команди й не змінює дані RO App.")
            }
            Text("RO-APP Auditor · iOS companion · локальний аналітичний інструмент")
                .font(.system(size: 9, weight: .medium)).foregroundStyle(AuditStyle.muted).frame(maxWidth: .infinity).padding(.top, 7)
        }
    }
}

private struct TransactionDetailSheet: View {
    let row: AuditRow
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    HStack { Image(systemName: row.kind == .income ? "arrow.down.left" : row.kind == .transfer ? "arrow.left.arrow.right" : "arrow.up.right").foregroundStyle(row.kind == .income ? AuditStyle.accent : row.kind == .transfer ? AuditStyle.blue : AuditStyle.amber); Spacer(); Text(row.kind.rawValue.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(AuditStyle.muted) }
                    Text(money(row.amount, row.currency)).font(.system(size: 32, weight: .bold, design: .rounded)).frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.category).font(.system(size: 14, weight: .semibold)).foregroundStyle(AuditStyle.muted).frame(maxWidth: .infinity, alignment: .leading)
                    CardContainer {
                        DetailLine(label: "ID", value: row.id)
                        DetailLine(label: "Дата", value: row.date.formatted(date: .long, time: .omitted))
                DetailLine(label: "Рахунок", value: row.account.isEmpty ? "Не вказаний" : row.account)
                DetailLine(label: "Контрагент", value: row.counterparty.isEmpty ? "Не вказаний" : row.counterparty)
                        DetailLine(label: "Автор / працівник", value: row.person.isEmpty ? "Не вказаний" : row.person)
                        DetailLine(label: "Документ", value: row.document.isEmpty ? "Немає прив’язки" : row.document)
                        DetailLine(label: "Статус", value: row.status.isEmpty ? "Не вказаний" : row.status)
                        DetailLine(label: "Коментар", value: row.note.isEmpty ? "Немає" : row.note)
                    }
                    Text("Деталі залежать від того, які поля містить вихідний CSV.").font(.system(size: 10)).foregroundStyle(AuditStyle.muted)
                }.padding(18)
            }
            .background(AuditStyle.canvas)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() }.foregroundStyle(AuditStyle.accent) } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: reusable components

private struct SyncProgressBanner: View {
    let message: String
    let progress: Double
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 13, weight: .bold)).foregroundStyle(AuditStyle.blue)
                Text("Оновлення даних RO App").font(.system(size: 12, weight: .bold))
                Spacer()
                Button("Зупинити", action: onCancel).font(.system(size: 10, weight: .semibold)).foregroundStyle(AuditStyle.red)
            }
            ProgressView(value: progress).tint(AuditStyle.blue)
                .animation(.easeInOut(duration: 0.28), value: progress)
            Text(message).font(.system(size: 10, weight: .medium)).foregroundStyle(AuditStyle.muted).lineLimit(2)
        }
        .padding(13)
        .background(AuditStyle.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AuditStyle.blue.opacity(0.18), lineWidth: 1))
        .shadow(color: AuditStyle.shadow, radius: 12, y: 4)
        .accessibilityElement(children: .combine)
    }
}

private struct EmptyDataCard: View {
    let onImport: () -> Void
    let onSync: () -> Void
    let apiAvailable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(AuditStyle.blue)
                    .frame(width: 48, height: 48)
                    .background(AuditStyle.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Звіт поки порожній").font(.system(size: 16, weight: .bold, design: .rounded))
                    Text("Ваших фінансових записів тут ще немає.").font(.system(size: 12)).foregroundStyle(AuditStyle.muted)
                }
            }
            Button(action: onSync) {
                Label(apiAvailable ? "Оновити з RO App" : "Підключити RO App", systemImage: apiAvailable ? "arrow.triangle.2.circlepath" : "link")
            }.buttonStyle(PrimaryButtonStyle())
            Button(action: onImport) { Label("Імпортувати CSV", systemImage: "square.and.arrow.down") }.buttonStyle(SecondaryButtonStyle())
            Text("Після завантаження побудуються діаграми, календар активності та звіти PDF.")
                .font(.system(size: 11)).foregroundStyle(AuditStyle.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .background(AuditStyle.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(AuditStyle.separator, lineWidth: 1))
        .shadow(color: AuditStyle.shadow, radius: 14, y: 5)
    }
}

private struct ScreenHeading: View {
    let kicker: String; let title: String; let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(kicker).font(.system(size: 10, weight: .bold)).tracking(1.4).foregroundStyle(AuditStyle.accent)
            Text(title).font(.system(size: 27, weight: .bold, design: .rounded))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(AuditStyle.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct MetricCard: View {
    let title: String; let value: String; let icon: String; let tint: Color; let note: String
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack { Text(title).font(.system(size: 10, weight: .bold)).tracking(0.6).foregroundStyle(AuditStyle.muted); Spacer(); Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(tint) }
            Text(value).font(.system(size: 19, weight: .bold, design: .rounded)).minimumScaleFactor(0.72).lineLimit(1)
            Text(note).font(.system(size: 11)).foregroundStyle(AuditStyle.muted)
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(AuditStyle.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AuditStyle.separator, lineWidth: 1))
        .shadow(color: AuditStyle.shadow, radius: 9, y: 3)
    }
}

private struct CardSection<Content: View>: View {
    let title: String; let subtitle: String; let actionTitle: String?; let action: () -> Void; let content: Content
    init(title: String, subtitle: String, actionTitle: String?, action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title; self.subtitle = subtitle; self.actionTitle = actionTitle; self.action = action; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) { Text(title).font(.system(size: 13, weight: .bold)).tracking(0.45); Text(subtitle).font(.system(size: 11)).foregroundStyle(AuditStyle.muted) }
                Spacer(minLength: 4)
                if let actionTitle { Button(actionTitle, action: action).font(.system(size: 11, weight: .semibold)).foregroundStyle(AuditStyle.blue).buttonStyle(.plain) }
            }
            content
        }
        .padding(16).background(AuditStyle.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(AuditStyle.separator, lineWidth: 1))
        .shadow(color: AuditStyle.shadow, radius: 11, y: 4)
    }
}

private struct CardContainer<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(15).background(AuditStyle.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AuditStyle.separator, lineWidth: 1))
            .shadow(color: AuditStyle.shadow, radius: 9, y: 3)
    }
}

private struct OperationRow: View {
    let row: AuditRow
    var body: some View {
        HStack(spacing: 11) {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill((row.kind == .income ? AuditStyle.accent : row.kind == .transfer ? AuditStyle.blue : AuditStyle.amber).opacity(0.12)).frame(width: 42, height: 42)
                .overlay(Image(systemName: row.deleted ? "trash" : row.kind == .income ? "arrow.down.left" : row.kind == .transfer ? "arrow.left.arrow.right" : "arrow.up.right").font(.system(size: 13, weight: .bold)).foregroundStyle(row.deleted ? AuditStyle.red : row.kind == .income ? AuditStyle.accent : row.kind == .transfer ? AuditStyle.blue : AuditStyle.amber))
            VStack(alignment: .leading, spacing: 4) {
                HStack { Text(row.category.isEmpty ? "Без категорії" : row.category).font(.system(size: 13, weight: .semibold)); if row.deleted { Text("ВИДАЛЕНО").font(.system(size: 8, weight: .heavy)).foregroundStyle(AuditStyle.red) } }
                Text("\(row.date.formatted(date: .abbreviated, time: .omitted)) · \(row.counterparty.isEmpty ? row.id : row.counterparty)").font(.system(size: 11)).foregroundStyle(AuditStyle.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
                Text("\(row.kind == .income ? "+" : row.kind == .transfer ? "↔ " : "−")\(money(row.amount, row.currency))")
                .font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(row.kind == .income ? AuditStyle.accent : row.kind == .transfer ? AuditStyle.blue : Color.primary).lineLimit(1).minimumScaleFactor(0.72)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(AuditStyle.separator).frame(height: 1) }
        .contentShape(Rectangle())
    }
}

private struct SignalRow: View {
    let signal: AuditSignal; let action: () -> Void
    private var tint: Color { switch signal.severity { case .high: AuditStyle.red; case .medium: AuditStyle.amber; case .info: AuditStyle.blue } }
    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: signal.severity == .high ? "exclamationmark.circle.fill" : signal.severity == .medium ? "doc.text.magnifyingglass" : "arrow.up.right.circle.fill").font(.system(size: 15)).foregroundStyle(tint).padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text(signal.title).font(.system(size: 12, weight: .semibold)); Spacer(); Text(signal.severity.rawValue).font(.system(size: 8, weight: .bold)).foregroundStyle(tint) }
                    Text(signal.detail).font(.system(size: 10)).foregroundStyle(AuditStyle.muted).multilineTextAlignment(.leading)
                    Text("\(signal.row.id) · \(money(signal.amount, signal.currency))").font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(Color.primary.opacity(0.78))
                }
            }
            .padding(11).background(AuditStyle.raised.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
    }
}

private struct FilterChip: View {
    let title: String; let selected: Bool; let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? AuditStyle.bg : AuditStyle.muted)
                .padding(.horizontal, 13).padding(.vertical, 10)
                .background(selected ? AuditStyle.accent : AuditStyle.panel, in: Capsule())
                .overlay(Capsule().stroke(selected ? AuditStyle.accent.opacity(0.25) : AuditStyle.separator, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .scaleEffect(selected ? 1 : 0.98)
        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: selected)
    }
}

private struct MenuPill: View {
    let title: String; let selected: Bool
    var body: some View { HStack(spacing: 5) { Text(title); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }.font(.system(size: 10, weight: .semibold)).foregroundStyle(selected ? AuditStyle.bg : AuditStyle.muted).padding(.horizontal, 11).padding(.vertical, 8).background(selected ? AuditStyle.accent : AuditStyle.panel, in: Capsule()) }
}

private struct LegendDot: View {
    let color: Color; let label: String
    var body: some View { HStack(spacing: 5) { Circle().fill(color).frame(width: 6, height: 6); Text(label).font(.system(size: 9)).foregroundStyle(AuditStyle.muted) } }
}

private struct CategoryAmountRow: View {
    let name: String; let amount: Double; let total: Double; let currency: String
    private var ratio: Double { total > 0 ? min(amount / total, 1) : 0 }
    var body: some View {
        VStack(spacing: 6) {
            HStack { Text(name).font(.system(size: 11, weight: .medium)); Spacer(); Text(money(amount, currency)).font(.system(size: 11, weight: .bold, design: .rounded)) }
            GeometryReader { proxy in ZStack(alignment: .leading) { Capsule().fill(AuditStyle.separator); Capsule().fill(AuditStyle.blue.gradient).frame(width: proxy.size.width * ratio) } }.frame(height: 4)
        }.padding(.vertical, 4)
    }
}

private struct SummaryLine: View {
    let name: String; let value: Double; let currency: String; let tint: Color
    var body: some View { HStack { Circle().fill(tint).frame(width: 6, height: 6); Text(name).font(.system(size: 12)).foregroundStyle(AuditStyle.muted); Spacer(); Text(money(value, currency)).font(.system(size: 12, weight: .semibold, design: .rounded)) }.padding(.vertical, 4) }
}

private struct SignalCountCard: View {
    let value: String; let title: String; let color: Color
    var body: some View { VStack(alignment: .leading, spacing: 6) { Text(value).font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(color); Text(title).font(.system(size: 9, weight: .medium)).foregroundStyle(AuditStyle.muted) }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(AuditStyle.panel, in: RoundedRectangle(cornerRadius: 13)) }
}

private struct EmptyState: View {
    let icon: String; let title: String; let note: String
    var body: some View { VStack(spacing: 7) { Image(systemName: icon).font(.system(size: 20)).foregroundStyle(AuditStyle.muted); Text(title).font(.system(size: 12, weight: .semibold)); Text(note).font(.system(size: 10)).foregroundStyle(AuditStyle.muted).multilineTextAlignment(.center) }.frame(maxWidth: .infinity).padding(.vertical, 18) }
}

private struct DetailLine: View {
    let label: String; let value: String
    var body: some View { HStack(alignment: .top, spacing: 14) { Text(label).font(.system(size: 11)).foregroundStyle(AuditStyle.muted).frame(width: 115, alignment: .leading); Text(value).font(.system(size: 11, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading) }.padding(.vertical, 7).overlay(alignment: .bottom) { Rectangle().fill(AuditStyle.separator).frame(height: 1) } }
}

private struct BulletLine: View {
    let icon: String; let text: String
    var body: some View { HStack(alignment: .top, spacing: 9) { Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(AuditStyle.accent).frame(width: 17); Text(text).font(.system(size: 11)).foregroundStyle(AuditStyle.muted).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading) }
}

private struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .bold))
            .foregroundStyle(AuditStyle.bg).frame(maxWidth: .infinity).padding(.vertical, 14).padding(.horizontal, 15)
            .background(AuditStyle.accent.opacity(configuration.isPressed ? 0.88 : 1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AuditStyle.accent.opacity(0.24), lineWidth: 1))
            .shadow(color: AuditStyle.accent.opacity(configuration.isPressed ? 0.04 : 0.16), radius: 8, y: 4)
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.62), value: configuration.isPressed)
    }
}
private struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.primary).frame(maxWidth: .infinity).padding(.vertical, 14).padding(.horizontal, 15)
            .background(AuditStyle.raised.opacity(configuration.isPressed ? 0.76 : 1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AuditStyle.separator, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.66), value: configuration.isPressed)
    }
}

private struct DayFlow: Identifiable { let day: Int; let income: Double; let expense: Double; var id: Int { day } }
private struct ReportSlice: Identifiable { let name: String; let amount: Double; var id: String { name } }

private struct HeatmapDayCell: View {
    let date: Date
    let count: Int
    let peak: Int
    let selected: Bool
    let action: () -> Void

    private var fill: Color {
        guard count > 0 else { return AuditStyle.raised }
        let strength = 0.18 + 0.66 * Double(count) / Double(max(peak, 1))
        return AuditStyle.accent.opacity(strength)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(date.formatted(.dateTime.day())).font(.system(size: 12, weight: selected ? .bold : .semibold, design: .rounded))
                Text(count > 0 ? "\(count)" : " ").font(.system(size: 8, weight: .medium, design: .rounded)).foregroundStyle(AuditStyle.muted)
            }
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? AuditStyle.blue : AuditStyle.separator, lineWidth: selected ? 2 : 1))
            .scaleEffect(selected ? 1.03 : 1)
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.3, dampingFraction: 0.68), value: selected)
        .sensoryFeedback(.selection, trigger: selected)
        .accessibilityLabel("\(date.formatted(date: .complete, time: .omitted)), \(count) операцій")
    }
}

private struct ShareItem: Identifiable { let id = UUID(); let url: URL }

private func money(_ value: Double, _ currency: String) -> String {
    let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "uk_UA"); formatter.numberStyle = .decimal; formatter.maximumFractionDigits = 0
    return "\(formatter.string(from: NSNumber(value: value)) ?? "0") \(currency)"
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private enum PDFReportBuilder {
    private static let navy = UIColor(red: 0.08, green: 0.13, blue: 0.20, alpha: 1)
    private static let blue = UIColor(red: 0.20, green: 0.44, blue: 0.82, alpha: 1)
    private static let accent = UIColor(red: 0.20, green: 0.56, blue: 0.92, alpha: 1)
    private static let red = UIColor(red: 0.76, green: 0.27, blue: 0.31, alpha: 1)
    private static let muted = UIColor(red: 0.40, green: 0.47, blue: 0.56, alpha: 1)
    private static let line = UIColor(red: 0.86, green: 0.89, blue: 0.93, alpha: 1)
    private static let paper = UIColor(red: 0.965, green: 0.975, blue: 0.99, alpha: 1)

    private struct DaySummary {
        let date: Date
        let income: Double
        let expense: Double
        let count: Int
    }

    private struct WarningSummary {
        let title: String
        let detail: String
        let count: Int
        let severity: AuditSignal.Severity
    }

    static func create(rows: [AuditRow], signals: [AuditSignal], currency: String, periodStart: Date, periodEnd: Date) throws -> URL {
        let pageSize = CGSize(width: 595, height: 842)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            "Title": "RO Auditor — фінансовий звіт",
            "Creator": "RO Auditor iOS"
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize), format: format)
        let sortedRows = rows.sorted { $0.date > $1.date }
        let daily = makeDays(rows: sortedRows, start: periodStart, end: periodEnd)
        let warnings = Dictionary(grouping: signals, by: \.title).map { pair in
            let sample = pair.value.first
            let detail = sample.map { "\($0.detail) · приклад ID \($0.row.id)" } ?? "Перегляньте операції та документи."
            return WarningSummary(title: pair.key, detail: detail, count: pair.value.count, severity: sample?.severity ?? .medium)
        }.sorted { severityRank($0.severity) < severityRank($1.severity) }
        let output = renderer.pdfData { context in
            drawSummaryPage(context: context, rows: sortedRows, daily: daily, currency: currency, start: periodStart, end: periodEnd)
            drawDetailPage(context: context, rows: sortedRows, daily: daily, warnings: warnings, currency: currency, start: periodStart, end: periodEnd)
            drawOperationPages(context: context, rows: sortedRows, currency: currency, start: periodStart, end: periodEnd)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmm"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RO_Audit_\(formatter.string(from: .now)).pdf")
        try output.write(to: url, options: .atomic)
        return url
    }

    private static func makeDays(rows: [AuditRow], start: Date, end: Date) -> [DaySummary] {
        let calendar = Calendar.current
        let dayCount = max(calendar.dateComponents([.day], from: start, to: end).day ?? 1, 1)
        return (0..<dayCount).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let dayRows = rows.filter { calendar.isDate($0.date, inSameDayAs: date) }
            return DaySummary(date: date,
                             income: dayRows.filter { $0.kind == .income }.reduce(0) { $0 + $1.amount },
                             expense: dayRows.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amount },
                             count: dayRows.count)
        }
    }

    private static func drawSummaryPage(context: UIGraphicsPDFRendererContext, rows: [AuditRow], daily: [DaySummary], currency: String, start: Date, end: Date) {
        context.beginPage()
        let bounds = context.pdfContextBounds
        UIColor.white.setFill()
        UIRectFill(bounds)

        rounded(CGRect(x: 28, y: 25, width: 539, height: 78), color: navy, radius: 20)
        drawText("RO AUDITOR", in: CGRect(x: 48, y: 39, width: 250, height: 19), size: 10, weight: .bold, color: UIColor.white)
        drawText("Фінансовий звіт", in: CGRect(x: 48, y: 57, width: 360, height: 26), size: 20, weight: .bold, color: UIColor.white)
        drawText("\(start.formatted(date: .abbreviated, time: .omitted)) — \(end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)) · \(currency)", in: CGRect(x: 355, y: 56, width: 190, height: 25), size: 10, weight: .medium, color: UIColor.white.withAlphaComponent(0.82), alignment: .right)

        let income = rows.filter { $0.kind == .income && !$0.deleted }.reduce(0) { $0 + $1.amount }
        let expense = rows.filter { $0.kind == .expense && !$0.deleted }.reduce(0) { $0 + $1.amount }
        let net = income - expense
        let metrics: [(String, String, UIColor)] = [
            ("НАДІЙШЛО", money(income, currency), accent),
            ("ВИТРАЧЕНО", money(expense, currency), red),
            ("ЧИСТИЙ РУХ", money(net, currency), net >= 0 ? blue : red)
        ]
        for (index, metric) in metrics.enumerated() {
            let x = 28 + CGFloat(index) * 182
            rounded(CGRect(x: x, y: 116, width: 171, height: 78), color: paper, radius: 15)
            drawText(metric.0, in: CGRect(x: x + 13, y: 128, width: 145, height: 13), size: 8, weight: .bold, color: muted)
            drawText(metric.1, in: CGRect(x: x + 13, y: 148, width: 145, height: 24), size: 15, weight: .bold, color: metric.2)
        }

        drawText("РУХ КОШТІВ ПО ДНЯХ", in: CGRect(x: 32, y: 211, width: 270, height: 16), size: 10, weight: .bold, color: navy)
        drawText("\(rows.count) записів", in: CGRect(x: 410, y: 211, width: 150, height: 16), size: 9, weight: .medium, color: muted, alignment: .right)
        rounded(CGRect(x: 28, y: 233, width: 539, height: 204), color: paper, radius: 15)
        drawFlowChart(daily, in: CGRect(x: 53, y: 258, width: 492, height: 145))
        drawLegend(x: 47, y: 414)

        drawText("СТРУКТУРА ВИТРАТ", in: CGRect(x: 32, y: 450, width: 250, height: 16), size: 10, weight: .bold, color: navy)
        let expenses = rows.filter { $0.kind == .expense && !$0.deleted }
        let groups = Dictionary(grouping: expenses, by: { $0.category.isEmpty ? "Без категорії" : $0.category })
            .map { ($0.key, $0.value.reduce(0) { $0 + $1.amount }) }
            .sorted { $0.1 > $1.1 }.prefix(6)
        rounded(CGRect(x: 28, y: 472, width: 539, height: 156), color: paper, radius: 15)
        let maximum = max(groups.map(\.1).max() ?? 1, 1)
        for (index, item) in groups.enumerated() {
            let y = CGFloat(486 + index * 22)
            drawText(item.0, in: CGRect(x: 43, y: y, width: 145, height: 15), size: 9, weight: .medium, color: navy)
            rounded(CGRect(x: 196, y: y + 4, width: 225, height: 7), color: line, radius: 4)
            rounded(CGRect(x: 196, y: y + 4, width: 225 * CGFloat(item.1 / maximum), height: 7), color: blue, radius: 4)
            drawText(money(item.1, currency), in: CGRect(x: 428, y: y, width: 125, height: 15), size: 8, weight: .semibold, color: navy, alignment: .right)
        }
        if groups.isEmpty { drawText("За період витрат немає.", in: CGRect(x: 44, y: 490, width: 300, height: 18), size: 10, weight: .medium, color: muted) }

        drawText("АКТИВНІСТЬ", in: CGRect(x: 32, y: 641, width: 250, height: 16), size: 10, weight: .bold, color: navy)
        rounded(CGRect(x: 28, y: 664, width: 539, height: 74), color: paper, radius: 15)
        drawActivity(daily, in: CGRect(x: 44, y: 678, width: 506, height: 38))
        drawText("Інтенсивність = кількість операцій за день", in: CGRect(x: 42, y: 747, width: 390, height: 13), size: 8, weight: .medium, color: muted)
        drawText("Фінансовий звіт · RO Auditor", in: CGRect(x: 30, y: 807, width: 300, height: 14), size: 8, weight: .medium, color: muted)
        drawText("1", in: CGRect(x: 540, y: 807, width: 24, height: 14), size: 8, weight: .medium, color: muted, alignment: .right)
    }

    private static func drawFlowChart(_ days: [DaySummary], in rect: CGRect) {
        guard !days.isEmpty else { return }
        let context = UIGraphicsGetCurrentContext()
        let maxValue = max(days.map { max($0.income, $0.expense) }.max() ?? 1, 1)
        let top = rect.minY + 9
        let bottom = rect.maxY - 20
        let height = bottom - top
        let width = rect.width
        for line in 0..<4 {
            let y = top + height * CGFloat(line) / 3
            context?.setStrokeColor(PDFReportBuilder.line.cgColor)
            context?.setLineWidth(0.6)
            context?.move(to: CGPoint(x: rect.minX, y: y))
            context?.addLine(to: CGPoint(x: rect.maxX, y: y))
            context?.strokePath()
        }
        let step = width / CGFloat(days.count)
        let barWidth = min(7, max(2, step * 0.28))
        for (index, day) in days.enumerated() {
            let center = rect.minX + step * (CGFloat(index) + 0.5)
            let inHeight = height * CGFloat(day.income / maxValue)
            let outHeight = height * CGFloat(day.expense / maxValue)
            rounded(CGRect(x: center - barWidth - 1, y: bottom - inHeight, width: barWidth, height: max(inHeight, 1)), color: accent, radius: min(3, barWidth / 2))
            rounded(CGRect(x: center + 1, y: bottom - outHeight, width: barWidth, height: max(outHeight, 1)), color: red, radius: min(3, barWidth / 2))
            if days.count <= 8 || index.isMultiple(of: 5) || index == days.count - 1 {
                let dayLabel = Calendar.current.component(.day, from: day.date)
                drawText("\(dayLabel)", in: CGRect(x: center - 12, y: bottom + 4, width: 24, height: 12), size: 7, weight: .medium, color: muted, alignment: .center)
            }
        }
    }

    private static func drawDetailPage(context: UIGraphicsPDFRendererContext, rows: [AuditRow], daily: [DaySummary], warnings: [WarningSummary], currency: String, start: Date, end: Date) {
        context.beginPage()
        let bounds = context.pdfContextBounds
        UIColor.white.setFill()
        UIRectFill(bounds)
        rounded(CGRect(x: 28, y: 25, width: 539, height: 68), color: navy, radius: 18)
        drawText("СТРУКТУРА Й ПІДКАЗКИ", in: CGRect(x: 46, y: 43, width: 350, height: 20), size: 15, weight: .bold, color: UIColor.white)
        let periodLabel = "\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)) · \(currency)"
        drawText(periodLabel, in: CGRect(x: 352, y: 47, width: 190, height: 15), size: 8, weight: .medium, color: UIColor.white.withAlphaComponent(0.82), alignment: .right)

        drawText("СТРУКТУРА ВИТРАТ", in: CGRect(x: 32, y: 108, width: 250, height: 16), size: 10, weight: .bold, color: navy)
        rounded(CGRect(x: 28, y: 130, width: 539, height: 215), color: paper, radius: 15)
        let expenses = rows.filter { $0.kind == .expense && !$0.deleted }
        var categories = Dictionary(grouping: expenses, by: { $0.category.isEmpty ? "Без категорії" : $0.category })
            .map { ($0.key, $0.value.reduce(0) { $0 + $1.amount }) }
            .sorted { $0.1 > $1.1 }
        if categories.count > 5 {
            let rest = categories.dropFirst(5).reduce(0) { $0 + $1.1 }
            categories = Array(categories.prefix(5)) + [("Інші категорії", rest)]
        }
        let palette = [accent, blue, UIColor(red: 0.46, green: 0.40, blue: 0.86, alpha: 1), UIColor(red: 0.94, green: 0.64, blue: 0.25, alpha: 1), red, UIColor(red: 0.20, green: 0.68, blue: 0.72, alpha: 1)]
        let totalExpenses = categories.reduce(0) { $0 + $1.1 }
        if categories.isEmpty {
            drawText("У вибраному періоді витрат немає.", in: CGRect(x: 52, y: 207, width: 360, height: 20), size: 11, weight: .medium, color: muted)
        } else {
            drawDonut(categories: categories, total: totalExpenses, currency: currency, palette: palette, in: CGRect(x: 45, y: 151, width: 210, height: 176))
            for (index, item) in categories.enumerated() {
                let y = CGFloat(158 + index * 28)
                rounded(CGRect(x: 277, y: y + 3, width: 10, height: 10), color: palette[index % palette.count], radius: 4)
                drawText(item.0, in: CGRect(x: 295, y: y, width: 153, height: 15), size: 9, weight: .medium, color: navy)
                let share = totalExpenses > 0 ? item.1 / totalExpenses : 0
                drawText("\(Int((share * 100).rounded()))%  ·  \(money(item.1, currency))", in: CGRect(x: 442, y: y, width: 108, height: 15), size: 8, weight: .semibold, color: muted, alignment: .right)
            }
        }

        drawText("ОБ’ЄМНА КАРТА АКТИВНОСТІ", in: CGRect(x: 32, y: 360, width: 300, height: 16), size: 10, weight: .bold, color: navy)
        drawText("Висота стовпчика = кількість операцій за день", in: CGRect(x: 315, y: 360, width: 245, height: 15), size: 8, weight: .medium, color: muted, alignment: .right)
        rounded(CGRect(x: 28, y: 383, width: 539, height: 175), color: paper, radius: 15)
        draw3DActivityMap(daily, in: CGRect(x: 42, y: 393, width: 510, height: 145))
        drawText("Пн        Вт        Ср        Чт        Пт        Сб        Нд", in: CGRect(x: 93, y: 539, width: 410, height: 12), size: 7, weight: .medium, color: muted, alignment: .center)

        drawText("ПІДКАЗКИ ДЛЯ ПЕРЕВІРКИ", in: CGRect(x: 32, y: 574, width: 300, height: 16), size: 10, weight: .bold, color: navy)
        drawText("Автоматичні сигнали — це привід звірити дані, а не висновок про помилку.", in: CGRect(x: 250, y: 574, width: 310, height: 15), size: 8, weight: .medium, color: muted, alignment: .right)
        rounded(CGRect(x: 28, y: 597, width: 539, height: 184), color: paper, radius: 15)
        if warnings.isEmpty {
            drawText("За правилами автоматичної перевірки сигналів у цьому періоді не знайдено.", in: CGRect(x: 47, y: 623, width: 490, height: 22), size: 10, weight: .medium, color: muted)
        } else {
            for (index, warning) in warnings.prefix(4).enumerated() {
                let y = CGFloat(611 + index * 40)
                let tint = warning.severity == .high ? red : warning.severity == .info ? blue : UIColor(red: 0.78, green: 0.50, blue: 0.13, alpha: 1)
                rounded(CGRect(x: 43, y: y + 3, width: 26, height: 24), color: tint.withAlphaComponent(0.12), radius: 8)
                drawText("\(warning.count)", in: CGRect(x: 43, y: y + 9, width: 26, height: 12), size: 9, weight: .bold, color: tint, alignment: .center)
                drawText(warning.title, in: CGRect(x: 80, y: y + 1, width: 210, height: 15), size: 9, weight: .bold, color: navy)
                drawText(warning.detail, in: CGRect(x: 80, y: y + 17, width: 456, height: 14), size: 8, weight: .medium, color: muted)
                if index < min(warnings.count, 4) - 1 {
                    context.cgContext.setStrokeColor(line.cgColor)
                    context.cgContext.setLineWidth(0.5)
                    context.cgContext.move(to: CGPoint(x: 80, y: y + 37))
                    context.cgContext.addLine(to: CGPoint(x: 545, y: y + 37))
                    context.cgContext.strokePath()
                }
            }
        }
        drawText("Сигнали побудовані за полями, доступними в імпорті або API. Звіряйте первинні документи.", in: CGRect(x: 31, y: 788, width: 480, height: 14), size: 7, weight: .medium, color: muted)
        drawText("2", in: CGRect(x: 540, y: 807, width: 24, height: 14), size: 8, weight: .medium, color: muted, alignment: .right)
    }

    private static func drawDonut(categories: [(String, Double)], total: Double, currency: String, palette: [UIColor], in rect: CGRect) {
        guard total > 0, !categories.isEmpty else { return }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer: CGFloat = 68
        let inner: CGFloat = 43
        var angle = -CGFloat.pi / 2
        for (index, item) in categories.enumerated() {
            let sweep = CGFloat(item.1 / total) * 2 * .pi
            let path = UIBezierPath()
            path.addArc(withCenter: center, radius: outer, startAngle: angle, endAngle: angle + sweep, clockwise: true)
            path.addArc(withCenter: center, radius: inner, startAngle: angle + sweep, endAngle: angle, clockwise: false)
            path.close()
            palette[index % palette.count].setFill()
            path.fill()
            angle += sweep
        }
        drawText("ВИТРАТИ", in: CGRect(x: center.x - 38, y: center.y - 11, width: 76, height: 12), size: 7, weight: .bold, color: muted, alignment: .center)
        drawText(money(total, currency), in: CGRect(x: center.x - 58, y: center.y + 2, width: 116, height: 19), size: 10, weight: .bold, color: navy, alignment: .center)
    }

    private static func draw3DActivityMap(_ days: [DaySummary], in rect: CGRect) {
        guard let firstDate = days.first?.date else { return }
        let calendar = Calendar.current
        let maxCount = max(days.map(\.count).max() ?? 1, 1)
        for day in days {
            let dayNumber = calendar.component(.day, from: day.date)
            let weekday = (calendar.component(.weekday, from: day.date) + 5) % 7
            let monthFirst = calendar.dateInterval(of: .month, for: day.date)?.start ?? firstDate
            let firstOffset = (calendar.component(.weekday, from: monthFirst) + 5) % 7
            let week = (dayNumber - 1 + firstOffset) / 7
            let baseX = rect.minX + 32 + CGFloat(weekday) * 46 + CGFloat(week) * 23
            let baseY = rect.maxY - 16 - CGFloat(weekday) * 12 + CGFloat(week) * 20
            let height = day.count == 0 ? 3 : 7 + 26 * CGFloat(day.count) / CGFloat(maxCount)
            let cx = baseX
            let cy = baseY - height
            let top = CGPoint(x: cx, y: cy - 7)
            let right = CGPoint(x: cx + 16, y: cy)
            let bottom = CGPoint(x: cx, y: cy + 7)
            let left = CGPoint(x: cx - 16, y: cy)

            let leftFace = UIBezierPath()
            leftFace.move(to: left); leftFace.addLine(to: bottom)
            leftFace.addLine(to: CGPoint(x: cx, y: baseY + 7)); leftFace.addLine(to: CGPoint(x: cx - 16, y: baseY)); leftFace.close()
            navy.withAlphaComponent(day.count == 0 ? 0.08 : 0.45).setFill(); leftFace.fill()

            let rightFace = UIBezierPath()
            rightFace.move(to: bottom); rightFace.addLine(to: right)
            rightFace.addLine(to: CGPoint(x: cx + 16, y: baseY)); rightFace.addLine(to: CGPoint(x: cx, y: baseY + 7)); rightFace.close()
            blue.withAlphaComponent(day.count == 0 ? 0.08 : 0.72).setFill(); rightFace.fill()

            let topFace = UIBezierPath()
            topFace.move(to: top); topFace.addLine(to: right); topFace.addLine(to: bottom); topFace.addLine(to: left); topFace.close()
            let intensity = day.count == 0 ? 0.10 : 0.35 + 0.65 * Double(day.count) / Double(maxCount)
            accent.withAlphaComponent(intensity).setFill(); topFace.fill()
            contextLine(topFace, color: UIColor.white.withAlphaComponent(0.6))
            if day.count > 0 {
                drawText("\(day.count)", in: CGRect(x: cx - 9, y: cy - 4, width: 18, height: 9), size: 6, weight: .bold, color: navy, alignment: .center)
            }
        }
    }

    private static func contextLine(_ path: UIBezierPath, color: UIColor) {
        color.setStroke()
        path.lineWidth = 0.45
        path.stroke()
    }

    private static func severityRank(_ severity: AuditSignal.Severity) -> Int {
        switch severity { case .high: 0; case .medium: 1; case .info: 2 }
    }

    private static func drawActivity(_ days: [DaySummary], in rect: CGRect) {
        guard !days.isEmpty else { return }
        let maxCount = max(days.map(\.count).max() ?? 1, 1)
        let gap: CGFloat = 3
        let size = min(15, (rect.width - gap * CGFloat(days.count - 1)) / CGFloat(days.count))
        let totalWidth = size * CGFloat(days.count) + gap * CGFloat(days.count - 1)
        let startX = rect.midX - totalWidth / 2
        for (index, day) in days.enumerated() {
            let intensity = day.count == 0 ? 0 : 0.14 + 0.78 * Double(day.count) / Double(maxCount)
            let color = day.count == 0 ? line : accent.withAlphaComponent(intensity)
            rounded(CGRect(x: startX + CGFloat(index) * (size + gap), y: rect.minY + 8, width: size, height: size), color: color, radius: 4)
            if size >= 11 && (days.count <= 8 || index.isMultiple(of: 5)) {
                drawText("\(Calendar.current.component(.day, from: day.date))", in: CGRect(x: startX + CGFloat(index) * (size + gap) - 2, y: rect.minY + 25, width: size + 4, height: 10), size: 6, weight: .medium, color: muted, alignment: .center)
            }
        }
    }

    private static func drawLegend(x: CGFloat, y: CGFloat) {
        rounded(CGRect(x: x, y: y + 2, width: 8, height: 8), color: accent, radius: 3)
        drawText("Надходження", in: CGRect(x: x + 12, y: y, width: 92, height: 13), size: 8, weight: .medium, color: muted)
        rounded(CGRect(x: x + 111, y: y + 2, width: 8, height: 8), color: red, radius: 3)
        drawText("Витрати", in: CGRect(x: x + 123, y: y, width: 70, height: 13), size: 8, weight: .medium, color: muted)
    }

    private static func drawOperationPages(context: UIGraphicsPDFRendererContext, rows: [AuditRow], currency: String, start: Date, end: Date) {
        let pageSize = context.pdfContextBounds.size
        let perPage = 23
        let chunks = stride(from: 0, to: rows.count, by: perPage)
        for (pageIndex, offset) in chunks.enumerated() {
            context.beginPage()
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: pageSize))
            rounded(CGRect(x: 28, y: 25, width: 539, height: 68), color: navy, radius: 18)
            drawText("ОПЕРАЦІЇ · \(start.formatted(date: .abbreviated, time: .omitted)) — \(end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))", in: CGRect(x: 46, y: 43, width: 490, height: 20), size: 13, weight: .bold, color: UIColor.white)
            rounded(CGRect(x: 28, y: 109, width: 539, height: 29), color: paper, radius: 9)
            drawText("ДАТА", in: CGRect(x: 39, y: 117, width: 68, height: 12), size: 8, weight: .bold, color: muted)
            drawText("ТИП / КАТЕГОРІЯ", in: CGRect(x: 111, y: 117, width: 135, height: 12), size: 8, weight: .bold, color: muted)
            drawText("КОНТРАГЕНТ", in: CGRect(x: 252, y: 117, width: 136, height: 12), size: 8, weight: .bold, color: muted)
            drawText("СУМА", in: CGRect(x: 390, y: 117, width: 95, height: 12), size: 8, weight: .bold, color: muted, alignment: .right)
            drawText("ID", in: CGRect(x: 491, y: 117, width: 64, height: 12), size: 8, weight: .bold, color: muted, alignment: .right)

            for rowIndex in 0..<perPage {
                let sourceIndex = offset + rowIndex
                guard sourceIndex < rows.count else { break }
                let row = rows[sourceIndex]
                let y = CGFloat(147 + rowIndex * 27)
                let color = row.deleted ? muted : row.kind == .income ? accent : row.kind == .transfer ? blue : red
                if rowIndex.isMultiple(of: 2) { rounded(CGRect(x: 31, y: y - 3, width: 533, height: 25), color: paper, radius: 6) }
                drawText(row.date.formatted(date: .numeric, time: .omitted), in: CGRect(x: 39, y: y + 3, width: 68, height: 13), size: 8, weight: .medium, color: muted)
                drawText("\(row.kind.rawValue) · \(row.category.isEmpty ? "Без категорії" : row.category)", in: CGRect(x: 111, y: y + 3, width: 135, height: 13), size: 8, weight: .medium, color: navy)
                drawText(row.counterparty.isEmpty ? "—" : row.counterparty, in: CGRect(x: 252, y: y + 3, width: 136, height: 13), size: 8, weight: .medium, color: navy)
                drawText(money(row.amount, currency), in: CGRect(x: 390, y: y + 3, width: 95, height: 13), size: 8, weight: .semibold, color: color, alignment: .right)
                drawText(row.id, in: CGRect(x: 491, y: y + 3, width: 64, height: 13), size: 7, weight: .medium, color: muted, alignment: .right)
            }
            drawText("RO Auditor · локальний звіт", in: CGRect(x: 30, y: 807, width: 300, height: 14), size: 8, weight: .medium, color: muted)
            drawText("\(pageIndex + 3)", in: CGRect(x: 540, y: 807, width: 24, height: 14), size: 8, weight: .medium, color: muted, alignment: .right)
        }
    }

    private static func rounded(_ rect: CGRect, color: UIColor, radius: CGFloat) {
        color.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
    }

    private static func drawText(_ value: String, in rect: CGRect, size: CGFloat, weight: UIFont.Weight, color: UIColor, alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: style
        ]
        (value as NSString).draw(in: rect, withAttributes: attributes)
    }
}
