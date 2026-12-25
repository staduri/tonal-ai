import AVFoundation
import LilacCore
import PhotosUI
import SwiftUI

/// Words to look for in Open Food Facts, and what they found if that has been asked already.
struct ProductSearch: Hashable {
    var guess = ProductGuess()
    var found: [ProductMatch]?
    /// Scanned but not found; saved with whatever is picked.
    var barcode: String?
}

/// Finds a product from a photo of the front of its pack. The photo only gives words to search for, never numbers.
struct ProductPhotoPage: View {
    @Environment(AppStore.self) private var store
    var barcode: String?
    var note: String?
    @Binding var path: [FoodStep]
    @State private var photos: [Data] = []
    @State private var guess: ProductGuess?
    @State private var loose: String?
    @State private var ask: String?
    @State private var problem: String?
    @State private var busy = false
    /// A barcode seen in a photo that Open Food Facts didn't have.
    @State private var seen: String?
    @State private var picked: PhotosPickerItem?
    @State private var camera = false
    @State private var noCamera = false
    @State private var addKey = false
    @State private var work: Task<Void, Never>?

    private var canAdd: Bool { photos.count < AI.labelPhotoLimit && !busy }
    private var code: String? { barcode ?? seen }

    var body: some View {
        let _ = store.connectionsVersion
        Form {
            if let note { Text(note) }
            if DeepSeekService.shared.isConnected {
                if !photos.isEmpty { Section { PhotoStrip(photos: photos) } }
                if let ask { Section { Label(ask, systemImage: "camera.viewfinder").foregroundStyle(Color.ink) } header: { Text("One more photo needed") } }
                if let loose {
                    Section {
                        Button("Estimate it instead") {
                            path.append(.review(FoodDraft(name: String(loose.prefix(60))), note: "Set the amount, then tap Estimate from the name. It will be marked as an estimate."))
                        }
                    } header: { Text("No package to look up") } footer: { Text("This looks like \(loose). Without a label, its calories can only be estimated.") }
                }
                Section {
                    if canAdd {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button(photos.isEmpty ? "Take a photo" : "Take another photo", systemImage: "camera") { openCamera() }
                        }
                        PhotosPicker(selection: $picked, matching: .images) { Label(photos.isEmpty ? "Choose a photo" : "Choose another photo", systemImage: "photo") }
                    }
                    if busy { HStack { Text("Finding the product"); Spacer(); ProgressView() } }
                    if !busy, let guess, !guess.searchText.isEmpty {
                        Button("Search for \(guess.searchText)") { start { try await search(guess) } }
                    } else if !busy, problem != nil, !photos.isEmpty {
                        Button("Try again") { start { try await identify(nil) } }
                    }
                    if !photos.isEmpty, !busy { Button("Start over") { (photos, guess, loose, ask, problem, seen) = ([], nil, nil, nil, nil, nil) } }
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let problem { Text(problem).foregroundStyle(Color.rose) }
                        if noCamera { Text("Lilac can't use the camera. Allow it in the Settings app, or choose a photo.").foregroundStyle(Color.rose) }
                        Text("Fill the frame with the front of the pack. DeepSeek gets the photo, without its location, to read the name. Open Food Facts gets only the name, or a barcode if the photo shows one. The photo isn't kept in Lilac.")
                    }
                }
            } else {
                Section {
                    Button("Add a DeepSeek key") { addKey = true }
                } footer: { Text("DeepSeek reads the product's name from your photo. Without a key you can search by name or type the numbers from the label.") }
            }
            Section {
                Button("Search by name instead") { path.append(.matches(ProductSearch(barcode: code))) }
                if DeepSeekService.shared.isConnected { Button("Photograph the label instead") { path.append(.label(known, note: nil)) } }
                Button("Type the numbers myself") { path.append(.review(known, note: nil)) }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("Photograph the product").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $addKey) { DeepSeekSheet() }
        .fullScreenCover(isPresented: $camera) { LabelCamera { add($0) }.ignoresSafeArea() }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                picked = nil
                if let data, let image = UIImage(data: data) { add(image) } else { problem = "Lilac couldn't open that photo." }
            }
        }
        .onDisappear { if !camera { work?.cancel() } }
    }

    private var known: FoodDraft { FoodDraft(name: guess?.foodName ?? "", barcode: code) }

    private func openCamera() {
        Task {
            let ok = await AVCaptureDevice.requestAccess(for: .video)
            (noCamera, camera) = (!ok, ok)
        }
    }

    private func add(_ image: UIImage) {
        guard canAdd, let jpeg = ProductService.labelJPEG(image) else { return }
        photos.append(jpeg)
        start { try await identify(image) }
    }

    private func start(_ job: @escaping () async throws -> Void) {
        guard !busy else { return }
        (busy, problem) = (true, nil)
        work = Task {
            defer { busy = false }
            do { try await job() } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }

    /// Leaves for the next page unless the person has already left this one.
    private func go(_ step: FoodStep) {
        if !Task.isCancelled { path.append(step) }
    }

    /// `image` is the newest photo at full size, or nil when the same photos are being tried again.
    private func identify(_ image: UIImage?) async throws {
        (guess, loose, ask) = (nil, nil, nil)
        // A barcode is exact, so it beats reading the words.
        if let image, let read = await ProductService.shared.barcode(in: image), read != barcode {
            // This can be quicker than the camera takes to close, and a page pushed under it may not show.
            try await Task.sleep(for: .milliseconds(600))
            if barcode == nil, let saved = store.food(barcode: read) {
                return go(.amount(saved))
            }
            do {
                if var d = try await ProductService.shared.lookup(read), d.isComplete, !d.name.isEmpty {
                    d.barcode = barcode ?? read
                    return go(.found(d))
                }
            } catch ServiceError.offline { throw ServiceError.offline } catch is CancellationError { throw CancellationError() } catch {
                // Open Food Facts is having trouble. The words may still get there.
            }
            seen = read
        }
        let reading = try await DeepSeekService.shared.ask(AI.productPrompt(photos: photos.count), photos: photos, parse: AI.parseProduct)
        try Task.checkCancellation()
        switch reading {
        case .package(let g):
            guess = g
            try await search(g)
        case .label(let g):
            guess = g
            go(.label(known, note: nil, photo: photos.last))
        case .loose(let name): loose = name
        case .unclear(let g, let more):
            guess = g
            if photos.count < AI.labelPhotoLimit { ask = more } else { problem = "It still isn't readable. Search by name, or start over." }
        }
    }

    private func search(_ g: ProductGuess) async throws {
        let found = try await ProductService.shared.search(g.searchText)
        try Task.checkCancellation()
        if found.isEmpty {
            go(.label(FoodDraft(name: g.foodName, barcode: code), note: "\(g.foodName) isn't in Open Food Facts. Photograph its label and Lilac will remember it."))
        } else {
            go(.matches(ProductSearch(guess: g, found: found, barcode: code)))
        }
    }
}

/// Up to five products to choose from. Nothing is used until the person picks one.
struct ProductMatchesPage: View {
    @Environment(AppStore.self) private var store
    var search: ProductSearch
    @Binding var path: [FoodStep]
    @State private var words: String
    @State private var found: [ProductMatch]?
    /// The words `found` belongs to.
    @State private var searched: String
    @State private var busy = false
    @State private var problem: String?
    @State private var work: Task<Void, Never>?

    init(search: ProductSearch, path: Binding<[FoodStep]>) {
        self.search = search
        _path = path
        _words = State(initialValue: search.guess.searchText)
        _searched = State(initialValue: search.found == nil ? "" : search.guess.searchText)
        _found = State(initialValue: search.found)
    }

    private var typed: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Brand and product name", text: $words).submitLabel(.search).autocorrectionDisabled().onSubmit(look)
                    Button("Search", action: look).buttonStyle(.borderless).disabled(OpenFoodFacts.searchTerms(words).isEmpty || busy)
                }
                if busy { HStack { Text("Looking it up"); Spacer(); ProgressView() } }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let problem { Text(problem).foregroundStyle(Color.rose) }
                    if found?.isEmpty == true { Text("Nothing in Open Food Facts matches. Try fewer words, or use the label.") }
                    Text("Only these words are sent, to Open Food Facts.")
                }
            }
            if let found, !found.isEmpty {
                Section {
                    ForEach(found) { m in
                        Button { pick(m) } label: { MatchRow(match: m) }.foregroundStyle(Color.ink).disabled(busy)
                    }
                } header: { Text("Which one is it?") } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if !search.guess.size.isEmpty { Text("Your pack says \(search.guess.size).") }
                        Text("Product data and pictures: [Open Food Facts](https://world.openfoodfacts.org), under the Open Database License and CC BY-SA.")
                    }
                }
            }
            Section {
                Button(found?.isEmpty == false ? "None of these, photograph the label" : "Photograph the label instead") { path.append(.label(known, note: nil)) }
                Button("Type the numbers myself") { path.append(.review(known, note: nil)) }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("Find the product").navigationBarTitleDisplayMode(.inline)
        .onDisappear { work?.cancel() }
    }

    private var known: FoodDraft {
        FoodDraft(name: typed == search.guess.searchText ? search.guess.foodName : String(typed.prefix(60)), barcode: search.barcode)
    }

    /// Runs only when asked, never while typing: Open Food Facts allows few searches a minute.
    private func look() {
        let ask = typed
        guard !busy, !OpenFoodFacts.searchTerms(ask).isEmpty, ask != searched else { return }
        start {
            let new = try await ProductService.shared.search(ask)
            (found, searched) = (new, ask)
        }
    }

    private func pick(_ m: ProductMatch) {
        let own = Barcode.normalize(m.code)
        if search.barcode == nil, let own, let saved = store.food(barcode: own) { return path.append(.amount(saved)) }
        start {
            var d = try await ProductService.shared.lookup(m.code) ?? FoodDraft(name: m.name)
            try Task.checkCancellation()
            d.barcode = search.barcode ?? own
            path.append(.found(d))
        }
    }

    private func start(_ job: @escaping () async throws -> Void) {
        guard !busy else { return }
        (busy, problem) = (true, nil)
        work = Task {
            defer { busy = false }
            do { try await job() } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}

private struct MatchRow: View {
    var match: ProductMatch

    private var detail: String { [match.brand, match.size, match.hasCalories ? "" : "needs a label photo"].filter { !$0.isEmpty }.joined(separator: ", ") }

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: match.picture) { $0.resizable().scaledToFit() } placeholder: {
                Image(systemName: "shippingbox").foregroundStyle(Color.muted)
            }
            .frame(width: 56, height: 56)
            .background(Color.lavenderSoft, in: .rect(cornerRadius: 10))
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(match.name)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Color.muted) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
