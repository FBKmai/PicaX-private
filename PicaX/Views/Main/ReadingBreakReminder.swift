import SwiftUI

/// Accumulates only intervals in which the reader has content on screen.
/// Use system uptime rather than the wall clock so changing time zones is harmless.
nonisolated struct ReadingBreakClock {
    static let options = [0, 15, 30, 45, 60]
    private(set) var minutes = 0
    private var accumulated: TimeInterval = 0
    private var start: TimeInterval?

    mutating func update(minutes newValue: Int, reading: Bool, now: TimeInterval) {
        let interval = Self.options.contains(newValue) ? newValue : 0
        if minutes != interval {
            minutes = interval
            accumulated = 0
        } else if let start {
            accumulated += max(0, now - start)
        }
        start = reading && minutes > 0 ? now : nil
    }

    func remaining(at now: TimeInterval) -> TimeInterval? {
        guard let start else { return nil }
        return max(0, Double(minutes * 60) - accumulated - max(0, now - start))
    }

    mutating func consumeReminder(at now: TimeInterval) -> Bool {
        guard remaining(at: now) == 0 else { return false }
        accumulated = 0
        start = now
        return true
    }
}

struct ReadingBreakPicker: View {
    @AppStorage(ReaderSettingsKey.readingBreakMinutes) private var minutes = 0

    var body: some View {
        Picker(selection: $minutes) {
            ForEach(ReadingBreakClock.options, id: \.self) { interval in
                Text(interval == 0 ? "关闭" : "每 \(interval) 分钟").tag(interval)
            }
        } label: {
            Label("休息提醒", systemImage: "eyes")
        }
        .pickerStyle(.menu)
    }
}

struct ReadingBreakReminder: ViewModifier {
    let isReading: Bool
    let onBreak: (Int) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ReaderSettingsKey.readingBreakMinutes) private var minutes = 0
    @State private var clock = ReadingBreakClock()

    private struct Schedule: Equatable {
        let minutes: Int
        let active: Bool
    }

    func body(content: Content) -> some View {
        let schedule = Schedule(minutes: minutes, active: isReading && scenePhase == .active)
        return content
            .task(id: schedule) { @MainActor in
                guard !Task.isCancelled else { return }
                clock.update(minutes: schedule.minutes, reading: schedule.active, now: ProcessInfo.processInfo.systemUptime)
                while let delay = clock.remaining(at: ProcessInfo.processInfo.systemUptime) {
                    do {
                        try await Task.sleep(nanoseconds: UInt64(max(0.05, delay) * 1_000_000_000))
                    } catch { return }
                    guard !Task.isCancelled, scenePhase == .active, minutes == schedule.minutes else { return }
                    if clock.consumeReminder(at: ProcessInfo.processInfo.systemUptime) { onBreak(minutes) }
                }
            }
            .onDisappear {
                clock.update(minutes: minutes, reading: false, now: ProcessInfo.processInfo.systemUptime)
            }
    }
}
