import RabbitEarsAPI
import SwiftUI

extension View {
    /// Reschedule now? once the owner has saved a station or changed what
    /// it plays; either answer ends with `done`.
    public func rescheduleQuestion(
        _ station: Binding<Station?>, _ stations: StationsModel?, done: @escaping () -> Void
    ) -> some View {
        alert(
            StationText.rescheduleQuestion,
            isPresented: Binding(get: { station.wrappedValue != nil }, set: { if !$0 { station.wrappedValue = nil } }),
            presenting: station.wrappedValue
        ) { chosen in
            Button("Now") {
                Task {
                    _ = await stations?.reschedule(chosen.id)
                    done()
                }
            }
            Button("Later", role: .cancel, action: done)
        } message: { _ in
            Text(StationText.rescheduleAnswers)
        }
    }
}
