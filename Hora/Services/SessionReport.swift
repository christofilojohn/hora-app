import Foundation

/// Human-readable summary of a finished session, used for calendar notes and sharing.
nonisolated enum SessionReport {
    /// Neutral for a private session ("Focus session"): the calendar is a public surface.
    static func title(for s: SessionState) -> String { s.publicLabel }

    /// A private session keeps its times and pauses but not its subtask names (they become
    /// "Part 1", "Part 2"…) or its parking-lot thoughts.
    static func notes(for s: SessionState, category: String? = nil) -> String {
        let isPrivate = s.isPrivateSession
        let end = s.finishedAt ?? s.lastEventDate
        var lines: [String] = []
        if let category, !category.isEmpty { lines.append("Category: \(category)") }
        lines.append("Focused: \(duration(s.focused(at: end)))")
        lines.append("Paused: \(duration(s.paused(at: end)))\(s.pauses.isEmpty ? "" : " (\(s.pauses.count) pause\(s.pauses.count == 1 ? "" : "s"))")")
        if let planned = s.plannedDuration {
            lines.append("Planned: \(duration(planned))")
            let over = s.overtime(at: end)
            if over >= 1 { lines.append("Overtime: \(duration(over))") }
        } else {
            lines.append("Open-ended session")
        }

        if s.hasMeaningfulSubtasks {
            lines.append("")
            lines.append("Subtasks:")
            for (i, t) in s.subtasks.enumerated() {
                let name = t.name.isEmpty || isPrivate ? "Part \(i + 1)" : t.name
                lines.append("• \(name) — \(duration(s.focused(of: t, at: end)))")
            }
        }

        let reasons = PauseReason.allCases.compactMap { r -> String? in
            let n = s.pauseCount(for: r)
            return n > 0 ? "\(r.title.lowercased()) ×\(n)" : nil
        }
        if !reasons.isEmpty {
            lines.append("")
            lines.append("Pause reasons: \(reasons.joined(separator: ", "))")
        }

        if !s.notes.isEmpty && !isPrivate {
            lines.append("")
            lines.append("Parking lot:")
            for n in s.notes { lines.append("• \(n.text)") }
        }
        lines.append("")
        lines.append("Logged with Hora")
        return lines.joined(separator: "\n")
    }

    /// "1 h 05 min", "12 min", "45 s" — compact and unambiguous in plain text.
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) s" }
        let h = total / 3600, m = (total % 3600) / 60
        return h > 0 ? String(format: "%d h %02d min", h, m) : "\(m) min"
    }
}
