import SwiftUI

struct PhoneView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var phone: PhoneManager

    var body: some View {
        Group {
            switch phone.state {
            case .searching:
                Instructions(title: "Connect your iPhone with a cable",
                             lines: ["Plug the iPhone into this Mac and unlock it.",
                                     "If the iPhone asks “Trust This Computer?”, tap Trust.",
                                     "If Photos opens an import screen, close it. Don't import from there."])
            case .connecting(let n):
                Instructions(title: "Connecting to \(n)…", lines: ["Keep the iPhone unlocked."], spinner: true)
            case .locked(let n):
                Instructions(title: "Unlock \(n)",
                             lines: ["Unlock the iPhone and tap Trust if it asks.", "Keep it unlocked while PhotoTidy reads it."],
                             spinner: true)
            case .loading(let n, let p):
                VStack(spacing: 12) {
                    Text("Reading photos on \(n)…").font(.title2.bold())
                    ProgressView(value: p).frame(width: 360)
                    Text("Keep the iPhone unlocked. A phone full of photos can take a few minutes.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let msg):
                Instructions(title: "Couldn't read the iPhone", lines: [msg])
            case .ready:
                PhoneReadyView()
            }
        }
        .task { phone.start() }
    }
}

private struct Instructions: View {
    let title: String
    let lines: [String]
    var spinner = false
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "iphone").font(.system(size: 54)).foregroundStyle(.secondary)
            Text(title).font(.title2.bold())
            VStack(alignment: .leading, spacing: 6) {
                ForEach(lines, id: \.self) { Label($0, systemImage: "checkmark.circle").foregroundStyle(.secondary) }
            }
            if spinner { ProgressView().padding(.top, 6) }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PhoneReadyView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var phone: PhoneManager
    @State private var tab: PhoneTab = .removable
    @State private var selected = Set<ObjectIdentifier>()
    @State private var confirm = false
    @State private var result: String?

    var body: some View {
        let list = phone.files(in: tab)
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if lib.sizeProgress != nil {
                        Label("Still reading filenames on the Mac. Matches will improve when that finishes.",
                              systemImage: "hourglass").foregroundStyle(.orange)
                    }
                    RulesCard()
                    Picker("", selection: $tab) {
                        ForEach(PhoneTab.allCases) { t in
                            let l = phone.files(in: t)
                            Text("\(t.rawValue) (\(l.count.formatted()) · \(fmtBytes(l.reduce(0) { $0 + $1.size })))").tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(tabBlurb).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 8)], spacing: 8) {
                        ForEach(list) { f in
                            PhoneThumb(file: f, selected: selected.contains(f.id))
                                .onTapGesture {
                                    if selected.contains(f.id) { selected.remove(f.id) } else { selected.insert(f.id) }
                                }
                        }
                    }
                }
                .padding(20)
            }
            bar(list)
        }
        .onAppear { reclassify() }
        .onChange(of: phone.files.count) { _ in reclassify() }
        .onChange(of: phone.rules) { _ in reclassify() }
        .onChange(of: phone.people != nil) { _ in reclassify() }
        .onChange(of: lib.items.count) { _ in reclassify() }
        .onChange(of: lib.sizeProgress == nil) { _ in reclassify() }
        .onChange(of: tab) { _ in selected.removeAll() }
        .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("OK") { result = nil }
        } message: {
            Text("On the iPhone, open Photos › Albums › Recently Deleted and delete them there to get the space back now.")
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(phone.deviceName).font(.largeTitle.bold())
            Text("\(phone.files.count.formatted()) items · \(fmtBytes(phone.files.reduce(0) { $0 + $1.size }))")
                .foregroundStyle(.secondary)
        }
    }

    private var tabBlurb: String {
        switch tab {
        case .removable: return "These are already in your Mac's library (or you deleted them with PhotoTidy), so you can remove them from the iPhone."
        case .kept: return "Already on the Mac, but your rules keep them on the iPhone."
        case .onlyPhone: return "Not on the Mac. Deleting these loses them, so import any you want to keep with Photos first."
        }
    }

    private func reclassify() { phone.classify(with: lib) }

    private func bar(_ list: [PhoneFile]) -> some View {
        let chosen = list.filter { selected.contains($0.id) }
        let bytes = chosen.reduce(Int64(0)) { $0 + $1.size }
        return HStack(spacing: 10) {
            Button("Select all") { selected = Set(list.map(\.id)) }
            Button("Select none") { selected.removeAll() }.disabled(selected.isEmpty)
            Divider().frame(height: 18)
            Text(chosen.isEmpty ? "Nothing selected" : "\(chosen.count.formatted()) selected · \(fmtBytes(bytes))")
                .monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Button(role: .destructive) { confirm = true } label: {
                Label("Delete from iPhone", systemImage: "iphone.slash")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(chosen.isEmpty)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.bar)
        .confirmationDialog("Delete \(chosen.count.formatted()) items (\(fmtBytes(bytes))) from \(phone.deviceName)?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete from iPhone", role: .destructive) {
                Task {
                    let r = await phone.delete(chosen)
                    selected.subtract(chosen.map(\.id))
                    result = r.stopped
                        ? "Stopped. Removed \(r.removed.formatted()) items; the rest are still on the iPhone."
                        : r.failed == 0
                            ? "Removed \(r.removed.formatted()) items from the iPhone"
                            : "Removed \(r.removed.formatted()) items. \(r.failed.formatted()) couldn't be removed."
                }
            }
        } message: {
            Text(tab == .onlyPhone
                 ? "These are NOT on your Mac. Once deleted from the iPhone, they're gone after 30 days."
                 : "Your Mac's library keeps its copies. Keep the iPhone unlocked until it finishes.")
        }
    }
}

private struct RulesCard: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var open = true

    var body: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $open) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 24) {
                        Toggle("Favourites (hearted on the Mac)", isOn: $phone.rules.favorites)
                        Picker("Recent photos", selection: $phone.rules.recentDays) {
                            Text("Don't keep").tag(0)
                            Text("Last 7 days").tag(7)
                            Text("Last 30 days").tag(30)
                            Text("Last 90 days").tag(90)
                            Text("Last year").tag(365)
                        }
                        .frame(width: 260)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Years taken").font(.headline)
                        ChipGrid(options: phone.phoneYears.map { (String($0), $0) },
                                 isOn: { phone.rules.years.contains($0) },
                                 toggle: { y in
                                     if phone.rules.years.contains(y) { phone.rules.years.remove(y) } else { phone.rules.years.insert(y) }
                                 })
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("People").font(.headline)
                            Button { phone.loadPeople() } label: { Image(systemName: "arrow.clockwise") }
                                .buttonStyle(.borderless).help("Reload names from Photos")
                        }
                        peopleSection
                    }
                }
                .padding(.top, 8)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep on iPhone").font(.headline)
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(6)
        }
    }

    private var summary: String {
        var parts: [String] = []
        if phone.rules.favorites { parts.append("favourites") }
        if phone.rules.recentDays > 0 { parts.append("last \(phone.rules.recentDays) days") }
        if !phone.rules.years.isEmpty { parts.append(phone.rules.years.sorted().map(String.init).joined(separator: ", ")) }
        if !phone.rules.people.isEmpty {
            let named = phone.rules.people.compactMap { phone.people?.byId[$0]?.name }.sorted()
            let unnamed = phone.rules.people.count - named.count
            parts.append((named + (unnamed > 0 ? ["\(unnamed) more \(unnamed == 1 ? "person" : "people")"] : [])).joined(separator: ", "))
        }
        return parts.isEmpty ? "No rules. Everything already on the Mac can be removed." : "Keeping: " + parts.joined(separator: " · ")
    }

    @ViewBuilder private var peopleSection: some View {
        if phone.peopleError == "noAccess" {
            VStack(alignment: .leading, spacing: 6) {
                Text("PhotoTidy needs Full Disk Access to read the names you've given people in Photos.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Open Full Disk Access settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                    Text("Turn on PhotoTidy, then click ↻ above.").font(.caption).foregroundStyle(.secondary)
                }
            }
        } else if let err = phone.peopleError {
            Text("Couldn't read people from Photos: \(err)").foregroundStyle(.secondary)
        } else if let p = phone.people {
            if p.people.isEmpty {
                Text("No people yet. In Photos, open People and confirm the faces you care about, then click ↻.")
                    .foregroundStyle(.secondary)
            } else {
                FacePicker(people: p.people)
                Text("Tap a face to keep that person's photos on the iPhone. These are the \(p.people.count) people you've confirmed in Photos on this Mac\(p.namedCount < p.people.count ? ". Name them in Photos › People to see names here" : ""). Only photos that are also on the Mac can be checked.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

private struct ChipGrid<V: Hashable>: View {
    let options: [(String, V)]
    let isOn: (V) -> Bool
    let toggle: (V) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(options, id: \.1) { label, v in
                let on = isOn(v)
                Button { toggle(v) } label: {
                    HStack(spacing: 4) {
                        if on { Image(systemName: "lock.fill").font(.caption2) }
                        Text(label).lineLimit(1)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(on ? Color.accentColor.opacity(0.9) : Color.secondary.opacity(0.15), in: Capsule())
                    .foregroundStyle(on ? .white : .primary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct PhoneThumb: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var phone: PhoneManager
    let file: PhoneFile
    let selected: Bool
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 3) {
                if let r = file.keepReason { badge("Keep: \(r)", .orange) }
                switch file.place {
                case .onMac: badge("On Mac", .green)
                case .deletedOnMac: badge("Deleted on Mac", .gray)
                case .onlyPhone: badge("Only on iPhone", .red)
                }
            }
            .padding(5)
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 4) {
                if file.isVideo { Image(systemName: "video.fill") }
                Text(file.date?.formatted(date: .abbreviated, time: .omitted) ?? file.name)
                Spacer()
                Text(fmtBytes(file.size))
            }
            .font(.caption2.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
        }
        .overlay(alignment: .topTrailing) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(selected ? Color.accentColor : .white)
                .background(Circle().fill(selected ? .white : .black.opacity(0.3)).padding(2))
                .padding(5)
        }
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 3))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .help(file.name)
        .task(id: file.id) {
            if let id = file.macItemId, let it = lib.item(id) {
                image = await Thumbs.shared.image(for: it.asset, side: 300)
            } else {
                image = await phone.thumbnail(for: file)
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.bold()).lineLimit(1)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(color.opacity(0.9), in: Capsule()).foregroundStyle(.white)
    }
}

private struct FacePicker: View {
    @EnvironmentObject var phone: PhoneManager
    let people: [Person]
    @State private var showAll = false

    var body: some View {
        let shown = showAll ? people : Array(people.prefix(24))
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 10, alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(shown) { p in
                    FaceChip(person: p, on: phone.rules.people.contains(p.id)) {
                        if phone.rules.people.contains(p.id) { phone.rules.people.remove(p.id) } else { phone.rules.people.insert(p.id) }
                    }
                }
            }
            if people.count > 24 {
                Button(showAll ? "Show fewer" : "Show all \(people.count) people") { showAll.toggle() }
                    .buttonStyle(.link)
            }
        }
    }
}

private struct FaceChip: View {
    let person: Person
    let on: Bool
    let toggle: () -> Void
    @State private var image: NSImage?

    var body: some View {
        Button(action: toggle) {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(.quaternary)
                    if let image {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        Image(systemName: "person.fill").font(.title2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(on ? Color.accentColor : .clear, lineWidth: 3))
                .overlay(alignment: .bottomTrailing) {
                    if on {
                        Image(systemName: "lock.circle.fill").font(.title3)
                            .foregroundStyle(.white, Color.accentColor)
                    }
                }
                Text(person.name ?? "\(person.photos.formatted()) photos")
                    .font(.caption).lineLimit(1)
                    .foregroundStyle(person.name == nil ? .secondary : .primary)
            }
            .frame(width: 78)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(person.name.map { "\($0) · \(person.photos.formatted()) photos" } ?? "\(person.photos.formatted()) photos")
        .task(id: person.id) { image = await Thumbs.shared.face(person) }
    }
}
