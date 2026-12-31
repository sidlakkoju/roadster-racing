import Foundation
import Observation

struct TuningRow: Identifiable {
    let id: Int
    let group: String
    let name: String
    let step: Double
    let min: Double
    let max: Double
    let defaultValue: Double
    let isToggle: Bool
    var category: String = ""
    var categoryOrder: Int?
    var title: String = ""
    var unit: String = ""
    var help: String = ""
    var scale: Double = 1
    var precision: Int?
    var value: Double

    var label: String { title.isEmpty ? Self.pretty(name) : title }
    var changed: Bool { abs(value - defaultValue) > step * 0.05 }
    var formatted: String { format(value) }
    var defaultText: String { format(defaultValue) }

    func format(_ v: Double) -> String {
        if isToggle { return v > 0.5 ? "On" : "Off" }
        let text = String(format: "%.\(precision ?? Self.decimals(step * scale))f", v * scale)
        if text.hasPrefix("-"), Double(text.dropFirst()) == 0 { return String(text.dropFirst()) }
        return text.replacingOccurrences(of: "-", with: "\u{2212}")
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        return [label, help, group, category, name].contains { $0.localizedCaseInsensitiveContains(q) }
    }

    static func decimals(_ displayStep: Double) -> Int {
        let x = abs(displayStep)
        for d in 0..<4 {
            let scaled = x * pow(10, Double(d))
            if abs(scaled - scaled.rounded()) < 1e-6 * Swift.max(1, scaled) { return d }
        }
        return 3
    }

    static func pretty(_ name: String) -> String {
        var base = name
        for suffix in ["_deg", "_kmh", "_rpm"] where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
        }
        let words = base.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    static func fallbackUnit(_ name: String) -> String {
        if name.hasSuffix("_deg") { return "\u{00B0}" }
        if name.hasSuffix("_kmh") { return "km/h" }
        if name.hasSuffix("_rpm") { return "rpm" }
        return ""
    }
}

@MainActor
@Observable
final class TuningStore {
    var rows: [TuningRow] = []
    var status = ""
    var carName = ""
    var unsaved = false
    var editing: Int?
    private var target: CatalogCar?

    // The live car has no explicit target. Never fill a gap with a delayed
    // chunk for another car or a different version of the list.
    private struct Reply: Hashable {
        let car: String
        let count: Int
    }

    private struct Parts {
        var schema: [Int: [String: Any]] = [:]
        var values: [Int: Double] = [:]
    }

    static func withoutMaker(_ name: String) -> String {
        for maker in ["Tesla ", "Porsche "] where name.hasPrefix(maker) {
            return String(name.dropFirst(maker.count))
        }
        return name
    }

    func begin(car: CatalogCar?) {
        target = car
        isOpen = true
        rows = []
        unsaved = false
        lastSent = [:]
        editing = nil
        carName = ""
        refresh()
    }

    func close() {
        isOpen = false
        retry?.cancel()
        retry = nil
        pending = [:]
        rows = []
    }

    private func send(_ message: [String: Any]) {
        var command = message
        command["target_car"] = target?.id
        link.sendCommand(command)
    }

    @ObservationIgnored private let link: ControllerLink
    @ObservationIgnored private var lastSent: [Int: Date] = [:]
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var pending: [Reply: Parts] = [:]

    init(link: ControllerLink) {
        self.link = link
        link.onTuning = { [weak self] data in
            Task { @MainActor in self?.apply(data) }
        }
    }

    var categories: [String] {
        var seen: [String] = []
        var order: [String: Int] = [:]
        for row in rows where !seen.contains(row.category) {
            seen.append(row.category)
            order[row.category] = row.categoryOrder ?? Int.max
        }
        return seen.enumerated()
            .sorted { (order[$0.element] ?? Int.max, $0.offset) < (order[$1.element] ?? Int.max, $1.offset) }
            .map(\.element)
    }

    var changedCount: Int { rows.filter(\.changed).count }

    func rows(in category: String) -> [TuningRow] {
        rows.filter { $0.category == category }
    }

    func changedCount(in category: String) -> Int {
        rows.filter { $0.category == category && $0.changed }.count
    }

    func groups(in category: String) -> [String] {
        var seen: [String] = []
        for row in rows where row.category == category && !seen.contains(row.group) {
            seen.append(row.group)
        }
        return seen
    }

    func refresh() {
        guard rows.isEmpty else { return }
        // A second screen can open before the first one closes the store.
        isOpen = true
        retry?.cancel()
        pending = [:]
        status = ""
        send(["op": "schema"])
        // Only retry reads while opening. A schema request returns both
        // lists, but a values request costs just one packet on current cars.
        retry = Task { [weak self] in
            for delay in [250, 500, 1000] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self, self.rows.isEmpty else { return }
                let haveSchema = self.pending.count == 1 && self.pending.contains { reply, parts in
                    parts.schema.count == reply.count
                }
                self.send(["op": haveSchema ? "values" : "schema"])
            }
        }
    }

    func set(_ index: Int, _ value: Double, final: Bool) {
        guard rows.indices.contains(index) else { return }
        rows[index].value = value
        let now = Date()
        if final || now.timeIntervalSince(lastSent[index] ?? .distantPast) > 0.05 {
            lastSent[index] = now
            send(["op": "set", "i": index, "v": value])
        }
    }

    func nudge(_ index: Int, by direction: Double) {
        guard rows.indices.contains(index) else { return }
        let row = rows[index]
        let next = min(max(row.value + direction * row.step, row.min), row.max)
        set(index, next, final: true)
    }

    func reset(_ index: Int) {
        send(["op": "default", "i": index])
    }

    func resetSection(_ category: String) {
        for row in rows where row.category == category && row.changed {
            reset(row.id)
        }
    }

    func resetAll() {
        send(["op": "defaults"])
    }

    func save() {
        send(["op": "save"])
    }

    func go(to place: String) {
        link.sendCommand(["op": "goto", "to": place])
    }

    func leaveGarage() {
        link.sendCommand(["op": "garage_close"])
    }

    private func apply(_ data: Data) {
        guard isOpen, let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = message["t"] as? String else { return }
        let car = Self.withoutMaker(message["car"] as? String ?? "")
        if let target, message["car"] is String, car != target.name {
            if rows.isEmpty { status = "Select \(target.name) in the game, then retry." }
            return
        }
        // Older games send rows and values together, without offsets or totals.
        let schema = kind == "schema" ? message["rows"] as? [[String: Any]] ?? [] : []
        let values = message["v"] as? [NSNumber] ?? []
        guard (kind == "schema" && !schema.isEmpty) || (kind == "values" && !values.isEmpty),
              let offset = (message["o"] ?? 0) as? Int,
              let count = (message["n"] ?? max(schema.count, values.count)) as? Int,
              offset >= 0, offset < count, max(schema.count, values.count) <= count - offset else { return }
        if rows.isEmpty {
            let reply = Reply(car: car, count: count)
            for (i, row) in schema.enumerated() {
                pending[reply, default: Parts()].schema[offset + i] = row
            }
            for (i, value) in values.enumerated() {
                pending[reply, default: Parts()].values[offset + i] = value.doubleValue
            }
            // Offsets are in range and duplicate packets replace the same keys.
            // Publish only once, with a real value for every control.
            guard let parts = pending[reply], parts.schema.count == count, parts.values.count == count else { return }
            retry?.cancel()
            retry = nil
            pending = [:]
            carName = car
            rows = (0..<count).map { index in
                let row = parts.schema[index]!
                let group = row["g"] as? String ?? ""
                let name = row["n"] as? String ?? ""
                var category = row["c"] as? String ?? group
                if ["rear_steer_low", "rear_steer_high", "torque_vectoring", "rear_grip_scale"].contains(name) {
                    category = "Rear wheels"
                } else if category == "Controls" {
                    category = group == "Steering" ? "Steering" : "Phone & assists"
                } else if category == "Engine & drivetrain" {
                    category = "Powertrain"
                }
                let sections = ["Aero", "Rear wheels", "Steering", "Tyres & brakes", "Suspension & body",
                                "Powertrain", "Phone & assists", "Feedback", "Race"]
                return TuningRow(
                    id: index,
                    group: group,
                    name: name,
                    step: (row["s"] as? NSNumber)?.doubleValue ?? 1,
                    min: (row["min"] as? NSNumber)?.doubleValue ?? 0,
                    max: (row["max"] as? NSNumber)?.doubleValue ?? 1,
                    defaultValue: (row["d"] as? NSNumber)?.doubleValue ?? 0,
                    isToggle: row["b"] as? Bool ?? false,
                    category: category,
                    categoryOrder: sections.firstIndex(of: category),
                    title: row["l"] as? String ?? "",
                    unit: row["u"] as? String ?? TuningRow.fallbackUnit(name),
                    help: row["h"] as? String ?? "",
                    scale: (row["k"] as? NSNumber)?.doubleValue ?? 1,
                    precision: (row["p"] as? NSNumber)?.intValue,
                    value: parts.values[index]!
                )
            }
        } else {
            // A late schema from a retry must never replace a live editor.
            guard kind == "values", car == carName, count == rows.count else { return }
            for (i, value) in values.enumerated() where offset + i != editing {
                rows[offset + i].value = value.doubleValue
            }
        }
        status = message["status"] as? String ?? ""
        if let dirty = message["dirty"] as? Bool { unsaved = dirty }
    }
}
