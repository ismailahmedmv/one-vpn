import ActivityKit
import SwiftUI
import WidgetKit

@main
struct OneVPNWidgetsBundle: WidgetBundle {
    var body: some Widget {
        OneVPNLiveActivity()
    }
}

struct OneVPNLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OneVPNActivityAttributes.self) { context in
            // Lock Screen / Banner Live Activity
            HStack(spacing: 12) {
                Image(systemName: symbol(for: context.state))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint(for: context.state))
                    .frame(width: 34, height: 34)
                    .background(tint(for: context.state).opacity(0.16), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.modeLabel)
                        .font(.headline)
                    Text(context.state.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if let startedAt = context.state.startedAt, context.state.isConnected {
                    Text(startedAt, style: .timer)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(tint(for: context.state))
                } else {
                    Text(context.state.isConnected ? "ON" : "…")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tint(for: context.state))
                }
            }
            .padding(14)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: symbol(for: context.state))
                            .foregroundStyle(tint(for: context.state))
                        Text(context.state.modeLabel)
                            .font(.subheadline.weight(.semibold))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let startedAt = context.state.startedAt, context.state.isConnected {
                        Text(startedAt, style: .timer)
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(tint(for: context.state))
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.state.routeName)
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text(context.state.statusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: symbol(for: context.state))
                    .foregroundStyle(tint(for: context.state))
            } compactTrailing: {
                if let startedAt = context.state.startedAt, context.state.isConnected {
                    Text(startedAt, style: .timer)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .frame(maxWidth: 42)
                } else {
                    Text(context.state.isDnsOnly ? "DNS" : "ON")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint(for: context.state))
                }
            } minimal: {
                Image(systemName: symbol(for: context.state))
                    .foregroundStyle(tint(for: context.state))
            }
            .keylineTint(tint(for: context.state))
        }
    }

    private func symbol(for state: OneVPNActivityAttributes.ContentState) -> String {
        if state.isDnsOnly { return "lock.icloud.fill" }
        if state.isFullSpeed { return "bolt.fill" }
        return "shield.lefthalf.filled"
    }

    private func tint(for state: OneVPNActivityAttributes.ContentState) -> Color {
        if !state.isConnected { return .orange }
        if state.isDnsOnly { return .orange }
        if state.isFullSpeed { return Color(red: 0.14, green: 0.66, blue: 0.99) }
        return Color(red: 0.19, green: 0.82, blue: 0.50)
    }
}
