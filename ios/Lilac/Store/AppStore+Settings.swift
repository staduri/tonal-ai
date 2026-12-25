import LilacCore
import SwiftUI

extension AppStore {
    /// Saves one setting onto whatever is stored now, so a screen left open never writes back old values.
    func scheduled<T: Equatable>(_ path: WritableKeyPath<Schedule, T>) -> Binding<T> {
        Binding(get: { self.schedule[keyPath: path] }, set: {
            var new = self.schedule
            new[keyPath: path] = $0
            if new != self.schedule { self.setSchedule(new) }
        })
    }
}
