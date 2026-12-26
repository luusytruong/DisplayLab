import SwiftUI

/// "Keep awake" section of the panel: main switch, session lengths, and two options.
struct KeepAwakeCard: View {
    @ObservedObject var keepAwake: KeepAwake

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: keepAwake.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(keepAwake.isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Keep awake"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Toggle(L("Keep awake"), isOn: Binding(get: { keepAwake.isActive },
                                                      set: { $0 ? keepAwake.start() : keepAwake.stop() }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }

            HStack(spacing: 6) {
                ForEach(KeepAwake.durations, id: \.self) { minutes in
                    Button(chipTitle(minutes)) { keepAwake.start(minutes: minutes) }
                        .buttonStyle(ChipButtonStyle(selected: keepAwake.isActive && keepAwake.duration == minutes))
                        .help(minutes == 0 ? L("Until you turn it off") : L("Keep awake for %@", length(minutes)))
                }
            }

            VStack(spacing: 0) {
                option(L("Keep the display on"), isOn: keepAwake.keepsDisplayOn) { keepAwake.setKeepsDisplayOn($0) }
                    .help(L("Off: the display can still turn off while the Mac keeps working"))
                option(L("Keep running with lid closed"), isOn: keepAwake.worksWithLidClosed) { keepAwake.setWorksWithLidClosed($0) }
                    .help(L("Asks for an admin password the first time. Stops by itself below %@%% battery or if the Mac gets too hot. Don't put it in a bag while this is on.",
                            String(KeepAwake.minimumBattery)))
            }
            .padding(.horizontal, -8)
            .padding(.bottom, -6)

            if let message = keepAwake.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .cardBackground()
    }

    private var status: String {
        guard keepAwake.isActive else { return L("Off") }
        guard let end = keepAwake.endsAt else { return L("Until you turn it off") }
        return L("%@ left · until %@", length(keepAwake.minutesLeft), end.formatted(date: .omitted, time: .shortened))
    }

    private func chipTitle(_ minutes: Int) -> String { minutes == 0 ? "∞" : length(minutes) }

    private func length(_ minutes: Int) -> String {
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return L("%@m", String(rest)) }
        return rest == 0 ? L("%@h", String(hours)) : L("%@h %@m", String(hours), String(rest))
    }

    /// The whole row is clickable, like the rows in the panel's footer.
    private func option(_ title: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Button { set(!isOn) } label: {
            HStack {
                Text(title).font(.system(size: 12))
                Spacer(minLength: 8)
                Toggle(title, isOn: Binding(get: { isOn }, set: set))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }
        }
        .buttonStyle(RowButtonStyle(horizontalPadding: 8, minHeight: 28))
    }
}
