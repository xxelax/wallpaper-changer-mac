import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject private var s = Settings.shared

    private var screenWidth: Int {
        NSScreen.screens.map { Int($0.frame.width * $0.backingScaleFactor) }.max() ?? 0
    }

    private let weekdays: [(Int, String)] = [(2, "Понедельник"), (3, "Вторник"), (4, "Среда"), (5, "Четверг"),
                                             (6, "Пятница"), (7, "Суббота"), (1, "Воскресенье")]

    /// DatePicker работает с датой, а храним только часы и минуты.
    private var timeBinding: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: s.changeMinutes / 60, minute: s.changeMinutes % 60, second: 0, of: Date()) ?? Date() },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                s.changeMinutes = (c.hour ?? 10) * 60 + (c.minute ?? 0)
            })
    }

    var body: some View {
        Form {
            Section("Системные настройки") {
                // одна строка формы (а не две) — без разделительной линии, как цельный блок
                VStack(spacing: 12) {
                    Toggle("Одинаковые обои на всех экранах", isOn: $s.sameOnAllScreens).toggleStyle(SmallSwitch())
                    Toggle("Запускать при входе в систему", isOn: $s.launchAtLogin).toggleStyle(SmallSwitch())
                }
                .padding(.vertical, 4)
            }

            Section {
                // 3 колонки с широким промежутком — чтобы переключатель не казался относящимся к соседней теме
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 36, alignment: .leading), count: 3),
                          alignment: .leading, spacing: 12) {
                    ForEach(presetTopics, id: \.title) { t in
                        Toggle(t.title, isOn: Binding(
                            get: { s.topics.contains(t.title) },
                            set: { on in if on { s.topics.insert(t.title) } else { s.topics.remove(t.title) } }))
                        .toggleStyle(SmallSwitch())   // переключатели поменьше (29.11.2026); откат — папка «Откат»
                    }
                }
                .padding(.vertical, 4)
                TextField("Свои темы", text: $s.customTopics, prompt: Text("по-английски через запятую: lavender, iceland"))
            } header: {
                HStack {
                    Text("Тематики")
                    Spacer()
                    Button("Выбрать все") { s.topics = Set(presetTopics.map(\.title)) }
                        .disabled(s.topics.count == presetTopics.count)
                    Button("Снять все") { s.topics = [] }
                        .disabled(s.topics.isEmpty)
                }
                .controlSize(.small)
            }

            Section("Как часто менять") {
                // Системный сегментный переключатель SwiftUI не растягивается — берём NSSegmentedControl с равными сегментами.
                FullWidthSegments(labels: Interval.allCases.map(\.title), selection: Binding(
                    get: { Interval.allCases.firstIndex(of: s.interval) ?? 0 },
                    set: { s.interval = Interval.allCases[$0] }))
                .frame(maxWidth: .infinity)
                switch s.interval {
                case .hour:
                    Text("Каждый час после последней смены.").foregroundStyle(.secondary)
                case .day:
                    DatePicker("Во сколько", selection: timeBinding, displayedComponents: .hourAndMinute)
                case .week:
                    Picker("День", selection: $s.changeWeekday) {
                        ForEach(weekdays, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    DatePicker("Во сколько", selection: timeBinding, displayedComponents: .hourAndMinute)
                case .manual:
                    HStack {
                        Text("Обои меняются только по кнопке.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Поменять обои") { Task { await Engine.shared.changeAll() } }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }

            Section {
                Picker("Минимальная ширина фото", selection: $s.minSize) {
                    ForEach(MinSize.allCases) { m in
                        Text(m == .screen ? "Под мой экран (\(screenWidth))" : m.title).tag(m)
                    }
                }
            } header: { Text("Качество") } footer: {
                Text("Берутся только горизонтальные фото не меньше этой ширины — ничего не растягивается.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                SourceRow(name: "Pixabay", on: $s.pixabayOn, key: $s.pixabayKey,
                          help: "Обычный ключ даёт до 1280 px", link: "https://pixabay.com/api/docs/")
                FreeSource(name: "Избранное Wikimedia", note: "Лучшие фото по голосованию сообщества, 4000+ px", on: $s.wikimediaOn)
                FreeSource(name: "Wallhaven", note: "Сайт обоев, большой выбор. Только для себя — права не проверяются", on: $s.wallhavenOn)
                FreeSource(name: "NASA", note: "Снимки телескопов — только для темы «Космос»", on: $s.nasaOn)
            } header: { Text("Источники") } footer: {
                Text("Сейчас в работе: \(s.activeProviders.map(\.title).joined(separator: ", ")).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Диск") {
                Stepper("Хранить последних фото: \(s.keepCount)", value: $s.keepCount, in: 10...200, step: 10)
                HStack {
                    Text("~/Pictures/Обои · Избранное не удаляется").foregroundStyle(.secondary)
                    Spacer()
                    Button("Открыть папку") { NSWorkspace.shared.open(Engine.shared.folder) }
                }
            }

        }
        .formStyle(.grouped)
        .frame(width: 580, height: 720)
    }
}

private struct SourceRow: View {
    let name: String
    @Binding var on: Bool
    @Binding var key: String
    let help: String
    let link: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(name, isOn: $on).toggleStyle(SmallSwitch())
                Spacer()
                Link("Получить ключ ↗", destination: URL(string: link)!).font(.caption)
            }
            TextField("Ключ", text: $key, prompt: Text(help)).textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
        }
    }
}

private struct FreeSource: View {
    let name: String
    let note: String
    @Binding var on: Bool
    var body: some View {
        Toggle(isOn: $on) {
            VStack(alignment: .leading) {
                Text(name)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .toggleStyle(SmallSwitch())
    }
}

private struct FullWidthSegments: NSViewRepresentable {
    let labels: [String]
    @Binding var selection: Int

    func makeNSView(context: Context) -> NSSegmentedControl {
        let c = NSSegmentedControl(labels: labels, trackingMode: .selectOne,
                                   target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        c.segmentDistribution = .fillEqually
        c.setContentHuggingPriority(.defaultLow, for: .horizontal)
        c.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return c
    }
    func updateNSView(_ c: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        if c.selectedSegment != selection { c.selectedSegment = selection }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: FullWidthSegments
        init(_ p: FullWidthSegments) { parent = p }
        @objc func changed(_ s: NSSegmentedControl) { parent.selection = s.selectedSegment }
    }
}

/// Переключатель на 20% меньше системного (controlSize в форме macOS не действует).
/// Подпись слева, переключатель прижат вправо.
struct SmallSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 8)
            Toggle("", isOn: configuration.$isOn)
                .labelsHidden().toggleStyle(.switch)
                .scaleEffect(0.8, anchor: .trailing)
        }
    }
}
