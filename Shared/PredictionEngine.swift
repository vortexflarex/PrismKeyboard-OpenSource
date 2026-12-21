import Foundation

// An offline, small-vocabulary engine, supplemented by UITextChecker on iOS.
// This does not claim to use Apple's private QuickType models or SwiftKey data.
struct PredictionEngine {
    let words: [String]
    private struct Index {
        var ranks: [String: Int] = [:]
        var deletions: [String: [String]] = [:]
        init(_ words: [String]) {
            for (rank, word) in words.enumerated() where ranks[word] == nil {
                ranks[word] = rank
                for key in PredictionEngine.deletingOne(from: word) { deletions[key, default: []].append(word) }
            }
        }
    }
    private static let commonIndex = Index(EnglishWords.common)
    private var customIndex: Index?
    private var index: Index { customIndex ?? Self.commonIndex }
    init(words: [String]? = nil) {
        self.words = words ?? EnglishWords.common
        if let words { customIndex = Index(words) }
    }
    private static func deletingOne(from word: String) -> Set<String> {
        guard word.count > 1 else { return [] }
        return Set(word.indices.map { String(word[..<$0]) + String(word[word.index(after: $0)...]) })
    }
    private static let usualSpellings = [
        "teh":"the", "taht":"that", "htat":"that", "thsi":"this", "tihs":"this", "thier":"their",
        "frmo":"from", "adn":"and", "hte":"the", "whta":"what", "waht":"what", "hwat":"what",
        "wiht":"with", "woudl":"would", "woud":"would", "coudl":"could", "coud":"could",
        "shoudl":"should", "shoud":"should", "becuase":"because", "becasue":"because",
        "recieve":"receive", "alot":"a lot", "definately":"definitely", "wnat":"want",
        "im":"I'm", "ive":"I've", "dont":"don't", "cant":"can't", "isnt":"isn't", "wasnt":"wasn't",
        "didnt":"didn't", "doesnt":"doesn't", "couldnt":"couldn't", "wouldnt":"wouldn't",
        "shouldnt":"shouldn't", "youre":"you're", "theyre":"they're", "weve":"we've"
    ]

    private func rememberedForm(_ key: String, state: KeyboardState, typed: String) -> String? {
        guard var form = state.preferredForms?[key] else { return nil }
        // Older versions saved initial capitals on ordinary dictionary words.
        if state.exactCaseWords?.contains(key) != true, form.first?.isUppercase == true,
           !TextTools.hasIntentionalCapitals(form), key != "i", words.contains(key) { form = key }
        return TextTools.hasIntentionalCapitals(form) ? form : TextTools.applyingCase(of: typed, to: form)
    }

    func suggestions(prefix: String, previous: String?, state: KeyboardState,
                     completions: [String] = [], spellingGuesses: [String] = [], includeFuzzy: Bool = true) -> [String] {
        let key = TextTools.normalized(prefix)
        let blocked = Set(state.blockedWords)
        var scores: [String: Double] = [:]
        func offer(_ word: String, _ score: Double) {
            let normalized = TextTools.normalized(word)
            guard !blocked.contains(normalized), !normalized.isEmpty else { return }
            scores[normalized] = max(scores[normalized] ?? -.infinity, score)
        }
        if key.isEmpty {
            for (i, word) in ["I","the","you","and","to","it","that"].enumerated() { offer(word, 20 - Double(i)) }
        } else {
            for (i, word) in words.enumerated() where word.hasPrefix(key) { offer(word, 35 - log(Double(i) + 1)) }
            for (word, count) in state.learnedWords where word.hasPrefix(key) { offer(word, 44 + log1p(Double(count)) * 4) }
            for word in state.protectedWords where word.hasPrefix(key) { offer(word, 45) }
            for (i, word) in completions.enumerated() { offer(word, 33 - Double(i)) }
            for (i, word) in spellingGuesses.enumerated() { offer(word, 30 - Double(i)) }
            if includeFuzzy, key.count >= 3, !words.contains(key), let first = rankedGuesses(key, state: state, previous: previous, guesses: spellingGuesses, limit: 1).first {
                offer(first, 48)
            }
            if let common = Self.usualSpellings[key] { offer(common, 87) }
            if let learned = state.chosenCorrections?[key] { offer(learned, 94) }
            if let form = state.preferredForms?[key] ?? TextTools.abbreviations[key] { offer(form, 100) }
        }
        if let previous = previous.map(TextTools.normalized) {
            for (i, word) in EnglishWords.next[previous, default: []].enumerated() where word.hasPrefix(key) {
                offer(word, 53 - Double(i))
            }
            for (word, count) in state.nextWords[previous] ?? [:] where word.hasPrefix(key) { offer(word, 72 + log1p(Double(count)) * 5) }
        }
        return scores.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(3).map { entry in
                if TextTools.hasIntentionalCapitals(prefix), entry.key == key { return prefix }
                return rememberedForm(entry.key, state: state, typed: prefix) ?? TextTools.abbreviations[entry.key] ??
                    (entry.key == "i" ? "I" : TextTools.applyingCase(of: prefix, to: Self.usualSpellings[key].flatMap { TextTools.normalized($0) == entry.key ? $0 : nil } ?? entry.key))
            }
    }

    func correction(for original: String, state: KeyboardState, spellingGuesses: [String], isMisspelled: Bool, previous: String? = nil) -> String? {
        let key = TextTools.normalized(original)
        guard state.settings.autocorrect != .off, !key.isEmpty, key.count <= 30, !TextTools.hasIntentionalCapitals(original) else { return nil }
        if let form = rememberedForm(key, state: state, typed: original) { return form == original ? nil : form }
        guard !state.protectedWords.contains(key) else { return nil }
        if let form = TextTools.abbreviations[key] { return form == original ? nil : form }
        if key == "i" { return original == "I" ? nil : "I" }
        guard state.learnedWords[key] == nil else { return nil }
        if let chosen = state.chosenCorrections?[key] ?? Self.usualSpellings[key],
           !state.blockedWords.contains(TextTools.normalized(chosen)) { return TextTools.applyingCase(of: original, to: chosen) }
        guard isMisspelled, key.count >= 2, index.ranks[key] == nil else { return nil }
        let limit = state.settings.autocorrect == .standard && key.count >= 6 ? 2 : 1
        guard let best = rankedGuesses(key, state: state, previous: previous, guesses: spellingGuesses, limit: limit).first else { return nil }
        return rememberedForm(best, state: state, typed: original) ?? TextTools.applyingCase(of: original, to: best)
    }

    private func rankedGuesses(_ key: String, state: KeyboardState, previous: String?, guesses: [String], limit: Int) -> [String] {
        let vocabulary = index
        var candidates = Set(guesses.prefix(8).map(TextTools.normalized))
        if key.count >= 3 {
            candidates.formUnion(vocabulary.deletions[key] ?? [])
            for shorter in Self.deletingOne(from: key) {
                if vocabulary.ranks[shorter] != nil { candidates.insert(shorter) }
                candidates.formUnion(vocabulary.deletions[shorter] ?? [])
            }
        }
        let followers = previous.flatMap { state.nextWords[$0] } ?? [:]
        let commonNext = previous.flatMap { EnglishWords.next[$0] } ?? []
        var scores: [(String, Double)] = []
        for value in candidates where value != key && value.count >= 2 && !state.blockedWords.contains(value) {
            guard abs(value.count - key.count) <= limit, value.allSatisfy({ $0.isLetter || $0 == "'" }) else { continue }
            let distance = Self.editDistance(key, value)
            guard distance <= limit else { continue }
            let rank = guesses.firstIndex(where: { TextTools.normalized($0) == value })
            let penalty = rank.map { Double($0) * 0.18 } ?? (1.5 + log1p(Double(vocabulary.ranks[value] ?? 9999)) * 0.12)
            let contextBonus = min(2, log1p(Double(followers[value] ?? 0))) + (commonNext.contains(value) ? 1.0 : 0)
            scores.append((value, Double(distance) * 4 + penalty + Self.keyboardPenalty(key, value) - contextBonus))
        }
        return scores.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1 }.map { $0.0 }
    }

    private static func keyboardPenalty(_ original: String, _ candidate: String) -> Double {
        guard original.count == candidate.count else { return 0 }
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        func point(_ letter: Character) -> (Double, Double)? {
            for (row, letters) in rows.enumerated() {
                if let index = Array(letters).firstIndex(of: letter) { return (Double(index) + Double(row) * 0.5, Double(row)) }
            }
            return nil
        }
        return zip(original, candidate).reduce(0) { score, pair in
            guard pair.0 != pair.1, let a = point(pair.0), let b = point(pair.1) else { return score }
            return score + min(0.6, hypot(a.0 - b.0, a.1 - b.1) * 0.08)
        }
    }

    // Damerau-Levenshtein includes adjacent transpositions (teh -> the).
    static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs), b = Array(rhs)
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        for i in 1...a.count {
            for j in 1...b.count {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[a.count][b.count]
    }
}

struct GesturePoint: Equatable {
    var x: Double
    var y: Double
    func distance(to point: GesturePoint) -> Double { hypot(x - point.x, y - point.y) }
}

struct SwipeDecoder {
    // Normalized geometry avoids tying the decoder to screen size or theme.
    func candidates(path: [GesturePoint], centers: [Character: GesturePoint], words: [String]) -> [String] {
        guard path.count >= 3, let first = path.first, let last = path.last else { return [] }
        let sampled = resample(path, count: 24)
        var results: [(String, Double)] = []
        for (rank, word) in words.enumerated() {
            let letters = Array(word.lowercased()).filter { centers[$0] != nil }
            guard letters.count >= 2, let start = letters.first.flatMap({ centers[$0] }),
                  let end = letters.last.flatMap({ centers[$0] }),
                  first.distance(to: start) < 0.12, last.distance(to: end) < 0.12 else { continue }
            let target = resample(letters.compactMap { centers[$0] }, count: 24)
            let shape = zip(sampled, target).reduce(0.0) { $0 + $1.0.distance(to: $1.1) } / 24
            let score = shape + first.distance(to: start) * 0.2 + last.distance(to: end) * 0.2 + log(Double(rank) + 1) * 0.0006
            results.append((word, score))
        }
        return results.sorted { $0.1 < $1.1 }.prefix(3).map { $0.0 }
    }

    private func resample(_ points: [GesturePoint], count: Int) -> [GesturePoint] {
        guard let first = points.first, let last = points.last else { return [] }
        var lengths = [0.0]
        for index in 1..<points.count { lengths.append(lengths.last! + points[index - 1].distance(to: points[index])) }
        guard let total = lengths.last, total > 0 else { return Array(repeating: first, count: count) }
        var segment = 1
        return (0..<count).map { sample in
            let distance = total * Double(sample) / Double(count - 1)
            while segment < lengths.count - 1 && lengths[segment] < distance { segment += 1 }
            let width = lengths[segment] - lengths[segment - 1]
            guard width > 0 else { return points[segment] }
            let fraction = (distance - lengths[segment - 1]) / width
            let a = points[segment - 1], b = points[segment]
            if sample == count - 1 { return last }
            return GesturePoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
        }
    }
}
