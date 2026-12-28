@preconcurrency import AVFoundation
import LilacCore
import PhotosUI
import SwiftUI

private let photoPromise = "Photos stay on this iPhone, encrypted. They aren't in Lilac's backups or your iPhone's backup, so deleting Lilac or losing this iPhone loses them for good."

// MARK: In the measurement form

/// New photos are only in `photos` until the form is saved, so Cancel leaves nothing behind.
struct MeasurePhotosSection: View {
    @Environment(\.dynamicTypeSize) private var textSize
    var measurement: UUID
    @Binding var photos: [PhotoAngle: Data]
    @State private var open: Page?

    private enum Page: Identifiable {
        case capture(PhotoAngle), viewer(PhotoFile)
        var id: String {
            switch self {
            case .capture(let a): "capture \(a.id)"
            case .viewer(let f): f.id.uuidString
            }
        }
    }

    var body: some View {
        let saved = PhotoStore.shared.current(measurement)
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        Section {
            layout { ForEach(PhotoAngle.all) { tile($0, saved: saved[$0]) } }
                .padding(.vertical, 8)
                .shieldsScreen()
                .fullScreenCover(item: $open) { page in
                    switch page {
                    case .capture(let angle): PhotoCaptureView(angle: angle, shot: photos[angle]) { photos[angle] = $0 }
                    case .viewer(let photo): PhotoViewer(start: photo)
                    }
                }
        } header: { Text("Photos") } footer: { Text(photoPromise) }
    }

    @ViewBuilder private func tile(_ angle: PhotoAngle, saved: PhotoFile?) -> some View {
        if let data = photos[angle], let image = UIImage(data: data) {
            Button { open = .capture(angle) } label: {
                Color.clear.frame(maxWidth: .infinity).frame(height: 120)
                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                    .clipShape(.rect(cornerRadius: 16)).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(angle.name) photo, not saved yet")
        } else if let saved {
            Menu {
                Button("View", systemImage: "eye") { open = .viewer(saved) }
                Button("Replace", systemImage: "camera") { open = .capture(angle) }
            } label: { face(angle.name, "lock.fill", "Saved") }
            .buttonStyle(.plain)
            .accessibilityLabel("\(angle.name) photo, saved")
        } else {
            Button { open = .capture(angle) } label: { face(angle.name, "camera", "Add") }
                .buttonStyle(.plain)
                .accessibilityLabel("Add a \(angle.name.lowercased()) photo")
        }
    }

    private func face(_ name: String, _ icon: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.heading).foregroundStyle(Color.lavender)
            Text(name).font(.strong).foregroundStyle(Color.ink)
            Text(detail).font(.small).foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(Color.lavenderSoft, in: .rect(cornerRadius: 16))
        .contentShape(.rect)
    }
}

/// How many photos a measurement has, for its row on Progress. The photos themselves stay behind the lock.
struct PhotoCountLine: View {
    var measurement: UUID
    var body: some View {
        let n = PhotoStore.shared.current(measurement).count
        if n > 0 { Label(n == 1 ? "1 photo" : "\(n) photos", systemImage: "lock.fill").font(.small).foregroundStyle(Color.muted) }
    }
}

/// The way in from Progress. Also reaches photos whose measurement was replaced by a restored backup.
struct ProgressPhotosCard: View {
    @State private var open = false
    var body: some View {
        let photos = PhotoStore.shared.photos
        if !photos.isEmpty || open {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Photos")
                Card {
                    VStack(alignment: .leading, spacing: 16) {
                        Button("View and compare photos", systemImage: "lock.fill") { open = true }.buttonStyle(SoftButton())
                        Text(photoPromise).font(.small).foregroundStyle(Color.muted)
                    }
                }
            }
            .fullScreenCover(isPresented: $open) { PhotoViewer(start: nil) }
        }
    }
}

// MARK: Viewing and comparing

struct PhotoViewer: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var start: PhotoFile?
    @State private var lock: PhotoLock.Answer = .closed
    @State private var asking = false
    @State private var angle = PhotoAngle.front
    @State private var main: UUID?
    @State private var other: UUID?
    @State private var comparing = false
    @State private var deleting = false
    @State private var problem: String?

    private var angles: [PhotoAngle] {
        let used = Set(PhotoStore.shared.photos.map(\.angle))
        return PhotoAngle.all.filter(used.contains) + used.subtracting(PhotoAngle.all).sorted { $0.id < $1.id }
    }
    private var files: [PhotoFile] { PhotoStore.shared.photos.filter { $0.angle == angle } }
    private var shown: PhotoFile? { files.first { $0.id == main } ?? files.first }
    /// Unless another is picked, the oldest: the longest span to look back over.
    private var earlier: PhotoFile? { files.first { $0.id == other && $0.id != shown?.id } ?? files.last { $0.id != shown?.id } }

    var body: some View {
        NavigationStack {
            Group { if lock == .closed { locked } else { content } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.canvas)
                .navigationTitle("Photos").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    if lock != .closed, files.count > 1 {
                        ToolbarItem(placement: .primaryAction) { Button(comparing ? "One photo" : "Compare") { comparing.toggle() } }
                    }
                }
        }
        .tint(.lavender)
        .shieldsScreen()
        .onAppear {
            if main == nil {
                angle = start?.angle ?? angles.first ?? .front
                main = start?.id
            }
        }
        .task { await unlock() }
        // Not when merely inactive: the Face ID prompt itself causes that.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in (lock, deleting) = (.closed, false) }
    }

    private var locked: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(Color.lavender).accessibilityHidden(true)
            Text("Your photos are locked.")
            Button("Unlock") { Task { await unlock() } }.buttonStyle(FilledButton()).disabled(asking)
        }
        .padding(16)
    }

    private func unlock() async {
        guard !asking, lock == .closed else { return }
        asking = true
        let answer = await PhotoLock.ask()
        asking = false
        if UIApplication.shared.applicationState != .background { lock = answer }
    }

    private var content: some View {
        VStack(spacing: 16) {
            if lock == .openWithoutPasscode {
                Text("This iPhone has no passcode, so anyone holding it can open these. Set one in the Settings app.").font(.small).foregroundStyle(Color.rose)
            }
            if angles.count > 1 {
                Picker("Angle", selection: $angle) { ForEach(angles) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
            }
            if comparing, let shown, let earlier {
                HStack(alignment: .top, spacing: 8) {
                    column(earlier, choose: $other, from: files.filter { $0.id != shown.id })
                    column(shown, choose: $main, from: files.filter { $0.id != earlier.id })
                }
            } else if let shown {
                column(shown, choose: $main, from: files)
                if !store.measurements.contains(where: { $0.id == shown.measurement }) {
                    Text("The measurements for this photo aren't in Lilac now. Restoring a backup can do that.").font(.small).foregroundStyle(Color.muted)
                }
                Button("Delete photo", role: .destructive) { deleting = true }.tint(.red).frame(minHeight: Space.touch)
                    .confirmationDialog("Delete this photo?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("Delete photo", role: .destructive) { delete(shown) }
                    } message: { Text("There is no other copy in Lilac. This can't be undone.") }
            }
            if let problem { Text(problem).font(.small).foregroundStyle(Color.rose) }
        }
        .padding(Space.edge)
        .onChange(of: angle) { _, _ in
            // Keep looking at the same dates when the other angle has them.
            let day = PhotoStore.shared.photos.first { $0.id == main }?.measurement, before = PhotoStore.shared.photos.first { $0.id == other }?.measurement
            main = files.first { $0.measurement == day }?.id
            other = files.first { $0.measurement == before }?.id
            if files.count < 2 { comparing = false }
        }
    }

    private func column(_ photo: PhotoFile, choose: Binding<UUID?>, from options: [PhotoFile]) -> some View {
        VStack(spacing: 8) {
            if options.count > 1 {
                Menu {
                    Picker("Date", selection: Binding(get: { photo.id }, set: { choose.wrappedValue = $0 })) { ForEach(options) { Text(date($0)).tag($0.id) } }
                } label: {
                    Label(date(photo), systemImage: "chevron.up.chevron.down").frame(maxWidth: .infinity, minHeight: Space.touch).contentShape(.rect)
                }
                .accessibilityLabel("Date, \(date(photo))")
            } else { Text(date(photo)).frame(minHeight: Space.touch) }
            StoredPhoto(photo: photo, label: "\(photo.angle.name) photo, \(date(photo))")
        }
        .frame(maxWidth: .infinity)
    }

    private func date(_ p: PhotoFile) -> String { p.day.date(minute: 720).formatted(date: .abbreviated, time: .omitted) }

    private func delete(_ photo: PhotoFile) {
        problem = PhotoStore.shared.delete(photo) ? nil : "Lilac couldn't delete that photo. Try again."
        main = nil
        if files.count < 2 { comparing = false }
        if files.isEmpty {
            if let next = angles.first { angle = next } else { dismiss() }
        }
    }
}

private struct StoredPhoto: View {
    var photo: PhotoFile
    var label: String
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.clear
            if let image { Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 16)) }
            else if failed { Text("This photo can't be opened.").font(.small).foregroundStyle(Color.muted) }
            else { ProgressView() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(failed ? "\(label). This photo can't be opened." : label)
        .task(id: photo.id) {
            (image, failed) = (nil, false)
            let loaded = await PhotoStore.shared.image(photo)
            guard !Task.isCancelled else { return }
            (image, failed) = (loaded, loaded == nil)
        }
    }
}

// MARK: Taking a photo

/// Camera, picker and review in one page, so nothing has to open while something else is closing.
struct PhotoCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    var angle: PhotoAngle
    /// Nil removes the unsaved photo.
    var done: (Data?) -> Void
    private let hadPhoto: Bool
    @State private var shot: Data?
    @State private var camera = PhotoCamera()
    @State private var picked: PhotosPickerItem?
    @State private var working = false
    @State private var problem: String?
    @State private var count: Int?
    @State private var countdown: Task<Void, Never>?
    @AppStorage("photos.timer") private var timer = 0
    @AppStorage("photos.frontCamera") private var front = false

    init(angle: PhotoAngle, shot: Data?, done: @escaping (Data?) -> Void) {
        self.angle = angle
        self.done = done
        hadPhoto = shot != nil
        _shot = State(initialValue: shot)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let shot, let image = UIImage(data: shot) { review(shot, image) } else { take }
                if let problem { Text(problem).font(.small).foregroundStyle(Color.rose) }
            }
            .padding(Space.edge)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.canvas)
            .navigationTitle("\(angle.name) photo").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(.lavender)
        .shieldsScreen()
        .task(id: shot == nil) { if shot == nil { await camera.start(front: front) } else { camera.stop() } }
        .onDisappear { stopCounting(); camera.stop() }
        .onChange(of: phase) { _, p in if p == .background { stopCounting() } }
        .onChange(of: camera.taken) { _, data in
            guard let data else { return }
            camera.taken = nil
            use(data, or: "That photo didn't work. Try again.")
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            stopCounting()
            working = true
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                picked = nil
                use(data, or: "Lilac couldn't open that photo.")
            }
        }
    }

    private func use(_ data: Data?, or message: String) {
        working = true
        problem = nil
        Task {
            let clean = await Task.detached { data.flatMap { PhotoImage.clean($0) } }.value
            working = false
            if let clean { shot = clean } else { problem = message }
        }
    }

    private func review(_ data: Data, _ image: UIImage) -> some View {
        VStack(spacing: 16) {
            Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 16))
                .frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel("Your \(angle.name.lowercased()) photo")
            Button("Use this photo") { done(data); dismiss() }.buttonStyle(FilledButton())
            HStack {
                Button("Retake") { shot = nil }.frame(maxWidth: .infinity, minHeight: Space.touch)
                if hadPhoto { Button("Remove", role: .destructive) { done(nil); dismiss() }.tint(.red).frame(maxWidth: .infinity, minHeight: Space.touch) }
            }
            Text("It's saved when you save the measurements.").font(.small).foregroundStyle(Color.muted)
        }
    }

    @ViewBuilder private var take: some View {
        switch camera.state {
        case .starting: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            CameraPreview(session: camera.session).aspectRatio(3 / 4, contentMode: .fit).clipShape(.rect(cornerRadius: 16))
                .overlay { if let count { Text("\(count)").font(.system(size: 140, weight: .bold, design: .rounded)).foregroundStyle(.white).shadow(radius: 8) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .ignore).accessibilityLabel(front ? "Front camera" : "Back camera")
            HStack {
                Menu {
                    Picker("Timer", selection: $timer) { Text("No timer").tag(0); Text("3 seconds").tag(3); Text("10 seconds").tag(10) }
                } label: { Label(timer == 0 ? "Timer" : "\(timer) s", systemImage: "timer").frame(maxWidth: .infinity, minHeight: Space.touch).contentShape(.rect) }
                Button { count == nil ? shoot() : stopCounting() } label: {
                    Image(systemName: count == nil ? "circle.inset.filled" : "stop.circle").font(.system(size: 64)).frame(minWidth: 72, minHeight: 72)
                }
                .disabled(working || camera.busy).accessibilityLabel(count == nil ? "Take photo" : "Stop the timer")
                Button {
                    front.toggle()
                    Task { await camera.start(front: front) }
                } label: { Label("Flip", systemImage: "arrow.triangle.2.circlepath.camera").frame(maxWidth: .infinity, minHeight: Space.touch).contentShape(.rect) }
                    .accessibilityLabel("Switch to the \(front ? "back" : "front") camera")
            }
            .disabled(working)
            choose
        case .refused:
            message("Lilac can't use the camera. You can allow it in Settings, or choose a photo.")
            Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }.frame(minHeight: Space.touch)
            choose
        case .unavailable:
            message("The camera isn't available right now. You can choose a photo instead.")
            choose
        }
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "camera").font(.largeTitle).foregroundStyle(Color.muted).accessibilityHidden(true)
            Text(text).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var choose: some View {
        VStack(spacing: 8) {
            // Runs outside Lilac: only the photo that is picked comes in, and no photo access is asked for.
            PhotosPicker("Choose from Photos", selection: $picked, matching: .images).frame(minHeight: Space.touch).disabled(working)
            Text("Photos you take here never go to the Photos app. One you choose from there stays there too.")
                .font(.small).foregroundStyle(Color.muted).multilineTextAlignment(.center)
        }
    }

    private func shoot() {
        problem = nil
        guard timer > 0 else { return fire() }
        countdown = Task {
            for left in stride(from: timer, to: 0, by: -1) {
                count = left
                if left <= 3 || left == timer { AccessibilityNotification.Announcement("\(left)").post() }
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            count = nil
            fire()
        }
    }

    private func fire() { if !camera.take() { problem = "The camera isn't ready. Try again." } }

    private func stopCounting() {
        countdown?.cancel()
        (countdown, count) = (nil, nil)
    }
}

/// A still camera that keeps its pictures in memory. Nothing it takes reaches the photo library.
@MainActor @Observable
final class PhotoCamera: NSObject, AVCapturePhotoCaptureDelegate {
    enum State { case starting, ready, refused, unavailable }
    private(set) var state = State.starting
    private(set) var busy = false
    /// The last picture. Empty data means it failed.
    var taken: Data?

    @ObservationIgnored let session = AVCaptureSession()
    @ObservationIgnored private let output = AVCapturePhotoOutput()
    @ObservationIgnored private let queue = DispatchQueue(label: "lilac.camera")
    @ObservationIgnored private var wanted = false

    /// Also switches between the front and back camera.
    func start(front: Bool) async {
        wanted = true
        let position: AVCaptureDevice.Position = front ? .front : .back
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) ?? AVCaptureDevice.default(for: .video) else { return state = .unavailable }
        guard await AVCaptureDevice.requestAccess(for: .video) else { return state = .refused }
        // They may have closed the page while iOS was asking.
        guard wanted else { return }
        let (session, output) = (session, output)
        let ok = await withCheckedContinuation { done in
            queue.async {
                session.beginConfiguration()
                session.sessionPreset = .photo
                session.inputs.forEach(session.removeInput)
                var ok = false
                if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                    session.addInput(input)
                    if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
                    // The app is portrait only, so the picture is what the preview shows.
                    if let c = output.connection(with: .video) {
                        if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
                        ok = true
                    }
                }
                session.commitConfiguration()
                if ok, !session.isRunning { session.startRunning() }
                done.resume(returning: ok)
            }
        }
        busy = false
        state = ok ? .ready : .unavailable
        if !wanted { stop() }
    }

    func stop() {
        wanted = false
        busy = false
        let session = session
        queue.async { if session.isRunning { session.stopRunning() } }
    }

    /// False when there is no live camera, which would otherwise crash.
    func take() -> Bool {
        guard state == .ready, !busy, session.isRunning, let c = output.connection(with: .video), c.isEnabled, c.isActive else { return false }
        busy = true
        output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        return true
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        Task { @MainActor in
            busy = false
            if wanted { taken = data ?? Data() }
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    var session: AVCaptureSession
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var video: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> Preview {
        let v = Preview()
        v.video.session = session
        v.video.videoGravity = .resizeAspect
        return v
    }
    func updateUIView(_ v: Preview, context: Context) {}
}
