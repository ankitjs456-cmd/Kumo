import AppKit
import Carbon
import JavaScriptCore
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Data, saved only on this Mac

struct Reminder: Codable {
    var id: UUID
    var title: String
    var due: Date
    var link: String? = nil
    var repeats: String? = nil          // such as days:1,2,3,4,5@10:00 or each:60
    var page: String? = nil             // the Notion row it came from
    var stamp: String? = nil            // what the row said when last read
    var briefing: Bool? = nil           // the morning three
}

// A change waiting to be written to Notion, kept until it gets there
struct TrackerOp: Codable {
    var page: String?                   // nil makes a new row
    var local: String? = nil            // stand-in name for a row that doesn't exist yet
    var props: Data
}

struct SaveFile: Codable {
    var reminders: [Reminder] = []
    var doneDay: String = ""
    var doneToday: Int = 0
    var homeX: Double? = nil
    var stretchMinutes: Int? = nil      // nil means the usual 45, 0 means never
    var sound: Bool? = nil              // nil means on
    var proudDay: String? = nil
    var ops: [TrackerOp]? = nil
    var briefedDay: String? = nil
}

final class Store {
    var data = SaveFile()
    private let url: URL
    let photoURL: URL
    var nextDue: (String, Date) -> Date? = { _, _ in nil }
    var caughtUp: (String, Date) -> Date = { _, d in d }
    var onFinished: (Reminder) -> Void = { _ in }
    var onSnoozed: (Reminder, Date) -> Void = { _, _ in }
    var onDropped: (Reminder) -> Void = { _ in }

    init() {
        #if SELFTEST
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        #else
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #endif
        let dir = base.appendingPathComponent("Kumo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        url = dir.appendingPathComponent("reminders.json")
        photoURL = dir.appendingPathComponent("proud-photo")
        if let raw = try? Data(contentsOf: url) {
            if let saved = try? JSONDecoder().decode(SaveFile.self, from: raw) {
                data = saved
            } else {
                // Unreadable file: keep a copy so nothing is lost
                let spare = dir.appendingPathComponent("reminders-unreadable.json")
                try? FileManager.default.removeItem(at: spare)
                try? FileManager.default.copyItem(at: url, to: spare)
            }
        }
        rollDay()
    }

    func save() {
        if let raw = try? JSONEncoder().encode(data) {
            try? raw.write(to: url, options: .atomic)
        }
    }

    var stretch: Int {
        get { return data.stretchMinutes ?? 45 }
        set { data.stretchMinutes = newValue; save() }
    }

    var sound: Bool {
        get { return data.sound ?? true }
        set { data.sound = newValue; save() }
    }

    var photo: NSImage? { return NSImage(contentsOf: photoURL) }

    // Three or more done and nothing left for today, once a day
    var deservesPride: Bool {
        rollDay()
        guard data.doneToday >= 3, data.proudDay != data.doneDay else { return false }
        return !data.reminders.contains { !($0.repeats ?? "").hasPrefix("each") && ($0.due < Date() || Calendar.current.isDateInToday($0.due)) }
    }

    func rollDay() {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let today = "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
        if data.doneDay != today {
            data.doneDay = today
            data.doneToday = 0
            save()
        }
    }

    func add(_ r: Reminder) {
        data.reminders.append(r)
        data.reminders.sort { $0.due < $1.due }
        save()
    }

    func remove(_ id: UUID) {
        data.reminders.removeAll { $0.id == id }
        save()
    }

    func finish(_ id: UUID) {
        rollDay()
        if let r = data.reminders.first(where: { $0.id == id }) {
            if r.briefing != true { data.doneToday += 1 }
            onFinished(r)
        }
        if let rep = data.reminders.first(where: { $0.id == id })?.repeats, let next = nextDue(rep, Date()) {
            move(id, to: next)
        } else {
            remove(id)
        }
    }

    // Thrown away by hand
    func drop(_ id: UUID) {
        if let r = data.reminders.first(where: { $0.id == id }) { onDropped(r) }
        remove(id)
    }

    // Old repeats that were missed while the Mac was off collapse into one
    func catchUp() {
        for r in data.reminders where r.due < Date() {
            guard let rep = r.repeats else { continue }
            let due = caughtUp(rep, r.due)
            if due != r.due { move(r.id, to: due) }
        }
    }

    func move(_ id: UUID, to date: Date) {
        if let i = data.reminders.firstIndex(where: { $0.id == id }) {
            data.reminders[i].due = date
            data.reminders.sort { $0.due < $1.due }
            save()
        }
    }
}

// MARK: - Reading plain words (parser.js)

final class Words {
    private let js: JSContext

    init() {
        js = JSContext()!
        if let path = Bundle.main.path(forResource: "parser", ofType: "js"),
           let code = try? String(contentsOfFile: path, encoding: .utf8) {
            js.evaluateScript(code)
        }
    }

    private var nowMs: Double { return Date().timeIntervalSince1970 * 1000 }

    enum Heard {
        case reminder(Reminder, vague: Bool)
        case applied(Reminder, company: String, role: String)
        case focus(Int, String)
        case problem(String)
        case nothing
    }

    func read(_ text: String) -> Heard {
        guard let r = js.objectForKeyedSubscript("parseReminder")?.call(withArguments: [text, nowMs]), r.isObject else { return .nothing }
        func string(_ key: String) -> String? {
            guard let v = r.objectForKeyedSubscript(key), v.isString else { return nil }
            return v.toString()
        }
        func number(_ key: String) -> Double? {
            guard let v = r.objectForKeyedSubscript(key), v.isNumber else { return nil }
            return v.toDouble()
        }
        if let p = string("problem") { return .problem(p) }
        let title = string("title") ?? ""
        if let m = number("focus") { return .focus(Int(m), title) }
        guard let due = number("due"), due.isFinite else { return .nothing }
        let one = Reminder(id: UUID(), title: title, due: Date(timeIntervalSince1970: due / 1000),
                           link: string("link"), repeats: string("repeats"))
        if let c = string("company") { return .applied(one, company: c, role: string("role") ?? "") }
        return .reminder(one, vague: r.objectForKeyedSubscript("vague")?.toBool() ?? false)
    }

    func nextDue(_ rep: String, after: Date) -> Date? {
        guard let ms = js.objectForKeyedSubscript("nextRepeat")?.call(withArguments: [rep, after.timeIntervalSince1970 * 1000])?.toDouble(),
              ms.isFinite, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    func catchUp(_ rep: String, _ due: Date) -> Date {
        guard let ms = js.objectForKeyedSubscript("catchUp")?.call(withArguments: [rep, due.timeIntervalSince1970 * 1000, nowMs])?.toDouble(),
              ms.isFinite, ms > 0 else { return due }
        // same moment back means nothing to do; avoids rounding noise
        return abs(ms / 1000 - due.timeIntervalSince1970) < 1 ? due : Date(timeIntervalSince1970: ms / 1000)
    }

    func repeatText(_ rep: String?) -> String? {
        guard let rep = rep else { return nil }
        return js.objectForKeyedSubscript("repeatText")?.call(withArguments: [rep])?.toString()
    }

    func tonight() -> Date? {
        guard let ms = js.objectForKeyedSubscript("tonight")?.call(withArguments: [nowMs])?.toDouble(),
              ms.isFinite, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }
}

func friendly(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    let time = f.string(from: date)
    let cal = Calendar.current
    if cal.isDateInToday(date) { return "Today \(time)" }
    if cal.isDateInTomorrow(date) { return "Tomorrow \(time)" }
    f.dateFormat = "EEE d MMM"
    return "\(f.string(from: date)) \(time)"
}

func host(_ link: String) -> String {
    let h = URL(string: link)?.host ?? "link"
    let short = h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    return short.count > 26 ? String(short.prefix(25)) + "…" : short
}

#if SELFTEST
var openedInTest: [String] = []
#endif

func openLink(_ link: String) {
    guard let u = URL(string: link), ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return }
    #if SELFTEST
    openedInTest.append(u.absoluteString)
    #else
    NSWorkspace.shared.open(u)
    #endif
}

// What happens to a sentence typed in the panel or the quick box

@MainActor
final class Inbox {
    static let idle = "Try “call mom at 5pm”, “applied to Acme” or “send 3 applications every weekday at 10am”"
    private let store: Store
    private let words: Words
    var onFocus: (Int, String) -> Void = { _, _ in }
    var onAdded: () -> Void = {}
    var onApplied: (Reminder, String, String) -> Bool = { _, _, _ in false }   // true when the tracker takes it

    init(store: Store, words: Words) {
        self.store = store
        self.words = words
    }

    private func line(_ r: Reminder) -> String {
        guard let rep = words.repeatText(r.repeats) else { return "\(r.title), \(friendly(r.due))" }
        return "\(r.title). \(rep), first on \(friendly(r.due))"
    }

    func preview(_ text: String) -> String {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return Inbox.idle }
        switch words.read(text) {
        case .reminder(let r, let vague):
            let tip = vague ? "\nEasier to do if you start with a verb, like “Message two people”" : ""
            return "Press Return: \(line(r))\(tip)"
        case .applied(let r, _, _): return "Press Return: \(line(r))"
        case .focus(let m, let t):
            return t.isEmpty ? "Press Return to focus for \(m) min" : "Press Return to focus for \(m) min on \(t)"
        case .problem(let p): return p
        case .nothing: return "Add a time, like “in 20 min”, “at 5pm” or “every weekday at 10am”"
        }
    }

    func take(_ text: String) -> (ok: Bool, message: String) {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return (false, Inbox.idle) }
        switch words.read(text) {
        case .reminder(let r, _):
            store.add(r)
            onAdded()
            return (true, "Got it. \(line(r))")
        case .applied(let r, let company, let role):
            let tracked = onApplied(r, company, role)
            if !tracked { store.add(r) }
            onAdded()
            return (true, tracked ? "Nice one. It’s in your tracker. \(line(r))" : "Nice one. \(line(r))")
        case .focus(let m, let t):
            onFocus(m, t)
            return (true, "Focusing for \(m) min. Good luck!")
        case .problem(let p): return (false, p)
        case .nothing: return (false, "I need a time. Add “in 20 min” or “at 5pm”")
        }
    }
}

// MARK: - The job tracker in Notion (optional, off until a key is added)

struct TrackerError: Error { let words: String; let fatal: Bool }

struct Row {
    var id = "", company = "", role = "", status = "", step = "", start = "", link = ""
    var followUps = 0, today = 0, todayOn = ""
}

@MainActor
final class Tracker {
    enum State { case off, working, fine, trouble(String) }
    typealias Send = (String, String, [String: Any]?) async throws -> [String: Any]

    private let store: Store
    private(set) var state = State.off
    private(set) var rows: [Row] = []
    private(set) var pageLink: String?
    private var source: String?
    private var key: String?
    private var next = Date()
    private var busy = false
    var send: Send = { _, _, _ in [:] }
    var onChange: () -> Void = {}
    var showing: () -> UUID? = { nil }

    init(store: Store) {
        self.store = store
        send = { [weak self] m, p, b in try await self?.live(m, p, b) ?? [:] }
        store.onFinished = { [weak self] r in self?.finished(r) }
        store.onSnoozed = { [weak self] r, d in self?.moved(r, d) }
        store.onDropped = { [weak self] r in self?.dropped(r) }
        #if !SELFTEST
        if let k = Tracker.savedKey() { key = k; state = .working }
        #endif
    }

    var on: Bool { return key != nil }

    // MARK: key, kept in the Mac's Keychain and nowhere else

    private static let slot: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.kumo.notion", kSecAttrAccount as String: "tracker"]

    private static func savedKey() -> String? {
        var q = slot
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    func connect(_ k: String) async -> String? {
        let clean = k.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count > 20, !clean.contains(" ") else { return "That doesn’t look like a Notion key. Copy it again from the Configuration tab." }
        let old = key
        key = clean
        source = nil
        do { try await find() } catch {
            key = old
            return (error as? TrackerError)?.words ?? "I couldn’t reach Notion. Check your internet and try again."
        }
        #if !SELFTEST
        SecItemDelete(Tracker.slot as CFDictionary)
        var q = Tracker.slot
        q[kSecValueData as String] = Data(clean.utf8)
        if SecItemAdd(q as CFDictionary, nil) != errSecSuccess { return "Connected for now, but your Mac wouldn’t save the key." }
        #endif
        state = .working
        next = Date()
        return nil
    }

    func disconnect() {
        #if !SELFTEST
        SecItemDelete(Tracker.slot as CFDictionary)
        #endif
        key = nil
        source = nil
        rows = []
        state = .off
        store.data.ops = nil
        store.data.reminders.removeAll { $0.page != nil }
        store.save()
        onChange()
    }

    // MARK: talking to Notion

    private func live(_ method: String, _ path: String, _ body: [String: Any]?) async throws -> [String: Any] {
        guard let key = key, let url = URL(string: "https://api.notion.com/v1/" + path) else { return [:] }
        var q = URLRequest(url: url, timeoutInterval: 20)
        q.httpMethod = method
        q.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        q.setValue("2025-09-03", forHTTPHeaderField: "Notion-Version")
        q.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let b = body { q.httpBody = try JSONSerialization.data(withJSONObject: b) }
        let (data, answer) = try await URLSession.shared.data(for: q)
        let code = (answer as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        switch code {
        case 200..<300: return json
        case 401: throw TrackerError(words: "Notion didn’t accept the key. Copy it again and reconnect.", fatal: true)
        case 403: throw TrackerError(words: "The key can read but not write. Turn on update and insert content in Notion.", fatal: true)
        case 404: throw TrackerError(words: "I can’t see that row. Check the connection still has access to Job Tracker.", fatal: true)
        case 400: throw TrackerError(words: "Notion refused a change. Were the tracker’s columns renamed?", fatal: true)
        default: throw TrackerError(words: "Notion is busy. I’ll try again soon.", fatal: false)
        }
    }

    private func find() async throws {
        let j = try await send("POST", "search", ["query": "Job Tracker", "filter": ["property": "object", "value": "data_source"]])
        let hits = (j["results"] as? [[String: Any]] ?? []).filter { Tracker.plain($0["title"]) == "Job Tracker" && $0["in_trash"] as? Bool != true }
        guard let hit = hits.first, let id = hit["id"] as? String else {
            throw TrackerError(words: "The key works, but I can’t see Job Tracker yet. In Notion, give the connection access to it.", fatal: true)
        }
        source = id
        let about = Tracker.plain(hit["description"])
        if let r = about.range(of: #"https://claude\.ai/\S+"#, options: .regularExpression) { pageLink = String(about[r]) }
    }

    static func plain(_ v: Any?) -> String {
        return (v as? [[String: Any]] ?? []).compactMap { $0["plain_text"] as? String }.joined()
    }

    private static func row(_ j: [String: Any]) -> Row? {
        guard let id = j["id"] as? String, let p = j["properties"] as? [String: [String: Any]] else { return nil }
        func name(_ k: String) -> String { return (p[k]?["select"] as? [String: Any])?["name"] as? String ?? "" }
        func day(_ k: String) -> String { return (p[k]?["date"] as? [String: Any])?["start"] as? String ?? "" }
        var r = Row()
        r.id = id
        r.company = plain(p["Company"]?["title"])
        r.role = plain(p["Role"]?["rich_text"])
        r.step = plain(p["Next step"]?["rich_text"])
        r.status = name("Status")
        r.start = day("Next step date")
        r.link = p["Link"]?["url"] as? String ?? ""
        r.followUps = Int((p["Follow-ups"]?["number"] as? NSNumber)?.doubleValue ?? 0)
        r.today = Int(name("Today")) ?? 0
        r.todayOn = day("Today set on")
        return r
    }

    // MARK: sync

    func tick() {
        guard on, !busy, Date() >= next else { return }
        Task { await sync() }
    }

    func soon() { next = Date() }

    func sync() async {
        guard on, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if source == nil { try await find() }
            try await flush()
            var all: [Row] = [], cursor: String?
            for _ in 0..<8 {
                var body: [String: Any] = ["page_size": 100]
                if let c = cursor { body["start_cursor"] = c }
                let j = try await send("POST", "data_sources/\(source ?? "")/query", body)
                all += (j["results"] as? [[String: Any]] ?? []).compactMap(Tracker.row)
                cursor = j["has_more"] as? Bool == true ? j["next_cursor"] as? String : nil
                if cursor == nil { break }
            }
            guard on else { return }
            state = .fine
            if (store.data.ops ?? []).isEmpty {
                rows = all
                merge()
                next = Date().addingTimeInterval(120)
            } else {
                next = Date()           // you did something meanwhile: write that first, then read again
            }
        } catch {
            guard on else { return }
            let e = error as? TrackerError
            state = .trouble(e?.words ?? "Offline. I’ll catch up when you’re back.")
            next = Date().addingTimeInterval(e?.fatal == true ? 300 : 60)
        }
        onChange()
    }

    private func flush() async throws {
        while let op = store.data.ops?.first {
            let props = (try? JSONSerialization.jsonObject(with: op.props)) as? [String: Any] ?? [:]
            if let page = op.page {
                do { _ = try await send("PATCH", "pages/\(page)", ["properties": props]) }
                catch let e as TrackerError where e.fatal && e.words.hasPrefix("I can’t see that row") { }   // row deleted in Notion
            } else {
                let j = try await send("POST", "pages", ["parent": ["type": "data_source_id", "data_source_id": source ?? ""], "properties": props])
                if let id = j["id"] as? String, let local = op.local {
                    for i in store.data.reminders.indices where store.data.reminders[i].page == local { store.data.reminders[i].page = id }
                    for i in (store.data.ops ?? []).indices where store.data.ops?[i].page == local { store.data.ops?[i].page = id }
                }
            }
            if !(store.data.ops ?? []).isEmpty { store.data.ops?.removeFirst() }
            store.save()
        }
    }

    private func merge() {
        let shown = showing()
        var wanted: [String: Row] = [:]
        for r in rows where !r.start.isEmpty && r.status != "Closed" && !r.company.isEmpty { wanted[r.id] = r }
        store.data.reminders.removeAll { $0.page != nil && $0.id != shown && wanted[$0.page ?? ""] == nil }
        for (id, r) in wanted {
            let stamp = "\(r.company)|\(r.role)|\(r.step)|\(r.start)|\(r.link)"
            guard let due = Tracker.date(r.start) else { continue }
            let link = r.link.isEmpty ? nil : r.link
            if let i = store.data.reminders.firstIndex(where: { $0.page == id }) {
                if store.data.reminders[i].stamp == stamp || store.data.reminders[i].id == shown { continue }
                store.data.reminders[i].title = Tracker.title(r)
                store.data.reminders[i].due = due
                store.data.reminders[i].link = link
                store.data.reminders[i].stamp = stamp
            } else {
                store.data.reminders.append(Reminder(id: UUID(), title: Tracker.title(r), due: due, link: link, page: id, stamp: stamp))
            }
        }
        brief()
        store.data.reminders.sort { $0.due < $1.due }
        store.save()
    }

    static func title(_ r: Row) -> String {
        if r.step.isEmpty { return "Check on \(r.company)" }
        if r.step.range(of: r.company, options: .caseInsensitive) != nil { return r.step }
        return r.step.lowercased().hasPrefix("follow up") ? "\(r.step) with \(r.company)" : "\(r.step) (\(r.company))"
    }

    // Claude marks three rows each morning. She reads them out once.
    private func brief() {
        let today = Tracker.day(Date())
        let three = rows.filter { $0.today > 0 && $0.todayOn.hasPrefix(today) && $0.status != "Closed" }.sorted { $0.today < $1.today }
        guard !three.isEmpty, store.data.briefedDay != today else { return }
        store.data.briefedDay = today
        let list = three.prefix(3).map { "\($0.today). \(Tracker.title($0))" }.joined(separator: "\n")
        store.data.reminders.append(Reminder(id: UUID(), title: "Your three for today\n\(list)", due: Date(), link: pageLink, briefing: true))
    }

    // MARK: dates and column shapes

    static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    static func moment(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        return f.string(from: d)
    }

    static func date(_ s: String) -> Date? {
        if s.count == 10 {              // a plain day means 10 in the morning
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH"
            return f.date(from: s + " 10")
        }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    private func words(_ s: String) -> [String: Any] {
        return ["rich_text": s.isEmpty ? [] : [["text": ["content": s]]]]
    }

    private func on(_ start: String?) -> [String: Any] {
        guard let s = start else { return ["date": NSNull()] }
        return ["date": ["start": s]]
    }

    private func queue(_ page: String?, local: String? = nil, _ props: [String: Any]) {
        guard on, let d = try? JSONSerialization.data(withJSONObject: props) else { return }
        store.data.ops = (store.data.ops ?? []) + [TrackerOp(page: page, local: local, props: d)]
        store.save()
        soon()
    }

    // MARK: what you do with a reminder

    private func finished(_ r: Reminder) {
        guard on, let page = r.page else { return }
        let row = rows.first { $0.id == page }
        var p: [String: Any] = ["Last touch": on(Tracker.day(Date())), "Today": ["select": NSNull()]]
        if r.title.lowercased().hasPrefix("follow up") {
            let n = (row?.followUps ?? 0) + 1
            p["Follow-ups"] = ["number": n]
            // one more nudge a week later, then let it go
            let again = n < 2 ? Calendar.current.date(byAdding: .day, value: 7, to: Date()).map(Tracker.weekday) : nil
            p["Next step"] = words(again == nil ? "" : "Follow up again")
            p["Next step date"] = on(again.map(Tracker.day))
        } else {
            p["Next step"] = words("")
            p["Next step date"] = on(nil)
        }
        queue(page, p)
    }

    private static func weekday(_ d: Date) -> Date {
        var d = d
        while Calendar.current.isDateInWeekend(d) { d = d.addingTimeInterval(86400) }
        return d
    }

    private func moved(_ r: Reminder, _ to: Date) {
        if let page = r.page { queue(page, ["Next step date": on(Tracker.moment(to))]) }
    }

    private func dropped(_ r: Reminder) {
        if let page = r.page { queue(page, ["Next step": words(""), "Next step date": on(nil)]) }
    }

    func applied(_ r: Reminder, _ company: String, _ role: String) -> Bool {
        guard on else { return false }
        let today = Tracker.day(Date())
        var p: [String: Any] = ["Status": ["select": ["name": "Applied"]], "Applied on": on(today), "Last touch": on(today),
                                "Next step": words("Follow up"), "Next step date": on(Tracker.moment(r.due))]
        if !role.isEmpty { p["Role"] = words(role) }
        if let l = r.link { p["Link"] = ["url": l] }
        var mine = r
        // a job you had saved moves along; anything else is a new row
        if let saved = rows.first(where: { $0.status == "Saved" && $0.company.lowercased() == company.lowercased()
            && (role.isEmpty || $0.role.isEmpty || $0.role.lowercased() == role.lowercased()) }) {
            if mine.link == nil && !saved.link.isEmpty { mine.link = saved.link }
            store.data.reminders.removeAll { $0.page == saved.id }
            mine.page = saved.id
            queue(saved.id, p)
        } else {
            p["Company"] = ["title": [["text": ["content": company]]]]
            let local = "new:" + UUID().uuidString
            mine.page = local
            queue(nil, local: local, p)
        }
        store.add(mine)
        return true
    }

    var line: String {
        switch state {
        case .off: return ""
        case .working: return "Reading your tracker…"
        case .trouble(let w): return w
        case .fine:
            func n(_ s: String) -> Int { return rows.filter { $0.status == s }.count }
            let i = n("Interview"), o = n("Offer")
            return "\(n("Applied") + i + o) applied, \(i) interviewing" + (o > 0 ? ", \(o) offer\(o == 1 ? "" : "s")!" : "")
        }
    }
}

// The small window where the key goes in

@MainActor
final class ConnectWindow: NSObject {
    private let tracker: Tracker
    private let window: NSWindow
    private let field = NSSecureTextField()
    private let answer = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "Connect", target: nil, action: nil)

    init(tracker: Tracker) {
        self.tracker = tracker
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Connect your job tracker"
        window.isReleasedWhenClosed = false
        window.level = .floating
        func text(_ t: String) -> NSTextField {
            let l = NSTextField(wrappingLabelWithString: t)
            l.preferredMaxLayoutWidth = 412
            l.isSelectable = false
            return l
        }
        let open = NSButton(title: "Open Notion’s connections page", target: self, action: #selector(openNotion))
        open.bezelStyle = .rounded
        button.bezelStyle = .rounded
        button.keyEquivalent = "\r"
        button.target = self
        button.action = #selector(go)
        field.placeholderString = "Paste the key here"
        answer.preferredMaxLayoutWidth = 412
        answer.isSelectable = false
        let note = text("The key stays in this Mac’s Keychain. Kumo only sees what you give the connection access to.")
        note.textColor = .secondaryLabelColor
        note.font = NSFont.systemFont(ofSize: 12)
        let stack = NSStackView(views: [
            text("1. Make a new internal connection in Notion and call it Kumo."), open,
            text("2. In its Content access tab, click Edit access and tick Job Tracker."),
            text("3. In its Configuration tab, show the access token, copy it and paste it here."),
            field, button, answer, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        window.contentView = stack
        field.widthAnchor.constraint(equalToConstant: 412).isActive = true
        window.setContentSize(stack.fittingSize)
    }

    func show() {
        answer.stringValue = ""
        field.stringValue = ""
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
    }

    @objc private func openNotion() { openLink("https://app.notion.com/developers/connections") }

    @objc private func go() {
        let k = field.stringValue
        button.isEnabled = false
        answer.stringValue = "Checking…"
        Task { @MainActor in
            let problem = await tracker.connect(k)
            button.isEnabled = true
            answer.stringValue = problem ?? "Connected."
            if problem == nil {
                field.stringValue = ""
                window.orderOut(nil)
            }
        }
    }

    #if SELFTEST
    func testSnap(_ n: String) { snap(window.contentView, n) }
    func testClose() { window.orderOut(nil) }
    #endif
}

// MARK: - Quick box, opened from any app with a shortcut

extension Notification.Name { static let kumoQuickAdd = Notification.Name("kumoQuickAdd") }

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { return true }
    override var canBecomeMain: Bool { return false }

    // Copy and paste keep working even though another app owns the menu bar
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command {
            let send: Selector?
            switch event.charactersIgnoringModifiers {
            case "v": send = #selector(NSText.paste(_:))
            case "c": send = #selector(NSText.copy(_:))
            case "x": send = #selector(NSText.cut(_:))
            case "a": send = #selector(NSText.selectAll(_:))
            default: send = nil
            }
            if let a = send, let r = firstResponder, r.tryToPerform(a, with: nil) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class QuickAdd: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    static let keys = "⌃⌥K"
    private let inbox: Inbox
    private let panel: KeyPanel
    private let field = NSTextField()
    private let hint = NSTextField(wrappingLabelWithString: "")
    private var hotKey: EventHotKeyRef?
    private(set) var ready = false

    init(inbox: Inbox) {
        self.inbox = inbox
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 96),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self

        let back = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 540, height: 96))
        back.material = .popover
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 14
        back.layer?.masksToBounds = true
        let face = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
        face.imageScaling = .scaleProportionallyUpOrDown
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 20)
        field.placeholderString = "What should Kumo remind you about?"
        field.delegate = self
        field.target = self
        field.action = #selector(submit)
        field.cell?.sendsActionOnEndEditing = false
        field.cell?.isScrollable = true
        hint.font = NSFont.systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.isSelectable = false
        hint.maximumNumberOfLines = 2
        for v in [face, field, hint] {
            v.translatesAutoresizingMaskIntoConstraints = false
            back.addSubview(v)
        }
        NSLayoutConstraint.activate([
            face.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: 14),
            face.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            face.widthAnchor.constraint(equalToConstant: 60),
            face.heightAnchor.constraint(equalToConstant: 60),
            field.leadingAnchor.constraint(equalTo: face.trailingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -16),
            field.topAnchor.constraint(equalTo: back.topAnchor, constant: 16),
            hint.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 2),
            hint.trailingAnchor.constraint(equalTo: field.trailingAnchor),
            hint.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 6)
        ])
        panel.contentView = back
        NotificationCenter.default.addObserver(self, selector: #selector(flip), name: .kumoQuickAdd, object: nil)
        ready = register()
    }

    // Asking macOS for one shortcut needs no permission, and Kumo sees no other keys
    private func register() -> Bool {
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            NotificationCenter.default.post(name: .kumoQuickAdd, object: nil)
            return noErr
        }, 1, &kind, nil, nil)
        #if SELFTEST
        let mods = controlKey | optionKey | shiftKey
        #else
        let mods = controlKey | optionKey
        #endif
        let id = EventHotKeyID(signature: OSType(0x4B554D4F), id: 1)
        return RegisterEventHotKey(UInt32(kVK_ANSI_K), UInt32(mods), id, GetApplicationEventTarget(), 0, &hotKey) == noErr
    }

    @objc private func flip() { panel.isVisible ? close() : open() }

    private func open() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.screens.first
        let f = screen?.visibleFrame ?? .zero
        field.stringValue = ""
        hint.stringValue = Inbox.idle
        panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.minY + f.height * 0.68))
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    @objc private func close() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(close), object: nil)
        if panel.isVisible { panel.orderOut(nil) }
    }

    @objc private func submit() {
        let (ok, message) = inbox.take(field.stringValue)
        hint.stringValue = message
        if ok {
            field.stringValue = ""
            perform(#selector(close), with: nil, afterDelay: 1.4)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(close), object: nil)
        hint.stringValue = inbox.preview(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        return false
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    #if SELFTEST
    var up: Bool { return panel.isVisible }
    var typing: Bool { return panel.isKeyWindow && field.currentEditor() != nil }
    func testType(_ t: String) { field.stringValue = t; hint.stringValue = inbox.preview(t) }
    func testReturn() -> String { submit(); return hint.stringValue }
    func testSnap(_ n: String) { snap(panel.contentView, n) }
    func testEscape() { _ = control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))) }
    #endif
}

// MARK: - Colours

let ink = NSColor(srgbRed: 58/255, green: 20/255, blue: 18/255, alpha: 1)
let fur = NSColor(srgbRed: 244/255, green: 92/255, blue: 36/255, alpha: 1)
let cream = NSColor(srgbRed: 255/255, green: 238/255, blue: 216/255, alpha: 1)

// MARK: - Sprites

final class Sprites {
    static let w = 80, h = 72
    private var strips: [String: [CGImage]] = [:]

    init() {
        let names = ["idle", "hold", "walk", "celebrate", "sled",
                     "pat_wag", "pat_happy", "pat_tilt", "pat_paw", "pat_belly"]
        for name in names {
            guard let path = Bundle.main.path(forResource: name, ofType: "png"),
                  let raw = NSData(contentsOfFile: path),
                  let src = CGImageSourceCreateWithData(raw, nil),
                  let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
            var frames: [CGImage] = []
            for i in 0..<(sheet.width / Sprites.w) {
                let box = CGRect(x: i * Sprites.w, y: 0, width: Sprites.w, height: Sprites.h)
                if let f = sheet.cropping(to: box) { frames.append(f) }
            }
            strips[name] = frames
        }
    }

    func frame(_ name: String, _ i: Int) -> CGImage? {
        guard let s = strips[name], !s.isEmpty else { return nil }
        return s[i % s.count]
    }
}

// MARK: - Kumo on screen

final class PetView: NSView {
    var image: CGImage?
    var facesLeft = false
    var hearts = 0
    var rubbing = false
    var onPat: (CGFloat, Bool) -> Void = { _, _ in }
    var onPatEnd: () -> Void = {}
    private var rubSide: CGFloat = 0
    private var rubRun: CGFloat = 0
    private var turns: [Date] = []
    var onClick: () -> Void = {}
    var onDragged: (CGFloat) -> Void = { _ in }
    private var startMouse = NSPoint.zero
    private var startX: CGFloat = 0
    private var dragging = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

    func show(_ img: CGImage?, facesLeft f: Bool = false, hearts n: Int = 0) {
        if image === img && facesLeft == f && hearts == n { return }
        image = img
        facesLeft = f
        hearts = n
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let img = image else { return }
        ctx.interpolationQuality = .none
        ctx.setShouldAntialias(false)
        if facesLeft {
            ctx.translateBy(x: bounds.width, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        ctx.draw(img, in: bounds)
        if hearts > 0 {
            let px = bounds.width / CGFloat(Sprites.w)
            let shape = [".XX.XX.", "XXXXXXX", "XXXXXXX", ".XXXXX.", "..XXX..", "...X..."]
            for (n, x) in [6, 67, 37].enumerated() {
                let rise = (hearts + n * 5) % 14
                let top = (n == 2 ? 7 : 22) - (n == 2 ? rise / 2 : rise)
                ctx.setFillColor(NSColor(srgbRed: 240/255, green: 90/255, blue: 130/255, alpha: rise > 11 ? 0.5 : 1).cgColor)
                for (j, row) in shape.enumerated() {
                    for (i, ch) in row.enumerated() where ch == "X" {
                        ctx.fill(CGRect(x: CGFloat(x + i) * px, y: bounds.height - CGFloat(top + j + 1) * px, width: px, height: px))
                    }
                }
            }
        }
    }

    // Stroke her by holding right-click and rubbing, or by rubbing the pointer back and forth over her
    override func rightMouseDown(with event: NSEvent) { onPat(0, true) }
    override func rightMouseDragged(with event: NSEvent) { onPat(hypot(event.deltaX, event.deltaY), true) }
    override func rightMouseUp(with event: NSEvent) { onPatEnd() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) { rub(event.deltaX) }

    func rub(_ dx: CGFloat) {
        if dx == 0 { return }
        if rubbing { onPat(abs(dx), false); return }
        let side: CGFloat = dx > 0 ? 1 : -1
        if side != rubSide {
            if rubRun > 12 { turns.append(Date()) }
            rubRun = 0
            rubSide = side
        }
        rubRun += abs(dx)
        turns.removeAll { Date().timeIntervalSince($0) > 1.5 }
        if turns.count >= 4 {
            turns = []
            onPat(abs(dx), false)
        }
    }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startX = window?.frame.origin.x ?? 0
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        let dx = NSEvent.mouseLocation.x - startMouse.x
        if abs(dx) > 4 { dragging = true }
        if dragging { onDragged(startX + dx) }
    }

    override func mouseUp(with event: NSEvent) {
        if !dragging { onClick() }
        dragging = false
    }
}

final class QuietPanel: NSPanel {
    override var canBecomeKey: Bool { return false }
    override var canBecomeMain: Bool { return false }
}

@MainActor
func makePanel(_ size: NSSize) -> QuietPanel {
    let p = QuietPanel(contentRect: NSRect(origin: .zero, size: size),
                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.level = .floating
    p.hidesOnDeactivate = false
    p.isReleasedWhenClosed = false
    p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    return p
}

// MARK: - The note she brings

final class NoteButton: NSButton {
    var action2: () -> Void = {}

    init(_ title: String, primary: Bool, _ run: @escaping () -> Void) {
        super.init(frame: .zero)
        action2 = run
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = (primary ? ink : cream).cgColor
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: primary ? NSColor.white : ink])
        target = self
        action = #selector(tapped)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    required init?(coder: NSCoder) { return nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
    @objc private func tapped() { action2() }
}

final class NoteView: NSView {
    init(title: String, late: String?, open: NoteButton? = nil, buttons: [NoteButton]) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        layer?.borderColor = ink.cgColor
        layer?.borderWidth = 3
        layer?.cornerRadius = 10

        let label = NSTextField(wrappingLabelWithString: title)
        label.font = NSFont.systemFont(ofSize: 16, weight: .bold)
        label.textColor = ink
        label.isSelectable = false
        label.maximumNumberOfLines = 7
        label.cell?.truncatesLastVisibleLine = true
        label.preferredMaxLayoutWidth = 252

        let row = NSStackView(views: buttons)
        row.orientation = .horizontal
        row.distribution = .fillEqually
        row.spacing = 6

        var parts: [NSView] = [label]
        if let l = late {
            let small = NSTextField(labelWithString: l)
            small.font = NSFont.systemFont(ofSize: 12)
            small.textColor = ink.withAlphaComponent(0.75)
            parts.append(small)
        }
        if let o = open { parts.append(o) }
        parts.append(row)
        let stack = NSStackView(views: parts)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            row.widthAnchor.constraint(equalTo: stack.widthAnchor),
            widthAnchor.constraint(equalToConstant: 280)
        ])
        open?.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    required init?(coder: NSCoder) { return nil }
}

// MARK: - A soft "woof woof", made here in code

func yipData() -> Data {
    let rate = 22050.0, long = 0.24, gap = 0.31
    var wave = [Double](repeating: 0, count: Int(rate * 0.7))
    for k in 0..<2 {
        var phase = 0.0
        for i in 0..<Int(rate * long) {
            let u = Double(i) / (rate * long)
            let pitch = 300 + Double(k) * 25 + 190 * sin(Double.pi * pow(u, 0.6))
            phase += 2 * Double.pi * pitch / rate
            let env = pow(max(0, sin(Double.pi * pow(u, 0.55))), 1.2)
            wave[Int(Double(k) * gap * rate) + i] = (sin(phase) + 0.3 * sin(2 * phase) + 0.08 * sin(3 * phase)) * env
        }
    }
    let top = wave.map { abs($0) }.max() ?? 1
    let pcm = wave.map { Int16($0 / max(top, 0.001) * 10500) }
    var d = Data()
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    let bytes = UInt32(pcm.count * 2)
    d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36) + bytes)
    d.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
    put(UInt32(22050)); put(UInt32(44100)); put(UInt16(2)); put(UInt16(16))
    d.append(contentsOf: Array("data".utf8)); put(bytes)
    for v in pcm { put(v) }
    return d
}

// MARK: - The proud moment

final class ProudView: NSView {
    var onClick: () -> Void = {}

    init(image: NSImage) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        layer?.borderColor = ink.cgColor
        layer?.borderWidth = 3
        layer?.cornerRadius = 10
        let pic = NSImageView(image: image)
        pic.imageScaling = .scaleProportionallyUpOrDown
        pic.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pic.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        let ratio = image.size.width > 0 ? image.size.height / image.size.width : 1
        let title = NSTextField(labelWithString: "Everything done today!")
        title.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        title.textColor = ink
        let sub = NSTextField(labelWithString: "Kumo is very proud of you.")
        sub.font = NSFont.systemFont(ofSize: 14)
        sub.textColor = ink
        let stack = NSStackView(views: [pic, title, sub])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(12, after: pic)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            pic.widthAnchor.constraint(equalToConstant: 240),
            pic.heightAnchor.constraint(equalToConstant: min(300, max(120, 240 * ratio))),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) { return nil }
    override func hitTest(_ point: NSPoint) -> NSView? { return super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
    override func mouseDown(with event: NSEvent) { onClick() }
}

// MARK: - The stretch sign

final class SignView: NSView {
    static let size = NSSize(width: 190, height: 132)

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.setShouldAntialias(false)
        // post, tucked behind her back
        ink.setFill()
        NSRect(x: 88, y: 0, width: 14, height: 90).fill()
        NSColor(srgbRed: 176/255, green: 104/255, blue: 58/255, alpha: 1).setFill()
        NSRect(x: 90, y: 0, width: 10, height: 90).fill()
        // board
        ink.setFill()
        NSRect(x: 2, y: 84, width: 186, height: 48).fill()
        NSRect(x: 0, y: 86, width: 190, height: 44).fill()
        cream.setFill()
        NSRect(x: 4, y: 88, width: 182, height: 40).fill()
        NSGraphicsContext.current?.cgContext.setShouldAntialias(true)
        let text = NSAttributedString(string: "Time to stretch!", attributes: [
            .font: NSFont.systemFont(ofSize: 18, weight: .bold), .foregroundColor: ink])
        let t = text.size()
        text.draw(at: NSPoint(x: (bounds.width - t.width) / 2, y: 108 - t.height / 2))
    }
}

// MARK: - Kumo's behaviour

@MainActor
final class Pet: NSObject {
    enum Mood { case idle, leaving, bringing, holding, cheering, returning, stretchOut, crossing, patting, hidden }

    private let scale: CGFloat = 2
    private let size: NSSize
    private let sprites = Sprites()
    private let store: Store
    private let words: Words
    private let window: QuietPanel
    private let view: PetView
    private let sled: QuietPanel
    private let sledView: PetView
    private let sign: QuietPanel
    private var nextStretch = Date()
    private let yip = NSSound(data: yipData())
    private var proud: QuietPanel?
    private var patDistance: CGFloat = 0
    private var patHeld = false
    private var lastPat = Date()
    private var patTrick = "pat_tilt"
    private var note: QuietPanel?
    private var timer: Timer?
    private var mood = Mood.idle
    private var tick = 0
    private var cheerEnds = Date()
    private var direction: CGFloat = 1
    private(set) var current: Reminder?
    var onIdleClick: () -> Void = {}
    var onChange: () -> Void = {}

    init(store: Store, words: Words) {
        self.store = store
        self.words = words
        let box = NSSize(width: CGFloat(Sprites.w) * 2, height: CGFloat(Sprites.h) * 2)
        size = box
        window = makePanel(box)
        view = PetView(frame: NSRect(origin: .zero, size: box))
        sled = makePanel(box)
        sledView = PetView(frame: NSRect(origin: .zero, size: box))
        sign = makePanel(SignView.size)
        super.init()
        sign.contentView = SignView(frame: NSRect(origin: .zero, size: SignView.size))
        sign.ignoresMouseEvents = true
        resetStretch()
        sled.contentView = sledView
        sled.ignoresMouseEvents = true
        window.contentView = view
        view.onClick = { [weak self] in self?.clicked() }
        view.onPat = { [weak self] d, held in self?.pat(d, held: held) }
        view.onPatEnd = { [weak self] in self?.patReleased() }
        view.onDragged = { [weak self] x in self?.dragged(to: x) }
        place(homeX)
        window.orderFrontRegardless()
        enter(.idle)
    }

    private var area: NSRect {
        let s = NSScreen.screens.first ?? NSScreen.main
        return s?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
    }

    private var homeX: CGFloat {
        let wanted = store.data.homeX.map { CGFloat($0) } ?? (area.maxX - size.width - 40)
        return min(max(wanted, area.minX), area.maxX - size.width)
    }

    private func place(_ x: CGFloat) {
        // the sprite has 4 empty pixels under the paws
        window.setFrameOrigin(NSPoint(x: x, y: area.minY - 4 * scale + 2))
    }

    // The sled follows 14 sprite pixels tucked under her tails
    private func placeSled() {
        let f = window.frame
        sled.setFrameOrigin(NSPoint(x: f.minX - direction * (CGFloat(Sprites.w) - 14) * scale, y: f.minY))
        sledView.show(sprites.frame("sled", 0), facesLeft: direction < 0)
    }

    private func showSled() {
        placeSled()
        sled.alphaValue = 1
        sled.order(.below, relativeTo: window.windowNumber)
    }

    private func hideSled() {
        guard sled.isVisible else { return }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.35
            sled.animator().alphaValue = 0
        }
        perform(#selector(removeSled), with: nil, afterDelay: 0.4)
    }

    @objc private func removeSled() { if mood != .bringing && mood != .holding { sled.orderOut(nil) } }

    // Where she stops: home, or a little short of it so the sled stays on screen
    private var dropX: CGFloat {
        let room = 48 * scale
        return direction > 0 ? max(homeX, area.minX + room) : min(homeX, area.maxX - size.width - room)
    }

    private func settle() {
        if abs(window.frame.minX - homeX) > 1 {
            direction = homeX > window.frame.minX ? 1 : -1
            enter(.returning)
        } else {
            enter(.idle)
        }
    }

    func screenChanged() {
        if mood == .holding {
            place(dropX)
            placeSled()
        } else if mood == .idle || mood == .cheering {
            place(homeX)
        }
        layoutNote()
    }

    private func dragged(to x: CGFloat) {
        guard mood == .idle || mood == .holding else { return }
        let clamped = min(max(x, area.minX), area.maxX - size.width)
        store.data.homeX = Double(clamped)
        store.save()
        if mood == .holding {
            place(dropX)
            placeSled()
        } else {
            place(clamped)
        }
        layoutNote()
    }

    private func enter(_ m: Mood) {
        mood = m
        tick = 0
        timer?.invalidate()
        let gap: TimeInterval
        switch m {
        case .idle: gap = 0.25
        case .holding: gap = 0.5
        case .cheering: gap = 0.2
        case .patting: gap = 0.15
        case .hidden:
            timer = nil
            return
        case .leaving, .bringing, .returning, .stretchOut, .crossing: gap = 1.0 / 30
        }
        let t = Timer(timeInterval: gap, target: self, selector: #selector(step), userInfo: nil, repeats: true)
        t.tolerance = gap * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        step()
    }

    @objc private func step() {
        tick += 1
        switch mood {
        case .idle:
            // still most of the time, with a blink and a tail swish every few seconds
            let k = tick % 24
            let i = k == 12 ? 1 : (k == 18 || k == 20) ? 2 : (k == 19 || k == 21) ? 3 : 0
            view.show(sprites.frame("idle", i))
        case .holding:
            view.show(sprites.frame("hold", (tick / 2) % 2), facesLeft: direction > 0)
        case .hidden:
            break
        case .patting:
            if Date().timeIntervalSince(lastPat) > (patHeld ? 4 : 1.2) {
                view.rubbing = false
                enter(.idle)
                return
            }
            let strip = patDistance < 120 ? "pat_wag" : patDistance < 700 ? "pat_happy" : patDistance < 1500 ? patTrick : "pat_belly"
            view.show(sprites.frame(strip, tick / 2), hearts: patDistance < 120 ? 0 : tick)
        case .cheering:
            view.show(sprites.frame("celebrate", tick % 2))
            if Date() > cheerEnds {
                settle()
            }
        case .leaving, .bringing, .returning, .stretchOut, .crossing:
            let goal: CGFloat
            if mood == .bringing {
                goal = dropX
            } else if mood == .returning {
                goal = homeX
            } else {
                goal = direction > 0 ? area.maxX + 4 : area.minX - size.width - 4
            }
            var x = window.frame.origin.x + direction * (mood == .crossing ? 5 : 8)
            let arrived = direction > 0 ? x >= goal : x <= goal
            if arrived { x = goal }
            place(x)
            view.show(sprites.frame("walk", tick / 4), facesLeft: direction < 0)
            if mood == .bringing { placeSled() }
            if mood == .crossing { placeSign() }
            if arrived {
                if mood == .leaving {
                    direction = -direction
                    enter(.bringing)
                    showSled()
                } else if mood == .stretchOut {
                    direction = -direction
                    enter(.crossing)
                    placeSign()
                    sign.order(.below, relativeTo: window.windowNumber)
                } else if mood == .crossing {
                    endStretch()
                } else if mood == .returning {
                    enter(.idle)
                } else {
                    enter(.holding)
                    showNote()
                    speak()
                }
            }
        }
    }

    // MARK: Sound, patting, quiet mode, proud moment

    func speak() {
        #if !SELFTEST
        if store.sound { yip?.stop(); yip?.play() }
        #endif
    }

    private func pat(_ distance: CGFloat, held: Bool) {
        if mood == .idle {
            patDistance = 0
            patHeld = false
            patTrick = Bool.random() ? "pat_tilt" : "pat_paw"
            view.rubbing = true
            lastPat = Date()
            enter(.patting)
        }
        guard mood == .patting else { return }
        if held { patHeld = true }
        patDistance += distance
        lastPat = Date()
    }

    private func patReleased() {
        patHeld = false
        lastPat = Date()
    }

    // Hidden and silent. A reminder that was waiting simply comes again afterwards.
    func setQuiet(_ quiet: Bool) {
        if quiet && mood != .hidden {
            closeNote()
            closeProud()
            view.rubbing = false
            enter(.hidden)
            for p in [window, sled, sign] { p.orderOut(nil) }
        } else if !quiet && mood == .hidden {
            resetStretch()
            place(homeX)
            enter(.idle)
            window.orderFrontRegardless()
        }
    }

    func checkProud() {
        guard mood == .idle, current == nil, store.deservesPride else { return }
        store.data.proudDay = store.data.doneDay
        store.save()
        let v = ProudView(image: store.photo ?? portrait())
        v.onClick = { [weak self] in self?.closeProud() }
        let fit = v.fittingSize
        let p = makePanel(fit)
        p.contentView = v
        p.setContentSize(fit)
        let f = window.frame
        p.setFrameOrigin(NSPoint(x: min(max(f.midX - fit.width / 2, area.minX + 8), area.maxX - fit.width - 8), y: f.maxY + 6))
        proud = p
        p.orderFrontRegardless()
        cheerEnds = Date().addingTimeInterval(6)
        enter(.cheering)
        perform(#selector(closeProud), with: nil, afterDelay: 15)
    }

    @objc private func closeProud() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(closeProud), object: nil)
        proud?.orderOut(nil)
        proud = nil
    }

    // Her celebrating pose, scaled up with hard pixels
    private func portrait() -> NSImage {
        let w = Sprites.w * 6, h = Sprites.h * 6
        guard let f = sprites.frame("celebrate", 1),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return NSImage(size: NSSize(width: 240, height: 216)) }
        c.interpolationQuality = .none
        c.draw(f, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let big = c.makeImage() else { return NSImage(size: NSSize(width: 240, height: 216)) }
        return NSImage(cgImage: big, size: NSSize(width: 240, height: 216))
    }

    // MARK: Stretch walks

    func resetStretch() {
        nextStretch = Date().addingTimeInterval(Double(store.stretch) * 60)
    }

    // Away from the keyboard for 5 minutes already counts as a break
    private var away: Bool {
        #if SELFTEST
        return false
        #else
        guard let any = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any) > 300
        #endif
    }

    func checkStretch() {
        guard store.stretch > 0, mood == .idle, current == nil, Date() >= nextStretch else { return }
        resetStretch()
        if away { return }
        direction = window.frame.midX > area.midX ? 1 : -1
        enter(.stretchOut)
    }

    private func placeSign() {
        let f = window.frame
        sign.setFrameOrigin(NSPoint(x: f.midX - SignView.size.width / 2 + direction * 2, y: f.maxY - 88))
    }

    private func endStretch() {
        sign.orderOut(nil)
        direction = homeX > window.frame.minX ? 1 : -1
        enter(.returning)
    }

    func checkDue() {
        guard mood == .idle, current == nil,
              let next = store.data.reminders.first, next.due <= Date() else { return }
        current = next
        let mid = window.frame.midX
        direction = mid > area.midX ? 1 : -1      // nearest edge
        enter(.leaving)
    }

    private func showNote() {
        guard let r = current else { return }
        var buttons = [
            NoteButton(r.briefing == true ? "Let’s go" : "Done", primary: true) { [weak self] in self?.finishCurrent() },
            NoteButton("10 min", primary: false) { [weak self] in self?.snooze(Date().addingTimeInterval(600)) },
            NoteButton("1 hour", primary: false) { [weak self] in self?.snooze(Date().addingTimeInterval(3600)) }
        ]
        if r.briefing != true && words.tonight() != nil {
            buttons.append(NoteButton("Tonight", primary: false) { [weak self] in
                self?.snooze(self?.words.tonight() ?? Date().addingTimeInterval(3600))
            })
        }
        let late = Date().timeIntervalSince(r.due) > 180 ? "Was due \(friendly(r.due))" : words.repeatText(r.repeats)
        let open = r.link.map { l in NoteButton(r.briefing == true ? "Open your tracker" : "Open \(host(l))", primary: true) { openLink(l) } }
        let v = NoteView(title: r.title, late: late, open: open, buttons: buttons)
        let fit = v.fittingSize
        let p = makePanel(fit)
        p.contentView = v
        p.setContentSize(fit)
        note = p
        layoutNote()
        p.orderFrontRegardless()
    }

    private func layoutNote() {
        guard let n = note else { return }
        let s = n.frame.size, f = window.frame
        let mid = (f.midX + sled.frame.midX) / 2
        let x = min(max(mid - s.width / 2, area.minX + 8), area.maxX - s.width - 8)
        n.setFrameOrigin(NSPoint(x: x, y: f.maxY - 6))
    }

    private func closeNote() {
        note?.orderOut(nil)
        note = nil
        current = nil
        hideSled()
    }

    private func clicked() {
        if mood == .holding { finishCurrent() } else if mood == .crossing { endStretch() } else if mood == .idle { onIdleClick() }
    }

    func finishCurrent() {
        guard mood == .holding, let r = current else { return }
        closeNote()
        store.finish(r.id)
        onChange()
        cheer()
    }

    private func snooze(_ until: Date) {
        guard mood == .holding, let r = current else { return }
        closeNote()
        store.move(r.id, to: until)
        store.onSnoozed(r, until)
        onChange()
        settle()
    }

    func cheer() {
        guard mood == .idle || mood == .holding else { return }
        let full = store.data.doneToday > 0 && store.data.doneToday % 6 == 0
        cheerEnds = Date().addingTimeInterval(full ? 5 : 1.6)
        enter(.cheering)
    }
}

// MARK: - Menu bar panel

final class TailsView: NSView {
    var filled = 0 { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize { return NSSize(width: 132, height: 30) }

    override func draw(_ dirtyRect: NSRect) {
        for i in 0..<6 {
            let r = NSRect(x: CGFloat(i) * 22 + 3, y: 3, width: 14, height: 24)
            let p = NSBezierPath()
            p.move(to: NSPoint(x: r.midX, y: r.minY))
            p.curve(to: NSPoint(x: r.midX, y: r.maxY),
                    controlPoint1: NSPoint(x: r.minX - 6, y: r.midY), controlPoint2: NSPoint(x: r.minX, y: r.maxY))
            p.curve(to: NSPoint(x: r.midX, y: r.minY),
                    controlPoint1: NSPoint(x: r.maxX, y: r.maxY), controlPoint2: NSPoint(x: r.maxX + 6, y: r.midY))
            p.close()
            if i < filled {
                fur.setFill()
                p.fill()
            }
            NSColor.labelColor.withAlphaComponent(i < filled ? 0.9 : 0.4).setStroke()
            p.lineWidth = 1.5
            p.stroke()
        }
    }
}

final class PanelController: NSViewController, NSTextFieldDelegate {
    private let store: Store
    private let words: Words
    private let inbox: Inbox
    private let field = NSTextField()
    private let hint = NSTextField(wrappingLabelWithString: "")
    var trackerLine: () -> String = { "" }
    var trackerOn: () -> Bool = { false }
    var onTracker: () -> Void = {}
    var onConnect: () -> Void = {}
    var onTrackerOff: () -> Void = {}
    private let trackerLabel = NSTextField(wrappingLabelWithString: "")
    private let trackerButton = NSButton(title: "", target: nil, action: nil)
    private let offButton = NSButton(title: "Disconnect", target: nil, action: nil)
    private let keysLabel = NSTextField(labelWithString: "")
    var keysReady: () -> Bool = { true }
    private let list = NSStackView()
    private let tails = TailsView()
    private let count = NSTextField(labelWithString: "")
    var busyId: () -> UUID? = { nil }
    var onResize: (NSSize) -> Void = { _ in }
    var onFinish: (UUID) -> Void = { _ in }
    var onStretchChange: () -> Void = {}
    var onSoundOn: () -> Void = {}
    var focusUntil: () -> Date? = { nil }
    var onFocus: (Int) -> Void = { _ in }
    private let focusLabel = NSTextField(labelWithString: "Focus")
    private var focusButtons: [NSButton] = []
    private let stopButton = NSButton(title: "Stop", target: nil, action: nil)
    private let soundBox = NSButton(checkboxWithTitle: "Soft woof when she brings a reminder", target: nil, action: nil)
    private let photoButton = NSButton(title: "Choose photo…", target: nil, action: nil)
    private let stretchMenu = NSPopUpButton()
    private let loginBox = NSButton(checkboxWithTitle: "Open Kumo at login", target: nil, action: nil)
    private let choices = [30, 45, 60, 90, 0]

    init(store: Store, words: Words, inbox: Inbox) {
        self.store = store
        self.words = words
        self.inbox = inbox
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override func loadView() {
        let root = NSView()
        field.placeholderString = "What should Kumo remind you about?"
        field.font = NSFont.systemFont(ofSize: 14)
        field.delegate = self
        field.target = self
        field.action = #selector(submit)
        field.cell?.sendsActionOnEndEditing = false
        hint.font = NSFont.systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.isSelectable = false
        hint.maximumNumberOfLines = 2
        hint.preferredMaxLayoutWidth = 348
        keysLabel.font = NSFont.systemFont(ofSize: 12)
        keysLabel.textColor = .secondaryLabelColor
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 6
        count.font = NSFont.systemFont(ofSize: 12)
        count.textColor = .secondaryLabelColor

        let quit = NSButton(title: "Quit", target: NSApp, action: #selector(NSApplication.terminate(_:)))
        quit.bezelStyle = .rounded
        quit.controlSize = .small
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let foot = NSStackView(views: [tails, count, gap, quit])
        foot.orientation = .horizontal
        foot.spacing = 8

        for m in choices { stretchMenu.addItem(withTitle: m == 0 ? "Never" : "Every \(m) min") }
        stretchMenu.target = self
        stretchMenu.action = #selector(pickStretch)
        let stretchLabel = NSTextField(labelWithString: "Stretch walk")
        let stretchRow = NSStackView(views: [stretchLabel, stretchMenu])
        stretchRow.orientation = .horizontal
        stretchRow.spacing = 8
        loginBox.target = self
        loginBox.action = #selector(flipLogin)
        for m in [15, 25, 45] {
            let b = NSButton(title: "\(m) min", target: self, action: #selector(startFocus(_:)))
            b.bezelStyle = .rounded
            b.tag = m
            focusButtons.append(b)
        }
        stopButton.bezelStyle = .rounded
        stopButton.target = self
        stopButton.action = #selector(stopFocus)
        let focusRow = NSStackView(views: [focusLabel] + focusButtons + [stopButton])
        focusRow.orientation = .horizontal
        focusRow.spacing = 8
        soundBox.target = self
        soundBox.action = #selector(flipSound)
        photoButton.bezelStyle = .rounded
        photoButton.target = self
        photoButton.action = #selector(pickPhoto)
        let photoRow = NSStackView(views: [NSTextField(labelWithString: "Proud moment"), photoButton])
        photoRow.orientation = .horizontal
        photoRow.spacing = 8
        let line2 = NSBox()
        line2.boxType = .separator

        for b in [trackerButton, offButton] { b.bezelStyle = .rounded; b.target = self }
        trackerButton.action = #selector(tapTracker)
        offButton.action = #selector(tapOff)
        offButton.controlSize = .small
        trackerLabel.isSelectable = false
        trackerLabel.maximumNumberOfLines = 2
        trackerLabel.preferredMaxLayoutWidth = 348
        let trackerRow = NSStackView(views: [NSTextField(labelWithString: "Job tracker"), trackerButton, offButton])
        trackerRow.orientation = .horizontal
        trackerRow.spacing = 8
        let line3 = NSBox()
        line3.boxType = .separator

        let line = NSBox()
        line.boxType = .separator
        let stack = NSStackView(views: [field, hint, list, line, trackerRow, trackerLabel, line3, focusRow, stretchRow, photoRow, soundBox, loginBox, keysLabel, line2, foot])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            root.widthAnchor.constraint(equalToConstant: 380),
            hint.heightAnchor.constraint(equalToConstant: 32),
            field.widthAnchor.constraint(equalTo: stack.widthAnchor),
            hint.widthAnchor.constraint(equalTo: stack.widthAnchor),
            list.widthAnchor.constraint(equalTo: stack.widthAnchor),
            line.widthAnchor.constraint(equalTo: stack.widthAnchor),
            line3.widthAnchor.constraint(equalTo: stack.widthAnchor),
            line2.widthAnchor.constraint(equalTo: stack.widthAnchor),
            foot.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        refresh()
        view.window?.makeFirstResponder(field)
    }

    func controlTextDidChange(_ obj: Notification) {
        hint.stringValue = inbox.preview(field.stringValue)
    }

    @objc private func submit() {
        let (ok, message) = inbox.take(field.stringValue)
        if ok {
            field.stringValue = ""
            refresh()
        }
        hint.stringValue = message
    }

    func refresh() {
        _ = view
        store.rollDay()
        if field.stringValue.isEmpty { hint.stringValue = Inbox.idle }
        keysLabel.stringValue = keysReady() ? "Add from any app: \(QuickAdd.keys)" : "\(QuickAdd.keys) is taken by another app"
        for v in list.arrangedSubviews { v.removeFromSuperview() }
        let all = store.data.reminders
        if all.isEmpty {
            let l = NSTextField(labelWithString: "Nothing waiting.")
            l.textColor = .secondaryLabelColor
            list.addArrangedSubview(l)
        }
        for r in all.prefix(8) { addRow(r) }
        if all.count > 8 {
            let l = NSTextField(labelWithString: "and \(all.count - 8) more")
            l.textColor = .secondaryLabelColor
            list.addArrangedSubview(l)
        }
        trackerButton.title = trackerOn() ? "Open" : "Connect Notion…"
        offButton.isHidden = !trackerOn()
        trackerLabel.stringValue = trackerLine()
        trackerLabel.isHidden = trackerLabel.stringValue.isEmpty
        let until = focusUntil()
        focusLabel.stringValue = until.map { "Focusing. Kumo is back at \(friendly($0).split(separator: " ").last ?? "")" } ?? "Focus"
        for b in focusButtons { b.isHidden = until != nil }
        stopButton.isHidden = until == nil
        soundBox.state = store.sound ? .on : .off
        photoButton.title = store.photo == nil ? "Choose photo…" : "Remove photo"
        stretchMenu.selectItem(at: choices.firstIndex(of: store.stretch) ?? 1)
        if #available(macOS 13.0, *) {
            loginBox.state = SMAppService.mainApp.status == .enabled ? .on : .off
        } else {
            loginBox.isHidden = true
        }
        let n = store.data.doneToday
        tails.filled = n == 0 ? 0 : (n - 1) % 6 + 1
        count.stringValue = "\(n) done today"
        view.layoutSubtreeIfNeeded()
        onResize(view.fittingSize)
    }

    @objc private func tapTracker() { trackerOn() ? onTracker() : onConnect() }
    @objc private func tapOff() { onTrackerOff() }

    @objc private func startFocus(_ b: NSButton) { onFocus(b.tag); refresh() }
    @objc private func stopFocus() { onFocus(0); refresh() }

    @objc private func flipSound() {
        store.sound = soundBox.state == .on
        if store.sound { onSoundOn() }
    }

    @objc private func pickPhoto() {
        if store.photo != nil {
            try? FileManager.default.removeItem(at: store.photoURL)
            refresh()
            return
        }
        let open = NSOpenPanel()
        open.allowedContentTypes = [.image]
        open.message = "Pick a photo that makes you smile. Kumo shows it when you finish everything for the day."
        open.begin { [weak self] answer in
            guard let self = self, answer == .OK, let from = open.url else { return }
            try? FileManager.default.removeItem(at: self.store.photoURL)
            try? FileManager.default.copyItem(at: from, to: self.store.photoURL)
            self.refresh()
        }
    }

    @objc private func pickStretch() {
        store.stretch = choices[max(0, stretchMenu.indexOfSelectedItem)]
        onStretchChange()
    }

    @objc private func flipLogin() {
        guard #available(macOS 13.0, *) else { return }
        let wanted = loginBox.state == .on
        do {
            if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            hint.stringValue = "Your Mac said no: \(error.localizedDescription)"
        }
        let now = SMAppService.mainApp.status
        if wanted && now == .requiresApproval {
            hint.stringValue = "Allow Kumo in System Settings, General, Login Items"
            SMAppService.openSystemSettingsLoginItems()
        }
        loginBox.state = now == .enabled ? .on : .off
    }

    private func addRow(_ r: Reminder) {
        let title = NSTextField(labelWithString: r.title.components(separatedBy: "\n")[0])
        title.lineBreakMode = .byTruncatingTail
        title.toolTip = words.repeatText(r.repeats).map { "\(r.title)\n\($0)" } ?? r.title
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.init(1), for: .horizontal)
        let when = NSTextField(labelWithString: friendly(r.due) + (r.repeats == nil ? "" : " ↻"))
        when.toolTip = words.repeatText(r.repeats)
        when.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        when.textColor = .secondaryLabelColor
        let ok = RowButton("checkmark", "Mark done") { [weak self] in self?.onFinish(r.id) }
        let no = RowButton("xmark", r.repeats == nil ? "Delete" : "Delete, and stop repeating") { [weak self] in
            guard let self = self, self.busyId() != r.id else { return }
            self.store.drop(r.id)
            self.refresh()
        }
        let go = r.link.map { l in RowButton("arrow.up.right", "Open \(host(l))") { openLink(l) } }
        let row = NSStackView(views: [title, when] + [go, ok, no].compactMap { $0 })
        row.orientation = .horizontal
        row.spacing = 8
        list.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }
}

final class RowButton: NSButton {
    private var run: () -> Void = {}

    init(_ symbol: String, _ label: String, _ run: @escaping () -> Void) {
        super.init(frame: .zero)
        self.run = run
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        imagePosition = .imageOnly
        isBordered = false
        toolTip = label
        target = self
        action = #selector(tapped)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 24).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    required init?(coder: NSCoder) { return nil }
    @objc private func tapped() { run() }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = Store()
    private let words = Words()
    private var pet: Pet!
    private var panel: PanelController!
    private var status: NSStatusItem!
    private let popover = NSPopover()
    private var clock: Timer?
    private var previousApp: NSRunningApplication?
    private var focusEnds: Date?
    private var focusTitle = ""
    private var inbox: Inbox!
    private var quick: QuickAdd!
    private var tracker: Tracker!
    private var connect: ConnectWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        addEditMenu()
        pet = Pet(store: store, words: words)
        store.nextDue = { [words] rep, after in words.nextDue(rep, after: after) }
        store.caughtUp = { [words] rep, due in words.catchUp(rep, due) }
        store.catchUp()
        inbox = Inbox(store: store, words: words)
        panel = PanelController(store: store, words: words, inbox: inbox)
        quick = QuickAdd(inbox: inbox)
        inbox.onAdded = { [weak self] in self?.panel.refresh() }
        inbox.onFocus = { [weak self] m, t in self?.focus(Double(m) * 60, on: t) }
        tracker = Tracker(store: store)
        connect = ConnectWindow(tracker: tracker)
        tracker.onChange = { [weak self] in self?.panel.refresh() }
        tracker.showing = { [weak self] in self?.pet.current?.id }
        inbox.onApplied = { [weak self] r, c, role in self?.tracker.applied(r, c, role) ?? false }
        panel.trackerLine = { [weak self] in self?.tracker.line ?? "" }
        panel.trackerOn = { [weak self] in self?.tracker.on ?? false }
        panel.onTracker = { [weak self] in openLink(self?.tracker.pageLink ?? "https://app.notion.com") }
        panel.onConnect = { [weak self] in self?.connect.show() }
        panel.onTrackerOff = { [weak self] in self?.tracker.disconnect() }
        panel.keysReady = { [weak self] in self?.quick.ready ?? false }
        popover.contentViewController = panel
        popover.behavior = .transient
        popover.delegate = self
        panel.onResize = { [weak self] size in self?.popover.contentSize = size }

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "Kumo")
        status.button?.target = self
        status.button?.action = #selector(toggle)

        pet.onIdleClick = { [weak self] in self?.toggle() }
        pet.onChange = { [weak self] in self?.panel.refresh() }
        panel.onStretchChange = { [weak self] in self?.pet.resetStretch() }
        panel.onSoundOn = { [weak self] in self?.pet.speak() }
        panel.focusUntil = { [weak self] in self?.focusEnds }
        panel.onFocus = { [weak self] m in self?.focus(Double(m) * 60) }
        panel.busyId = { [weak self] in self?.pet.current?.id }
        panel.onFinish = { [weak self] id in
            guard let self = self else { return }
            if self.pet.current?.id == id {
                self.pet.finishCurrent()
            } else {
                self.store.finish(id)
                self.panel.refresh()
                self.pet.cheer()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke),
            name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screens),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        let t = Timer(timeInterval: 1, target: self, selector: #selector(everySecond), userInfo: nil, repeats: true)
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        clock = t

        #if SELFTEST
        runSelfTest()
        #else
        if store.data.reminders.isEmpty && store.data.doneToday == 0 {
            perform(#selector(toggle), with: nil, afterDelay: 0.8)
        }
        #endif
    }

    // Hand the keyboard back to whatever you were using
    func popoverDidClose(_ notification: Notification) {
        if NSApp.isActive, let back = previousApp {
            if #available(macOS 14.0, *) { NSApp.yieldActivation(to: back) }
            back.activate(options: [])
        }
        previousApp = nil
    }

    // Menu bar apps have no Edit menu, and without one Cmd+V does nothing
    private func addEditMenu() {
        let main = NSMenu()
        let item = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    @objc private func everySecond() {
        var finished = false
        if let end = focusEnds, end <= Date() {
            let title = focusTitle
            focus(0)
            finished = title.isEmpty
            if !title.isEmpty {
                // she brings the time's up note herself, so you can finish it or take ten more minutes
                store.add(Reminder(id: UUID(), title: "Time’s up: \(title)", due: Date()))
                panel.refresh()
            }
        }
        let full = fullScreen
        pet.setQuiet(focusEnds != nil || full)
        if finished && !full {
            pet.cheer()
            pet.speak()
        }
        tracker.tick()
        if pet.current == nil { store.catchUp() }
        pet.checkDue()
        pet.checkStretch()
        pet.checkProud()
    }

    // A video, game or slideshow is filling the screen
    private var fullScreen: Bool {
        return !NSApp.currentSystemPresentationOptions.intersection([.fullScreen, .hideMenuBar, .autoHideMenuBar]).isEmpty
    }

    private func focus(_ seconds: Double, on title: String = "") {
        focusTitle = title
        focusEnds = seconds > 0 ? Date().addingTimeInterval(seconds) : nil
        status.button?.image = NSImage(systemSymbolName: focusEnds == nil ? "pawprint.fill" : "moon.fill", accessibilityDescription: "Kumo")
        pet.setQuiet(focusEnds != nil || fullScreen)
        panel.refresh()
    }

    @objc private func woke() {
        pet.resetStretch()
        tracker.soon()
    }

    @objc private func screens() { pet.screenChanged() }

    @objc func toggle() {
        guard let b = status.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
            panel.refresh()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

#if SELFTEST
// Only in the test build: drives the app and saves pictures of its own windows
@MainActor
func say(_ t: String) { print(t); fflush(stdout) }

@MainActor
func snap(_ v: NSView?, _ name: String) {
    guard let v = v, let out = ProcessInfo.processInfo.environment["KUMO_OUT"] else { say("no view for \(name)"); return }
    if v.bounds.width < 1 { v.setFrameSize(v.fittingSize) }
    v.layoutSubtreeIfNeeded()
    let s = 2, w = Int(v.bounds.width) * s, h = Int(v.bounds.height) * s
    guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
    v.cacheDisplay(in: v.bounds, to: rep)
    ctx.scaleBy(x: CGFloat(s), y: CGFloat(s))
    if let bg = v.layer?.backgroundColor { ctx.setFillColor(bg); ctx.fill(v.bounds) }
    if let c = rep.cgImage { ctx.draw(c, in: v.bounds) }
    if let img = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
    }
}

extension Pet {
    var testLine: String {
        return "mood=\(mood) pet=\(window.frame) shown=\(window.isVisible) area=\(area) note=\(note.map { "\($0.frame)" } ?? "none") sled=\(sled.isVisible ? "\(sled.frame)" : "hidden")"
    }
    func testSnap(_ name: String) { snap(view, name + "-pet"); if note != nil { snap(note?.contentView, name + "-note") } }
    func testPress(_ title: String) {
        func find(_ v: NSView) -> NoteButton? {
            if let b = v as? NoteButton, b.attributedTitle.string == title { return b }
            for x in v.subviews { if let b = find(x) { return b } }
            return nil
        }
        if let c = note?.contentView, let b = find(c) { b.performClick(nil) } else { say("FAIL no button \(title)") }
    }
    func testClickPet() { view.onClick() }
    var sledOnScreen: Bool {
        // the sled itself fills columns 21 to 62 of its 80, mirrored when it faces left
        let f = sled.frame, a = (direction > 0 ? 21 : 17) * scale, b = (direction > 0 ? 63 : 59) * scale
        return sled.isVisible && sled.alphaValue == 1 && f.minX + a >= area.minX && f.minX + b <= area.maxX
    }
    var petShown: Bool { return window.isVisible }
    var proudShown: Bool { return proud?.isVisible ?? false }
    var yipLong: Double { return yip?.duration ?? 0 }
    func testRub(_ dx: CGFloat) { view.rub(dx) }
    func testHold(_ d: CGFloat) { view.onPat(d, true) }
    func testLetGo() { view.onPatEnd() }
    func testStretchNow() { nextStretch = Date() }
    var stretchLeft: Double { return nextStretch.timeIntervalSinceNow }
    var signUp: Bool { return sign.isVisible }
    var petX: CGFloat { return window.frame.midX }
    var midScreen: CGFloat { return area.midX }
    var sledGone: Bool { return !sled.isVisible }
    func testHome(_ x: Double) { store.data.homeX = x; place(homeX) }
    func testScene(_ name: String) {
        guard let out = ProcessInfo.processInfo.environment["KUMO_OUT"] else { return }
        var all = window.frame
        if sled.isVisible { all = all.union(sled.frame) }
        if sign.isVisible { all = all.union(sign.frame) }
        if let q = proud { all = all.union(q.frame) }
        if let n = note { all = all.union(n.frame) }
        let img = NSImage(size: all.size)
        img.lockFocus()
        NSColor(srgbRed: 0.47, green: 0.63, blue: 0.75, alpha: 1).setFill()
        NSRect(origin: .zero, size: all.size).fill()
        for p in [sled, sign, window, note, proud].compactMap({ $0 }) where p.isVisible {
            guard let v = p.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            rep.draw(in: p.frame.offsetBy(dx: -all.minX, dy: -all.minY), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        }
        img.unlockFocus()
        if let t = img.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
        }
    }
}

extension PanelController {
    func testPick(_ i: Int) { stretchMenu.selectItem(at: i); pickStretch() }
    func testType(_ t: String) { field.stringValue = t; submit(); say("hint: \(hint.stringValue)") }
}

extension AppDelegate {
    func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    func check(_ ok: Bool, _ what: String) { say((ok ? "PASS " : "FAIL ") + what) }

    func waitUntil(_ limit: Double, _ test: () -> Bool) async -> Bool {
        var left = limit
        while left > 0 { if test() { return true }; try? await Task.sleep(nanoseconds: 50_000_000); left -= 0.05 }
        return test()
    }

    func showPanel(_ name: String) async {
        toggle()
        try? await Task.sleep(nanoseconds: 900_000_000)
        say("panel shown=\(popover.isShown) size=\(panel.view.frame.size)")
        snap(panel.view, name)
        toggle()
        try? await Task.sleep(nanoseconds: 500_000_000)
    }

    // A pretend Notion with three rows
    func testTracker() async {
        store.data.reminders = []
        var db: [String: [String: Any]] = [:]
        var calls: [String] = []
        var offline = false
        let today = Tracker.day(Date()), later = Tracker.day(Date().addingTimeInterval(86400 * 9))
        func t(_ s: String) -> [[String: Any]] { return s.isEmpty ? [] : [["plain_text": s]] }
        func add(_ id: String, _ c: String, _ st: String, _ step: String, _ on: String?, _ rank: String?) {
            db[id] = ["Company": ["title": t(c)], "Role": ["rich_text": t("")], "Status": ["select": ["name": st]], "Next step": ["rich_text": t(step)],
                      "Next step date": ["date": on.map { ["start": $0] as Any } ?? NSNull()], "Follow-ups": ["number": NSNull()],
                      "Today": ["select": rank.map { ["name": $0] as Any } ?? NSNull()], "Today set on": ["date": ["start": today]], "Link": ["url": "https://example.com/" + id]]
        }
        add("a", "Acme", "Applied", "Follow up", today, "1")
        add("b", "Birchwood", "Interview", "Prepare three stories for Birchwood", later, "2")
        add("c", "Harbour", "Saved", "", nil, nil)
        tracker.send = { m, p, b in
            if offline { throw TrackerError(words: "Offline", fatal: false) }
            calls.append("\(m) \(p)")
            if p == "search" { return ["results": [["id": "ds", "title": t("Job Tracker"), "description": t("Page: https://claude.ai/artifact/test end")]]] }
            if p.hasSuffix("/query") { return ["results": db.map { ["id": $0.key, "properties": $0.value] }, "has_more": false] }
            let props = b?["properties"] as? [String: [String: Any]] ?? [:]
            let id = m == "POST" ? "made\(db.count)" : p.replacingOccurrences(of: "pages/", with: "")
            for (k, v) in props {
                var v = v
                for kind in ["rich_text", "title"] {
                    if let list = v[kind] as? [[String: Any]] { v[kind] = list.map { ["plain_text": (($0["text"] as? [String: Any])?["content"] as? String) ?? ""] } }
                }
                db[id, default: [:]][k] = v
            }
            return ["id": id]
        }
        func text(_ id: String, _ k: String) -> String { return Tracker.plain((db[id]?[k] as? [String: Any])?["rich_text"]) }
        func day(_ id: String) -> String { return (((db[id]?["Next step date"] as? [String: Any])?["date"] as? [String: Any])?["start"] as? String) ?? "" }
        connect.show()
        try? await Task.sleep(nanoseconds: 300_000_000)
        connect.testSnap("13-connect")
        connect.testClose()
        NSApp.deactivate()
        check(await tracker.connect("short") != nil, "a wrong key is refused kindly")
        check(await tracker.connect("ntn_pretend_key_for_the_test_only") == nil, "connects")
        check(tracker.pageLink == "https://claude.ai/artifact/test", "finds the tracker page link")
        check(await waitUntil(6) { self.store.data.reminders.contains { $0.page == "a" } }, "reads the rows")
        check(store.data.reminders.contains { $0.title == "Follow up with Acme" } && store.data.reminders.contains { $0.title == "Prepare three stories for Birchwood" } && !store.data.reminders.contains { $0.page == "c" }, "next steps become reminders")
        check(tracker.line == "2 applied, 1 interviewing", "counts: \(tracker.line)")
        check(store.data.reminders.filter { $0.briefing == true }.count == 1, "morning three made once")
        check(await waitUntil(15) { self.pet.testLine.contains("holding") }, "brings something")
        if pet.current?.briefing != true { pet.testPress("10 min"); _ = await waitUntil(20) { self.pet.current?.briefing == true && self.pet.testLine.contains("holding") } }
        check(pet.current?.title.contains("1. Follow up with Acme\n2. Prepare") ?? false, "reads out the three")
        try? await Task.sleep(nanoseconds: 300_000_000)
        pet.testScene("14-three")
        let before = store.data.doneToday
        pet.testPress("Let’s go")
        check(store.data.doneToday == before, "the briefing isn't counted as a task")
        if let n = store.data.reminders.first(where: { $0.page == "a" }) { store.finish(n.id) }
        check(await waitUntil(6) { text("a", "Next step") == "Follow up again" }, "done writes back and plans one more nudge")
        check(day("a") > today, "a week later: \(day("a"))")
        await tracker.sync()
        if let n = store.data.reminders.first(where: { $0.page == "a" }) { store.finish(n.id) }
        check(await waitUntil(6) { text("a", "Next step").isEmpty && day("a").isEmpty }, "then lets it go after two")
        // offline
        offline = true
        panel.testType("applied to Harbour")
        panel.testType("applied to Fernhill for Sales Associate https://fernhill.com/jobs/9")
        check(store.data.reminders.filter { $0.title.hasPrefix("Follow up with") }.count >= 2, "adds offline at once")
        tracker.soon()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        check(store.data.ops?.count == 2, "changes wait while offline")
        offline = false
        tracker.soon()
        check(await waitUntil(8) { (self.store.data.ops ?? []).isEmpty && db.count == 4 }, "written when back online")
        await tracker.sync()
        let made = db.first { $0.key.hasPrefix("made") }?.key ?? ""
        check(((db["c"]?["Status"] as? [String: Any])?["select"] as? [String: Any])?["name"] as? String == "Applied" && text(made, "Role") == "Sales Associate", "saved job moved along, new one created")
        check(store.data.reminders.filter { $0.title.contains("Fernhill") }.count == 1 && store.data.reminders.filter { $0.title.contains("Harbour") }.count == 1, "no doubles")
        if let n = store.data.reminders.first(where: { $0.page == "b" }) { store.drop(n.id) }
        check(await waitUntil(6) { day("b").isEmpty }, "deleting clears the step in Notion")
        db["c"]?["Next step"] = ["rich_text": t("Ask for a call")]
        await tracker.sync()
        check(store.data.reminders.contains { $0.title == "Ask for a call (Harbour)" }, "edits in Notion show up")
        say("calls \(calls.count)")
        _ = await waitUntil(8) { self.pet.testLine.contains("idle") }
    }

    func runSelfTest() {
        Task { @MainActor in
            say("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
            say(pet.testLine)
            pet.testSnap("1-idle")
            let c0 = cpu()
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            say(String(format: "idle cpu %.2f%%", (cpu() - c0) / 5 * 100))
            panel.testType("buy milk")
            check(store.data.reminders.isEmpty, "no time means no reminder")
            panel.testType("call mom tomorrow at 5pm")
            panel.testType("stretch and drink some water in 2 seconds")
            check(store.data.reminders.count == 2, "two reminders saved")
            await showPanel("2-panel")
            check(await waitUntil(8) { self.pet.testLine.contains("bringing") }, "goes to fetch the note")
            try? await Task.sleep(nanoseconds: 400_000_000)
            pet.testScene("3-bringing")
            check(await waitUntil(12) { self.pet.testLine.contains("holding") }, "arrives with the note")
            say(pet.testLine)
            check(pet.sledOnScreen, "whole sled is on screen, right side")
            pet.testScene("4-holding-right")
            let me = ProcessInfo.processInfo.processIdentifier
            check(!NSApp.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier != me, "keyboard is back with the app you were using")
            pet.testPress("10 min")
            check(!pet.testLine.contains("holding") && pet.testLine.contains("note=none"), "snooze closes the note")
            check(await waitUntil(5) { self.pet.testLine.contains("idle") && self.pet.sledGone }, "sled goes away and she walks home")
            let wait = store.data.reminders.first.map { $0.due.timeIntervalSinceNow } ?? 0
            check(wait > 590 && wait < 601, "snoozed for 10 min")
            pet.testHome(0)
            for i in 1...6 {
                panel.testType("task \(i) in 1 second")
                if i > 1 { if let r = store.data.reminders.first(where: { $0.title == "Task \(i)" }) { panel.onFinish(r.id) }; continue }
                check(await waitUntil(15) { self.pet.testLine.contains("holding") }, "second delivery")
                check(pet.sledOnScreen, "whole sled is on screen, left side")
                pet.testScene("4-holding-left")
                say(pet.testLine)
                pet.testClickPet()
                check(pet.testLine.contains("cheering"), "clicking her marks it done")
                pet.testSnap("5-cheer")
                check(await waitUntil(8) { self.pet.testLine.contains("idle") && self.pet.sledGone }, "settles down again")
            }
            check(store.data.doneToday == 6, "six done, got \(store.data.doneToday)")
            check(Store.self == type(of: store) && store.data.reminders.count == 2, "two reminders left")
            let old = Data("{\"reminders\":[],\"doneDay\":\"x\",\"doneToday\":3}".utf8)
            check((try? JSONDecoder().decode(SaveFile.self, from: old))?.doneToday == 3, "older saved data still opens")
            check(await waitUntil(8) { self.pet.testLine.contains("idle") }, "idle before the stretch")
            check(store.stretch == 45, "45 minutes by default")
            panel.testPick(3)
            check(store.stretch == 90 && abs(pet.stretchLeft - 5400) < 3, "90 minutes picked")
            panel.testPick(4)
            pet.testStretchNow()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            check(pet.testLine.contains("idle"), "never means never")
            panel.testPick(0)
            pet.testStretchNow()
            check(await waitUntil(6) { self.pet.signUp }, "sign comes out")
            check(await waitUntil(12) { self.pet.petX > self.pet.midScreen }, "walks past the middle")
            pet.testScene("7-stretch")
            check(await waitUntil(20) { self.pet.testLine.contains("idle") }, "crosses and comes home")
            check(!pet.signUp && pet.stretchLeft > 1700, "sign away, next one in 30 min")
            pet.testStretchNow()
            _ = await waitUntil(6) { self.pet.signUp }
            pet.testClickPet()
            check(!pet.signUp && pet.testLine.contains("returning"), "clicking her ends it early")
            check(await waitUntil(12) { self.pet.testLine.contains("idle") }, "home again")
            panel.testPick(4)
            // quiet mode
            focus(600)
            check(!pet.petShown && pet.testLine.contains("hidden"), "hides during focus")
            panel.testType("quiet task in 1 second")
            await showPanel("8-panel-focus")
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            check(!pet.petShown && store.data.reminders.contains { $0.title == "Quiet task" }, "reminder waits during focus")
            focusEnds = Date()
            check(await waitUntil(3) { self.pet.petShown && self.focusEnds == nil }, "comes back when focus ends")
            check(await waitUntil(15) { self.pet.testLine.contains("holding") }, "then brings the waiting reminder")
            focus(600)
            check(!pet.petShown && pet.testLine.contains("note=none"), "hides mid delivery too")
            focus(0)
            check(await waitUntil(15) { self.pet.testLine.contains("holding") }, "and brings it again")
            pet.testClickPet()
            check(await waitUntil(8) { self.pet.testLine.contains("idle") }, "idle again")
            NSApp.activate(ignoringOtherApps: true)
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !(await waitUntil(1) { NSApp.isActive }) { NSApp.activate(ignoringOtherApps: true); _ = await waitUntil(1) { NSApp.isActive } }
            NSApp.presentationOptions = [.hideDock, .hideMenuBar]
            check(await waitUntil(4) { !self.pet.petShown }, "hides for full screen")
            NSApp.presentationOptions = []
            NSApp.deactivate()
            check(await waitUntil(4) { self.pet.petShown }, "back after full screen")
            // patting
            for i in 0..<40 { pet.testRub(i % 2 == 0 ? 3 : -3) }
            check(pet.testLine.contains("idle"), "small wobbles are ignored")
            for i in 0..<12 { pet.testRub(i % 2 == 0 ? 20 : -20) }
            check(pet.testLine.contains("patting"), "rubbing starts patting")
            for (n, d) in [60.0, 300, 500, 900].enumerated() {
                pet.testHold(CGFloat(d))
                try? await Task.sleep(nanoseconds: 700_000_000)
                pet.testScene("9-pat-\(n + 1)")
            }
            pet.testLetGo()
            check(await waitUntil(4) { self.pet.testLine.contains("idle") }, "patting ends")
            check(pet.yipLong > 0.3, String(format: "yip is ready, %.2f s", pet.yipLong))
            // proud moment
            check(!pet.proudShown, "not proud while something is left today")
            for r in store.data.reminders where r.title.hasPrefix("Stretch") || r.title.hasPrefix("Yes") { store.remove(r.id) }
            check(await waitUntil(4) { self.pet.proudShown }, "proud when today is clear")
            try? await Task.sleep(nanoseconds: 300_000_000)
            pet.testScene("10-proud")
            check(await waitUntil(18) { !self.pet.proudShown }, "card closes by itself")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            check(!pet.proudShown, "only once a day")
            // repeats, links, follow-ups, focus blocks, quick box
            store.data.reminders = []
            store.data.doneToday = 0
            check(quick.ready, "shortcut accepted by macOS")
            // put Finder in front first, as if you were working there
            if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
                if #available(macOS 14.0, *) { NSApp.yieldActivation(to: finder) }
                finder.activate(options: [])
            }
            check(await waitUntil(3) { !NSApp.isActive }, "another app is in front")
            let owner = NSWorkspace.shared.frontmostApplication?.processIdentifier
            NotificationCenter.default.post(name: .kumoQuickAdd, object: nil)
            try? await Task.sleep(nanoseconds: 400_000_000)
            check(quick.up && quick.typing, "quick box opens ready to type")
            check(NSWorkspace.shared.frontmostApplication?.processIdentifier == owner, "your app stays in front (active \(NSApp.isActive), front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"))")
            quick.testType("send 3 applications every weekday at 10am")
            quick.testSnap("11-quick")
            say(quick.testReturn())
            check(store.data.reminders.first?.repeats == "days:1,2,3,4,5@10:00", "repeat saved")
            check(await waitUntil(3) { !self.quick.up }, "quick box closes itself")
            NotificationCenter.default.post(name: .kumoQuickAdd, object: nil)
            try? await Task.sleep(nanoseconds: 200_000_000)
            quick.testEscape()
            check(!quick.up, "Esc closes it")
            panel.testType("applied to Acme for Consultant https://www.linkedin.com/jobs/view/4123456789/?x=1")
            let f = store.data.reminders.first { $0.title == "Follow up with Acme (Consultant)" }
            check(f != nil && f?.link != nil && Calendar.current.component(.hour, from: f!.due) == 10 && !Calendar.current.isDateInWeekend(f!.due), "follow-up made, weekday at 10")
            panel.testType("pay rent every month")
            panel.testType("networking tomorrow at 4pm")
            check(inbox.preview("networking at 4pm").contains("verb"), "vague ones get a nudge")
            check(!inbox.preview("message two contacts at 4pm").contains("verb"), "clear ones don't")
            check(store.data.reminders.count == 3, "three saved, not four")
            // a repeat that is due now, with a link
            store.add(Reminder(id: UUID(), title: "Check LinkedIn messages", due: Date(), link: "https://www.linkedin.com/messaging/", repeats: "days:0,1,2,3,4,5,6@18:00"))
            check(await waitUntil(15) { self.pet.testLine.contains("holding") }, "brings the repeating one")
            try? await Task.sleep(nanoseconds: 300_000_000)
            pet.testScene("12-link-note")
            pet.testPress("Open linkedin.com")
            check(openedInTest == ["https://www.linkedin.com/messaging/"] && pet.testLine.contains("holding"), "Open goes to the link and the note stays")
            pet.testPress("Done")
            let again = store.data.reminders.first { $0.title.hasPrefix("Check") }
            check(again != nil && again!.due > Date() && Calendar.current.component(.hour, from: again!.due) == 18 && store.data.doneToday == 1, "done today, back at the next 18:00")
            let copy = try? JSONDecoder().decode(SaveFile.self, from: JSONEncoder().encode(store.data))
            check(copy?.reminders.first { $0.title.hasPrefix("Check") }?.repeats == "days:0,1,2,3,4,5,6@18:00", "repeats and links survive a restart")
            store.move(again!.id, to: Date().addingTimeInterval(-86400 * 3))
            store.catchUp()
            let caught = store.data.reminders.filter { $0.title.hasPrefix("Check") }
            check(caught.count == 1 && caught[0].due > Date().addingTimeInterval(-86400), "three missed days become one")
            store.remove(again!.id)
            // focus block with a name
            check(await waitUntil(10) { self.pet.testLine.contains("idle") }, "idle before focus")
            panel.testType("focus 45 min on Acme application")
            check(abs((focusEnds?.timeIntervalSinceNow ?? 0) - 2700) < 3 && !pet.petShown, "45 minute block, Kumo hidden")
            focusEnds = Date()
            check(await waitUntil(18) { self.pet.testLine.contains("holding") }, "comes back with a note")
            check(pet.current?.title == "Time’s up: Acme application", "time's up note")
            pet.testPress("10 min")
            check(await waitUntil(8) { self.pet.testLine.contains("idle") }, "ten more minutes")
            await testTracker()
            await showPanel("6-panel-full")
            try? await Task.sleep(nanoseconds: 300_000_000)
            say("FINISHED")
            NSApp.terminate(nil)
        }
    }
}
#endif

@main
@MainActor
enum KumoApp {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
