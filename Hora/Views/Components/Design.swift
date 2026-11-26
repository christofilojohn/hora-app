import SwiftUI

/// Curated hues for timer cards. System colours adapt to light/dark mode automatically.
enum Palette {
    struct Hue: Identifiable {
        let id: Int
        let name: String
        let color: Color
    }

    static let hues: [Hue] = [
        Hue(id: 0, name: "Tangerine", color: .orange),
        Hue(id: 1, name: "Rose", color: .pink),
        Hue(id: 2, name: "Violet", color: .purple),
        Hue(id: 3, name: "Indigo", color: .indigo),
        Hue(id: 4, name: "Sky", color: .blue),
        Hue(id: 5, name: "Lagoon", color: .cyan),
        Hue(id: 6, name: "Teal", color: .teal),
        Hue(id: 7, name: "Mint", color: .mint),
        Hue(id: 8, name: "Leaf", color: .green),
        Hue(id: 9, name: "Sun", color: .yellow),
    ]

    static func color(_ index: Int) -> Color {
        hues[((index % hues.count) + hues.count) % hues.count].color
    }

    static let symbols: [String] = [
        "timer", "brain.head.profile", "book", "pencil.and.scribble", "laptopcomputer", "envelope",
        "paintbrush", "music.note", "figure.walk", "leaf", "house", "cart",
        "phone", "doc.text", "graduationcap", "hammer", "flame", "sparkles",
    ]

    static let overtime: Color = .orange
}

enum Format {
    /// "4:05", "25:00", "1:02:03". Negative values are shown as their magnitude.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(abs(seconds).rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "45 min", "1 h 5 min", "under a minute".
    static func human(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if seconds < 30 { return seconds < 1 ? "0 min" : "under a minute" }
        if minutes < 60 { return "\(max(1, minutes)) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    static func humanMinutes(_ minutes: Double) -> String { human(minutes * 60) }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    static func hour(_ h: Int) -> String {
        var c = DateComponents(); c.hour = h % 24
        let d = Calendar.current.date(from: c) ?? .now
        return d.formatted(.dateTime.hour().minute())
    }

    /// Accessibility-friendly spoken duration.
    static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(abs(seconds))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}

/// Soft tinted card background used across the app.
struct HueCardBackground: View {
    let color: Color
    var strong = false

    var body: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(color.opacity(strong ? 0.28 : 0.16).gradient)
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(color.opacity(0.25), lineWidth: 1)
            )
    }
}

/// Icon in a tinted circle.
struct SymbolBadge: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(color.gradient))
            .accessibilityHidden(true)
    }
}
