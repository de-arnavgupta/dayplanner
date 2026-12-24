import Foundation

/// DESCRIBE: what an activity takes of the body, the mind and company. See TaskTiming.swift.
///
/// The sources are tried from the top for each kind separately, and the first that says something
/// about a kind gives its level and its confidence:
/// 1. the person set it on this very activity (1.0)
/// 2. they set it on an activity with the same name (0.9)
/// 3. they set it on activities of the same sort, or for People on activities with the same person (n ÷ (n + 4))
/// 4. facts on the entry: it is a calendar entry, the person marked it, it is a long stay in one place
/// 5. a reader that understands what the words mean, where one is to be had
/// 6. a list of words (0.4 on a kind a word speaks to, 0.3 for none on the others, nothing on a name it does not match)
/// 7. nothing: the kind is unknown
nonisolated extension TaskTiming {

    /// What is known of an activity before any guessing.
    nonisolated struct ActivityFacts: Equatable, Sendable {
        /// The activity's own id, when it has one.
        var id: String? = nil
        var title: String
        var minutes: Int
        /// Copied from a calendar, and not a to-do.
        var isCalendarEntry = false
        /// How the person marked it. Neutral is no mark.
        var marked: EnergyFeel? = nil
    }

    /// What the person has said activities take. They set all three kinds at once.
    nonisolated struct Corrections: Equatable, Codable, Sendable {
        /// By the activity's own id.
        var byActivity: [String: [Int]] = [:]
        /// By name.
        var byName: [String: [Int]] = [:]
        /// By sort, then by name: one entry for each differently named activity of that sort.
        var bySort: [String: [String: [Int]]] = [:]
        /// By a person named in the title, then by name: the People level set.
        var byPerson: [String: [String: Int]] = [:]
        /// Each name as the person wrote it, for the list of what was learned.
        var titles: [String: String]? = nil
        /// Which name each activity in `byActivity` had, so removing a name removes them too.
        var namesOfActivities: [String: String]? = nil

        var isEmpty: Bool { byActivity.isEmpty && byName.isEmpty }

        /// The person set `levels` (Body, Mind, People, each 0 to 3) on this activity.
        mutating func set(_ levels: [Int], for facts: ActivityFacts) {
            let levels = Kind.allCases.map { min(3, max(0, levels[$0.rawValue])) }
            let name = TaskTiming.nameKey(facts.title)
            if let id = facts.id {
                byActivity[id] = levels
                namesOfActivities = (namesOfActivities ?? [:]).merging([id: name]) { $1 }
            }
            guard !name.isEmpty else { return }
            byName[name] = levels
            titles = (titles ?? [:]).merging([name: facts.title.trimmingCharacters(in: .whitespacesAndNewlines)]) { $1 }
            if let sort = TaskTiming.readWords(facts.title).sort {
                bySort[sort, default: [:]][name] = levels
            }
            if let person = TaskTiming.person(inTitle: facts.title) {
                byPerson[person, default: [:]][name] = levels[Kind.people.rawValue]
            }
        }

        /// Takes back what was said of this activity and of its name.
        mutating func remove(for facts: ActivityFacts) {
            if let id = facts.id {
                byActivity[id] = nil
                namesOfActivities?[id] = nil
            }
            remove(name: TaskTiming.nameKey(facts.title))
        }

        /// Takes back everything said of activities with this name: the name itself, what it lent
        /// to its sort and to a person named in it, and each activity set under that name.
        mutating func remove(name: String) {
            byName[name] = nil
            titles?[name] = nil
            for sort in bySort.keys {
                bySort[sort]?[name] = nil
                if bySort[sort]?.isEmpty == true { bySort[sort] = nil }
            }
            for person in byPerson.keys {
                byPerson[person]?[name] = nil
                if byPerson[person]?.isEmpty == true { byPerson[person] = nil }
            }
            for (id, itsName) in namesOfActivities ?? [:] where itsName == name {
                byActivity[id] = nil
                namesOfActivities?[id] = nil
            }
        }
    }

    /// A reader that understands what the words mean, given the name and the length in minutes.
    /// Its own profile carries its sureness. None is built in: the list of words stands in.
    typealias Reader = @Sendable (_ title: String, _ minutes: Int) -> Profile?

    /// The three levels of an activity with their confidences.
    static func describe(_ facts: ActivityFacts, corrections: Corrections = Corrections(), reader: Reader? = nil) -> Profile {
        // 1. Their word on this very activity.
        if let id = facts.id, let levels = corrections.byActivity[id] {
            return Profile(levels: levels, confidence: 1, source: .thisActivity)
        }
        // 2. Their word on an activity with the same name.
        let name = nameKey(facts.title)
        if let levels = corrections.byName[name] {
            return Profile(levels: levels, confidence: 0.9, source: .sameName)
        }

        // 6, then 5 over it where there is a reader.
        let words = readWords(facts.title)
        var profile = Profile()
        for kind in Kind.allCases {
            if let level = words.levels[kind.rawValue] {
                profile[kind] = Effort(level: level, confidence: 0.4, source: .words)
            } else if words.matched {
                profile[kind] = Effort(level: 0, confidence: 0.3, source: .words)
            }
        }
        if let read = reader?(facts.title, facts.minutes) {
            for kind in Kind.allCases where read[kind].isKnown {
                profile[kind] = read[kind]
                profile[kind].source = .reader
            }
        }

        // 4. Facts on the entry.
        if facts.isCalendarEntry, profile.people.share == 0 {
            // People was light or more on four calendar entries in five.
            profile.people = Effort(level: 1, confidence: 0.5, source: .fact)
        }
        switch facts.marked {
        case .tiring:
            if let top = profile.topKind {
                profile[top] = Effort(level: max(2, profile[top].level), confidence: 0.8, source: .fact)
            } else {
                // Tiring, and nothing says of which kind: a weak guess at each.
                for kind in Kind.allCases where !profile[kind].isKnown || profile[kind].level == 0 {
                    profile[kind] = Effort(level: 2, confidence: 0.3, source: .fact)
                }
            }
        case .restful:
            for kind in Kind.allCases {
                profile[kind] = Effort(level: min(1, profile[kind].level), confidence: 0.8, source: .fact)
            }
        case .neutral, nil:
            break
        }
        // A long occasion where one stays put is not rest for the body: it builds slowly.
        if facts.minutes >= 120, profile.body.level == 0, !profile.body.source.isThePersonsWord, staysPut(facts.title) {
            profile.body = Effort(level: 1, confidence: 0.3, source: .fact)
        }

        // 3. Their word on activities of the same sort, often enough, and for People on activities
        // with the same person in them.
        if let sort = words.sort, let others = corrections.bySort[sort]?.filter({ $0.key != name }), others.count >= 3 {
            let confidence = Double(others.count) / Double(others.count + 4)
            for kind in Kind.allCases {
                profile[kind] = Effort(level: middle(others.values.map { $0[kind.rawValue] }), confidence: confidence, source: .sameSort)
            }
        }
        if let who = person(inTitle: facts.title), let others = corrections.byPerson[who]?.filter({ $0.key != name }), !others.isEmpty {
            let confidence = Double(others.count) / Double(others.count + 4)
            if confidence > (profile.people.source == .sameSort ? profile.people.confidence : 0) {
                profile.people = Effort(level: middle(Array(others.values)), confidence: confidence, source: .samePerson)
            }
        }
        return profile
    }

    /// What a task needs of the person, read from its name: a call needs a voice and ears.
    static func need(forTitle title: String) -> Need? {
        readWords(title).need
    }

    /// Whether an entry looks like a ride or a wait: something that may have attention to spare.
    /// It is only a reason to ask. Room counts once the person has said so.
    static func looksLikeARide(_ title: String) -> Bool {
        matches(ridePattern, lowered(title))
    }

    /// The person named in a title, when it names one: "Call mum" says who.
    static func person(inTitle title: String) -> String? {
        let text = lowered(title)
        let range = NSRange(text.startIndex..., in: text)
        for match in personPattern.matches(in: text, range: range) {
            guard let found = Range(match.range(at: 1), in: text) else { continue }
            let word = String(text[found])
            if !notAPerson.contains(word) { return word }
        }
        return nil
    }

    /// A name as it is compared: lower case, letters and digits, single spaces.
    static func nameKey(_ title: String) -> String {
        let words = lowered(title)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            // A piece with no letter or digit in it is a stray mark, as an emoji leaves behind.
            .filter { $0.unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.numericType != nil } }
        guard words.isEmpty else { return words.joined(separator: " ") }
        // A name written only in pictures is still a name: the pictures are its key.
        return String(String.UnicodeScalarView(title.unicodeScalars.filter { ($0.properties.isEmoji && $0.value > 0xFF) || $0.value == 0x200D }))
    }

    // MARK: The list of words

    /// What the list of words says of a name.
    nonisolated struct WordReading: Equatable, Sendable {
        /// A level for each kind a word speaks to, and nil for a kind none does.
        var levels: [Int?] = [nil, nil, nil]
        /// Some word matched, so the kinds not spoken to are probably none.
        var matched = false
        /// The group of words that matched most strongly: the activity's sort.
        var sort: String? = nil
        var need: Need? = nil
    }

    static func readWords(_ title: String) -> WordReading {
        let text = lowered(title)
        var reading = WordReading()
        var strongest = -1
        for (index, rule) in wordRules.enumerated() where matches(rule.pattern, text) {
            reading.matched = true
            for kind in Kind.allCases {
                guard let level = rule.levels[kind.rawValue] else { continue }
                if level > (reading.levels[kind.rawValue] ?? -1) { reading.levels[kind.rawValue] = level }
            }
            let top = rule.levels.compactMap { $0 }.max() ?? 0
            if top > strongest {
                strongest = top
                reading.sort = "words-\(index)"
            }
        }
        if matches(callPattern, text) {
            reading.need = .voiceAndEars
        }
        return reading
    }

    /// The hours a task with this name usually needs, or nil when the name says nothing of it.
    static func usualHours(_ title: String) -> UsualHours? {
        let text = lowered(title)
        let isCall = matches(callPattern, text)
        if matches(officePattern, text) { return .office }
        if isCall { return .calls }
        return matches(shopPattern, text) ? .shops : nil
    }

    /// Somewhere one stays put for its length: a flight, an exam hall, a ceremony, a long dinner.
    static func staysPut(_ title: String) -> Bool {
        matches(stayPattern, lowered(title))
    }

    private static func lowered(_ title: String) -> String {
        title.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
    }

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The middle of some levels.
    private static func middle(_ levels: [Int]) -> Int {
        let sorted = levels.sorted()
        return sorted.isEmpty ? 0 : sorted[(sorted.count - 1) / 2]
    }

    private static func pattern(_ words: [String]) -> NSRegularExpression {
        // The words are fixed here, so a pattern that does not compile is a mistake in this file.
        (try? NSRegularExpression(pattern: "(?<![a-z])(?:" + words.joined(separator: "|") + ")(?![a-z])"))
            ?? NSRegularExpression()
    }

    private static func rule(_ words: [String], body: Int? = nil, mind: Int? = nil, people: Int? = nil) -> (pattern: NSRegularExpression, levels: [Int?]) {
        (pattern(words), [body, mind, people])
    }

    private static let callPattern = pattern(["call", "phone", "ring", "facetime", "video call", "catch up with"])
    private static let officePattern = pattern([
        "bank", "post office", "doctor", "dentist", "gp", "vet", "optician", "council", "embassy", "passport office", "landlord", "insurance",
    ])
    private static let shopPattern = pattern([
        "shopping", "groceries", "grocery", "supermarket", "farmers'? market", "pharmacy", "chemist", "haircut", "barber", "salon", "dry cleaning",
    ])
    private static let ridePattern = pattern(["train", "bus", "metro", "tube", "tram", "commute", "cab", "taxi", "flight", "ferry", "coach"])
    private static let stayPattern = pattern([
        "flight", "fly to", "exam", "exams", "ceremony", "wedding", "funeral", "reception", "dinner", "conference", "seminar",
        "lecture", "graduation", "concert", "theatre", "theater", "cinema", "film", "movie", "service", "puja", "pooja",
        "court", "train", "bus", "coach", "party", "recital", "sangeet", "gala", "banquet",
    ])
    private static let personPattern = (try? NSRegularExpression(
        pattern: "(?<![a-z])(?:call|ring|phone|facetime|text|message|whatsapp|with|w/|visit|see|meet|for)\\s+(?:my\\s+|the\\s+)?([a-z][a-z'-]+)"
    )) ?? NSRegularExpression()
    private static let notAPerson: Set<String> = [
        "a", "an", "the", "to", "up", "about", "back", "in", "on", "at", "it", "them", "us", "me", "you", "my", "and", "or",
        "work", "office", "bank", "school", "team", "client", "clients", "customer", "customers", "doctor", "dentist", "gp",
        "week", "month", "day", "today", "tomorrow", "lunch", "dinner", "breakfast", "friends", "everyone", "all", "landlord",
    ]

    /// The words, written before any test names were seen and carried over from the paper test.
    /// A list reads "Run the club AGM" as a run. It is a stand-in, not a reader.
    private static let wordRules: [(pattern: NSRegularExpression, levels: [Int?])] = [
        // Body: heavy.
        rule(["run", "running", "jog", "jogging", "marathon", "sprints?", "5k", "10k", "parkrun"], body: 3),
        rule(["gym", "workout", "work ?out", "weights", "lifting", "lift", "crossfit", "hiit", "spin", "spinning", "bootcamp",
              "leg day", "strength", "cardio", "rowing", "circuits?"], body: 3),
        rule(["boxing", "kickboxing", "wrestling", "kabaddi", "judo", "karate", "mma"], body: 3),
        rule(["football", "soccer", "rugby", "basketball", "hockey", "squash", "netball", "futsal", "handball"], body: 3, people: 1),
        rule(["match", "tournament", "league game", "fixture"], body: 3, people: 1),
        rule(["trek", "trekking", "hike", "hiking", "climb", "climbing", "bouldering"], body: 3),
        rule(["move house", "moving house", "shift(?:ing)? (?:house|flat|furniture)", "move (?:the )?furniture", "carry", "unload", "load the"], body: 3),
        rule(["dig", "digging", "chop wood", "shovel"], body: 3),
        // Body: moderate.
        rule(["cricket", "nets"], body: 2, people: 1),
        rule(["tennis", "badminton", "volleyball", "table tennis", "ping pong", "golf"], body: 2, people: 1),
        rule(["swim", "swimming", "cycle", "cycling", "bike ride", "ride", "skating", "dance", "dancing", "zumba", "aerobics"], body: 2),
        rule(["yoga", "pilates", "stretching", "stretch"], body: 2),
        rule(["training", "practice", "session"], body: 2),
        rule(["clean", "cleaning", "hoover", "vacuum", "mop", "scrub", "deep clean", "spring clean"], body: 2),
        rule(["garden", "gardening", "mow", "lawn", "weeding", "planting", "prune"], body: 2),
        rule(["paint", "painting the", "diy", "plaster", "plastering", "tiling", "install", "fit the", "fitting", "rewire", "wiring",
              "plumbing", "site", "roof", "bricklaying", "decorate", "decorating"], body: 2),
        rule(["shift", "ward", "rounds", "night shift", "late shift", "early shift"], body: 2, mind: 2, people: 2),
        rule(["play with (?:the )?kids", "playground", "park with"], body: 2, people: 2),
        rule(["brisk walk", "power walk", "long walk"], body: 2),
        // Body: light.
        rule(["walk", "walking", "stroll", "walk the dog", "dog walk"], body: 1),
        rule(["cook", "cooking", "bake", "baking", "meal prep", "laundry", "ironing", "dishes", "washing up", "tidy", "tidying", "declutter"], body: 1),
        rule(["shopping", "groceries", "grocery", "market", "errands?", "pick ?up", "drop ?off", "collect", "school run", "post office"], body: 1),
        rule(["physio", "physiotherapy", "rehab"], body: 1, people: 1),
        rule(["stall", "stand", "wash the car", "car wash", "repair", "fix the", "service the"], body: 1),
        // Mind: heavy.
        rule(["exam", "exams", "test paper", "mock", "viva"], mind: 3),
        rule(["thesis", "dissertation", "chapter", "paper", "essay", "manuscript", "proposal", "grant"], mind: 3),
        rule(["study", "studying", "revise", "revision", "assignment", "coursework", "problem set", "homework"], mind: 3),
        rule(["code", "coding", "debug", "debugging", "refactor", "implement", "build the", "architecture", "algorithm", "prototype", "deploy", "bug"], mind: 3),
        rule(["analysis", "analyse", "analyze", "model", "modelling", "strategy", "roadmap", "design", "spec", "pitch deck", "deck", "business plan"], mind: 3),
        rule(["tax return", "taxes", "tax", "accounts", "audit", "year end"], mind: 3),
        rule(["interview prep", "prepare for interview", "case study"], mind: 3),
        // Mind: moderate.
        rule(["write", "writing", "draft", "edit", "editing", "proofread", "report", "slides", "presentation prep", "prep for", "prepare"], mind: 2),
        rule(["review", "plan", "planning", "budget", "forecast", "research", "read up", "learn", "course", "lecture", "class", "lesson",
              "tuition", "seminar", "workshop", "webinar", "tutorial"], mind: 2),
        rule(["cv", "resume", "application", "apply for", "cover letter", "portfolio"], mind: 2),
        rule(["puzzle", "chess", "sudoku", "crossword"], mind: 2),
        rule(["quote", "estimate", "invoice the", "rota", "timetable", "lesson plan", "marking", "grading"], mind: 2),
        // Mind: light.
        rule(["email", "emails", "inbox", "admin", "paperwork", "expenses?", "invoices?", "filing", "file", "forms?", "renew", "book", "order",
              "pay", "bill", "bills", "bank", "schedule", "reply", "respond", "update", "backup", "sort out", "organise", "organize", "check"], mind: 1),
        rule(["drive", "driving", "drive to"], mind: 1),
        rule(["reading", "read"], mind: 1),
        // People: heavy.
        rule(["interview", "appraisal", "performance review", "negotiation", "negotiate", "disciplinary", "difficult conversation",
              "hard conversation", "talk to .* about", "confront", "mediation"], mind: 2, people: 3),
        rule(["present", "presentation", "presenting", "demo", "pitch", "keynote", "talk at", "speech", "panel"], mind: 2, people: 3),
        rule(["host", "hosting", "guests", "dinner party", "wedding", "funeral", "reception", "networking", "open day"], people: 3),
        // People: moderate.
        rule(["meeting", "mtg", "1:1", "1-1", "one to one", "sync", "review with", "client", "customer", "stakeholders?", "board", "committee",
              "parent.?teacher", "ptm", "pta", "parents evening"], mind: 1, people: 2),
        rule(["teach", "teaching", "tutor", "tutoring", "mentor", "mentoring", "coach", "coaching"], mind: 2, people: 2),
        rule(["(?:lunch|dinner|coffee|chai|tea|drinks|breakfast|brunch) (?:with|w/)", "catch up with", "visit", "visiting",
              "see (?:mum|dad|parents|family|friends)", "party", "birthday", "meetup", "meet up", "date night", "date", "family",
              "in-?laws", "reunion", "get together"], people: 2),
        rule(["babysit", "babysitting", "look after", "bedtime", "kids", "children", "nursery", "playdate"], body: 1, people: 2),
        rule(["conference", "workshop", "seminar", "standup", "stand-up", "all hands", "town hall", "offsite"], people: 2),
        // People: light.
        rule(["call", "phone", "ring", "facetime", "video call", "zoom", "skype"], people: 1),
        rule(["text", "message", "whatsapp", "dm", "reply to", "thank"], people: 1),
        rule(["doctor", "dr", "dentist", "appt", "appointment", "gp", "haircut", "barber", "salon", "vet", "optician"], people: 1),
        rule(["catch up", "meet", "lunch", "dinner", "coffee", "chai", "drinks", "temple", "church", "mosque", "puja", "pooja"], people: 1),
        // Restful or passive: known to be light on everything.
        rule(["nap", "sleep", "lie in", "rest", "relax", "meditate", "meditation", "bath", "massage", "spa", "film", "movie", "netflix", "tv",
              "novel", "podcast", "music", "sauna"], body: 0, mind: 0, people: 0),
        rule(["train to", "train", "flight", "fly to", "bus", "metro", "tube", "commute", "cab", "taxi"], body: 0, people: 0),
    ]
}
