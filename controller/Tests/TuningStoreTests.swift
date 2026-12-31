// Run separately from LinkCore, from the repository root:
// mkdir -p logs && swiftc controller/PhoneRacer/TuningStore.swift controller/Tests/TuningStoreTests.swift -o logs/tuning-tests && logs/tuning-tests
import Foundation

// Only the app's catalog and transport need stand-ins. Exercise the store's
// real onTuning callback, main actor, retry schedule and cancellation.
struct CatalogCar {
    let id: String
    let name: String
}

@MainActor
final class ControllerLink {
    var onTuning: ((Data) -> Void)?
    var commands: [[String: Any]] = []
    var operations: [String] { commands.map { $0["op"] as! String } }

    func sendCommand(_ command: [String: Any]) {
        commands.append(command)
    }

    func deliver(_ json: String) {
        onTuning!(Data(json.utf8))
    }
}

@MainActor
@main
struct TuningStoreTests {
    static func open(_ car: CatalogCar? = nil) -> (TuningStore, ControllerLink) {
        let link = ControllerLink()
        let store = TuningStore(link: link)
        store.begin(car: car)
        return (store, link)
    }

    static func waitFor(_ condition: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(5)
        while !condition() {
            precondition(ContinuousClock.now < limit, "Timed out waiting for the tuning store")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    static func main() async throws {
        let car = CatalogCar(id: "a", name: "A")
        let first = #"{"t":"schema","car":"A","n":2,"o":0,"rows":[{"n":"shift_up_rpm","min":4000,"max":9500,"d":99999}]}"#
        let last = #"{"t":"schema","car":"A","n":2,"o":1,"rows":[{"n":"gain","min":0,"max":1,"s":0.1}]}"#
        let values = #"{"t":"values","car":"A","n":2,"o":0,"v":[99999,0]}"#
        let legacy = #"{"t":"schema","rows":[{"n":"old"}],"v":[0]}"#

        let (down, lost) = open()
        let (dropped, request) = open()
        let (closed, late) = open()
        closed.close()
        late.deliver(legacy)
        // The next screen opens before the last one's close. Retry must still work.
        let (overlap, retried) = open()
        overlap.begin(car: nil)
        overlap.close()
        overlap.refresh()
        retried.deliver(legacy)
        let (old, single) = open()
        single.deliver(legacy)

        let (gap, schema) = open()
        schema.deliver(values)
        schema.deliver(last)
        schema.deliver(last)
        schema.deliver(#"{"t":"schema","car":"B","n":2,"o":0,"rows":[{"n":"wrong"}]}"#)
        schema.deliver(#"{"t":"schema","car":"A","n":3,"o":0,"rows":[{"n":"wrong"}]}"#)

        let (partial, pieces) = open()
        pieces.deliver(last)
        pieces.deliver(first)
        pieces.deliver(#"{"t":"values","car":"A","n":2,"o":1,"v":[0]}"#)
        pieces.deliver(#"{"t":"values","car":"A","n":2,"o":1,"v":[0]}"#)
        pieces.deliver(#"{"t":"values","car":"A","n":2,"o":-1,"v":[1,2]}"#)

        let (changed, targeted) = open(CatalogCar(id: "b", name: "B"))
        changed.begin(car: car)
        targeted.deliver(#"{"t":"values","car":"B","n":2,"o":0,"v":[10,20]}"#)
        targeted.deliver(first)
        targeted.deliver(last)

        try await waitFor {
            [request, lost, schema, pieces].allSatisfy { $0.commands.count >= 2 } && targeted.commands.count >= 3
        }
        precondition(old.rows.map(\.value) == [0] && closed.rows.isEmpty)
        precondition(overlap.rows.count == 1 && retried.operations == ["schema", "schema", "schema"])
        precondition(gap.rows.isEmpty && changed.rows.isEmpty && partial.rows.isEmpty)
        schema.deliver(first) // only the missing part of the retry arrives
        pieces.deliver(#"{"t":"values","car":"A","n":2,"o":0,"v":[99999]}"#)
        targeted.deliver(values)
        request.deliver(legacy)
        try await waitFor { lost.commands.count >= 4 }
        for store in [gap, partial, changed] {
            precondition(store.rows.map(\.name) == ["shift_up_rpm", "gain"])
            precondition(store.rows.map(\.value) == [99999, 0])
        }
        precondition(dropped.rows.first?.name == "old")
        precondition(schema.operations == ["schema", "schema"])
        precondition(pieces.operations == ["schema", "values"])
        precondition(targeted.operations == ["schema", "schema", "values"])
        precondition(targeted.commands.compactMap { $0["target_car"] as? String } == ["b", "a", "a"])

        changed.editing = 1
        changed.set(1, 0.7, final: false)
        targeted.deliver(first)
        targeted.deliver(last)
        targeted.deliver(#"{"t":"values","car":"A","n":2,"o":0,"v":[8000,0.2],"dirty":true}"#)
        try await waitFor { changed.unsaved }
        precondition(changed.rows.map(\.value) == [8000, 0.7])
        changed.set(1, 0.7, final: true)
        changed.editing = nil
        changed.nudge(1, by: 10)
        precondition(changed.rows[1].value == 1)
        precondition(targeted.operations.suffix(3) == ["set", "set", "set"])

        for sent in ["Porsche 911 GT3 RS", "911 GT3 RS"] {
            let (named, game) = open(CatalogCar(id: "gt3rs", name: "911 GT3 RS"))
            game.deliver(#"{"t":"values","car":"Tesla Roadster","n":1,"o":0,"v":[9]}"#)
            game.deliver(#"{"t":"schema","car":"\#(sent)","n":1,"o":0,"rows":[{"n":"gain"}],"v":[1]}"#)
            try await waitFor { named.rows.count == 1 }
            precondition(named.carName == "911 GT3 RS" && named.rows[0].value == 1)
            game.deliver(#"{"t":"values","car":"\#(sent)","n":1,"o":0,"v":[2]}"#)
            try await waitFor { named.rows[0].value == 2 }
        }

        try await Task.sleep(for: .milliseconds(500))
        precondition(late.operations == ["schema"] && single.operations == ["schema"])
        precondition(request.operations == ["schema", "schema"])
        precondition(down.rows.isEmpty && lost.operations == Array(repeating: "schema", count: 4))
        down.refresh()
        lost.deliver(legacy)
        try await waitFor { down.rows.count == 1 }
        precondition(lost.commands.count == 5)
        print("TuningStore tests passed")
    }
}
