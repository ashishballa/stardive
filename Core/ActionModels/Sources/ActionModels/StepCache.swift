import Foundation
import StardiveProtocol

/// Steps of finished tasks, kept on the phone, so that the same instruction on the same screen
/// is answered without asking the model again.
///
/// A step is keyed by the instruction (lower-cased, spacing and end punctuation ignored), the
/// steps already taken, the app, whether the keyboard is up and the elements on screen (kind,
/// name and position to the nearest 20 points). The screen must therefore match closely: a new
/// message preview, a moved button or a different list all miss, and the model is asked.
///
/// Steps are only kept once their task ends with `done`: a task that failed or was stopped
/// leaves nothing behind. Kept in a JSON file, at most `capacity` steps, least recently used
/// dropped first, and none older than `maxAge`.
public final class StepCache: @unchecked Sendable {
    struct Entry: Codable {
        var lines: [String]
        var lastUsed: Date
        var uses: Int
    }

    private let lock = NSLock()
    private let fileURL: URL?
    private let capacity: Int
    private let maxAge: TimeInterval
    private var entries: [String: Entry] = [:]
    /// Steps of tasks under way, by instruction, kept when the task ends with `done`.
    private var pending: [String: [(key: String, lines: [String])]] = [:]

    public init(fileURL: URL?, capacity: Int = 400, maxAge: TimeInterval = 30 * 24 * 3600) {
        self.fileURL = fileURL
        self.capacity = capacity
        self.maxAge = maxAge
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder().decode([String: Entry].self, from: data) {
            let oldest = Date().addingTimeInterval(-maxAge)
            entries = stored.filter { $0.value.lastUsed > oldest }
        }
    }

    public var count: Int { lock.withLock { entries.count } }

    public func removeAll() {
        lock.withLock {
            entries = [:]
            pending = [:]
            saveLocked()
        }
    }

    // MARK: - Keys

    /// The instruction as compared: lower-cased, single-spaced, without end punctuation.
    static func normalized(_ instruction: String) -> String {
        let words = instruction.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.trimmingCharacters(in: CharacterSet(charactersIn: ".!?,;: "))
    }

    /// The key of the step `request` asks for, or nil when it must not be answered from or kept
    /// in the cache: while the user is still speaking, or with no elements to tell screens apart.
    static func key(for request: ModelRequest) -> String? {
        let observation = request.observation
        guard !request.sentenceUnfinished, !observation.elements.isEmpty else { return nil }
        let instruction = normalized(request.instruction)
        guard !instruction.isEmpty else { return nil }
        var text = instruction + "\n"
        for step in request.history {
            text += ActionLine.format(step.action) + " (" + step.target + ")\n"
        }
        text += observation.appBundleID + (observation.keyboardVisible ? " keyboard\n" : "\n")
        for element in observation.elements {
            let name = element.label.isEmpty ? element.identifier : element.label
            text += "\(element.index) \(element.kind) \(name) \(grid(element.centerX)),\(grid(element.centerY))\n"
        }
        return fnv1a(text)
    }

    private static func grid(_ value: Double) -> Int {
        value.isFinite ? Int((value / 20).rounded()) : 0
    }

    /// 64-bit FNV-1a, in hex: short keys for the file, the same on every run.
    private static func fnv1a(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    // MARK: - Use

    /// The actions kept for `key`, or nil.
    func lookup(_ key: String) -> [Action]? {
        lock.withLock {
            guard var entry = entries[key] else { return nil }
            guard entry.lastUsed > Date().addingTimeInterval(-maxAge) else {
                entries[key] = nil
                return nil
            }
            var parser = ActionLineParser()
            let actions = entry.lines.flatMap { parser.feed($0 + "\n") }
            guard !actions.isEmpty else { return nil }
            entry.lastUsed = Date()
            entry.uses += 1
            entries[key] = entry
            return actions
        }
    }

    /// Notes a step of the task for `instruction`, kept if the task later ends with `done`.
    /// The first step of a task (`isFirstStep`) forgets what an earlier try left pending.
    func record(instruction: String, key: String?, actions: [Action], isFirstStep: Bool) {
        let task = Self.normalized(instruction)
        lock.withLock {
            if isFirstStep { pending[task] = [] }
            if let key, !actions.isEmpty {
                pending[task, default: []].append((key, actions.map(ActionLine.format)))
            }
            guard actions.contains(where: { if case .done = $0 { true } else { false } }) else { return }
            let now = Date()
            for step in pending[task] ?? [] where entries[step.key] == nil {
                entries[step.key] = Entry(lines: step.lines, lastUsed: now, uses: 0)
            }
            pending[task] = nil
            trimLocked()
            saveLocked()
        }
    }

    private func trimLocked() {
        guard entries.count > capacity else { return }
        let drop = entries.sorted { $0.value.lastUsed < $1.value.lastUsed }.prefix(entries.count - capacity)
        for (key, _) in drop { entries[key] = nil }
    }

    private func saveLocked() {
        guard let fileURL, let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

/// Answers a step from `cache` when the same instruction met the same screen in a task that
/// finished, and otherwise asks `model` and notes its answer for the cache.
public struct CachingActionModel: ActionModel {
    public let model: any ActionModel
    public let cache: StepCache
    /// Called with the number of actions each time a step is answered from the cache.
    public let onHit: @Sendable (Int) -> Void

    public var name: String { model.name }

    public init(_ model: any ActionModel, cache: StepCache, onHit: @escaping @Sendable (Int) -> Void = { _ in }) {
        self.model = model
        self.cache = cache
        self.onHit = onHit
    }

    public func actions(for request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        let key = StepCache.key(for: request)
        let isFirstStep = request.history.isEmpty && !request.sentenceUnfinished
        if let key, let actions = cache.lookup(key) {
            onHit(actions.count)
            cache.record(instruction: request.instruction, key: nil, actions: actions, isFirstStep: isFirstStep)
            return AsyncThrowingStream { continuation in
                for action in actions { continuation.yield(.action(action)) }
                continuation.yield(.finished(ModelTiming(firstTokenMs: 0, firstActionMs: 0, totalMs: 0)))
                continuation.finish()
            }
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var actions: [Action] = []
                    for try await event in model.actions(for: request) {
                        if case .action(let action) = event { actions.append(action) }
                        continuation.yield(event)
                    }
                    try Task.checkCancellation()
                    if !request.sentenceUnfinished {
                        cache.record(instruction: request.instruction, key: key, actions: actions, isFirstStep: isFirstStep)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
