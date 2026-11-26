import AppIntents
import Foundation

// The "Hora" Focus filter (iOS Settings → Focus → a Focus → Focus Filters → Add Filter →
// Hora). While that Focus is on it can switch the alarm at zero and routine suggestions on
// or off, make new timers private and give them a category.
//
// The intent lives in the app target only, so the system runs it in the app's process
// (launching it in the background if needed). It hands the overrides to `AppModel`, which
// persists them and re-plans the alarm and suggestions. The system calls `perform()` when
// the Focus turns on and again when it changes or turns off; the app also re-reads
// `HoraFocusFilter.current` whenever it becomes active (`notFound` = no Hora filter on), so
// the state can't go stale.

/// What the active Focus filter changes. Nil / false = leave it as set in Hora.
nonisolated struct FocusOverrides: Codable, Equatable, Sendable {
    /// "Alarm when time's up".
    var alarm: Bool?
    /// "Suggest my usual timers".
    var suggestions: Bool?
    /// New sessions start private.
    var privateByDefault = false
    /// New sessions without a category of their own get this one.
    var categoryID: UUID?

    static let inactive = FocusOverrides()

    var isEmpty: Bool { self == .inactive }
    /// Anything that changes how new timers start.
    var changesNewTimers: Bool { privateByDefault || categoryID != nil }

    func alarmOn(setting: Bool) -> Bool { alarm ?? setting }
    func suggestionsOn(setting: Bool) -> Bool { suggestions ?? setting }

    /// The default category, if it still exists (a deleted one is simply ignored).
    func defaultCategory(exists: (UUID) -> Bool) -> UUID? {
        guard let categoryID, exists(categoryID) else { return nil }
        return categoryID
    }

    /// What a new session gets: an explicit category wins; a break never gets defaults.
    func applied(categoryID: UUID?, isPrivate: Bool, isBreak: Bool, exists: (UUID) -> Bool) -> (categoryID: UUID?, isPrivate: Bool) {
        guard !isBreak else { return (categoryID, isPrivate) }
        return (categoryID ?? defaultCategory(exists: exists), isPrivate || privateByDefault)
    }

    // MARK: Persistence (the app's defaults; one small JSON value)

    static let storageKey = "focusFilterOverrides"

    static func load(_ defaults: UserDefaults) -> FocusOverrides {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(FocusOverrides.self, from: $0) } ?? .inactive
    }

    func save(_ defaults: UserDefaults) {
        if isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
        } else if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    // MARK: Debug launch argument

    /// `alarm=off,suggestions=off,private=on,category=Work` (any subset; unknown keys and a
    /// category name that doesn't exist are ignored).
    static func parse(_ spec: String, categoryNamed: (String) -> UUID?) -> FocusOverrides {
        var o = FocusOverrides()
        for part in spec.split(separator: ",") {
            let kv = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2 else { continue }
            let on: Bool? = switch kv[1].lowercased() {
            case "on", "true", "1", "yes": true
            case "off", "false", "0", "no": false
            default: nil
            }
            switch kv[0].lowercased() {
            case "alarm": o.alarm = on
            case "suggestions": o.suggestions = on
            case "private": o.privateByDefault = on ?? false
            case "category": o.categoryID = categoryNamed(kv[1])
            default: break
            }
        }
        return o
    }
}

// MARK: - Bridge to the app

/// The app's model, installed at launch, so the filter and the category query work on the
/// same state as the UI.
@MainActor
protocol FocusFilterHandling: AnyObject {
    func applyFocusFilter(_ overrides: FocusOverrides)
    func focusFilterCategories() -> [CategoryEntity]
}

@MainActor
enum FocusFilterBridge {
    static weak var handler: (any FocusFilterHandling)?

    /// Last category list the app produced (for the rare query without the model).
    static let categoryCacheKey = "focusFilterCategories"

    static func apply(_ overrides: FocusOverrides) {
        if let handler {
            handler.applyFocusFilter(overrides)
        } else {
            // Picked up by `AppModel.init` on the next launch.
            overrides.save(.standard)
        }
    }

    static func categories() -> [CategoryEntity] {
        if let handler {
            let list = handler.focusFilterCategories()
            if let data = try? JSONEncoder().encode(list.map(\.cached)) {
                UserDefaults.standard.set(data, forKey: categoryCacheKey)
            }
            return list
        }
        if let data = UserDefaults.standard.data(forKey: categoryCacheKey),
           let cached = try? JSONDecoder().decode([CategoryEntity.Cached].self, from: data) {
            return cached.map(CategoryEntity.init)
        }
        return Category.starters.map { CategoryEntity(id: $0.id, name: $0.name, symbol: $0.symbol) }
    }
}

// MARK: - Parameters

/// A setting the filter can leave alone, or switch on or off.
nonisolated enum FocusSetting: String, AppEnum {
    case unchanged
    case on
    case off

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Setting" }
    static var caseDisplayRepresentations: [FocusSetting: DisplayRepresentation] {
        [.unchanged: "As in Hora", .on: "On", .off: "Off"]
    }

    var value: Bool? {
        switch self {
        case .unchanged: nil
        case .on: true
        case .off: false
        }
    }
}

/// One of the user's categories. A category deleted after the filter was set up resolves
/// to a placeholder, so the rest of the filter still applies and the app ignores it.
struct CategoryEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Category" }
    static var defaultQuery: CategoryEntityQuery { CategoryEntityQuery() }

    var id: UUID
    var name: String
    var symbol: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol))
    }

    static func missing(_ id: UUID) -> CategoryEntity {
        CategoryEntity(id: id, name: "Deleted category", symbol: "questionmark.circle")
    }

    nonisolated struct Cached: Codable {
        var id: UUID
        var name: String
        var symbol: String
    }

    init(id: UUID, name: String, symbol: String) {
        self.id = id
        self.name = name
        self.symbol = symbol
    }

    init(_ c: Cached) { self.init(id: c.id, name: c.name, symbol: c.symbol) }

    var cached: Cached { Cached(id: id, name: name, symbol: symbol) }
}

struct CategoryEntityQuery: EntityQuery {
    init() {}

    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [CategoryEntity] {
        let all = FocusFilterBridge.categories()
        return identifiers.map { id in all.first { $0.id == id } ?? .missing(id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [CategoryEntity] {
        FocusFilterBridge.categories()
    }
}

// MARK: - The filter

struct HoraFocusFilter: SetFocusFilterIntent {
    static var title: LocalizedStringResource { "Hora" }
    static var description: IntentDescription {
        IntentDescription("Changes Hora's alarm, suggestions and new-timer defaults while this Focus is on.")
    }

    @Parameter(title: "Alarm at zero", default: .unchanged)
    var alarm: FocusSetting

    @Parameter(title: "Routine suggestions", default: .unchanged)
    var suggestions: FocusSetting

    @Parameter(title: "Private timers", default: false)
    var privateTimers: Bool

    @Parameter(title: "Default category")
    var category: CategoryEntity?

    init() {}

    init(alarm: FocusSetting = .unchanged, suggestions: FocusSetting = .unchanged, privateTimers: Bool = false, category: CategoryEntity? = nil) {
        self.alarm = alarm
        self.suggestions = suggestions
        self.privateTimers = privateTimers
        self.category = category
    }

    var overrides: FocusOverrides {
        FocusOverrides(alarm: alarm.value, suggestions: suggestions.value, privateByDefault: privateTimers, categoryID: category?.id)
    }

    /// What Focus settings shows for the filter, e.g. "Alarm off · Private · Work".
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "Hora", subtitle: "\(Self.summary(overrides, categoryName: category?.name))")
    }

    static func summary(_ o: FocusOverrides, categoryName: String?) -> String {
        var parts: [String] = []
        if let a = o.alarm { parts.append(a ? "Alarm on" : "Alarm off") }
        if let s = o.suggestions { parts.append(s ? "Suggestions on" : "Suggestions off") }
        if o.privateByDefault { parts.append("Private") }
        if o.categoryID != nil, let categoryName { parts.append(categoryName) }
        return parts.isEmpty ? "No changes" : parts.joined(separator: " · ")
    }

    /// The overrides of the filter that's on now: `.inactive` when no Focus with a Hora filter
    /// is active (`current` throws `notFound`), nil when the system couldn't say.
    static func active() async -> FocusOverrides? {
        do {
            return try await current.overrides
        } catch SetFocusFilterIntentError.notFound {
            return FocusOverrides.inactive
        } catch {
            return nil
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        FocusFilterBridge.apply(overrides)
        return .result()
    }
}
