import AVFoundation
import LilacCore
import PhotosUI
import SwiftUI
import VisionKit

/// Every way to add a food is a page in one stack, so no sheet has to open while a camera or picker is closing.
enum FoodStep: Hashable {
    case scan
    /// `photo` is one that already shows the label, so it isn't asked for again.
    case label(FoodDraft, note: String?, photo: Data? = nil)
    /// `barcode` was scanned but not found; whatever this leads to is saved under it.
    case product(barcode: String?, note: String?)
    case matches(ProductSearch)
    case review(FoodDraft, note: String?)
    case edit(Food)
    /// `start` is an amount already chosen, which the page changes instead of adding.
    case amount(Food, start: Double? = nil)
}

extension FoodStep {
    /// Where an Open Food Facts entry leads: to the review when it has every number, otherwise to the label.
    static func found(_ d: FoodDraft) -> FoodStep {
        if d.isComplete, !d.name.isEmpty { return .review(d, note: "From Open Food Facts, which anyone can edit. Check it against the pack.") }
        return .label(FoodDraft(name: d.name, barcode: d.barcode), note: d.missing.isEmpty && d.looksWrong
            ? "The numbers in Open Food Facts don't add up. Photograph the label instead."
            : "Open Food Facts doesn't have everything for this one. Photograph the label to fill it in.")
    }
}

extension View {
    /// `done` gets the food and how much of it. The food itself is saved for next time.
    func foodSteps(_ path: Binding<[FoodStep]>, done: @escaping (Food, Double) -> Void) -> some View {
        navigationDestination(for: FoodStep.self) { FoodStepView(step: $0, path: path, done: done) }
    }
}

private struct FoodStepView: View {
    @Environment(AppStore.self) private var store
    var step: FoodStep
    @Binding var path: [FoodStep]
    var done: (Food, Double) -> Void

    var body: some View {
        switch step {
        case .scan: BarcodePage(path: $path)
        case .label(let draft, let note, let photo): LabelPage(known: draft, note: note, photo: photo, path: $path)
        case .product(let barcode, let note): ProductPhotoPage(barcode: barcode, note: note, path: $path)
        case .matches(let search): ProductMatchesPage(search: search, path: $path)
        case .review(let draft, let note):
            FoodForm(draft: draft, note: note) { food in
                store.addFood(food)
                path = [.amount(food)]
            }
        case .edit(let food):
            FoodForm(draft: FoodDraft(food), id: food.id) { changed in
                store.addFood(changed)
                path = []
            }
        case .amount(let food, let start): AmountPage(food: food, start: start) { done(food, $0) }
        }
    }
}

// MARK: Barcode

private struct BarcodePage: View {
    @Environment(AppStore.self) private var store
    @Binding var path: [FoodStep]
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var visible = false
    @State private var typed = ""
    @State private var photo: PhotosPickerItem?
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        CardForm {
            if DataScannerViewController.isSupported {
                Section {
                    switch access {
                    case .authorized:
                        // Taken off screen while another page is open, so the camera stops.
                        Group { if visible { BarcodeCamera { look(up: $0) } } else { Color.black } }
                            .frame(height: 280).listRowInsets(.init())
                            .overlay { if busy { ProgressView().controlSize(.large).tint(.white) } }
                            .accessibilityLabel("Camera, looking for a barcode")
                    case .notDetermined: ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    default:
                        Text("Lilac can't use the camera.")
                        Button("Allow it in Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                    }
                } footer: { Text("Hold the barcode inside the frame.") }
            }
            Section {
                HStack {
                    TextField("Barcode number", text: $typed).keyboardType(.numberPad)
                    Button("Look up") { look(up: typed) }.buttonStyle(.borderless).disabled(typed.isEmpty || busy)
                }
                PhotosPicker("Use a photo of the barcode", selection: $photo, matching: .images).disabled(busy)
                Button("Photograph the pack instead") { path.append(.product(barcode: nil, note: nil)) }
                Button("Photograph the label instead") { path.append(.label(FoodDraft(), note: nil)) }
                if busy { HStack { Text("Looking it up"); Spacer(); ProgressView() } }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let problem { Text(problem).foregroundStyle(Color.rose) }
                    Text("Only the barcode number is sent, to Open Food Facts.")
                }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("Scan a barcode").navigationBarTitleDisplayMode(.inline)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task { if access == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video); access = AVCaptureDevice.authorizationStatus(for: .video) } }
        .onChange(of: photo) { _, item in
            if let item { read(item) }
        }
    }

    private func read(_ item: PhotosPickerItem) {
        busy = true
        problem = nil
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            photo = nil
            guard let data else { (busy, problem) = (false, "Lilac couldn't open that photo."); return }
            let code = await ProductService.shared.barcode(in: data)
            busy = false
            if let code { look(up: code) } else { problem = "No barcode found in that photo. Try one that's closer and in focus, type the number, or photograph the pack." }
        }
    }

    private func look(up raw: String) {
        guard !busy, visible, path.last == .scan else { return }
        guard let code = Barcode.normalize(raw) else {
            problem = "That isn't a complete barcode number. Check the digits."
            return
        }
        if let known = store.food(barcode: code) {
            path.append(.amount(known))
            return
        }
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                let found = try await ProductService.shared.lookup(code)
                // They may have gone back while it was loading.
                guard visible else { return }
                path.append(found.map(FoodStep.found) ?? .product(barcode: code, note: "This barcode isn't in Open Food Facts yet. Find the product by its name or label and Lilac will know the barcode next time."))
            } catch is CancellationError {} catch {
                // Kept in the field, so Look up tries again without another scan.
                (typed, problem) = (code, error.localizedDescription)
            }
        }
    }
}

private struct BarcodeCamera: UIViewControllerRepresentable {
    var found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce])], qualityLevel: .balanced,
                                          recognizesMultipleItems: false, isHighlightingEnabled: true)
        v.delegate = context.coordinator
        return v
    }
    func updateUIViewController(_ v: DataScannerViewController, context: Context) {
        context.coordinator.found = found
        if !v.isScanning { try? v.startScanning() }
    }
    static func dismantleUIViewController(_ v: DataScannerViewController, coordinator: Coordinator) { v.stopScanning() }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var found: (String) -> Void
        init(found: @escaping (String) -> Void) { self.found = found }
        func dataScanner(_ s: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let b) in added {
                // A half-read code is ignored; the next frame usually gets it.
                if let raw = b.payloadStringValue, Barcode.normalize(raw) != nil { return found(raw) }
            }
        }
    }
}

// MARK: Label

/// Collects photos of one package until every number is readable, and asks for the next one when something isn't.
private struct LabelPage: View {
    @Environment(AppStore.self) private var store
    var known: FoodDraft
    var note: String?
    var photo: Data?
    @Binding var path: [FoodStep]
    @State private var usedPhoto = false
    @State private var photos: [Data] = []
    @State private var draft: FoodDraft?
    @State private var ask: String?
    @State private var problem: String?
    @State private var busy = false
    @State private var picked: PhotosPickerItem?
    @State private var camera = false
    @State private var noCamera = false
    @State private var reading: Task<Void, Never>?

    private var canAdd: Bool { photos.count < AI.labelPhotoLimit && !busy }

    var body: some View {
        let _ = store.connectionsVersion
        CardForm {
            if let note { Text(note) }
            if DeepSeekService.shared.isConnected {
                if !photos.isEmpty { Section { PhotoStrip(photos: photos) } }
                if let ask { Section { Label(ask, systemImage: "camera.viewfinder").foregroundStyle(Color.ink) } header: { Text("One more photo needed") } }
                Section {
                    if canAdd {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button(photos.isEmpty ? "Take a photo" : "Take another photo", systemImage: "camera") { openCamera() }
                        }
                        PhotosPicker(selection: $picked, matching: .images) { Label(photos.isEmpty ? "Choose a photo" : "Choose another photo", systemImage: "photo") }
                    }
                    if busy { HStack { Text("Reading the label"); Spacer(); ProgressView() } }
                    if problem != nil, !busy, !photos.isEmpty { Button("Try again") { read() } }
                    if !photos.isEmpty, !busy { Button("Start over") { (photos, draft, ask, problem) = ([], nil, nil, nil) } }
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let problem { Text(problem).foregroundStyle(Color.rose) }
                        if noCamera { Text("Lilac can't use the camera. Allow it in the Settings app, or choose a photo.").foregroundStyle(Color.rose) }
                        Text("Fill the frame with the nutrition table and avoid glare. The photo goes to DeepSeek to be read, without its location, and isn't kept in Lilac.")
                    }
                }
            } else {
                Text("This copy of Lilac can't read photos. Type the numbers instead.")
            }
            Section {
                Button(draft == nil ? "Type the numbers myself" : "Fill in the rest myself") { path.append(.review(merged, note: nil)) }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("Photograph the label").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $camera) { LabelCamera { add($0) }.ignoresSafeArea() }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                picked = nil
                if let data, let image = UIImage(data: data) { add(image) } else { problem = "Lilac couldn't open that photo." }
            }
        }
        .onAppear {
            guard let photo, !usedPhoto, DeepSeekService.shared.isConnected else { return }
            usedPhoto = true
            photos = [photo]
            read()
        }
        .onDisappear { if !camera { reading?.cancel() } }
    }

    /// The label wins on numbers: mixing two sources could pair a serving size with the wrong calories.
    private var merged: FoodDraft {
        var d = draft ?? known
        if d.name.isEmpty { d.name = known.name }
        d.barcode = known.barcode
        return d
    }

    private func openCamera() {
        Task {
            let ok = await AVCaptureDevice.requestAccess(for: .video)
            (noCamera, camera) = (!ok, ok)
        }
    }

    private func add(_ image: UIImage) {
        guard canAdd, let jpeg = ProductService.labelJPEG(image) else { return }
        photos.append(jpeg)
        read()
    }

    private func read() {
        (busy, problem, ask) = (true, nil, nil)
        reading = Task {
            defer { busy = false }
            do {
                let r = try await DeepSeekService.shared.ask(AI.labelPrompt(photos: photos.count), photos: photos, parse: AI.parseLabel)
                guard !Task.isCancelled else { return }
                draft = r.draft
                if let more = r.ask {
                    if photos.count < AI.labelPhotoLimit { ask = more } else { problem = "Some of it still isn't readable. Fill in the rest yourself, or start over." }
                } else {
                    path.append(.review(merged, note: "Read from your photo. Check it against the pack."))
                }
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}

struct PhotoStrip: View {
    var photos: [Data]
    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(photos.enumerated()), id: \.offset) { i, data in
                if let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 8)).accessibilityLabel("Photo \(i + 1)")
                }
            }
        }
    }
}

struct LabelCamera: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    var taken: (UIImage) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let v = UIImagePickerController()
        v.sourceType = .camera
        v.delegate = context.coordinator
        return v
    }
    func updateUIViewController(_ v: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: LabelCamera
        init(_ parent: LabelCamera) { self.parent = parent }
        func imagePickerController(_ p: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.dismiss()
            if let image = info[.originalImage] as? UIImage { parent.taken(image) }
        }
        func imagePickerControllerDidCancel(_ p: UIImagePickerController) { parent.dismiss() }
    }
}

// MARK: Review and amount

/// The last look before a food is saved, however it was found. Blank fields are ones nobody could read.
struct FoodForm: View {
    @Environment(AppStore.self) private var store
    var note: String?
    var save: (Food) -> Void
    private let id: UUID
    @State private var draft: FoodDraft
    @State private var busy = false
    /// The calories DeepSeek gave. Typing over them makes the food the person's own numbers.
    @State private var guessed: Double?
    @State private var problem: String?

    init(draft: FoodDraft, id: UUID = UUID(), note: String? = nil, save: @escaping (Food) -> Void) {
        self.note = note
        self.save = save
        self.id = id
        var d = draft
        // Nothing known yet: 100 g is how most labels are written.
        if d.quantity == nil, d.kcal == nil { d.quantity = 100 }
        _draft = State(initialValue: d)
        _guessed = State(initialValue: d.estimated ? d.kcal : nil)
    }

    private var estimated: Bool { guessed != nil && draft.kcal == guessed }

    private var name: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let _ = store.connectionsVersion
        CardForm {
            if let note { Text(note).font(.small).foregroundStyle(Color.muted) }
            TextField("Name", text: $draft.name)
            Picker("Measured in", selection: $draft.unit) { Text("grams").tag("g"); Text("pieces").tag("pc"); Text("ml").tag("ml") }
            Section {
                OptionalNumber(title: "For this amount", unit: draft.unit, value: $draft.quantity)
                OptionalNumber(title: "Calories", unit: "kcal", value: $draft.kcal)
                OptionalNumber(title: "Protein", unit: "g", value: $draft.protein)
                OptionalNumber(title: "Carbs", unit: "g", value: $draft.carbs)
                OptionalNumber(title: "Fat", unit: "g", value: $draft.fat)
                if draft.kcal == nil, DeepSeekService.shared.isConnected {
                    Button { estimate() } label: { HStack { Text(busy ? "Estimating" : "Estimate from the name"); if busy { Spacer(); ProgressView() } } }
                        .disabled(name.isEmpty || busy)
                }
            } header: { Text(estimated ? "Estimate, check it" : "Nutrition") } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let problem { Text(problem).foregroundStyle(Color.rose) }
                    if draft.looksWrong { Text("The calories don't match the protein, carbs and fat. Check for a wrong digit.").foregroundStyle(Color.rose) }
                    if draft.kcal != nil, draft.protein == nil || draft.carbs == nil || draft.fat == nil { Text("Protein, carbs or fat left blank count as 0.") }
                    if note?.contains("Open Food Facts") == true { Text("Product data: [Open Food Facts](https://world.openfoodfacts.org), under the Open Database License.") }
                }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle(name.isEmpty ? "New food" : name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    save(Food(id: id, name: name, quantity: draft.quantity ?? 100, unit: draft.unit,
                              macros: Macros(kcal: draft.kcal ?? 0, protein: draft.protein ?? 0, carbs: draft.carbs ?? 0, fat: draft.fat ?? 0), barcode: draft.barcode, estimated: estimated ? true : nil))
                }
                .disabled(name.isEmpty || draft.kcal == nil || (draft.quantity ?? 0) <= 0 || busy)
            }
        }
    }

    private func estimate() {
        let quantity = draft.quantity.flatMap { $0 > 0 ? $0 : nil } ?? 100
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                let foods = try await DeepSeekService.shared.ask(AI.extrasPrompt("\(amount(quantity, draft.unit)) \(name)"), parse: AI.parseExtras)
                guard !foods.isEmpty else { return problem = "DeepSeek didn't recognise that food. Try a plainer name." }
                let m = foods.map(\.macros).total
                draft.quantity = quantity
                (draft.kcal, draft.protein, draft.carbs, draft.fat) = (m.kcal, m.protein, m.carbs, m.fat)
                guessed = m.kcal
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}

private struct AmountPage: View {
    var food: Food
    var add: (Double) -> Void
    @State private var value: Double?
    @State private var isAdded = false
    @FocusState private var typing: Bool

    private let changing: Bool

    init(food: Food, start: Double? = nil, add: @escaping (Double) -> Void) {
        self.food = food
        self.add = add
        changing = start != nil
        _value = State(initialValue: start ?? food.quantity)
    }

    var body: some View {
        CardForm {
            OptionalNumber(title: "Amount", unit: food.unit, value: $value).focused($typing)
            if let value { LabeledContent(food.estimated == true ? "Calories, estimated" : "Calories", value: kcal(food.macros(for: value).kcal)) }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle(food.name).navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(changing ? "Use this amount" : "Add") {
                guard let value, !isAdded else { return }
                isAdded = true
                add(value)
            }
            .buttonStyle(FilledButton()).disabled((value ?? 0) <= 0).padding(Space.edge)
        }
        .onAppear { typing = true }
    }
}
