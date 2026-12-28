import Cocoa

if CommandLine.arguments.contains("--selftest") {
    var recent = Recent<String>()
    ["a", "b", "c", "b"].forEach { recent.touch($0) }
    precondition(recent.order(["a", "b", "c", "d"]) == ["b", "c", "a", "d"], "recent first, unvisited last")
    precondition(recent.order(["a", "d", "c"]) == ["c", "a", "d"], "closed tabs are dropped")
    precondition(wrap(2, 1, 3) == 0 && wrap(0, -1, 3) == 2 && wrap(0, 1, 1) == 0, "selection wraps")

    var steps: [Int] = []
    Serial.run { steps.append(1); Serial.run { steps.append(3) }; steps.append(2) }
    precondition(steps == [1, 2, 3] && !Serial.running, "nested actions wait their turn")

    var list = TabList()
    func ids(_ urls: String...) -> [Int] { list.update(urls.map { ($0, "") }); return list.tabs.map(\.id) }
    let start = ids("a", "b", "c", "c")
    precondition(Set(start).count == 4, "same URL, separate tabs")
    precondition(ids("a", "x", "c", "c") == start, "navigating keeps the tab")
    precondition(ids("c", "a", "x", "c") == [start[2], start[0], start[1], start[3]], "moving keeps the tab")
    precondition(ids("c", "x", "c") == [start[2], start[1], start[3]], "closing keeps the others")
    let added = ids("c", "x", "new", "c")
    precondition([added[0], added[1], added[3]] == [start[2], start[1], start[3]] && !start.contains(added[2]), "opening adds one")

    // Compiling checks the scripts against Safari's dictionary without sending anything to Safari.
    for body in [Safari.readBody, Safari.selectBody(1, 1), Safari.closeBody(1, 1), Safari.reloadBody(1, 1)] {
        var error: NSDictionary?
        precondition(NSAppleScript(source: Safari.source(body))!.compileAndReturnError(&error), "\(body): \(error ?? [:])")
    }
    print("ok")
    exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
