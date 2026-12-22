import SwiftUI

@main
struct VEINApp: App {
    @StateObject private var engine = SmartAudioEngine()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(engine)
                .preferredColorScheme(.dark)
        }
    }
}
