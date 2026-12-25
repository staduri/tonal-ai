import LilacCore
import SwiftUI

/// Stands in until the Tonal creator is merged. Delete this file then.
struct WorkoutCreatorView: View {
    @Environment(\.dismiss) private var dismiss
    var day: DayKey?

    init(day: DayKey?) { self.day = day }

    var body: some View {
        NavigationStack {
            Text("Creating a workout from a description isn't in this build yet.").foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(Space.edge)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.canvas)
                .navigationTitle("Create a workout").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
