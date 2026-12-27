import CoreFoundation
import Foundation
import Observation

// Godot sends the same UInt32 hash in the menu and every track chunk.
// Rounding or clamping either copy makes a completed list look stale.
private func trackRevision(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
          let revision = UInt32(exactly: number.doubleValue) else { return nil }
    return Int(revision)
}

struct MenuState: Equatable {
    var screen = ""
    var car = ""
    var paint = 0
    var track = ""
    var lighting = 0
    var mode = "race"
    var aiLevel = 3.0
    var opponents = 7
    var laps = 3
    var graphics = 2
    var rev = -1
    var tracksRev = -1
    var build = -1.0
    var buildText = ""
    var facts: [[String]] = []
    var aiState = ""
    var sketchLength: Int?
    var sketchName = ""

    init() {}

    init?(json data: Data) {
        guard let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func int(_ key: String, _ fallback: Int) -> Int { (m[key] as? NSNumber)?.doubleValue.rounded().clampedInt ?? fallback }
        screen = m["screen"] as? String ?? ""
        car = m["car"] as? String ?? ""
        paint = int("paint", 0)
        track = m["track"] as? String ?? ""
        lighting = int("lighting", 0)
        mode = m["mode"] as? String ?? "race"
        aiLevel = (m["ai_level"] as? NSNumber)?.doubleValue ?? 3
        opponents = int("opponents", 7)
        laps = int("laps", 3)
        graphics = int("graphics", 2)
        rev = int("rev", 0)
        tracksRev = trackRevision(m["tracks_rev"]) ?? -1
        build = (m["build"] as? NSNumber)?.doubleValue ?? -1
        buildText = m["build_text"] as? String ?? ""
        let info = m["info"] as? [String: Any] ?? [:]
        facts = (info["facts"] as? [[Any]] ?? []).map { $0.compactMap { $0 as? String } }.filter { $0.count == 2 }
        aiState = info["ai"] as? String ?? ""
        let sketch = m["sketch"] as? [String: Any] ?? [:]
        sketchLength = (sketch["len"] as? NSNumber)?.intValue
        sketchName = sketch["name"] as? String ?? ""
    }

    var building: Bool { build >= 0 }
}

struct TrackCrossing: Hashable {
    let x: Double
    let y: Double
    let tunnel: Bool
}

enum TrackShape {
    static func points(_ value: Any?) -> [SIMD2<Double>] {
        let flat = (value as? [NSNumber] ?? []).map(\.doubleValue)
        return stride(from: 0, to: flat.count - 1, by: 2).map { SIMD2(flat[$0], flat[$0 + 1]) }
    }

    static func crossings(_ value: Any?) -> [TrackCrossing] {
        (value as? [[NSNumber]] ?? []).compactMap { c in
            c.count >= 3 ? TrackCrossing(x: c[0].doubleValue, y: c[1].doubleValue, tunnel: c[2].intValue == 1) : nil
        }
    }
}

private extension Double {
    var clampedInt: Int? { isFinite ? Int(Swift.max(Swift.min(self, 1e9), -1e9)) : nil }
}

struct CatalogPaint: Hashable {
    let name: String
    let rgb: [Double]
}

struct CatalogCar: Identifiable {
    let id: String
    let name: String
    let stats: [String]
    let paints: [CatalogPaint]
    var hinges: [Hinge] = []
    let model: String
    let available: Bool
}

struct GridLayout: Hashable {
    let slots: [[Double]]
    let eye: [Double]
    let look: [Double]
    let fov: Double
}

struct CatalogTrack: Identifiable, Equatable {
    let id: String
    var name: String
    let detail: String
    let modes: [String]
    let model: String
    let start: [Double]?
    let grid: GridLayout?
    var runway: GridLayout?
    var drawn = false
    var outline: [SIMD2<Double>] = []
    var crossings: [TrackCrossing] = []

    var hasModel: Bool { !model.isEmpty && Catalog.modelURL(model) != nil }

    var length: String {
        let first = detail.components(separatedBy: " · ").first ?? ""
        if first.lowercased().hasSuffix(" km") { return first.uppercased() }
        return modes.contains("topspeed") ? "RUNWAY" : ""
    }

    static func == (a: CatalogTrack, b: CatalogTrack) -> Bool {
        a.id == b.id && a.name == b.name && a.detail == b.detail && a.modes == b.modes && a.outline == b.outline && a.crossings == b.crossings
    }
}

struct Catalog {
    var cars: [CatalogCar] = []
    var tracks: [CatalogTrack] = []
    var lighting: [String] = ["Sunny afternoon", "Golden hour", "Night"]
    var graphics: [String] = ["Low", "Medium", "Default", "Max"]
    var aiLevels: [String] = ["Rookie", "Amateur", "Pro", "Expert", "Alien"]

    static let modelsURL = Bundle.main.url(forResource: "Models", withExtension: nil)

    static func load() -> Catalog {
        var c = Catalog()
        guard let url = modelsURL?.appendingPathComponent("catalog.json"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return c }
        c.cars = (root["cars"] as? [[String: Any]] ?? []).compactMap { car in
            guard let id = car["id"] as? String else { return nil }
            let stats = car["stats"] as? [String: Any] ?? [:]
            let order = ["power", "weight", "zero_100", "top"]
            let data = try? JSONSerialization.data(withJSONObject: car["hinges"] as? [Any] ?? [])
            let hinges = data.flatMap { try? JSONDecoder().decode([Hinge].self, from: $0) } ?? []
            return CatalogCar(
                id: id,
                name: car["name"] as? String ?? id,
                stats: order.compactMap { stats[$0] as? String },
                paints: (car["paints"] as? [[String: Any]] ?? []).map {
                    CatalogPaint(name: $0["name"] as? String ?? "", rgb: ($0["rgb"] as? [NSNumber] ?? []).map(\.doubleValue))
                },
                hinges: hinges,
                model: car["model"] as? String ?? "car_\(id).usdz",
                available: car["available"] as? Bool ?? true
            )
        }
        c.tracks = (root["tracks"] as? [[String: Any]] ?? []).compactMap { track in
            guard let id = track["id"] as? String else { return nil }
            return CatalogTrack(
                id: id,
                name: track["name"] as? String ?? id,
                detail: track["detail"] as? String ?? "",
                modes: track["modes"] as? [String] ?? ["race", "free", "hotlap"],
                model: track["model"] as? String ?? "track_\(id).usdz",
                start: (track["start"] as? [NSNumber])?.map(\.doubleValue),
                grid: Self.grid(track["grid"]),
                runway: Self.grid(track["runway"])
            )
        }
        if let names = root["lighting"] as? [String], !names.isEmpty { c.lighting = names }
        if let names = root["graphics"] as? [String], !names.isEmpty { c.graphics = names }
        if let names = root["ai_levels"] as? [String], !names.isEmpty { c.aiLevels = names }
        return c
    }

    static func grid(_ value: Any?) -> GridLayout? {
        guard let g = value as? [String: Any],
              let slots = g["slots"] as? [[NSNumber]],
              let eye = (g["eye"] as? [NSNumber])?.map(\.doubleValue), eye.count == 3,
              let look = (g["look"] as? [NSNumber])?.map(\.doubleValue), look.count == 3 else { return nil }
        return GridLayout(slots: slots.map { $0.map(\.doubleValue) }, eye: eye, look: look, fov: (g["fov"] as? NSNumber)?.doubleValue ?? 42)
    }

    func car(_ id: String) -> CatalogCar? { cars.first { $0.id == id } }
    func track(_ id: String) -> CatalogTrack? { tracks.first { $0.id == id } }

    static func modelURL(_ file: String) -> URL? {
        guard let url = modelsURL?.appendingPathComponent(file), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
}


@MainActor
@Observable
final class MenuStore {
    private(set) var state = MenuState()
    private(set) var gameTracks: [CatalogTrack]?
    let catalog = Catalog.load()
    let sketch: SketchStore

    @ObservationIgnored private let link: ControllerLink
    @ObservationIgnored private var server = MenuState()
    @ObservationIgnored private var lastMessage = Date.distantPast
    @ObservationIgnored private var lastGameMenu = Date.distantPast
    @ObservationIgnored private var localChange = Date.distantPast
    @ObservationIgnored private var trackEdit: (at: Date, original: [CatalogTrack])?
    @ObservationIgnored private var tracksAsked = Date.distantPast
    @ObservationIgnored private var tracksHave = -1
    @ObservationIgnored private var trackParts = TrackListAssembly<CatalogTrack>()

    static let steps = ["car", "track", "mode"]
    static let draw = "draw"
    private static let messageTimeout = 3.0
    private static let optimisticHold = 1.5
    private static let revSlack = 3

    init(link: ControllerLink) {
        self.link = link
        sketch = SketchStore(link: link)
        link.onMenu = { [weak self] data in
            guard let next = MenuState(json: data) else { return }
            Task { @MainActor in self?.receive(next) }
        }
        link.onTracks = { [weak self] data in
            guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            Task { @MainActor in self?.receiveTracks(message) }
        }
    }

    var visible: Bool { !state.screen.isEmpty }
    var drawing: Bool { state.screen == Self.draw }
    var canDraw: Bool { state.tracksRev >= 0 }
    var tracks: [CatalogTrack] { gameTracks ?? catalog.tracks }

    func receive(_ next: MenuState) {
        let now = Date()
        let resync = now.timeIntervalSince(lastMessage) > Self.messageTimeout
        let restarted = next.rev + Self.revSlack < server.rev
        lastMessage = now
        if next.rev > server.rev || resync || restarted {
            server = next
            localChange = .distantPast
            if state != next { state = next }
        } else if next.rev == server.rev {
            server = next
            if now.timeIntervalSince(localChange) > Self.optimisticHold, state != next {
                state = next
            } else if state.build != next.build || state.buildText != next.buildText || state.facts != next.facts || state.tracksRev != next.tracksRev {
                state.build = next.build
                state.buildText = next.buildText
                state.facts = next.facts
                state.aiState = next.aiState
                state.tracksRev = next.tracksRev
            }
        }
        // If the edit was lost or rejected, the host still advertises the original list.
        if let edit = trackEdit, next.rev == server.rev, next.tracksRev == tracksHave,
           now.timeIntervalSince(edit.at) > Self.optimisticHold {
            gameTracks = edit.original
            trackEdit = nil
        }
        askForTracks()
        sketch.observe(next)
    }

    private func receiveTracks(_ message: [String: Any]) {
        switch message["t"] as? String {
        case "sketch":
            sketch.receive(message)
        case "tracks":
            guard let rev = trackRevision(message["rev"]) else { return }
            // A late copy of the original list can't confirm an edit.
            if trackEdit != nil && rev == tracksHave { return }
            let total = (message["n"] as? NSNumber)?.intValue ?? 0
            let offset = (message["o"] as? NSNumber)?.intValue ?? 0
            let part = (message["tracks"] as? [[String: Any]] ?? []).compactMap(entry)
            if let all = trackParts.receive(part, at: offset, total: total, revision: rev) {
                if gameTracks != all { gameTracks = all }
                trackEdit = nil
                tracksHave = rev
            }
        default:
            break
        }
    }

    private func entry(_ t: [String: Any]) -> CatalogTrack? {
        guard let id = t["id"] as? String else { return nil }
        let bundled = catalog.track(id)
        let detail = t["detail"] as? String ?? ""
        var track = CatalogTrack(
            id: id,
            name: t["name"] as? String ?? bundled?.name ?? id,
            detail: detail.isEmpty ? bundled?.detail ?? "" : detail,
            modes: t["modes"] as? [String] ?? bundled?.modes ?? ["race", "free", "hotlap"],
            model: bundled?.model ?? "",
            start: bundled?.start,
            grid: bundled?.grid,
            runway: bundled?.runway
        )
        track.drawn = t["drawn"] as? Bool ?? false
        track.outline = TrackShape.points(t["outline"])
        track.crossings = TrackShape.crossings(t["cross"])
        return track
    }

    private func askForTracks() {
        guard state.tracksRev >= 0, state.tracksRev != tracksHave else { return }
        let now = Date()
        guard now.timeIntervalSince(tracksAsked) > 1.2 else { return }
        tracksAsked = now
        link.sendCommand(["op": "menu_tracks"])
    }

    func observe(gameMenu: String?) {
        let now = Date()
        if let gameMenu {
            lastGameMenu = now
            let quiet = now.timeIntervalSince(lastMessage) > Self.optimisticHold
                && now.timeIntervalSince(localChange) > Self.optimisticHold
            if quiet, gameMenu != state.screen {
                state.screen = gameMenu
                server.screen = gameMenu
            }
        } else if visible,
                  now.timeIntervalSince(lastMessage) > Self.messageTimeout,
                  now.timeIntervalSince(lastGameMenu) > Self.messageTimeout {
            state.screen = ""
            server.screen = ""
        }
    }

    func set(_ key: String, _ value: Any) {
        var next = state
        switch key {
        case "car":
            guard let v = value as? String else { return }
            next.car = v
            if let count = catalog.car(v)?.paints.count, count > 0 {
                next.paint = min(next.paint, count - 1)
            }
        case "paint": next.paint = value as? Int ?? next.paint
        case "track":
            guard let v = value as? String else { return }
            next.track = v
            if let modes = tracks.first(where: { $0.id == v })?.modes, !modes.contains(next.mode), let first = modes.first {
                next.mode = first
            }
            next.facts = []
            next.aiState = ""
        case "lighting": next.lighting = value as? Int ?? next.lighting
        case "mode": next.mode = value as? String ?? next.mode
        case "ai_level": next.aiLevel = value as? Double ?? next.aiLevel
        case "opponents": next.opponents = value as? Int ?? next.opponents
        case "laps": next.laps = value as? Int ?? next.laps
        case "graphics": next.graphics = value as? Int ?? next.graphics
        default: return
        }
        localChange = Date()
        state = next
        link.sendCommand(["op": "menu_set", "key": key, "value": value])
    }

    func go(to screen: String) {
        guard Self.steps.contains(screen) || (screen == Self.draw && canDraw) else { return }
        localChange = Date()
        state.screen = screen
        link.sendCommand(["op": "menu_screen", "to": screen])
    }

    func back() {
        if drawing {
            go(to: "track")
            return
        }
        if let i = Self.steps.firstIndex(of: state.screen), i > 0 { go(to: Self.steps[i - 1]) }
    }

    func next() {
        if let i = Self.steps.firstIndex(of: state.screen), i + 1 < Self.steps.count { go(to: Self.steps[i + 1]) }
    }

    func start() {
        localChange = Date()
        state.screen = ""
        link.sendCommand(["op": "menu_start"])
    }

    func open() {
        link.sendCommand(["op": "menu_open"])
    }

    func openDraw() {
        sketch.begin(name: "")
        go(to: Self.draw)
    }

    private func beginTrackEdit() {
        // Keep the last confirmed list across consecutive local edits.
        if let original = trackEdit?.original ?? gameTracks {
            trackEdit = (Date(), original)
        }
    }

    func renameTrack(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let displayName = String(trimmed.prefix(32))
        if let i = gameTracks?.firstIndex(where: { $0.id == id }), gameTracks?[i].name != displayName {
            beginTrackEdit()
            gameTracks?[i].name = displayName
        }
        link.sendCommand(["op": "menu_track_rename", "id": id, "name": trimmed])
    }

    func deleteTrack(_ id: String) {
        if state.track == id, let fallback = tracks.first(where: { !$0.drawn })?.id {
            localChange = Date()
            state.track = fallback
            state.facts = []
        }
        if gameTracks?.contains(where: { $0.id == id }) == true {
            beginTrackEdit()
            gameTracks?.removeAll { $0.id == id }
        }
        link.sendCommand(["op": "menu_track_delete", "id": id])
    }

    var car: CatalogCar? { catalog.car(state.car) }
    var track: CatalogTrack? { tracks.first { $0.id == state.track } ?? catalog.track(state.track) }

    var paintRGB: [Double]? {
        guard let paints = car?.paints, paints.indices.contains(state.paint) else { return nil }
        return paints[state.paint].rgb
    }

    var modes: [String] { track?.modes ?? ["race", "free", "hotlap"] }

    var gridPaints: [[Double]] {
        guard let paints = car?.paints, !paints.isEmpty else { return [] }
        let field = 1 + (state.mode == "race" ? max(state.opponents, 0) : 0)
        return (0..<min(field, 12)).map { k in
            paints[(state.paint + k) % paints.count].rgb
        }
    }
}
