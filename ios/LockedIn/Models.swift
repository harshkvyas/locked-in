import Foundation

enum WorkSize: String, Codable, CaseIterable { case small, medium, large }
enum Energy: String, Codable, CaseIterable { case low, steady, high }
enum Feedback: String, Codable, CaseIterable { case tooShort, good, tooLong
    var label: String { switch self { case .tooShort: "Too short"; case .good: "About right"; case .tooLong: "Too long" } }
}
struct Step: Codable, Identifiable { var id = UUID(); var text: String; var done = false }
struct CompletionReceipt: Codable, Identifiable {
    enum Verification: String, Codable { case selfReported = "self_reported" }
    var id = UUID(); var completedAt = Date(); var note = ""; var evidenceURL: String?
    var verification: Verification = .selfReported; var reopenedAt: Date?
    var screenshotJPEG: Data?
    static let maxImageBytes = 750_000
    static let maxTotalImageBytes = 8_000_000
    var hasEvidence: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || evidenceURL != nil || screenshotJPEG != nil }
    static func safeURL(_ text: String) -> URL? {
        guard text.count <= 2048, !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }
}
enum TaskCategory: String, Codable, CaseIterable {
    case assignment, exam, gym, life
    var label: String { switch self { case .assignment: "Assignment"; case .exam: "Exam prep"; case .gym: "Movement / gym"; case .life: "Life" } }
}
struct StudyDay: Codable {
    var year: Int; var month: Int; var day: Int
    init(_ date: Date) {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        year = parts.year ?? 2000; month = parts.month ?? 1; day = parts.day ?? 1
    }
    // A study day is a local civil date, not an instant that changes day after travel.
    var date: Date? {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        guard let result = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day], from: result)
        return parts.year == year && parts.month == month && parts.day == day ? result : nil
    }
}
struct PlanTask: Codable, Identifiable {
    var id = UUID(); var title: String; var steps: [Step] = []; var minutes = 10
    var reminder: Date?; var done = false; var created = Date()
    // Optional fields preserve tasks in older backups without inventing deadlines.
    var course: String?; var category: TaskCategory?; var due: Date?; var plannedFor: StudyDay?
    // Missing on older native backups; evidence is supplied by the user, never verified by a timer.
    var completionReceipts: [CompletionReceipt]?
    var receipts: [CompletionReceipt] { completionReceipts ?? [] }
    var nextAction: String { steps.first(where: { !$0.done })?.text ?? "Choose one small action you can do now." }
    func belongsInToday(at date: Date, calendar: Calendar = .current) -> Bool {
        guard !done, let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) else { return false }
        return plannedFor?.date.map { $0 < tomorrow } == true || due.map { $0 < tomorrow } == true
    }
}
struct Profile: Codable {
    var answers: [String: [String]] = [:]
    func has(_ value: String) -> Bool { answers.values.contains { $0.contains(value) } }
}
struct Rating: Codable { var context: String; var minutes: Int; var feedback: Feedback }
struct Session: Codable, Identifiable {
    var id = UUID(); var task: String; var minutes: Int; var outcome: String; var ended = Date(); var restarts: Int
}
struct FocusRun: Codable {
    static let quickStartMinutes = 1
    var id = UUID()
    var taskID: UUID?; var title: String; var nextAction: String; var minutes: Int; var context: String
    var deadline: Date?; var pausedSeconds: Double; var restarts = 0; var endedAt: Date?
    var isQuickStart = false
    var remaining: Double { remaining(at: Date()) }
    func remaining(at date: Date) -> Double { endedAt != nil ? 0 : min(Double(minutes * 60), max(0, deadline?.timeIntervalSince(date) ?? pausedSeconds)) }
    func hasEnded(at date: Date) -> Bool { endedAt != nil || (deadline.map { $0 <= date } ?? false) }
    @discardableResult mutating func expire(at date: Date) -> Bool {
        guard endedAt == nil, let end = deadline, end <= date else { return false }
        endedAt = end; deadline = nil; pausedSeconds = 0; return true
    }
    mutating func pause(at date: Date) { guard !expire(at: date), endedAt == nil else { return }; pausedSeconds = remaining(at: date); deadline = nil }
    mutating func resume(at date: Date) { guard isPaused, pausedSeconds > 0 else { return }; deadline = date.addingTimeInterval(pausedSeconds) }
    var isPaused: Bool { deadline == nil && endedAt == nil }
    enum CodingKeys: String, CodingKey { case id, taskID, title, nextAction, minutes, context, deadline, pausedSeconds, restarts, endedAt, isQuickStart }
}
extension FocusRun {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        taskID = try values.decodeIfPresent(UUID.self, forKey: .taskID)
        title = try values.decode(String.self, forKey: .title); nextAction = try values.decode(String.self, forKey: .nextAction)
        minutes = try values.decode(Int.self, forKey: .minutes); context = try values.decode(String.self, forKey: .context)
        deadline = try values.decodeIfPresent(Date.self, forKey: .deadline)
        pausedSeconds = try values.decode(Double.self, forKey: .pausedSeconds); restarts = try values.decode(Int.self, forKey: .restarts)
        endedAt = try values.decodeIfPresent(Date.self, forKey: .endedAt)
        isQuickStart = try values.decodeIfPresent(Bool.self, forKey: .isQuickStart) ?? false
    }
}
// While the process lives, clock edits cannot extend a running countdown.
// A restored process uses its saved wall deadline to establish a fresh reference.
struct FocusDeadlineClock {
    let runID: UUID; let wallDeadline: Date; let continuousDeadline: ContinuousClock.Instant
    init?(run: FocusRun, wallNow: Date = Date(), continuousNow: ContinuousClock.Instant = .now) {
        guard let deadline = run.deadline, run.endedAt == nil else { return nil }
        runID = run.id; wallDeadline = deadline
        continuousDeadline = continuousNow.advanced(by: .seconds(run.remaining(at: wallNow)))
    }
    func matches(_ run: FocusRun) -> Bool { run.id == runID && run.deadline == wallDeadline && run.endedAt == nil }
    func remaining(for run: FocusRun, wallNow: Date = Date(), continuousNow: ContinuousClock.Instant = .now) -> Double {
        guard matches(run) else { return run.remaining(at: wallNow) }
        let parts = continuousNow.duration(to: continuousDeadline).components
        let monotonic = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        return max(0, min(run.remaining(at: wallNow), monotonic))
    }
}
struct AppState: Codable {
    var version = 6; var profile: Profile?; var setupDismissed = false
    var tasks: [PlanTask] = []; var sessions: [Session] = []; var ratings: [Rating] = []
    var active: FocusRun?; var selectedTask: UUID?; var defaultMinutes = 10
    var journal: [JournalEntry] = []; var wellbeing = WellbeingPreferences()
    var favoriteSongs: [FavoriteSong] = []
    init() {}
    enum CodingKeys: String, CodingKey { case version, profile, setupDismissed, tasks, sessions, ratings, active, selectedTask, defaultMinutes, journal, wellbeing, favoriteSongs }
    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        let storedVersion = try data.decode(Int.self, forKey: .version)
        guard (1...6).contains(storedVersion) else { throw CocoaError(.coderInvalidValue) }
        profile = try data.decodeIfPresent(Profile.self, forKey: .profile)
        setupDismissed = try data.decode(Bool.self, forKey: .setupDismissed)
        tasks = try data.decode([PlanTask].self, forKey: .tasks)
        sessions = try data.decode([Session].self, forKey: .sessions)
        ratings = try data.decode([Rating].self, forKey: .ratings)
        active = try data.decodeIfPresent(FocusRun.self, forKey: .active)
        selectedTask = try data.decodeIfPresent(UUID.self, forKey: .selectedTask)
        defaultMinutes = try data.decode(Int.self, forKey: .defaultMinutes)
        if storedVersion == 1 {
            journal = []; wellbeing = WellbeingPreferences()
        } else {
            journal = try data.decode([JournalEntry].self, forKey: .journal)
            wellbeing = try data.decode(WellbeingPreferences.self, forKey: .wellbeing)
        }
        favoriteSongs = storedVersion < 4 ? [] : try data.decode([FavoriteSong].self, forKey: .favoriteSongs)
    }
    func exportable(includeProfile: Bool, includeJournal: Bool, includeReceipts: Bool = false) -> AppState {
        var copy = self
        if !includeProfile { copy.profile = nil }
        if !includeJournal { copy.journal = []; copy.favoriteSongs = [] }
        if !includeReceipts { for index in copy.tasks.indices { copy.tasks[index].completionReceipts = nil } }
        copy.active = nil
        return copy
    }
}
enum FeelingTag: String, Codable, CaseIterable { case calm, restless, drained, overwhelmed, hopeful, content
    var label: String { rawValue.capitalized }
}
enum FeelingScale {
    static let labels = ["Struggling", "Low", "Mixed", "Okay", "Good"]
    static func label(_ value: Int) -> String { labels[min(4, max(0, value - 1))] }
}
struct JournalEntry: Codable, Identifiable {
    var id = UUID(); var text: String; var feeling: Int?; var tags: [FeelingTag] = []
    var created = Date(); var updated = Date()
    var music: MusicReflection?
}
struct MusicReflection: Codable {
    var before: Int; var after: Int?
}
struct FavoriteSong: Codable, Identifiable {
    var id = UUID(); var title: String; var artist = ""; var note = ""
    var spotifyLink = ""; var appleMusicLink = ""; var created = Date()
    static func spotifyURL(_ text: String) -> URL? {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), parts.scheme == "https", parts.host == "open.spotify.com", parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        let path = parts.path.split(separator: "/")
        guard path.count == 2, path[0] == "track", path[1].count == 22, path[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        parts.query = nil; parts.fragment = nil
        return parts.url
    }
    static func appleMusicURL(_ text: String) -> URL? {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), parts.scheme == "https", parts.host == "music.apple.com", parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        let path = parts.path.split(separator: "/")
        guard path.count >= 3, path.contains("song") || path.contains("album"), let id = path.last, !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        parts.queryItems = parts.queryItems?.filter { $0.name == "i" && !($0.value ?? "").isEmpty && ($0.value ?? "").allSatisfy { $0.isASCII && $0.isNumber } }
        if parts.queryItems?.isEmpty == true { parts.query = nil }
        parts.fragment = nil
        return parts.url
    }
}
enum EncouragementTone: String, Codable, CaseIterable {
    case gentle, direct, grounded
    var label: String { rawValue.capitalized }
    var quotes: [String] {
        switch self {
        case .gentle: ["A small start is enough for this moment.", "You can begin again without judging the pause.", "You do not have to earn a moment of rest.", "A rough first step still counts as a step.", "Make room for the pace you have today.", "You can leave some things for another day.", "Your worth is bigger than today's checklist."]
        case .direct: ["Pick one thing. Make the next action clear.", "Open what you need. Start with five minutes.", "Write the rough version. Edit it later.", "Choose a finish line you can actually reach.", "Put one distraction aside. Begin when ready.", "If the plan is too big, shrink the next step.", "A pause is allowed. Choose when to return."]
        case .grounded: ["Notice where you are. Choose one useful next step.", "You can acknowledge a hard day without solving it all.", "Let the next action fit the energy you have.", "You can try a different approach when one feels stuck.", "What matters now can be smaller than the whole plan.", "Progress can be quiet and still be real.", "You have permission to change today's plan."]
        }
    }
}
enum ReadingStyle: String, Codable, CaseIterable {
    case system, serif
    var label: String { self == .system ? "System" : "Serif" }
}
struct WellbeingPreferences: Codable {
    var gentleMotion = false; var dailyEncouragement = false
    var readingStyle: ReadingStyle = .system
    var reminderHour = 9; var reminderMinute = 0; var tone: EncouragementTone = .gentle
    var focusNotifications = true; var taskNotifications = true; var notificationSounds = false
    init() {}
    enum CodingKeys: String, CodingKey { case gentleMotion, dailyEncouragement, reminderHour, reminderMinute, tone, focusNotifications, taskNotifications, notificationSounds, readingStyle }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        gentleMotion = try values.decodeIfPresent(Bool.self, forKey: .gentleMotion) ?? false
        readingStyle = try values.decodeIfPresent(ReadingStyle.self, forKey: .readingStyle) ?? .system
        dailyEncouragement = try values.decodeIfPresent(Bool.self, forKey: .dailyEncouragement) ?? false
        reminderHour = try values.decodeIfPresent(Int.self, forKey: .reminderHour) ?? 9
        reminderMinute = try values.decodeIfPresent(Int.self, forKey: .reminderMinute) ?? 0
        tone = try values.decodeIfPresent(EncouragementTone.self, forKey: .tone) ?? .gentle
        focusNotifications = try values.decodeIfPresent(Bool.self, forKey: .focusNotifications) ?? true
        taskNotifications = try values.decodeIfPresent(Bool.self, forKey: .taskNotifications) ?? true
        notificationSounds = try values.decodeIfPresent(Bool.self, forKey: .notificationSounds) ?? false
    }
    static func shouldAnimate(enabled: Bool, reduceMotion: Bool, active: Bool) -> Bool { enabled && !reduceMotion && active }
}
enum DurationLearner {
    static let choices = [5, 10, 15, 25, 45, 60]
    static func suggestion(context: String, ratings: [Rating], fallback: Int) -> Int {
        let samples = Array(ratings.filter { $0.context == context }.suffix(12))
        guard !samples.isEmpty else { return fallback }
        var total = 0.0, weight = 0.0
        for (index, sample) in samples.enumerated() {
            let nearest = choices.indices.min(by: { abs(choices[$0] - sample.minutes) < abs(choices[$1] - sample.minutes) }) ?? 1
            let shift = sample.feedback == .tooLong ? -1 : sample.feedback == .tooShort ? 1 : 0
            let target = choices[min(choices.count - 1, max(0, nearest + shift))]
            let w = pow(0.82, Double(samples.count - index - 1))
            total += Double(target) * w; weight += w
        }
        return choices.min(by: { abs(Double($0) - total / weight) < abs(Double($1) - total / weight) }) ?? fallback
    }
}
struct Choice: Identifiable { var id: String; var title: String }
struct Question: Identifiable {
    var id: String; var title: String; var detail: String; var multiple = true; var choices: [Choice]
    init(_ id: String, _ title: String, _ detail: String, multiple: Bool = true, _ choices: [(String, String)]) {
        self.id = id; self.title = title; self.detail = detail; self.multiple = multiple
        self.choices = choices.map { Choice(id: $0.0, title: $0.1) }
    }
    static let all: [Question] = [
        .init("goals", "What matters to you?", "Pick a few areas. You can change everything later.", [("school", "School & learning"), ("work", "Work & career"), ("health", "Health & routines"), ("home", "Home & everyday life"), ("people", "Relationships"), ("creative", "Creative projects"), ("independence", "More independence")]),
        .init("friction", "Where does it get hard?", "Your experience, in your own terms.", [("starting", "Getting started"), ("priorities", "Choosing what matters"), ("time", "Keeping track of time"), ("switching", "Switching tasks"), ("overwhelm", "Feeling overwhelmed"), ("perfectionism", "Getting stuck making it perfect"), ("sensory", "Noise or sensory overload"), ("energy", "Unpredictable energy")]),
        .init("identity", "How do you describe yourself?", "Optional self-description. This is not a screening or diagnosis.", [("adhd", "ADHD"), ("autistic", "Autistic"), ("gifted_2e", "Gifted / twice-exceptional (2e)"), ("dyslexic", "Dyslexic"), ("other", "Another neurotype"), ("neurotypical", "Neurotypical"), ("exploring", "Still exploring"), ("no_label", "Prefer no label")]),
        .init("diagnosis", "Diagnosed or exploring?", "For the condition(s) you selected. We record your choice without verifying or assessing it.", multiple: false, [("diagnosed", "Diagnosed"), ("undiagnosed", "Undiagnosed / exploring"), ("private", "Prefer not to say")]),
        .init("medication", "Medication & your day", "Optional. No names or doses. We do not recommend medication, infer its effects, or use this answer to set timers.", multiple: false, [("none", "I do not currently use medication"), ("helps", "It usually helps my focus"), ("side_effects", "It can affect how I feel"), ("changes", "The effect varies"), ("unsure", "I am not sure")]),
        .init("caffeine", "How does caffeine feel?", "A personal observation, not a test. Caffeine is not a recommended ADHD treatment.", multiple: false, [("clearer", "Usually clearer or more alert"), ("unsteady", "Restless, anxious, or unsteady"), ("same", "No noticeable difference"), ("unsure", "I do not use it / not sure")]),
        .init("meals", "Meals & your energy", "Which sounds familiar? We do not infer a cause or suggest changing your diet.", multiple: false, [("light", "Lighter meals feel easier to work after"), ("heavy_sleepy", "Heavier meals can leave me sleepy"), ("heavy_steady", "Heavier meals feel steady"), ("same", "No noticeable pattern"), ("unsure", "Not sure")]),
        .init("movement", "After moving your body…", "Think about your own experience, without forcing a pattern.", multiple: false, [("clearer", "I often feel clearer"), ("tired", "I often feel tired"), ("restless", "I sometimes feel more restless"), ("same", "No noticeable difference"), ("unsure", "It depends / not sure")]),
        .init("support", "What support feels useful?", "Pick what you want to try. These are planning preferences, not clinical recommendations.", [("tiny", "A very small first step"), ("direct", "Simple, direct instructions"), ("choices", "A few options to choose from"), ("sprints", "Short focus sessions"), ("challenge", "A clear challenge"), ("encouragement", "Gentle encouragement"), ("body_double", "Working beside someone")])
    ]
}
struct Strategy: Identifiable {
    var id: String; var title: String; var reason: String; var step: String
    static func options(profile: Profile?) -> [Strategy] {
        let p = profile ?? Profile()
        return [
            Strategy(id: "tiny", title: "Make the start smaller", reason: p.has("starting") ? "You selected getting started as a friction point." : "A concrete first action makes a task easier to begin.", step: "Open the thing I need and do one small action."),
            Strategy(id: "draft", title: p.has("perfectionism") ? "Make a rough first pass" : "Pick one finish line", reason: p.has("perfectionism") ? "You selected getting stuck making it perfect." : "A small finish line can keep the session clear.", step: p.has("perfectionism") ? "Write three rough bullets. They can be imperfect." : "Write down one thing I can finish in this session."),
            Strategy(id: "support", title: p.has("body_double") ? "Work beside someone" : "Clear a little space", reason: p.has("body_double") ? "You selected working beside someone." : "Try one small setup change and decide if it helps.", step: p.has("body_double") ? "Ask someone if we can quietly work alongside each other." : "Put one distraction aside and keep only what I need open.")
        ]
    }
}

extension AppState {
    @discardableResult mutating func completeTask(_ id: UUID, receipt: CompletionReceipt) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }), !tasks[index].done, receipt.reopenedAt == nil else { return false }
        tasks[index].done = true; tasks[index].completionReceipts = tasks[index].receipts + [receipt]
        if selectedTask == id { selectedTask = nil }
        return true
    }
    @discardableResult mutating func reopenTask(_ id: UUID, at date: Date = Date()) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }), tasks[index].done else { return false }
        var receipts = tasks[index].receipts
        if let latest = receipts.indices.last, receipts[latest].reopenedAt == nil { receipts[latest].reopenedAt = date }
        tasks[index].completionReceipts = receipts.isEmpty ? nil : receipts; tasks[index].done = false
        return true
    }
    func validate() throws {
        let value = self
        func invalid(_ condition: Bool) throws { if condition { throw CocoaError(.coderInvalidValue) } }
        try invalid(value.version != 6 || value.tasks.count > 2000 || value.sessions.count > 5000 || value.ratings.count > 300 || value.journal.count > 1000 || value.favoriteSongs.count > 500)
        try invalid(Set(value.favoriteSongs.map(\.id)).count != value.favoriteSongs.count)
        for song in value.favoriteSongs {
            try invalid(song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || song.title.count > 200 || song.artist.count > 200 || song.note.count > 1000 || song.spotifyLink.count > 2000 || song.appleMusicLink.count > 2000 || !song.created.timeIntervalSince1970.isFinite)
            try invalid(!song.spotifyLink.isEmpty && FavoriteSong.spotifyURL(song.spotifyLink) == nil)
            try invalid(!song.appleMusicLink.isEmpty && FavoriteSong.appleMusicURL(song.appleMusicLink) == nil)
        }
        try invalid(!(0...23).contains(value.wellbeing.reminderHour) || !(0...59).contains(value.wellbeing.reminderMinute))
        try invalid(Set(value.journal.map(\.id)).count != value.journal.count)
        for entry in value.journal {
            try invalid(entry.text.count > 10000 || (entry.feeling != nil && !(1...5).contains(entry.feeling!)) || Set(entry.tags).count != entry.tags.count || entry.tags.count > FeelingTag.allCases.count)
            try invalid(entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && entry.feeling == nil)
            try invalid(!entry.created.timeIntervalSince1970.isFinite || !entry.updated.timeIntervalSince1970.isFinite)
            if let music = entry.music {
                try invalid(!(1...5).contains(music.before) || (music.after != nil && !(1...5).contains(music.after!)))
                try invalid(entry.feeling != (music.after ?? music.before))
            }
        }
        try invalid(!DurationLearner.choices.contains(value.defaultMinutes))
        try invalid(Set(value.tasks.map(\.id)).count != value.tasks.count)
        var receiptIDs = Set<UUID>(); var totalImageBytes = 0
        for task in value.tasks {
            try invalid(task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || task.title.count > 200 || task.steps.count > 50 || !(1...120).contains(task.minutes))
            try invalid(Set(task.steps.map(\.id)).count != task.steps.count || task.steps.contains { $0.text.count > 500 })
            try invalid((task.course?.count ?? 0) > 80)
            try invalid(task.plannedFor != nil && task.plannedFor?.date == nil)
            for date in [task.due, task.reminder, task.created] { if let date { try invalid(!date.timeIntervalSince1970.isFinite) } }
            try invalid(task.receipts.count > 500)
            for receipt in task.receipts {
                try invalid(!receiptIDs.insert(receipt.id).inserted || receipt.note.count > 1000 || !receipt.completedAt.timeIntervalSince1970.isFinite)
                if let reopened = receipt.reopenedAt { try invalid(!reopened.timeIntervalSince1970.isFinite) }
                if let link = receipt.evidenceURL { try invalid(CompletionReceipt.safeURL(link) == nil) }
                if let image = receipt.screenshotJPEG {
                    try invalid(image.count > CompletionReceipt.maxImageBytes || image.count < 4 || !image.starts(with: [0xff, 0xd8, 0xff]) || image.suffix(2) != Data([0xff, 0xd9]))
                    totalImageBytes += image.count
                }
            }
        }
        try invalid(totalImageBytes > CompletionReceipt.maxTotalImageBytes)
        for rating in value.ratings { try invalid(!(1...120).contains(rating.minutes) || rating.context.count > 100) }
        for session in value.sessions { try invalid(session.task.count > 200 || !(1...120).contains(session.minutes) || session.outcome.count > 100 || session.restarts < 0) }
        if let active = value.active {
            try invalid(!(1...120).contains(active.minutes) || active.title.isEmpty || active.title.count > 200 || active.nextAction.count > 500 || active.context.count > 100 || !active.pausedSeconds.isFinite || active.pausedSeconds < 0 || active.pausedSeconds > 7200 || active.restarts < 0)
            try invalid(active.isQuickStart && active.minutes != FocusRun.quickStartMinutes)
            if let date = active.deadline { try invalid(!date.timeIntervalSince1970.isFinite) }
            if let ended = active.endedAt { try invalid(!ended.timeIntervalSince1970.isFinite || active.deadline != nil || active.pausedSeconds != 0) }
        }
        if let profile = value.profile {
            for (key, selected) in profile.answers {
                guard let question = Question.all.first(where: { $0.id == key }) else { throw CocoaError(.coderInvalidValue) }
                try invalid(!question.multiple && selected.count > 1)
                try invalid(Set(selected).count != selected.count || selected.contains { choice in !question.choices.contains { $0.id == choice } })
            }
        }
    }
}
