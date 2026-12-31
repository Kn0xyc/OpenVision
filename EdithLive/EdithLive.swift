import ActivityKit
import AppIntents
import WidgetKit
import SwiftUI

@main
struct EdithLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: EdithActivity.self) { context in
            HStack(spacing: 14) {
                Image(systemName: "waveform.circle.fill").font(.largeTitle).foregroundStyle(.mint)
                VStack(alignment: .leading) {
                    Text("Édith").font(.headline)
                    Text(context.isStale ? "Ouvre Édith pour vérifier la session" : context.state.status)
                        .font(.subheadline)
                    Text(context.attributes.started, style: .timer).monospacedDigit().font(.caption)
                }
                Spacer()
                Button(intent: EdithStopIntent()) {
                    Text("Arrêter").font(.caption.weight(.semibold))
                }
                .tint(.red)
            }
            .padding().foregroundStyle(.white).activityBackgroundTint(.black)
        } dynamicIsland: { context in
            DynamicIsland(expanded: {
                DynamicIslandExpandedRegion(.leading) { Label("Édith", systemImage: "waveform") }
                DynamicIslandExpandedRegion(.trailing) { Text(context.attributes.started, style: .timer) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.isStale ? "Vérifie la session" : context.state.status)
                        Spacer()
                        Button(intent: EdithStopIntent()) { Text("Arrêter") }.tint(.red)
                    }
                }
            }, compactLeading: { Image(systemName: "waveform").foregroundStyle(.mint) },
               compactTrailing: { Text(context.attributes.started, style: .timer).monospacedDigit() },
               minimal: { Image(systemName: "waveform") })
        }
    }
}
