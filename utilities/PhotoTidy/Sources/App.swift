import SwiftUI
import Photos

@main
struct PhotoTidyApp: App {
    @StateObject private var lib = Library()
    @StateObject private var phone = PhoneManager()

    var body: some Scene {
        WindowGroup("PhotoTidy") {
            RootView()
                .environmentObject(lib)
                .environmentObject(phone)
                .frame(minWidth: 1050, minHeight: 680)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var phone: PhoneManager

    var body: some View {
        Group {
            if lib.authorized {
                MainView()
            } else {
                AccessView()
            }
        }
        .task { await lib.start() }
        .overlay {
            if let msg = lib.busy ?? phone.busy {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    VStack(spacing: 14) {
                        Text(msg).font(.headline)
                        if let p = lib.busyProgress ?? phone.busyProgress { ProgressView(value: p).frame(width: 320) } else { ProgressView() }
                        if let detail = phone.busyDetail, lib.busy == nil {
                            Text(detail).monospacedDigit().foregroundStyle(.secondary)
                        }
                        if phone.canStop && lib.busy == nil {
                            Button("Stop") { phone.requestStop() }
                                .help("Finish the current small batch, then stop. Nothing already removed is undone.")
                        }
                    }
                    .padding(28)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { lib.errorMessage != nil },
                                                            set: { if !$0 { lib.errorMessage = nil } })) {
            Button("OK") { lib.errorMessage = nil }
        } message: { Text(lib.errorMessage ?? "") }
    }
}

struct AccessView: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 56)).foregroundStyle(.secondary)
            Text("PhotoTidy needs access to your Photos library").font(.title2.bold())
            Text("Everything stays on this Mac. Nothing is deleted unless you choose it and confirm.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            if lib.denied {
                Button("Open Privacy Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!)
                }
                .buttonStyle(.borderedProminent)
                Text("Turn on PhotoTidy under Privacy & Security › Photos, choose Full Access, then reopen the app.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MainView: View {
    @EnvironmentObject var lib: Library
    @State private var nav: Nav? = .overview

    var body: some View {
        NavigationSplitView {
            List(selection: $nav) {
                Section {
                    Label("Overview", systemImage: "chart.pie").tag(Nav.overview)
                    Label("iPhone (cable)", systemImage: "iphone").tag(Nav.phone)
                }
                Section("Free up space") {
                    ForEach(Category.allCases) { cat in
                        SidebarRow(title: cat.title, icon: cat.icon, info: sidebarInfo(cat))
                            .tag(Nav.cat(cat))
                    }
                }
                Section("By year") {
                    ForEach(lib.years, id: \.self) { y in
                        let list = lib.items(year: y)
                        SidebarRow(title: String(y), icon: "calendar",
                                   info: fmtBytes(list.reduce(0) { $0 + $1.bytes }))
                            .tag(Nav.year(y))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 260)
        } detail: {
            switch nav ?? .overview {
            case .overview:
                OverviewView(nav: $nav)
            case .phone:
                PhoneView()
            case .cat(.similar):
                SimilarView()
            case .cat(let c):
                AssetGridView(title: c.title, blurb: c.blurb, source: { lib.items(for: c) }, category: c)
                    .id(c.rawValue)
            case .year(let y):
                AssetGridView(title: String(y), blurb: "Everything from \(y). Good for saving a whole year to an external drive.",
                              source: { lib.items(year: y) }, category: nil, defaultSort: .date)
                    .id("y\(y)")
            }
        }
        .toolbar {
            ToolbarItem {
                Button { Task { await lib.reload() } } label: { Label("Reload", systemImage: "arrow.clockwise") }
                    .help("Reload the library from Photos")
            }
        }
    }

    private func sidebarInfo(_ c: Category) -> String {
        if c.needsDeepScan && lib.lastScan == nil { return "scan" }
        let r = lib.reclaimable(c)
        return r.count == 0 ? "–" : fmtBytes(r.bytes)
    }
}

struct SidebarRow: View {
    let title: String, icon: String, info: String
    var body: some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text(info).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}
