import Charts
import Foundation
import SwiftUI

@main
struct TrackerApp: App {
    var body: some Scene {
        WindowGroup {
            TrackerView()
        }
    }
}

private struct TrackerView: View {
    @StateObject private var tracker = AccessoryTracker()

    var body: some View {
        NavigationStack {
            List {
                Section("Connection") {
                    Text(tracker.status)
                    if tracker.active || tracker.scanning {
                        Button("Stop", role: .destructive, action: tracker.stop)
                    } else {
                        Button("Scan for Accessories", action: tracker.scan)
                    }
                }

                if tracker.scanning && !tracker.accessories.isEmpty {
                    Section("Nearby Accessories") {
                        ForEach(tracker.accessories) { accessory in
                            Button(accessory.name) { tracker.connect(to: accessory) }
                        }
                    }
                }

                if let reading = tracker.reading {
                    Section("Live Distance") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(Measurement(value: Double(reading.distance), unit: UnitLength.meters),
                                 format: .measurement(width: .abbreviated, usage: .asProvided,
                                                      numberFormatStyle: .number.precision(.fractionLength(2))))
                                .font(.largeTitle.bold().monospacedDigit())
                            Text(zone(for: reading.distance))
                                .font(.headline)
                        }
                        .accessibilityElement(children: .combine)

                        if let direction = reading.direction,
                           direction.x.isFinite, direction.y.isFinite, direction.z.isFinite {
                            let azimuth = atan2(direction.x, -direction.z) * 180 / .pi
                            let elevation = atan2(direction.y, hypot(direction.x, direction.z)) * 180 / .pi
                            LabeledContent("Azimuth", value: azimuth.formatted(.number.precision(.fractionLength(0))) + "°")
                            LabeledContent("Elevation", value: elevation.formatted(.number.precision(.fractionLength(0))) + "°")
                        }
                    }

                    if tracker.history.count > 1 {
                        Section("Recent Distance") {
                            Chart {
                                ForEach(tracker.history.indices, id: \.self) { index in
                                    LineMark(
                                        x: .value("Sample", index),
                                        y: .value("Distance (m)", tracker.history[index])
                                    )
                                }
                            }
                            .chartXAxis(.hidden)
                            .chartYAxisLabel("Meters")
                            .frame(height: 140)
                        }
                    }
                }
            }
            .navigationTitle("UWB Proximity Tracker")
        }
    }

    private func zone(for distance: Float) -> String {
        if distance < 1 { return "Immediate" }
        if distance <= 3 { return "Near" }
        return "Far"
    }
}
