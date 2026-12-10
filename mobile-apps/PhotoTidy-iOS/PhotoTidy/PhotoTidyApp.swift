import SwiftUI
import Photos

@main
struct PhotoTidyApp: App {
    @StateObject private var lib = Library()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(lib)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        Group {
            if lib.authorized { HomeView() } else { AccessView() }
        }
        .task { await lib.start() }
        .alert("Something went wrong", isPresented: Binding(get: { lib.errorMessage != nil },
                                                            set: { if !$0 { lib.errorMessage = nil } })) {
            Button("OK") { lib.errorMessage = nil }
        } message: { Text(lib.errorMessage ?? "") }
    }
}

struct AccessView: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 60)).foregroundStyle(.tint)
            Text("PhotoTidy needs your photos").font(.title2.bold())
            Text("It looks for big videos, duplicates, blurry shots and screenshots so you can free up space. Everything stays on your iPhone, and nothing is deleted unless you choose it.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if lib.denied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
                Text("Tap Photos and choose Full Access.").font(.footnote).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .padding(32)
    }
}
