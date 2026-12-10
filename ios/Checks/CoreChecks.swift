import Foundation

// Run with: swiftc ios/LockedIn/Models.swift ios/Checks/CoreChecks.swift -o /tmp/locked-in-checks && /tmp/locked-in-checks
@main struct CoreChecks {
    static func main() throws {
        var count = 0
        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            precondition(condition(), name); count += 1
        }
        let context = "medium:steady"
        check(DurationLearner.suggestion(context: context, ratings: [], fallback: 10) == 10, "default duration")
        check(DurationLearner.suggestion(context: context, ratings: [.init(context: context, minutes: 10, feedback: .tooLong)], fallback: 10) == 5, "too long shortens suggestion")
        check(DurationLearner.suggestion(context: context, ratings: [.init(context: context, minutes: 10, feedback: .tooShort)], fallback: 10) == 15, "too short lengthens suggestion")
        check(DurationLearner.suggestion(context: context, ratings: [.init(context: context, minutes: 10, feedback: .good)], fallback: 10) == 10, "good preserves duration")
        check(DurationLearner.suggestion(context: context, ratings: [.init(context: "small:low", minutes: 60, feedback: .good)], fallback: 5) == 5, "other context is ignored")
        check(DurationLearner.suggestion(context: context, ratings: [.init(context: context, minutes: 5, feedback: .tooLong)], fallback: 10) == 5, "lower bound")
        check(DurationLearner.suggestion(context: context, ratings: [.init(context: context, minutes: 60, feedback: .tooShort)], fallback: 10) == 60, "upper bound")
        let old = Array(repeating: Rating(context: context, minutes: 60, feedback: .good), count: 20)
        let recent = Array(repeating: Rating(context: context, minutes: 5, feedback: .good), count: 12)
        check(DurationLearner.suggestion(context: context, ratings: old + recent, fallback: 10) == 5, "only recent context history is used")
        let now = Date(timeIntervalSince1970: 1_000)
        var run = FocusRun(title: "Fictional task", nextAction: "Open a draft", minutes: 10, context: context, deadline: now.addingTimeInterval(600), pausedSeconds: 600)
        check(run.remaining(at: now.addingTimeInterval(30)) == 570, "elapsed wall time")
        run.pause(at: now.addingTimeInterval(30))
        check(run.isPaused && run.remaining(at: now.addingTimeInterval(500)) == 570, "pause freezes remaining time")
        run.resume(at: now.addingTimeInterval(500))
        check(run.remaining(at: now.addingTimeInterval(510)) == 560, "resume uses new deadline")
        let restored = try JSONDecoder().decode(FocusRun.self, from: JSONEncoder().encode(run))
        check(restored.remaining(at: now.addingTimeInterval(510)) == 560, "timer survives persistence")
        check(restored.remaining(at: now.addingTimeInterval(2_000)) == 0, "expired deadline clamps at zero")
        var state = AppState(); state.tasks = [PlanTask(title: "Fictional task")]; state.active = restored
        state.profile = Profile(answers: ["diagnosis": ["undiagnosed"], "medication": ["helps"]])
        try state.validate()
        let decoded = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state)); try decoded.validate()
        check(decoded.profile?.answers["diagnosis"] == ["undiagnosed"], "self-described status persists")
        func rejects(_ state: AppState) -> Bool { do { try state.validate(); return false } catch { return true } }
        var invalid = state; invalid.version = 999
        check(rejects(invalid), "unknown backup version rejected")
        invalid = state; invalid.tasks.append(invalid.tasks[0])
        check(rejects(invalid), "duplicate task identities rejected")
        invalid = state; invalid.tasks[0].minutes = 0
        check(rejects(invalid), "invalid duration rejected")
        invalid = state; invalid.profile = Profile(answers: ["medication": ["invented"]])
        check(rejects(invalid), "unknown private answer rejected")
        invalid = state; invalid.profile = Profile(answers: ["diagnosis": ["diagnosed", "undiagnosed"]])
        check(rejects(invalid), "multiple single-choice values rejected")
        check(Strategy.options(profile: nil).count == 3, "useful without personal disclosure")
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! [String: Any]
        legacy["version"] = 1; legacy.removeValue(forKey: "journal"); legacy.removeValue(forKey: "wellbeing")
        let migrated = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: legacy))
        try migrated.validate()
        check(migrated.version == 6 && migrated.tasks[0].id == state.tasks[0].id, "legacy backup preserves existing tasks")
        check(migrated.journal.isEmpty && !migrated.wellbeing.dailyEncouragement, "migration uses private opt-in defaults")
        var journalState = AppState()
        journalState.journal = [JournalEntry(text: "A fictional note.", feeling: 3, tags: [.calm])]
        try journalState.validate()
        let journalCopy = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(journalState))
        check(journalCopy.journal[0].text == "A fictional note." && journalCopy.journal[0].feeling == 3, "journal and feeling round-trip")
        invalid = journalState; invalid.journal[0].feeling = 6
        check(rejects(invalid), "out-of-range feeling rejected")
        invalid = journalState; invalid.journal[0].text = ""; invalid.journal[0].feeling = nil
        check(rejects(invalid), "empty journal without feeling rejected")
        invalid = journalState; invalid.journal[0].text = String(repeating: "x", count: 10001)
        check(rejects(invalid), "overlong journal rejected")
        invalid = journalState; invalid.journal.append(invalid.journal[0])
        check(rejects(invalid), "duplicate journal identity rejected")
        invalid = journalState; invalid.journal[0].tags = [.calm, .calm]
        check(rejects(invalid), "duplicate feeling tags rejected")
        invalid = journalState; invalid.wellbeing.reminderHour = 24
        check(rejects(invalid), "invalid encouragement hour rejected")
        invalid = journalState; invalid.wellbeing.reminderMinute = 60
        check(rejects(invalid), "invalid encouragement minute rejected")
        check(!WellbeingPreferences.shouldAnimate(enabled: true, reduceMotion: true, active: true), "Reduce Motion stops drift")
        check(!WellbeingPreferences.shouldAnimate(enabled: false, reduceMotion: false, active: true), "user toggle stops drift")
        check(!WellbeingPreferences.shouldAnimate(enabled: true, reduceMotion: false, active: false), "inactive or focusing stops drift")
        check(WellbeingPreferences.shouldAnimate(enabled: true, reduceMotion: false, active: true), "opted-in foreground motion")
        check(EncouragementTone.allCases.allSatisfy { $0.quotes.count == 7 && Set($0.quotes).count == 7 }, "weekly quote rotation has seven distinct lines per tone")
        journalState.profile = state.profile; journalState.active = restored
        let redacted = journalState.exportable(includeProfile: false, includeJournal: false)
        check(redacted.journal.isEmpty && redacted.profile == nil && redacted.active == nil, "private data and timer excluded from default export")
        let profileOnly = journalState.exportable(includeProfile: true, includeJournal: false)
        check(profileOnly.profile != nil && profileOnly.journal.isEmpty, "setup inclusion does not include journal")
        let journalOnly = journalState.exportable(includeProfile: false, includeJournal: true)
        check(journalOnly.journal.count == 1 && journalOnly.profile == nil && journalOnly.active == nil, "journal inclusion does not include setup or timer")
        var previous = try JSONSerialization.jsonObject(with: JSONEncoder().encode(journalState)) as! [String: Any]
        previous["version"] = 2
        let migratedJournal = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: previous))
        try migratedJournal.validate()
        check(migratedJournal.version == 6 && migratedJournal.journal[0].id == journalState.journal[0].id, "version 2 preserves journal")
        var musicState = AppState()
        var musicEntry = JournalEntry(text: "", feeling: 2)
        musicEntry.music = MusicReflection(before: 2)
        musicState.journal = [musicEntry]; try musicState.validate()
        let musicCopy = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(musicState))
        check(musicCopy.journal[0].music?.before == 2 && musicCopy.journal[0].music?.after == nil, "pending music check-in persists")
        musicState.journal[0].music?.after = 4; musicState.journal[0].feeling = 4
        try musicState.validate()
        check(musicState.exportable(includeProfile: false, includeJournal: false).journal.isEmpty, "music ratings excluded by default export")
        invalid = musicState; invalid.journal[0].music?.before = 0
        check(rejects(invalid), "invalid music before rating rejected")
        invalid = musicState; invalid.journal[0].music?.after = 6
        check(rejects(invalid), "invalid music after rating rejected")
        invalid = musicState; invalid.journal[0].feeling = 1
        check(rejects(invalid), "contradictory music and current feeling rejected")
        var versionThree = try JSONSerialization.jsonObject(with: JSONEncoder().encode(musicState)) as! [String: Any]
        versionThree["version"] = 3; versionThree.removeValue(forKey: "favoriteSongs")
        let musicMigrated = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: versionThree))
        check(musicMigrated.version == 6 && musicMigrated.journal[0].music?.after == 4 && musicMigrated.favoriteSongs.isEmpty, "version 3 preserves music and adds empty favorites")
        var favorites = AppState(); favorites.favoriteSongs = [FavoriteSong(title: "Fictional song", artist: "Fictional artist", note: "A personal favorite.")]
        try favorites.validate()
        let favoritesCopy = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(favorites))
        check(favoritesCopy.favoriteSongs[0].note == "A personal favorite.", "favorites persist")
        check(favorites.exportable(includeProfile: false, includeJournal: false).favoriteSongs.isEmpty, "favorites excluded from default export")
        check(favorites.exportable(includeProfile: false, includeJournal: true).favoriteSongs.count == 1, "favorites included explicitly")
        check(FavoriteSong.spotifyURL("https://open.spotify.com/track/1234567890123456789012?si=tracking")?.query == nil, "Spotify tracking stripped")
        check(FavoriteSong.appleMusicURL("https://music.apple.com/us/album/example/123?i=456&at=tracking")?.query == "i=456", "Apple Music song ID retained without tracking")
        check(FavoriteSong.spotifyURL("https://open.spotify.com.evil.example/track/1234567890123456789012") == nil && FavoriteSong.appleMusicURL("javascript:alert(1)") == nil, "untrusted destinations rejected")
        invalid = favorites; invalid.favoriteSongs[0].title = " "
        check(rejects(invalid), "empty favorite title rejected")
        invalid = favorites; invalid.favoriteSongs[0].appleMusicLink = "https://example.com/album/a/123"
        check(rejects(invalid), "untrusted imported music link rejected")
        invalid = favorites; invalid.favoriteSongs.append(invalid.favoriteSongs[0])
        check(rejects(invalid), "duplicate favorite identity rejected")
        print("Passed \(count) native core checks.")
    }
}
